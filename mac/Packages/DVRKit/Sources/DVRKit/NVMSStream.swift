import Foundation
import Network

/// NVMS-9000 WebSocket 串流（DVR 網頁 wasm 播放器使用的同一套協定）。
///
/// 協定來源：DVR 網頁 `js/lib/websocket.cmd.js`、`js/lib/WasmPlayer/downloader.js`、`decoder.js`。
/// 1. 連線 `ws://host:port/requestWebsocketConnection?sessionID=<sessionId>`
/// 2. 等待文字訊息 `{"url":"/device/create_connection#response","data":{"code":0}}`
/// 3. 送出 JSON 指令（例如 `/device/preview/open`），之後收到二進位訊框
/// 4. 二進位訊框（little-endian）：
///    `u32 a`：0 → 標頭 8 bytes，否則 16 bytes；`u32 jsonLen` 位於 offset 4
///    JSON 位於 [hdr, hdr+jsonLen)，其 `data.live_stream_data` / `data.playback_stream_data` = "偏移,長度"
///    媒體資料位於 hdr + jsonLen + 偏移，長度為「長度」
public actor NVMSStream {
    public enum Kind: Sendable { case live, playback }

    public struct Frame: Sendable {
        public let url: String
        public let json: [String: any Sendable]
        public let header: Data   // 8 或 16 bytes 外層標頭
        public let payload: Data  // 媒體資料（TVT 訊框，內含 H.264/H.265）
    }

    public enum Event: Sendable {
        case frame(Frame)
        case message(url: String, code: Int?, raw: String)
        case closed(String)
    }

    /// 用 Network.framework，不用 `URLSessionWebSocketTask`：後者每開一條連線就留下約 34 KB 不釋放
    /// （macOS／tvOS 27.3 實測，怎麼關都一樣）。監控牆整天輪播、不斷開關連線，記憶體會一直增加。
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "DVRKit.NVMSStream")
    private var requestId = 0
    public private(set) var taskId: String?

    public init(host: String, port: Int, sessionId: String) throws {
        let sid = sessionId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? sessionId
        guard let url = DVRHost.url(scheme: "ws", host: host, port: port,
                                    path: "/requestWebsocketConnection?sessionID=\(sid)")
        else { throw NVMSError.transport("主機名稱格式不正確：\(host)") }
        let ws = NWProtocolWebSocket.Options()
        ws.autoReplyPing = true
        ws.maximumMessageSize = 16 * 1024 * 1024
        // 系統填的 Host 不帶 Port；補成和瀏覽器一樣
        if port != 80 { ws.setAdditionalHeaders([("Host", "\(DVRHost.urlHost(host)):\(port)")]) }
        let params = NWParameters.tcp
        params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
        connection = NWConnection(to: .url(url), using: params)
    }

    deinit { connection.cancel() }

    /// 建立連線並等待設備回覆 create_connection
    public func connect(timeout: Duration = .seconds(10)) async throws {
        let c = connection
        let expired = FlagBox()
        // DVR 接受連線卻不回應時 receiveMessage 會一直等：時間到就中斷 socket
        let timer = Task {
            try? await Task.sleep(for: timeout)
            if !Task.isCancelled { expired.set(); c.cancel() }
        }
        defer { timer.cancel() }
        do {
            try await start()
            while true {
                guard case .text(let d) = try await receiveMessage(), let obj = Self.parseJSON(d) else { continue }
                let url = obj["url"] as? String ?? ""
                let code = (obj["data"] as? [String: Any])?["code"] as? Int
                if url == "/device/create_connection#response" {
                    if code == 0 { return }
                    throw NVMSError.device(command: url, code: code ?? -1)
                }
            }
        } catch {
            if expired.value { throw NVMSError.transport("WebSocket 建立逾時") }
            throw error
        }
    }

    private func start() async throws {
        let c = connection, once = FlagBox()   // 狀態回報都在同一個佇列，不會同時進來
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                c.stateUpdateHandler = { [weak c] state in
                    let error: Error?
                    switch state {
                    case .ready: error = nil
                    // 連不上時會停在 waiting 自己重試；這裡直接當成失敗，由播放器決定何時重連
                    case .waiting(let e), .failed(let e): error = NVMSError.transport("WebSocket 連線失敗（\(e)）"); c?.cancel()
                    case .cancelled: error = NVMSError.transport("WebSocket 連線已中斷")
                    default: return
                    }
                    guard !once.value else { return }
                    once.set()
                    if let error { cont.resume(throwing: error) } else { cont.resume() }
                }
                c.start(queue: queue)
            }
        } onCancel: { c.cancel() }
    }

    private enum Message: Sendable { case text(Data), binary(Data) }

    /// 收一則完整的文字或二進位訊息；連線結束時丟出錯誤
    private func receiveMessage() async throws -> Message {
        while true {
            if let m = try await receiveAny() { return m }
        }
    }

    /// nil = ping／pong。DVR 會定期送 ping；系統已自動回 pong，但仍會把它當成一則訊息交過來，不能當成連線結束
    private func receiveAny() async throws -> Message? {
        try await withCheckedThrowingContinuation { cont in
            connection.receiveMessage { data, context, _, error in
                if let error { return cont.resume(throwing: NVMSError.transport("連線中斷（\(error)）")) }
                let meta = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
                switch meta?.opcode {
                case .text?: cont.resume(returning: .text(data ?? Data()))
                case .binary?: cont.resume(returning: .binary(data ?? Data()))
                case .ping?, .pong?: cont.resume(returning: nil)
                default: cont.resume(throwing: NVMSError.transport("DVR 結束了連線"))
                }
            }
        }
    }

    private func basic() -> [String: Any] {
        requestId += 1
        return ["ver": "1.0", "time": Int(Date().timeIntervalSince1970 * 1000), "id": requestId,
                "nonce": Int.random(in: 1...2_147_483_646)]
    }

    public static func newTaskId() -> String { "{" + UUID().uuidString.lowercased() + "}" }

    public func send(url: String, data: [String: Any]) async throws {
        let obj: [String: Any] = ["url": url, "basic": basic(), "data": data]
        let json = try JSONSerialization.data(withJSONObject: obj)
        let context = NWConnection.ContentContext(identifier: "text", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connection.send(content: json, contentContext: context, completion: .contentProcessed { e in
                if let e { cont.resume(throwing: e) } else { cont.resume() }
            })
        }
    }

    // MARK: - 指令（對應 websocket.cmd.js）

    /// 即時影像。streamIndex：1 = 主串流，2 = 子串流（網頁預設 2）
    public func openPreview(channelId: String, streamIndex: Int = 2, audio: Bool = false) async throws {
        let tid = Self.newTaskId()
        taskId = tid
        try await send(url: "/device/preview/open",
                       data: ["task_id": tid, "channel_id": channelId, "stream_index": streamIndex, "audio": audio])
    }

    /// 回放。時間為 Unix 秒；streamIndex：0 = 主串流，1 = 子串流（網頁預設 1）
    public func openPlayback(channelId: String, start: Int, end: Int, streamIndex: Int = 1,
                             typeMask: [String] = ["manual", "schedule", "motion", "sensor"]) async throws {
        let tid = Self.newTaskId()
        taskId = tid
        try await send(url: "/device/playback/open",
                       data: ["task_id": tid, "channel_id": channelId, "start_time": start, "end_time": end,
                              "stream_index": streamIndex, "type_mask": typeMask])
    }

    /// 網頁 frameTime2UTC：UTC "yyyy-MM-dd HH:mm:ss:S"
    public static func frameTimeString(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss:S"
        return f.string(from: date)
    }

    public func seek(to date: Date) async throws {
        guard let tid = taskId else { return }
        try await send(url: "/device/playback/seek", data: ["task_id": tid, "frame_time": Self.frameTimeString(date)])
    }

    /// 只傳關鍵幀（>4 倍速）／恢復全部幀；frameTime 為目前播放時間
    public func keyFrameOnly(_ on: Bool, at date: Date) async throws {
        guard let tid = taskId else { return }
        try await send(url: on ? "/device/playback/key_frame" : "/device/playback/all_frame",
                       data: ["task_id": tid, "frame_time": Self.frameTimeString(date)])
    }

    /// 播放流量控制：回報目前已播放到的訊框序號
    public func refreshPlayIndex(_ index: Int) async throws {
        guard let tid = taskId else { return }
        try await send(url: "/device/playback/refresh_play_index", data: ["task_id": tid, "play_frame_index": index])
    }

    public func close(kind: Kind) async {
        if let tid = taskId {
            try? await send(url: kind == .live ? "/device/preview/close" : "/device/playback/close", data: ["task_id": tid])
        }
        taskId = nil
        connection.cancel()   // 已送出的資料會先送完才關閉
    }

    /// 立即中斷 socket（讓等待中的 receive() 返回 .closed）
    public func cancelSocket() {
        connection.cancel()
    }

    // MARK: - 接收

    public func receive() async throws -> Event {
        let msg: Message
        do {
            msg = try await receiveMessage()
        } catch {
            return .closed((error as? NVMSError)?.description ?? error.localizedDescription)
        }
        switch msg {
        case .text(let d):
            let obj = Self.parseJSON(d) ?? [:]
            let url = obj["url"] as? String ?? ""
            let data = obj["data"] as? [String: Any]
            let code = (data?["code"] as? Int) ?? ((obj["basic"] as? [String: Any])?["code"] as? Int)
            return .message(url: url, code: code, raw: String(decoding: d, as: UTF8.self))
        case .binary(let d):
            if let f = try Self.parseFrame(d) {
                return .frame(f)
            }
            return .message(url: "(無法解析的二進位)", code: nil, raw: "\(d.count) bytes")
        }
    }

    // MARK: - 解析

    static func parseJSON(_ d: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    }

    public static func parseFrame(_ d: Data) throws -> Frame? {
        guard d.count >= 8 else { return nil }
        let first = d.u32le(at: 0)
        let hdr = first == 0 ? 8 : 16
        let jsonLen = Int(d.u32le(at: 4))
        guard d.count >= hdr + jsonLen else { return nil }
        let jsonData = d.subdata(in: (d.startIndex + hdr)..<(d.startIndex + hdr + jsonLen))
        guard let obj = parseJSON(jsonData) else { return nil }
        let url = obj["url"] as? String ?? ""
        let data = obj["data"] as? [String: Any] ?? [:]
        if let code = data["code"] as? Int, code != 0 {
            throw NVMSError.device(command: url, code: code)
        }
        let spec = (data["live_stream_data"] as? String) ?? (data["playback_stream_data"] as? String)
        var payload = Data()
        if let spec {
            let parts = spec.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            // 偏移、長度來自網路資料：負數或過大（加法溢位）都視為無效，不取資料
            if parts.count == 2, parts[0] >= 0, parts[1] >= 0 {
                let (start, o1) = parts[0].addingReportingOverflow(jsonLen + hdr)
                let (end, o2) = start.addingReportingOverflow(parts[1])
                if !o1, !o2, end <= d.count {
                    payload = d.subdata(in: (d.startIndex + start)..<(d.startIndex + end))
                }
            }
        }
        var flat: [String: any Sendable] = [:]
        for (k, v) in data { flat[k] = "\(v)" }
        flat["url"] = url
        return Frame(url: url, json: flat, header: d.prefix(hdr), payload: payload)
    }
}

extension Data {
    func u32le(at offset: Int) -> UInt32 {
        let i = startIndex + offset
        return UInt32(self[i]) | UInt32(self[i + 1]) << 8 | UInt32(self[i + 2]) << 16 | UInt32(self[i + 3]) << 24
    }
}
