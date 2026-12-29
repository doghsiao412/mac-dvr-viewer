import SwiftUI

struct LiveGridView: View {
    @Environment(AppStore.self) private var store
    /// 即時畫面取得焦點時才處理 Delete，避免攔截輸入框的倒退鍵
    @FocusState private var gridFocused: Bool

    var body: some View {
        GeometryReader { geo in
            if let big = store.enlargedSlot {
                LiveSlotView(slot: big)
                    .padding(2)
                    .overlay(alignment: .topLeading) {
                        Button { store.toggleEnlarge(big) } label: {
                            Image(systemName: "chevron.backward")
                                .font(.body.weight(.semibold))
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                        .controlSize(.large)
                        .help("返回分割畫面（也可再雙擊畫面）")
                        .accessibilityLabel("返回分割畫面")
                        .padding(12)
                    }
            } else {
                // DVR 畫面的格子以序號為身分（refs 全是 nil）：切換分割數或換頁時同一格的畫面不會重開
                ArrangeableGrid(columns: store.isAutoGrid ? 0 : Int(Double(store.gridLayout).squareRoot()),
                                slots: store.visibleSlots, refs: movableRefs, inset: 2,
                                onMove: { from, to in
                                    if let ref = store.slots[from] { store.assign(ref, to: to) }
                                }) { LiveSlotView(slot: $0) }
                    .overlay { if store.visibleSlots.isEmpty { AutoGridEmpty() } }
            }
        }
        .background(Color.black)
        #if DEBUG
        .background(UITestHarness.GridProbe())
        #endif
        .overlay(alignment: .bottom) {
            if store.pageCount > 1 && store.enlargedSlot == nil { PageControl() }
        }
        // 與回放一致：影像區黑底圓角，外框跟隨淺色／深色模式
        // 全螢幕隱藏介面時滿版、無外框
        .clipShape(RoundedRectangle(cornerRadius: store.chromeHidden ? 0 : 14))
        .padding(.horizontal, store.chromeHidden ? 0 : 16)
        .padding(.top, store.chromeHidden ? 0 : 8)
        .padding(.bottom, store.chromeHidden ? 0 : 12)
        .background(store.chromeHidden ? Color.black : Color(nsColor: .windowBackgroundColor))
        .focusable()
        .focusEffectDisabled()
        .focused($gridFocused)
        .simultaneousGesture(TapGesture().onEnded { gridFocused = true })
        // 方向鍵移動選取的格子（⌘↩ 放大、⌥⌘A 聲音、⌥⌘S 截圖）
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            guard store.enlargedSlot == nil, store.visibleSlots.count > 1 else { return .ignored }
            switch press.key {
            case .leftArrow: store.moveFocus(dx: -1, dy: 0)
            case .rightArrow: store.moveFocus(dx: 1, dy: 0)
            case .upArrow: store.moveFocus(dx: 0, dy: -1)
            default: store.moveFocus(dx: 0, dy: 1)
            }
            return .handled
        }
        .onKeyPress(keys: [.delete, .deleteForward]) { _ in
            let slot = store.selectedLiveSlot
            guard store.isCustomLive, store.slots.indices.contains(slot), store.slots[slot] != nil else { return .ignored }
            store.clear(slot: slot)
            return .handled
        }
        .onAppear { gridFocused = true }
        .onChange(of: [store.liveDeviceID, store.customID]) { store.arrangingTiles = false }
    }

    /// 只有自訂畫面能搬動格子
    private var movableRefs: [CameraRef?] {
        store.isCustomLive ? Array(store.slots.prefix(store.gridLayout)) : Array(repeating: nil, count: store.gridLayout)
    }
}

/// 自動分割但沒有攝影機可以排：自訂畫面還是空的，或 DVR 還沒連上
private struct AutoGridEmpty: View {
    @Environment(AppStore.self) private var store
    @State private var dropTargeted = false

    var body: some View {
        VStack(spacing: 6) {
            if store.isCustomLive {
                Image(systemName: "plus.viewfinder").font(.title2)
                Text("點選左側頻道或拖曳到這裡").font(.caption)
            } else if let id = store.liveDeviceID, let d = store.device(id) {
                Text(d.status == .online ? "沒有攝影機" : d.status.text).font(.caption)
            }
        }
        .foregroundStyle(.white.opacity(0.6))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay { Rectangle().strokeBorder(dropTargeted ? Color.accentColor : .clear, lineWidth: 2) }
        .contentShape(.rect)
        .dropDestination(for: String.self) { items, _ in
            guard store.isCustomLive, let t = items.first, let r = CameraRef(token: t) else { return false }
            store.drop(r, on: 0)
            return true
        } isTargeted: { dropTargeted = $0 && store.isCustomLive }
    }
}

