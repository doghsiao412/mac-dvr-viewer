import CoreMedia
import Foundation
import Testing
@testable import DVRKit

/// 主串流一時沒有資料 → 暫時用子串流 → 自動回到主串流（假串流，不需要 DVR）
struct MainStreamRecoveryTests {
    /// 假 DVR：主、子串流用不同大小的合成畫面；可以讓主串流不送資料
    private final class FakeDVR: @unchecked Sendable {
        private let lock = NSLock()
        private var _mainWorks: Bool, _maxOpen = Int.max, _subSendsMain = false
        private var open = 0
        private var _opened: [Bool] = []
        let mainFrames: [Data], subFrames: [Data]

        init(mainWorks: Bool) throws {
            _mainWorks = mainWorks
            let v = VideoDecoderTests()
            func frames(_ w: Int32, _ h: Int32) throws -> [Data] {
                try v.encode(codec: kCMVideoCodecType_H264, frames: 5, w: w, h: h).enumerated().map {
                    v.shfl($1, keyframe: $0 == 0, seq: UInt32($0 + 1), w: UInt16(w), h: UInt16(h), fourcc: "H264")
                }
            }
            mainFrames = try frames(640, 360)
            subFrames = try frames(320, 240)
        }

        var mainWorks: Bool { get { lock.withLock { _mainWorks } } set { lock.withLock { _mainWorks = newValue } } }
        var maxOpen: Int { get { lock.withLock { _maxOpen } } set { lock.withLock { _maxOpen = newValue } } }
        /// 開的是子串流，卻送來主串流的畫面
        var subSendsMain: Bool { get { lock.withLock { _subSendsMain } } set { lock.withLock { _subSendsMain = newValue } } }
        var opened: [Bool] { lock.withLock { _opened } }
        var openCount: Int { lock.withLock { open } }

        func stream(main: Bool) throws -> MediaStream {
            try lock.withLock {
                _opened.append(main)
                if open >= _maxOpen { throw NVMSError.transport("滿了") }
                open += 1
            }
            let (frames, cont) = AsyncThrowingStream<Data, Error>.makeStream(bufferingPolicy: .bufferingNewest(240))
            let feed = Task.detached { [self] in
                var i = 0
                while !Task.isCancelled {
                    if !main || mainWorks { cont.yield((main || subSendsMain ? mainFrames : subFrames)[i % 5]); i += 1 } else { i = 0 }
                    try? await Task.sleep(for: .milliseconds(10))
                }
            }
            let closed = FlagBox()
            return MediaStream(frames: frames, acknowledge: { _ in }, setKeyFrameOnly: nil, close: { [self] in
                guard closed.setOnce() else { return }
                feed.cancel(); cont.finish()
                lock.withLock { open -= 1 }
            }, transport: "測試")
        }
    }

    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var _limited: [Bool] = [], _widths: [Int] = [], _states: [LiveStreamPlayer.State] = []
        var limited: [Bool] { lock.withLock { _limited } }
        /// 畫面寬度的變化（連續相同只記一次）
        var widths: [Int] { lock.withLock { _widths } }
        var states: [LiveStreamPlayer.State] { lock.withLock { _states } }
        func attach(_ p: LiveStreamPlayer) {
            p.onMainStreamLimited = { l in self.lock.withLock { self._limited.append(l) } }
            p.onState = { s in self.lock.withLock { self._states.append(s) } }
            p.onFrame = { pb, _ in
                let w = CVPixelBufferGetWidth(pb)
                self.lock.withLock { if self._widths.last != w { self._widths.append(w) } }
            }
        }
    }

    private func player(_ dvr: FakeDVR, main: Bool = true) -> (LiveStreamPlayer, Log) {
        var t = LiveStreamPlayer.Timing()
        t.mainNoData = .milliseconds(300)
        t.retryFirst = .milliseconds(300)
        t.retryMaxKnown = .milliseconds(600)
        t.retryMaxUnknown = .milliseconds(600)
        let p = LiveStreamPlayer(channelId: "c", mainStream: main, timing: t, open: { m, _ in try dvr.stream(main: m) })
        let log = Log()
        log.attach(p)
        return (p, log)
    }

    private func wait(_ what: String, _ cond: () -> Bool) async {
        for _ in 0..<1000 where !cond() { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(cond(), "等不到：\(what)")
    }

    @Test func returnsToMainWithoutInterruption() async throws {
        let dvr = try FakeDVR(mainWorks: false)
        let (p, log) = player(dvr)
        p.start()
        await wait("改用子串流") { log.widths == [320] }
        #expect(log.limited == [true])
        // 試過幾次都沒有：子串流不中斷
        await wait("背景試過兩次") { dvr.opened.filter { $0 }.count >= 3 }
        #expect(dvr.opened.filter { !$0 }.count == 1)
        let before = log.states.count
        dvr.mainWorks = true
        await wait("回到主串流") { log.widths == [320, 640] && log.limited == [true, false] }
        // 換回去時沒有顯示重新連線
        #expect(!log.states.dropFirst(before).contains { if case .reconnecting = $0 { true } else { false } })
        await wait("只留一條串流") { dvr.openCount == 1 }
        p.stop()
        await wait("全部關閉") { dvr.openCount == 0 }
        #expect(dvr.openCount == 0)
    }

    /// DVR 不能再開第二條：關掉子串流，原地改試主串流
    @Test func returnsToMainWhenOnlyOneStreamAllowed() async throws {
        let dvr = try FakeDVR(mainWorks: false)
        dvr.maxOpen = 1
        let (p, log) = player(dvr)
        p.start()
        await wait("改用子串流") { log.widths == [320] }
        dvr.mainWorks = true
        await wait("回到主串流") { log.widths.last == 640 && log.limited.last == false }
        p.stop()
        await wait("全部關閉") { dvr.openCount == 0 }
        #expect(dvr.openCount == 0)
    }

    /// 開的是子串流、實際收到主串流：標示跟著實際畫面
    @Test func labelFollowsActualPicture() async throws {
        let dvr = try FakeDVR(mainWorks: true)
        let (p, log) = player(dvr)
        p.start()
        await wait("主串流") { log.widths == [640] }
        dvr.mainWorks = false
        p.setMainStream(false)   // 重開一次，讓下一次主串流從頭就沒有資料
        await wait("子串流") { log.widths == [640, 320] }
        #expect(log.limited.isEmpty)   // 自己選的子串流，不標示
        p.setMainStream(true)
        await wait("暫時改用子串流") { log.limited == [true] }
        dvr.subSendsMain = true
        await wait("標示消失") { log.limited == [true, false] && log.widths.last == 640 }
        p.stop()
        await wait("全部關閉") { dvr.openCount == 0 }
        #expect(dvr.openCount == 0)
    }

    /// 要求的就是子串流：不會去試主串流
    @Test func subStreamStaysSub() async throws {
        let dvr = try FakeDVR(mainWorks: true)
        let (p, log) = player(dvr, main: false)
        p.start()
        await wait("子串流") { log.widths == [320] }
        try await Task.sleep(for: .seconds(1))
        #expect(dvr.opened == [false])
        #expect(log.limited.isEmpty)
        p.stop()
        await wait("全部關閉") { dvr.openCount == 0 }
        #expect(dvr.openCount == 0)
    }
}
