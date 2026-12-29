import AVFoundation
import DVRKit
import Observation
import UIKit

/// 下載項目裡的一段錄影（下載中、已完成或失敗）
struct DownloadItem: Codable, Identifiable, Hashable {
    enum State: Codable, Hashable {
        case queued
        case running
        case done
        case failed(String)
    }

    var id = UUID()
    let camera: CameraRef
    /// 名稱在下載當下記住：之後改名或刪除 DVR，下載項目仍看得出是哪一支
    let cameraName: String
    let deviceName: String
    let start: Date
    let end: Date
    /// DVR 時區與 UTC 的差距（秒）：顯示的時間與錄影畫面上的時間一致
    let utcOffset: Int
    let mainStream: Bool
    let includeAudio: Bool
    let fileName: String
    var state: State = .queued

    // 下載完成後才有
    var bytes: Int64 = 0
    var width: Int32 = 0
    var height: Int32 = 0
    var hasAudio = false
    /// 影片第一格的錄影時間
    var firstFrame: Date?
    /// 影片長度（秒）
    var duration: Double = 0
    /// 略過了沒有錄影的空檔：影片位置無法直接換算成錄影時間
    var hasGaps = false

    var timeZone: TimeZone { TimeZone(secondsFromGMT: utcOffset) ?? .current }
    var isDone: Bool { state == .done }
    var isPending: Bool { state == .queued || state == .running }

    /// 影片中某個位置的錄影時間（有空檔時無法換算，回傳 nil）
    func recordedTime(at seconds: Double) -> Date? {
        guard !hasGaps, let firstFrame else { return nil }
        return firstFrame.addingTimeInterval(seconds)
    }

    var dayText: String { start.formatted(.dateTime.year().month().day().weekday().inZone(timeZone)) }

    var timeRangeText: String {
        let f = Date.FormatStyle.dateTime.hour().minute().second().inZone(timeZone)
        return "\(start.formatted(f)) – \(end.formatted(f))"
    }

    static func sizeText(_ b: Int64) -> String { b.formatted(.byteCount(style: .file)) }