/// DVR 畫面的換頁控制（頻道數超過分割數時顯示）
struct PageControl: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        HStack(spacing: 4) {
            Button { store.changePage(by: -1) } label: { Image(systemName: "chevron.left").frame(width: 20, height: 20) }
                .help("上一頁（⌘[）").accessibilityLabel("上一頁")
            Text("\(store.dvrPage + 1) / \(store.pageCount)")
                .font(.callout.monospacedDigit().weight(.medium))
                .frame(minWidth: 48)
            Button { store.changePage(by: 1) } label: { Image(systemName: "chevron.right").frame(width: 20, height: 20) }
                .help("下一頁（⌘]）").accessibilityLabel("下一頁")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .glassEffect(.regular, in: .capsule)
        .padding(.bottom, 12)
    }
}

/// 一個格子：有頻道 → VideoTile；沒有 → 可拖放的空格
struct LiveSlotView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    let slot: Int
    @State private var dropTargeted = false

    var body: some View {
        let ref = store.gridSlots[slot]
        ZStack {
            if let ref, let dev = store.device(ref.deviceID) {
                VideoTile(ref: ref, device: dev, mainStream: store.wantsMainStream(slot: slot),
                          aspect: store.aspect(slot: slot), isSelected: store.selectedLiveSlot == slot,
                          badgeInset: EdgeInsets(top: 0, leading: store.enlargedSlot == slot ? 48 : 0, bottom: 0, trailing: 0),
                          extraMenu: AnyView(menu(ref)))
            } else {
                VStack(spacing: 6) {
                    if store.isCustomLive {
                        Image(systemName: "plus.viewfinder").font(.title2)
                        Text("點選左側頻道或拖曳到這裡").font(.caption)
                    }
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(white: 0.08))
            }
        }
        .overlay {
            Rectangle()
                .strokeBorder(dropTargeted ? Color.accentColor : (store.selectedLiveSlot == slot && store.visibleSlots.count > 1 ? Color.accentColor.opacity(0.8) : .clear),
                              lineWidth: 2)
        }
        .contentShape(Rectangle())
        #if DEBUG
        .onAppear { UITestHarness.openCamera = { openWindow(id: "camera", value: $0) } }
        #endif
        // 單擊立即選取（若用 onTapGesture 會等雙擊判定逾時才觸發，感覺卡頓）
        .onTapGesture(count: 2) { if ref != nil { store.toggleEnlarge(slot) } }
        .simultaneousGesture(TapGesture().onEnded { if store.focusedSlot != slot { store.focusedSlot = slot } })
        .dropDestination(for: String.self) { items, _ in
            guard store.isCustomLive, let t = items.first, let r = CameraRef(token: t) else { return false }
            store.drop(r, on: slot)
            return true
        } isTargeted: { dropTargeted = $0 && store.isCustomLive }
    }

    @ViewBuilder
    private func menu(_ ref: CameraRef) -> some View {
        Button(store.enlargedSlot == slot ? "還原分割畫面" : "放大") { store.toggleEnlarge(slot) }
        Button("在新視窗開啟") { openWindow(id: "camera", value: ref) }
        Button("重新命名…") { store.renaming = ref }
        Divider()
        if store.advancedFeatures {
            Picker("串流", selection: Binding(get: { store.wantsMainStream(slot: slot) },
                                            set: { store.cameraMainStream[ref] = $0 })) {
                Text("子串流（流暢）").tag(false)
                Text("主串流（高畫質）").tag(true)
            }
        }
        Picker("畫面比例", selection: Binding(get: { store.cameraAspect[ref] ?? .fit },
                                          set: { store.cameraAspect[ref] = $0 })) {
            ForEach(VideoAspect.allCases) { Text($0.title).tag($0) }
        }
        Divider()
        Button("回放此頻道錄影") { store.openPlayback(ref) }
        if store.isCustomLive {
            if store.enlargedSlot == nil, store.visibleSlots.count > 1 {
                Button("調整位置", systemImage: "hand.draw") { withAnimation(.snappy) { store.arrangingTiles = true } }
            }
            Button("從畫面移除") { store.clear(slot: slot) }
                .keyboardShortcut(.delete, modifiers: [])
        }
    }
}
