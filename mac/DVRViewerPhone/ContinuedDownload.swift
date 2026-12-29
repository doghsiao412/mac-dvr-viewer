import BackgroundTasks
import Foundation

/// 切到背景或鎖定螢幕時繼續下載（iOS 26 的 `BGContinuedProcessingTask`）。
///
/// - 整個下載佇列共用一個背景工作，系統會在鎖定畫面與動態島顯示進度與停止按鈕
/// - 只能在使用者按下按鈕時申請；模擬器、關閉「背景 App 重新整理」或系統忙碌時可能申請不到
/// - 使用者從 App 切換器滑掉 App 時，系統會直接中止，不會通知
@MainActor
final class ContinuedDownload {
    /// 系統開始或結束接手
    var onRunning: (Bool) -> Void = { _ in }
    /// 系統收回背景時間，或使用者按了停止
    var onExpired: () -> Void = {}

    /// 已申請、尚未結束的識別碼（每次申請都不同：同一個識別碼登記兩次會被系統關閉 App）
    private var identifier: String?
    private var task: BGContinuedProcessingTask?
    private var title = ""
    private var subtitle = ""
    /// 最近一次結束的結果：系統可能在結束之後才接手
    private var lastEnd: (id: String, success: Bool)?

    var isActive: Bool { identifier != nil }

    /// 與 `Phone-Info.plist` 的 `BGTaskSchedulerPermittedIdentifiers` 一致。
    /// 用其他工具重新簽名而改了 Bundle ID 時會對不上，直接當作不支援
    private static let prefix: String? = {
        let p = "\(Bundle.main.bundleIdentifier ?? "").download."
        let allowed = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] ?? []
        return allowed.contains(p + "*") ? p : nil
    }()

    func request(title: String, subtitle: String) {
        guard identifier == nil, let prefix = Self.prefix else { return }
        let id = prefix + UUID().uuidString
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { [weak self] t in
            nonisolated(unsafe) let t = t
            MainActor.assumeIsolated {
                guard let t = t as? BGContinuedProcessingTask else { return t.setTaskCompleted(success: false) }
                guard let self else { return t.setTaskCompleted(success: false) }
                self.launched(t, id)
            }
        }
        guard registered else { return }
        identifier = id
        self.title = title
        self.subtitle = subtitle
        // 送出申請可能會等待，不在主執行緒上做
        Task.detached {
            let r = BGContinuedProcessingTaskRequest(identifier: id, title: title, subtitle: subtitle)
            do {
                if #available(iOS 27, *) {
                    try await BGTaskScheduler.shared.submitTaskRequest(r)
                } else {
                    try BGTaskScheduler.shared.submit(r)
                }
            } catch {
                await self.rejected(id)
            }
        }
    }

    func update(completed: Int, total: Int, subtitle: String) {
        if let task {
            task.progress.totalUnitCount = Int64(max(total, 1))
            task.progress.completedUnitCount = Int64(completed)
            if subtitle != self.subtitle { task.updateTitle(title, subtitle: subtitle) }
        }
        self.subtitle = subtitle
    }

    /// 全部下載結束。`cancelled`：使用者把下載都移除了，不能讓系統顯示成完成
    func finish(success: Bool, cancelled: Bool = false) {
        guard let id = identifier else { return }
        identifier = nil
        lastEnd = (id, success)
        guard let t = task else { return BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: id) }
        task = nil
        if success { t.progress.completedUnitCount = t.progress.totalUnitCount }
        if cancelled { t.updateTitle("已取消下載", subtitle: subtitle) }
        t.setTaskCompleted(success: success)
        onRunning(false)
    }

    private func launched(_ t: BGContinuedProcessingTask, _ id: String) {
        // 系統接手前就已經下載完，或已經取消
        guard id == identifier else { return t.setTaskCompleted(success: lastEnd?.id == id && lastEnd?.success == true) }
        task = t
        t.expirationHandler = { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.expired(id) } }
        }
        t.updateTitle(title, subtitle: subtitle)
        onRunning(true)
    }

    private func rejected(_ id: String) {
        if id == identifier, task == nil { identifier = nil }
    }

    private func expired(_ id: String) {
        guard id == identifier, let t = task else { return }
        identifier = nil
        task = nil
        onExpired()   // 先停止下載，再告訴系統結束（之後 App 隨時會被暫停）
        t.setTaskCompleted(success: false)
        onRunning(false)
    }
}
