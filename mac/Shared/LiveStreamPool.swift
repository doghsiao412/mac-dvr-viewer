import DVRKit
import Foundation

/// 即時串流的保留區：畫面放開串流後多留幾秒，期間同一支攝影機的畫面重新出現就直接接手，不必重新連線、重新等關鍵幀。
///
/// 會讓畫面重建、串流重連的情況：
/// - iPhone Duo 摺疊／展開、轉向
/// - Mac：放大單一畫面再縮回（主／子碼流切換）、改分割數、換頁再換回來、拖動格子換位置、即時／回放快速切換
///
/// 串流由這裡持有，畫面只是「借用」。只接手沒有畫面在用的串流（同一個影像圖層不能同時掛在兩個畫面上），
/// 所以同一支攝影機同時出現在兩個地方時（例如分割畫面與獨立視窗）各用各的。
/// 保留時間刻意很短：DVR 能同時開的影像連線有限（WebSocket 約 6 條）。
@MainActor
final class LiveStreamPool {
    static let shared = LiveStreamPool()

    struct Key: Hashable {
        let connection: ObjectIdentifier
        let channelID: String
        let mainStream: Bool
    }

    /// 借用憑證：放開時帶回
    struct Lease: Hashable {
        let key: Key
        let id: Int
    }

    private final class Entry {
        let id: Int
        let controller: LiveTileController
        let task: Task<Void, Never>
        var inUse = true
        var stopTask: Task<Void, Never>?
        init(id: Int, controller: LiveTileController, task: Task<Void, Never>) {
            self.id = id; self.controller = controller; self.task = task
        }
    }

    private var entries: [Key: [Entry]] = [:]
    private var nextID = 0
    /// 沒有畫面使用後保留的時間
    private let grace: Duration = .seconds(4)

    /// 借用串流：有閒置（剛被放開、還在保留期間）的就沿用，沒有才開始連線
    func acquire(connection: DVRConnection, channelID: String, mainStream: Bool) -> (Lease, LiveTileController) {
        let key = Key(connection: ObjectIdentifier(connection), channelID: channelID, mainStream: mainStream)
        if let e = entries[key]?.first(where: { !$0.inUse }) {
            e.inUse = true
            e.stopTask?.cancel()
            e.stopTask = nil
            return (Lease(key: key, id: e.id), e.controller)
        }
        nextID += 1
        let c = LiveTileController()
        let task = Task { await c.run(connection: connection, channelID: channelID, mainStream: mainStream) }
        let e = Entry(id: nextID, controller: c, task: task)
        entries[key, default: []].append(e)
        return (Lease(key: key, id: e.id), c)
    }

    /// 只接手閒置中、已在播放的串流（不開新連線）。Mac 放大單一畫面時，先借剛放開的子碼流顯示，等主碼流出畫面
    func acquireIdle(connection: DVRConnection, channelID: String, mainStream: Bool) -> (Lease, LiveTileController)? {
        let key = Key(connection: ObjectIdentifier(connection), channelID: channelID, mainStream: mainStream)
        guard let e = entries[key]?.first(where: { !$0.inUse && $0.controller.phase == .playing }) else { return nil }
        e.inUse = true
        e.stopTask?.cancel()
        e.stopTask = nil
        return (Lease(key: key, id: e.id), e.controller)
    }

    /// 放開：保留一段時間後才真正停止
    func release(_ lease: Lease) {
        guard let e = entries[lease.key]?.first(where: { $0.id == lease.id }) else { return }
        e.inUse = false
        e.controller.setAudio(false)   // 保留期間不要繼續出聲
        e.stopTask = Task { [grace] in
            try? await Task.sleep(for: grace)
            guard !Task.isCancelled else { return }
            self.finish(lease)
        }
    }

    /// 立刻停止全部（iPhone 切到背景時）
    func stopAll() {
        for (key, list) in entries {
            for e in list { finish(Lease(key: key, id: e.id)) }
        }
    }

    private func finish(_ lease: Lease) {
        guard var list = entries[lease.key], let i = list.firstIndex(where: { $0.id == lease.id }) else { return }
        let e = list.remove(at: i)
        entries[lease.key] = list.isEmpty ? nil : list
        e.stopTask?.cancel()
        e.task.cancel()
    }
}

extension LiveStreamPool {
    /// 在 `.task` 中使用：借用串流，交給 `use` 顯示，直到這個 Task 被取消才放開
    func borrow(connection: DVRConnection, channelID: String, mainStream: Bool,
                use: (LiveTileController) -> Void) async {
        let (lease, c) = acquire(connection: connection, channelID: channelID, mainStream: mainStream)
        use(c)
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3600))
        }
        release(lease)
    }
}
