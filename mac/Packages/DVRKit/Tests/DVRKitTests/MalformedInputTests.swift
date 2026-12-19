import Foundation
import Testing
@testable import DVRKit

/// 異常輸入不可讓 App 當掉（網路資料、使用者輸入的主機名稱）
struct MalformedInputTests {
    // MARK: - SHFL 訊框

    func shfl(fileTime: UInt64, payload: Data) -> Data {
        var d = Data("SHFL".utf8) + Data(count: SHFLFrame.headerSize - 4)
        func put32(_ v: UInt32, _ at: Int) { withUnsafeBytes(of: v.littleEndian) { d.replaceSubrange(at..<(at + 4), with: $0) } }
        put32(UInt32(truncatingIfNeeded: fileTime), 28)
        put32(UInt32(truncatingIfNeeded: fileTime >> 32), 32)
        put32(UInt32(payload.count), 48)
        return d + payload
    }

    @Test func shflFileTimeWithHighBitDoesNotCrash() throws {
        let media = Data([0, 0, 0, 1, 0x65, 0x88])
        let f = try #require(SHFLFrame.parse(shfl(fileTime: 0x8000_0000_0000_0001, payload: media)))
        #expect(f.videoData == media)
        let g = try #require(SHFLFrame.parse(shfl(fileTime: .max, payload: media)))
        #expect(g.fileTime == .max)
    }

    @Test func shflNormalFileTimeStillConverts() throws {
        // 2026-01-01 00:00:00 UTC
        let unix: Int64 = 1_767_225_600
        let ft = UInt64(unix * 10_000_000 + 116_444_736_000_000_000)
        let f = try #require(SHFLFrame.parse(shfl(fileTime: ft, payload: Data([0, 0, 1, 0x65]))))
        #expect(f.captureTime == Date(timeIntervalSince1970: TimeInterval(unix)))
    }

    // MARK: - WebSocket 訊框的「偏移,長度」

    func wsFrame(spec: String) -> Data {
        let json = #"{"url":"/device/preview/data","data":{"live_stream_data":"\#(spec)"}}"#
        var d = Data()
        var a = UInt32(0).littleEndian, l = UInt32(json.utf8.count).littleEndian
        d.append(Data(bytes: &a, count: 4)); d.append(Data(bytes: &l, count: 4))
        return d + Data(json.utf8) + Data(repeating: 0xAA, count: 32)
    }

    @Test(arguments: ["0,-5", "-3,4", "10,-20", "9223372036854775807,1", "1,9223372036854775807", "0,999999"])
    func wsFrameBadSpecYieldsEmptyPayload(spec: String) throws {
        let f = try #require(try NVMSStream.parseFrame(wsFrame(spec: spec)))
        #expect(f.payload.isEmpty)
    }

    @Test func wsFrameValidSpecStillWorks() throws {
        let f = try #require(try NVMSStream.parseFrame(wsFrame(spec: "4,8")))
        #expect(f.payload == Data(repeating: 0xAA, count: 8))
    }

    // MARK: - 主機名稱

    @Test func normalizeStripsSchemePathAndPort() {
        #expect(DVRHost.normalize("  http://192.168.1.10/  ") == ("192.168.1.10", nil))
        #expect(DVRHost.normalize("http://mydvr.ddns.net:8080/index.html") == ("mydvr.ddns.net", 8080))
        #expect(DVRHost.normalize("192.168.1.10:8083") == ("192.168.1.10", 8083))
        #expect(DVRHost.normalize("[fe80::1]:8080") == ("fe80::1", 8080))
        #expect(DVRHost.normalize("fe80::1") == ("fe80::1", nil))
        #expect(DVRHost.normalize("dvr.local") == ("dvr.local", nil))
    }

    @Test func urlBracketsIPv6() {
        #expect(DVRHost.url(scheme: "http", host: "fe80::1", port: 80)?.absoluteString == "http://[fe80::1]:80/")
        #expect(DVRHost.url(scheme: "http", host: "192.168.1.10", port: 8083, path: "/doLogin")?.absoluteString
                == "http://192.168.1.10:8083/doLogin")
        #expect(DVRHost.isValid("fe80::1"))
    }

    @Test func invalidHostsAreRejectedNotCrashing() async {
        for h in ["", "my dvr", "a b.c"] {
            #expect(!DVRHost.isValid(h))
            #expect(throws: NVMSError.self) { try NVMSStream(host: h, port: 80, sessionId: "abc") }
            let client = NVMSClient(host: h, port: 80)
            await #expect(throws: NVMSError.self) { try await client.call("querySystemCaps") }
        }
    }
}
