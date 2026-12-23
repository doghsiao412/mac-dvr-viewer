import Foundation
import Network
import Testing
@testable import DVRKit

/// 用本機的假伺服器測試 WebSocket 連線（不需要 DVR）
struct NVMSStreamTests {
    /// 只接受連線、依設定回覆的 WebSocket 伺服器
    private final class Server: @unchecked Sendable {
        let listener: NWListener
        private let queue = DispatchQueue(label: "test.ws")
        private var connections: [NWConnection] = []
        private(set) var received: [String] = []

        init(greets: Bool) async throws {
            let p = NWParameters.tcp
            p.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
            p.requiredInterfaceType = .loopback
            listener = try NWListener(using: p)
            listener.newConnectionHandler = { [weak self] c in
                guard let self else { return }
                connections.append(c)
                c.start(queue: queue)
                if greets { send(c, .text, Data(#"{"url":"/device/create_connection#response","data":{"code":0}}"#.utf8)) }
                read(c)
            }
            await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
                listener.stateUpdateHandler = { if case .ready = $0 { k.resume() } }
                listener.start(queue: queue)
            }
        }

        var port: Int { Int(listener.port?.rawValue ?? 0) }
        var texts: [String] { queue.sync { received } }

        func stop() { queue.sync { connections.forEach { $0.cancel() }; listener.cancel() } }

        private func send(_ c: NWConnection, _ op: NWProtocolWebSocket.Opcode, _ d: Data) {
            c.send(content: d, contentContext: .init(identifier: "m", metadata: [NWProtocolWebSocket.Metadata(opcode: op)]), completion: .idempotent)
        }

        /// 收到開啟影像的指令就送一個媒體訊框
        private func read(_ c: NWConnection) {
            c.receiveMessage { [weak self] d, context, _, e in
                guard let self, e == nil, context?.protocolMetadata(definition: NWProtocolWebSocket.definition) != nil else { return }
                guard let d, !d.isEmpty else { return read(c) }   // 對方自動回的 pong
                let text = String(decoding: d, as: UTF8.self)
                received.append(text)
                if text.contains("preview") && text.contains("open") {
                    // 實體 DVR 會定期送 ping；也可能送 pong
                    send(c, .ping, Data())
                    send(c, .pong, Data())
                    let json = Data(#"{"url":"/device/preview/open#data","data":{"live_stream_data":"0,4"}}"#.utf8)
                    var f = Data(count: 4)
                    withUnsafeBytes(of: UInt32(json.count).littleEndian) { f.append(contentsOf: $0) }
                    send(c, .binary, f + json + Data([1, 2, 3, 4]))
                }
                read(c)
            }
        }
    }

    /// 影像前先收到 ping、pong：不能當成連線結束（2.1（75）的問題）
    @Test func receivesFramesAndSendsClose() async throws {
        let server = try await Server(greets: true)
        defer { server.stop() }
        let ms = try await MediaStream.webSocket(host: "127.0.0.1", port: server.port, sessionId: "{A}", live: true) {
            try await $0.openPreview(channelId: "{1}")
        }
        var it = ms.frames.makeAsyncIterator()
        #expect(try await it.next() == Data([1, 2, 3, 4]))
        await ms.close()
        // 關閉前要先告訴 DVR 停止送影像，否則 DVR 端會繼續佔用名額
        for _ in 0..<50 where server.texts.count < 2 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(server.texts.last.map { $0.contains("preview") && $0.contains("close") } == true)
    }

    /// 長時間輪播會開關幾千條連線：關閉後不能有殘留
    @Test func releasedAfterClose() async throws {
        let server = try await Server(greets: true)
        defer { server.stop() }
        weak var leaked: NVMSStream?
        do {
            let ws = try NVMSStream(host: "127.0.0.1", port: server.port, sessionId: "a")
            try await ws.connect()
            await ws.close(kind: .live)
            leaked = ws
        }
        for _ in 0..<50 where leaked != nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(leaked == nil)
    }

    @Test func failsFastWhenRefused() async throws {
        let server = try await Server(greets: true)
        let port = server.port
        server.stop()
        try await Task.sleep(for: .milliseconds(100))
        let ws = try NVMSStream(host: "127.0.0.1", port: port, sessionId: "a")
        let start = ContinuousClock.now
        await #expect(throws: NVMSError.self) { try await ws.connect() }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func timesOutWithoutGreeting() async throws {
        let server = try await Server(greets: false)
        defer { server.stop() }
        let ws = try NVMSStream(host: "127.0.0.1", port: server.port, sessionId: "a")
        await #expect(throws: NVMSError.self) { try await ws.connect(timeout: .milliseconds(300)) }
    }
}
