import DVRKit
import Foundation

/// 即時串流的保留區：畫面消失後串流多留幾秒，期間同一個畫面重新出現就直接接手，不必重新連線。
///
/// iPhone Duo 摺疊／展開、轉向時，系統可能重建畫面；串流跟著 View 的生命週期走的話，每次都要重新連線、
/// 重新等關鍵幀。串流改由這裡持有，View 只是「借用」。
@MainActor
final class LiveStreamPool {
    static let shared = LiveStreamPool()

    /// 分割畫面的小格與單頻道畫面各用各的（同一個影像圖層不能同時掛在兩個畫面上）
    enum Role: Hashable { case tile, single }

    struct Key: Hashable {
        let connection: ObjectIdentifier
        let channelID: String
        let mainStream: Bool
        let role: Role
    }

    private struct Entry {
        let controller: LiveTileController
        let task: Task<Void, Never>
        var users: Int
        var stopTask: Task<Void, Never>?
    }

    private var entries: [Key: Entry] = [:]
    /// 沒有畫面使用後保留的時間
    private let grace: Duration = .seconds(4)

    /// 借用串流：已有（包含剛被放開、還在保留期間的）就沿用，沒有才開始連線
    func acquire(connection: DVRConnection, channelID: String, mainStream: Bool, role: Role) -> (Key, LiveTileController) {
        let key = Key(connection: ObjectIdentifier(connection), channelID: channelID, mainStream: mainStream, role: role)
        if var e = entries[key] {
            e.users += 1
            e.stopTask?.cancel()
            e.stopTask = nil
            entries[key] = e
            return (key, e.controller)
        }
        let c = LiveTileController()
        let task = Task { await c.run(connection: connection, channelID: channelID, mainStream: mainStream) }
        entries[key] = Entry(controller: c, task: task, users: 1)
        return (key, c)
    }

    /// 放開：沒有其他畫面在用時，保留一段時間後才真正停止
    func release(_ key: Key) {
        guard var e = entries[key] else { return }
        e.users -= 1
        if e.users <= 0 {
            e.users = 0
            e.stopTask = Task { [grace] in
                try? await Task.sleep(for: grace)
                guard !Task.isCancelled else { return }
                self.finish(key)
            }
        }
        entries[key] = e
    }

    /// 立刻停止全部（切到背景時）
    func stopAll() {
        for key in Array(entries.keys) { finish(key) }
    }

    private func finish(_ key: Key) {
        guard let e = entries.removeValue(forKey: key) else { return }
        e.stopTask?.cancel()
        e.task.cancel()
    }
}

extension LiveStreamPool {
    /// 在 `.task` 中使用：借用串流，交給 `use` 顯示，直到這個 Task 被取消才放開
    func borrow(connection: DVRConnection, channelID: String, mainStream: Bool, role: Role,
                use: (LiveTileController) -> Void) async {
        let (key, c) = acquire(connection: connection, channelID: channelID, mainStream: mainStream, role: role)
        use(c)
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3600))
        }
        release(key)
    }
}
