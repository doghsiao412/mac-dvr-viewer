import Foundation

/// 一路影像串流（即時或回放）的統一介面：播放器不需知道底層是 WebSocket 還是 TVT 私有協定。
public struct MediaStream: Sendable {
    /// SHFL 訊框（每個元素為一個完整 SHFL payload）；結束 = 串流結束（回放播完）
    public let frames: AsyncThrowingStream<Data, Error>
    /// 回放流量控制：回報已顯示的訊框序號
    public let acknowledge: @Sendable (Int) async -> Void
    /// 只送關鍵幀（快轉）；不支援時為 nil
    public let setKeyFrameOnly: (@Sendable (Bool, Date) async -> Void)?
    public var close: @Sendable () async -> Void
    /// 底層方式（顯示用）
    public let transport: String
    /// 開關聲音；nil 表示需在開啟串流時指定（私有協定）
    public var setAudio: (@Sendable (Bool) async -> Void)? = nil
    /// DVR 回報此頻道不支援聲音（536870944）
    public var audioUnsupported: @Sendable () -> Bool = { false }
    /// 回放在 DVR 通知「播放結束」之前連線就關閉（播放器視同播完；下載要確認影片是否完整）
    public var endedByDisconnect: @Sendable () -> Bool = { false }
}

/// 跨 Task 共用的旗標
final class FlagBox: @unchecked Sendable {
    private let lock = NSLock()
    private var v = false
    var value: Bool { lock.withLock { v } }
    func set() { lock.withLock { v = true } }
    /// 設定並回報是不是第一次（檢查與設定一次完成，多個 Task 同時呼叫也只有一個得到 true）
    func setOnce() -> Bool { lock.withLock { defer { v = true }; return !v } }
}

extension MediaStream {
    /// WebSocket（NVMS-9000 新版韌體）
    static func webSocket(host: String, port: Int, sessionId: String, live: Bool,
                          open: @escaping @Sendable (NVMSStream) async throws -> Void) async throws -> MediaStream {
        let ws = try NVMSStream(host: host, port: port, sessionId: sessionId)
        do {
            try await ws.connect()
            try await open(ws)
        } catch {
            // 失敗也要關閉：否則 socket 可能留在 DVR 上佔 WebSocket 名額
            await ws.close(kind: live ? .live : .playback)
            throw error
        }
        let (stream, cont) = AsyncThrowingStream<Data, Error>.makeStream(bufferingPolicy: live ? .bufferingNewest(240) : .unbounded)
        let noAudio = FlagBox()
        let dropped = FlagBox()
        let reader = Task {
            while !Task.isCancelled {
                let ev: NVMSStream.Event? = try? await ws.receive()
                switch ev {
                case .frame(let f)?:
                    cont.yield(f.payload)
                case .message(let url, let code, _)?:
                    if url.contains("/audio/") {
                        if code == 536_870_944 { noAudio.set() }  // 此頻道不支援聲音
                        continue
                    }
                    if let code, code != 0, url.hasPrefix("/device/preview") || url.hasPrefix("/device/playback") {
                        if code == 536_870_961 { cont.finish() } else { cont.finish(throwing: NVMSError.device(command: url, code: code)) }
                        return
                    }
                case .closed(let why)?:
                    if live { cont.finish(throwing: NVMSError.transport(why)) } else { dropped.set(); cont.finish() }
                    return
                case nil:
                    cont.finish(throwing: NVMSError.transport("WebSocket 讀取失敗"))
                    return
                }
            }
            cont.finish()
        }
        let ack: @Sendable (Int) async -> Void = { idx in _ = try? await ws.refreshPlayIndex(idx) }
        let kfImpl: @Sendable (Bool, Date) async -> Void = { on, t in _ = try? await ws.keyFrameOnly(on, at: t) }
        let keyFrame: (@Sendable (Bool, Date) async -> Void)? = live ? nil : kfImpl
        let kind: NVMSStream.Kind = live ? .live : .playback
        let close: @Sendable () async -> Void = {
            reader.cancel()
            await ws.close(kind: kind)
            cont.finish()
        }
        var ms = MediaStream(frames: stream, acknowledge: ack, setKeyFrameOnly: keyFrame, close: close, transport: "WebSocket")
        ms.setAudio = { on in
            guard let tid = await ws.taskId else { return }
            let path = live ? "/device/preview/audio/" : "/device/playback/audio/"
            try? await ws.send(url: path + (on ? "open" : "close"), data: ["task_id": tid])
        }
        ms.audioUnsupported = { noAudio.value }
        ms.endedByDisconnect = { dropped.value }
        return ms
    }
}