    static func durationText(_ s: Double) -> String {
        Duration.seconds(max(s, 0)).formatted(.time(pattern: s >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}

/// 下載項目：下載佇列與已下載的錄影。
///
/// - 每段錄影一個資料夾（影片、縮圖、`item.json`），放在 App 專屬空間，不列入備份、不同步
/// - 同一台 DVR 一次下載一段，其餘排隊（DVR 的連線數有限，要留給即時與回放）
/// - 切到背景或鎖定時用 `ContinuedDownload` 繼續，系統會在鎖定畫面與動態島顯示進度
/// - 系統不給背景時間時只剩約 30 秒：先停下來，回到前景自動重新下載
@Observable
@MainActor
final class DownloadLibrary {
    struct Progress: Equatable {
        var fraction: Double = 0
        var bytes: Int64 = 0
    }

    /// 新加入的在前面
    private(set) var items: [DownloadItem] = []
    private(set) var progress: [UUID: Progress] = [:]
    /// 切到背景也會繼續下載（系統已接手；否則約 30 秒後暫停）
    private(set) var continuesInBackground = false
    /// 補做縮圖後加一，讓清單重新讀取
    private(set) var thumbnailRevision = 0

    /// 依設備 ID 取得目前的連線設定（由 PhoneStore 提供；已刪除為 nil）
    @ObservationIgnored var configFor: (UUID) -> DeviceConfig? = { _ in nil }

    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var busyDevices: Set<UUID> = []
    @ObservationIgnored private var background = UIBackgroundTaskIdentifier.invalid
    /// 背景時間用完：暫不開始新的下載，回到前景再繼續
    @ObservationIgnored private var paused = false
    @ObservationIgnored private let continued = ContinuedDownload()
    /// 這一輪背景工作包含的下載（算整體進度用）
    @ObservationIgnored private var batch: Set<UUID> = []
    @ObservationIgnored private let folder: URL

    var pending: [DownloadItem] { items.filter(\.isPending) }
    var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }

    init() {
        var dir = LocalStore.folder.appending(path: "Downloads", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? dir.setResourceValues(v)
        folder = dir
        load()
        // 舊版下載畫面留下的暫存檔
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appending(path: "Exports"))
        continued.onRunning = { [weak self] in self?.continuedChanged($0) }
        continued.onExpired = { [weak self] in self?.continuedExpired() }
    }

    // MARK: - 檔案

    private func directory(_ id: UUID) -> URL { folder.appending(path: id.uuidString, directoryHint: .isDirectory) }
    func videoURL(_ item: DownloadItem) -> URL { directory(item.id).appending(path: item.fileName) }
    func thumbnailURL(_ item: DownloadItem) -> URL { directory(item.id).appending(path: "thumbnail.jpg") }

    private func load() {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        items = dirs.compactMap { d -> DownloadItem? in
            guard let data = try? Data(contentsOf: d.appending(path: "item.json")),
                  var item = try? JSONDecoder().decode(DownloadItem.self, from: data) else { return nil }
            if item.isPending {
                // App 在下載途中被關閉：檔案不完整，由使用者決定要不要重新下載
                try? FileManager.default.removeItem(at: videoURL(item))
                item.state = .failed("App 已關閉，下載中斷")
                save(item)
            }
            return item
        }
        .sorted { $0.start > $1.start }
    }

    private func save(_ item: DownloadItem) {
        try? FileManager.default.createDirectory(at: directory(item.id), withIntermediateDirectories: true)
        guard let d = try? JSONEncoder().encode(item) else { return }
        try? d.write(to: directory(item.id).appending(path: "item.json"), options: .atomic)
    }

    private func update(_ id: UUID, _ change: (inout DownloadItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i])
        save(items[i])
    }

    // MARK: - 操作

    func add(_ item: DownloadItem) {
        items.insert(item, at: 0)
        save(item)
        startNext()
        requestContinued()
    }

    func retry(_ item: DownloadItem) {
        update(item.id) { $0.state = .queued }
        startNext()
        requestContinued()
    }

    /// 刪除影片；下載中的會取消
    func delete(_ ids: Set<UUID>) {
        items.removeAll { ids.contains($0.id) }
        for id in ids {
            tasks[id]?.cancel()
            progress[id] = nil
            try? FileManager.default.removeItem(at: directory(id))
        }
        // 沒有要下載的了：馬上結束，不等取消中的連線關閉
        if pending.isEmpty { finishContinued() } else { reportContinued() }
    }

    /// 回到前景：繼續被中斷或排隊中的下載
    func resume() {
        paused = false
        startNext()
        makeMissingThumbnails()
    }

    // MARK: - 下載

    private func startNext() {
        guard !paused else { return }
        for item in items.reversed() where item.state == .queued && !busyDevices.contains(item.camera.deviceID) {
            guard let config = configFor(item.camera.deviceID) else {
                update(item.id) { $0.state = .failed("這台 DVR 已從 App 刪除") }
                continue
            }
            busyDevices.insert(item.camera.deviceID)
            progress[item.id] = Progress()
            update(item.id) { $0.state = .running }
            tasks[item.id] = Task { await run(item, config) }
        }
        updateBackgroundTime()
    }

    private func run(_ item: DownloadItem, _ config: DeviceConfig) async {
        let id = item.id
        let url = videoURL(item)
        // 用獨立連線下載：切到背景時 App 會中斷設備的主要連線，不影響這裡
        let conn = DeviceModel.makeConnection(config)
        do {
            _ = try await conn.connect()
            let r = try await RecordingExporter.export(
                connection: conn, channelId: item.camera.channelID, start: item.start, end: item.end,
                mainStream: item.mainStream, includeAudio: item.includeAudio, to: url) { [gate = UpdateGate(interval: 0.25)] p in
                guard gate.pass() else { return }
                Task { @MainActor in
                    guard self.tasks[id] != nil else { return }
                    self.progress[id] = Progress(fraction: p.fraction, bytes: p.bytes)
                    self.reportContinued()
                }
            }
            let info = await Self.inspect(url, thumbnail: thumbnailURL(item))
            try Task.checkCancellation()
            update(id) {
                $0.state = .done
                $0.bytes = info.bytes ?? r.bytes
                $0.width = r.width
                $0.height = r.height
                $0.hasAudio = r.audioFrames > 0
                $0.firstFrame = r.firstFrameTime
                $0.duration = info.duration ?? r.lastFrameTime.timeIntervalSince(r.firstFrameTime)
                $0.hasGaps = r.gapsRemoved > 0
            }
        } catch {
            try? FileManager.default.removeItem(at: url)
            // 取消＝使用者刪除，或背景時間用完（狀態已改回排隊）
            if !Task.isCancelled {
                let text = (error as? RecordingExporter.ExportError)?.description ?? DeviceModel.describe(error)
                update(id) { $0.state = .failed(text) }
                // 密碼被拒：同一台排隊中的也停下，不要一段一段再試（DVR 會鎖定帳號）
                if await conn.credentialsRejected != nil {
                    for other in items where other.state == .queued && other.camera.deviceID == item.camera.deviceID {
                        update(other.id) { $0.state = .failed(text) }
                    }
                }
            }
        }
        await conn.disconnect()
        if !items.contains(where: { $0.id == id }) { try? FileManager.default.removeItem(at: directory(id)) }
        tasks[id] = nil
        progress[id] = nil
        busyDevices.remove(item.camera.deviceID)
        startNext()
    }

    /// 讀取影片長度與檔案大小，並存一張縮圖
    private nonisolated static func inspect(_ url: URL, thumbnail: URL) async -> (duration: Double?, bytes: Int64?) {
        await makeThumbnail(url, to: thumbnail)
        let duration = try? await AVURLAsset(url: url).load(.duration).seconds
        let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        return (duration, size.map(Int64.init))
    }

    @discardableResult
    private nonisolated static func makeThumbnail(_ url: URL, to thumbnail: URL) async -> Bool {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 480, height: 480)
        guard let cg = try? await g.image(at: .zero).image, let d = UIImage(cgImage: cg).jpegData(compressionQuality: 0.8) else { return false }
        return (try? d.write(to: thumbnail, options: .atomic)) != nil
    }

