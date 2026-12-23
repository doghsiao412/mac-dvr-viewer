import SwiftUI

/// 記住每支攝影機從什麼時候開始沒有影像。
///
/// 輪播換頁、放大再返回時，格子會重新建立。只記在格子裡的話，斷線中一換頁就只剩轉圈，看不出中斷多久。
@MainActor
private enum LostSignal {
    static var since: [CameraRef: Date] = [:]
}

/// 判斷訊號中斷：原本在播放、後來停住時立刻標示；一開始就等不到影像時，等一下再標示。
/// 中斷過的要連續幾秒都有新畫面才算恢復：影像資料損壞時，每次重連常會解出一格壞畫面，不能當成恢復
private struct LostSignalTracker: ViewModifier {
    let ref: CameraRef
    let controller: LiveTileController
    /// 應該要有影像（頻道在線、畫面顯示中）
    let watching: Bool
    @Binding var lostSince: Date?

    private struct Signal: Equatable {
        let source: ObjectIdentifier
        let phase: LiveTileController.Phase
    }

    private struct Waiting: Hashable {
        let ref: CameraRef
        let source: ObjectIdentifier
        let on: Bool
    }

    private var source: ObjectIdentifier { ObjectIdentifier(controller) }

    private var waiting: Bool {
        switch controller.phase {
        case .playing, .undecodable: false
        default: watching
        }
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: Signal(source: source, phase: controller.phase)) { old, new in
                switch new.phase {
                case .playing: break   // 由下面確認
                case .idle: lostSince = nil   // 換頁、放大或換串流時主動停止
                default: if old.phase == .playing, old.source == new.source { mark(LostSignal.since[ref] ?? Date()) }
                }
            }
            .task(id: Waiting(ref: ref, source: source, on: waiting)) {
                guard waiting else { return }
                let started = Date()
                // 正常連線只要一兩秒；已知中斷過的不必等那麼久
                try? await Task.sleep(for: .seconds(LostSignal.since[ref] == nil ? 10 : 3))
                guard !Task.isCancelled, lostSince == nil else { return }
                mark(LostSignal.since[ref] ?? started)
            }
            .task(id: Waiting(ref: ref, source: source, on: controller.phase == .playing)) {
                guard controller.phase == .playing else { return }
                if let t = LostSignal.since[ref] {
                    lostSince = t
                    var last = controller.lastFrameTime
                    var streak = 0
                    // 每秒看一次，張數設很低（每秒 1 張）的攝影機也能通過
                    while streak < 3 {
                        try? await Task.sleep(for: .seconds(1))
                        guard !Task.isCancelled else { return }
                        streak = controller.lastFrameTime == last ? 0 : streak + 1
                        last = controller.lastFrameTime
                    }
                    LostSignal.since[ref] = nil
                }
                lostSince = nil
            }
    }

    private func mark(_ date: Date) {
        lostSince = date
        LostSignal.since[ref] = date
    }
}

extension View {
    func tracksLostSignal(_ ref: CameraRef, controller: LiveTileController, watching: Bool, since: Binding<Date?>) -> some View {
        modifier(LostSignalTracker(ref: ref, controller: controller, watching: watching, lostSince: since))
    }
}