    /// 在背景完成的影片可能做不出縮圖（App 在背景時系統不一定讓它解碼影像）：回到前景再補
    private func makeMissingThumbnails() {
        let missing = items.filter { $0.isDone && !FileManager.default.fileExists(atPath: thumbnailURL($0).path(percentEncoded: false)) }
            .map { (video: videoURL($0), thumbnail: thumbnailURL($0)) }
        guard !missing.isEmpty else { return }
        Task {
            for m in missing where await Self.makeThumbnail(m.video, to: m.thumbnail) { thumbnailRevision += 1 }
        }
    }

    // MARK: - 背景

    /// 請系統讓下載在背景繼續。只在使用者按下「開始下載」或「重新下載」時呼叫（系統的規定）
    private func requestContinued() {
        let waiting = pending
        guard !waiting.isEmpty else { return }
        if !continued.isActive { batch = [] }
        batch.formUnion(waiting.map(\.id))
        continued.request(title: "下載錄影", subtitle: continuedText)
        reportContinued()
    }

    private var continuedText: String {
        let list = items.filter { batch.contains($0.id) }
        let name = (list.last { $0.state == .running } ?? list.last { $0.isPending } ?? list.last)?.cameraName ?? ""
        return list.count > 1 ? "\(name)・已完成 \(list.count { !$0.isPending })／\(list.count) 段" : name
    }

    /// 回報整體進度：每段 1000 等分。系統會收回沒有進展的背景工作
    private func reportContinued() {
        guard continued.isActive else { return }
        let list = items.filter { batch.contains($0.id) }
        let completed = list.reduce(0) { sum, i in
            sum + (i.isPending ? Int((progress[i.id]?.fraction ?? 0) * 1000) : 1000)
        }
        continued.update(completed: completed, total: list.count * 1000, subtitle: continuedText)
    }

    private func continuedChanged(_ running: Bool) {
        continuesInBackground = running
        updateBackgroundTime()
        reportContinued()
    }

    /// 系統收回背景時間，或使用者在鎖定畫面按了停止（App 分不出是哪一種）。
    /// 不自動重來，否則按了停止又會自己開始；App 還在畫面上時不受影響，照常下載。
    private func continuedExpired() {
        guard UIApplication.shared.applicationState == .background else { return }
        for item in pending {
            update(item.id) { $0.state = .failed("背景下載已停止") }
            tasks[item.id]?.cancel()
        }
    }

    /// 這一輪都結束了。移除到一段都不剩是取消，不是完成
    private func finishContinued() {
        let list = items.filter { batch.contains($0.id) }
        continued.finish(success: !list.isEmpty && list.allSatisfy(\.isDone), cancelled: list.isEmpty)
    }

    /// 系統還沒接手（或不接手）時，申請一般的背景時間（通常約 30 秒），短暫切到其他 App 時不中斷
    private func updateBackgroundTime() {
        if tasks.isEmpty {
            finishContinued()
            endBackgroundTime()
        } else if continuesInBackground {
            endBackgroundTime()
        } else if background == .invalid {
            background = UIApplication.shared.beginBackgroundTask(withName: "DVRDownload") { [weak self] in
                self?.backgroundTimeExpired()
            }
        }
    }

    private func endBackgroundTime() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }

    private func backgroundTimeExpired() {
        // 系統剛好接手：不用停
        guard !continuesInBackground else { return endBackgroundTime() }
        paused = true
        continued.finish(success: false)
        for (id, t) in tasks {
            update(id) { $0.state = .queued }
            t.cancel()
        }
        endBackgroundTime()
    }
}
