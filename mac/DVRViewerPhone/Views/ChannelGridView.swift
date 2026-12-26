import DVRKit
import SwiftUI

/// iPhone 畫面之間的導覽目標
enum PhoneRoute: Hashable {
    /// 一台 DVR 的分割畫面
    case device(UUID)
    case live(CameraRef)
    case playback(CameraRef)
}

/// 分割畫面的內容
enum GridSource {
    /// 一台 DVR 的所有頻道（略過空頻道）
    case device(DeviceModel)
    /// 使用者自選的攝影機
    case custom(CustomView)
}

/// 一台 DVR 或自訂畫面的分割即時影像：左右滑動換頁，點一下放大，長按可進入錄影回放。
/// 分割數預設依螢幕大小自動決定（格子寬度至少約 180 pt 時盡量多放），也可手動選擇。
/// 只有目前這一頁、且畫面在最上層時才連線，避免浪費頻寬與 DVR 連線數。
struct ChannelGridView: View {
    let source: GridSource
    @Environment(PhoneStore.self) private var store
    @State private var page = 0
    /// 換頁時手指拖曳的距離，放開後動畫歸零
    @GestureState(resetTransaction: Transaction(animation: .snappy)) private var drag: CGFloat = 0
    @State private var editing: CustomView?
    @State private var visible = false
    @State private var gridSize: CGSize = .zero
    /// 0 = 自動；其他為每頁格數
    @AppStorage private var capacity: Int
    /// 調整順序中的排列；nil＝沒有在調整
    @State private var order: [CameraRef]?
    /// 手指拿起來的格子
    @State private var lift: Lift?
    @GestureState private var touching = false
    /// 手指停在左（-1）右（1）邊緣，等著換頁
    @State private var edge = 0
    @State private var edgeTask: Task<Void, Never>?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.verticalSizeClass) private var vSize
    @Environment(\.phoneNav) private var nav
    /// 全畫面：隱藏導覽列、狀態列（分欄時也收起左側清單），右上角留一個結束按鈕
    private var fullScreen: Bool { nav?.fullScreen ?? false }
    /// 全畫面，或上面推入的影像是滿版（手機橫放）時拿掉工具列按鈕，原因見 `PlaybackView`
    private var showsToolbar: Bool { !fullScreen && !(vSize == .compact && nav?.path.isEmpty == false) }

    init(source: GridSource) {
        self.source = source
        // 自訂畫面各自記住分割數（只存在這台裝置：螢幕大小不同，不同步）
        let key = if case .custom(let v) = source { "phone.grid.capacity.\(v.id.uuidString)" } else { "phone.grid.capacity" }
        _capacity = AppStorage(wrappedValue: 0, key)
    }

    private var cameras: [CameraRef] {
        switch source {
        case .device(let d): d.videoChannels.map { CameraRef(deviceID: d.id, channelID: $0.id) }
        case .custom(let v): store.cameras(in: v)
        }
    }
    /// 有內容可以顯示（DVR 還沒連上、自訂畫面沒有攝影機時為 false）
    private var hasContent: Bool {
        if case .device(let d) = source { !d.channels.isEmpty } else { !cameras.isEmpty }
    }
    private var title: String {
        switch source {
        case .device(let d): d.config.name
        case .custom(let v): v.name
        }
    }

    private struct Lift: Equatable {
        let ref: CameraRef
        /// 手指位置（以畫面為準，不含換頁的位移）
        var location: CGPoint
        /// 抓住的位置離格子中心多遠（格子大小的比例）
        let grab: CGSize
    }

    private static let space = "grid"
    private static let spacing: CGFloat = 4
    private static let capacities = [1, 4, 6, 9, 16]

    var body: some View {
        Group {
            if !hasContent {
                emptyState
            } else {
                Group {
                    let grid = grid
                    let pageCount = grid.pages
                    // 自己排頁面，不用 TabView 或 ScrollView：兩者都會自行避開側邊欄與 iPhone Duo 右側的欄，
                    // 全畫面時無法置中，寬度改變後也會停在兩頁之間。這裡的位置只由頁碼與寬度決定
                    // （頁面疊在透明底上：頁寬取自容器，不可反過來撐大容器）
                    Color.clear.overlay(alignment: .topLeading) {
                        tiles(grid).offset(x: -CGFloat(page) * gridSize.width + drag)
                    }
                    .clipped()
                    .contentShape(.rect)
                    .coordinateSpace(.named(Self.space))
                    // 調整順序時手指用來拖格子，換頁改由拖到邊緣或按上一頁／下一頁
                    .highPriorityGesture(pageDrag(count: pageCount), including: pageCount > 1 && !arranging ? .all : .subviews)
                    .onChange(of: pageCount) { _, n in page = min(page, max(n - 1, 0)) }
                    .toolbar {
                        if pageCount > 1, showsToolbar {
                            // 換頁：可以左右滑，也可以按按鈕（旁白、切換控制使用者無法用滑的）
                            ToolbarItemGroup(placement: .topBarTrailing) {
                                Button { withAnimation { page = max(page - 1, 0) } } label: {
                                    Label("上一頁", systemImage: "chevron.left")
                                }
                                .disabled(page == 0)
                                Text("\(min(page, pageCount - 1) + 1)／\(pageCount)")
                                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                                    .accessibilityLabel("第 \(min(page, pageCount - 1) + 1) 頁，共 \(pageCount) 頁")
                                Button { withAnimation { page = min(page + 1, pageCount - 1) } } label: {
                                    Label("下一頁", systemImage: "chevron.right")
                                }
                                .disabled(page >= pageCount - 1)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { gridSize = $0 }
                // iPhone Duo 展開：全畫面時右側的狀態列欄是空的，畫面用滿整個寬度才會置中
                .ignoresSafeArea(.container, edges: fullScreen && hSize == .regular ? .horizontal : [])
            }
        }
        .background { if fullScreen { Color.black.ignoresSafeArea() } }
        .navigationTitle(arranging ? "拖曳調整順序" : title)
        .navigationBarBackButtonHidden(arranging)   // 也避免往右拖格子時變成返回上一頁
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(fullScreen ? .hidden : .automatic, for: .navigationBar)
        .statusBarHidden(fullScreen)
        .fullScreenSystemGestures(fullScreen)
        .fullScreenExitButton(visible: fullScreen) {
            withAnimation(.snappy) { nav?.fullScreen = false }
        }
        .toolbar {
            if arranging {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { stopArranging() } }
            }
            if hasContent, showsToolbar, !arranging {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { withAnimation(.snappy) { nav?.fullScreen = true } } label: {
                        Label("全畫面", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                }
            }
            if showsToolbar, !arranging { ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if case .custom(let v) = source {
                        if canArrange {
                            Button { startArranging() } label: { Label("調整順序", systemImage: "hand.draw") }
                        }
                        Button { editing = v } label: { Label("編輯自訂畫面", systemImage: "pencil") }
                        Divider()
                    }
                    Picker("分割", selection: $capacity) {
                        Text("自動（依螢幕大小）").tag(0)
                        ForEach(Self.capacities, id: \.self) { n in
                            Text(n == 1 ? "單一畫面" : "\(n) 分割").tag(n)
                        }
                    }
                } label: {
                    if case .custom = source {
                        Label("選項", systemImage: "ellipsis")
                    } else {
                        Label("分割", systemImage: "square.grid.2x2")
                    }
                }
            } }
        }
        .sheet(item: $editing) { CustomViewEditor(view: $0) }
        .onAppear { visible = true }
        .onDisappear { visible = false; stopArranging() }
        // 手指放開，或手勢被系統中斷（來電、切換 App）
        .onChange(of: touching) { _, on in if !on { drop() } }
        // 其他裝置同步過來的變更
        .onChange(of: cameras) { _, list in if arranging, lift == nil { order = list } }
        .sensoryFeedback(.impact(weight: .medium), trigger: lift?.ref) { _, ref in ref != nil }
        .sensoryFeedback(.selection, trigger: order) { old, new in old != nil && new != nil }
    }

    // MARK: 版面

    /// 目前的分割方式，以及一頁裡每一格的位置
    private struct Grid {
        let mixed: Bool
        let per: Int
        let pages: Int
        let frames: [CGRect]
    }

    private var grid: Grid {
        let chs = cameras
        let area = CGSize(width: gridSize.width - 8, height: gridSize.height)
        // 分欄（iPhone Duo 展開）時右側約 550 pt：格子放寬到 120 pt，16 路一頁看完（收起左側清單會自動變大）
        let g = Self.layout(for: area, total: chs.count, capacity: capacity, minTile: hSize == .regular ? 120 : 180)
        let per = g.cols * g.rows
        // 自動分割、直放、一頁放得下：高度有剩時把前幾支攝影機放大成整列
        let mosaic = capacity == 0 && chs.count <= per ? Self.mosaic(for: area, count: chs.count) ?? Self.uneven(for: area, count: chs.count, than: g) : nil
        let rows = mosaic ?? Array(repeating: g.cols, count: g.rows)
        return Grid(mixed: Set(chs.map(\.deviceID)).count > 1,   // 混放多台 DVR：名稱前加上 DVR
                    per: per, pages: (chs.count + per - 1) / per,
                    frames: Self.frames(rows: rows, in: area).map { $0.offsetBy(dx: 4, dy: 0) })
    }

    /// 一頁裡每一格的位置：rows 為每列的格數，各列都用滿寬度（16:9），超出高度時整體等比縮小並置中
    static func frames(rows: [Int], in size: CGSize) -> [CGRect] {
        let natural = rows.map { (size.width - spacing * CGFloat($0 - 1)) / CGFloat($0) }
        let gaps = spacing * CGFloat(rows.count - 1)
        let scale = min(1, (size.height - gaps) / max(natural.reduce(0, +) * 9 / 16, 1))
        let widths = natural.map { max($0 * scale, 0) }
        var y = (size.height - widths.reduce(0, +) * 9 / 16 - gaps) / 2
        var out: [CGRect] = []
        for (n, w) in zip(rows, widths) {
            let x = (size.width - w * CGFloat(n) - spacing * CGFloat(n - 1)) / 2
            for c in 0..<n { out.append(CGRect(x: x + CGFloat(c) * (w + spacing), y: y, width: w, height: w * 9 / 16)) }
            y += w * 9 / 16 + spacing
        }
        return out
    }

    /// 所有頁的格子。以攝影機識別：換位置、版面改變（例如摺疊／展開）時跟著移動，影像不會重新連線，
    /// 也不會留著前一個頻道的影像、只換名稱
    private func tiles(_ grid: Grid) -> some View {
        let list = order ?? cameras
        return ZStack {
            // 最後一頁沒排滿的空格
            ForEach(Array(list.count..<max(grid.pages * grid.per, list.count)), id: \.self) { i in
                let f = frame(i, grid)
                RoundedRectangle(cornerRadius: 8).fill(.quaternary)
                    .frame(width: f.width, height: f.height)
                    .position(x: f.midX, y: f.midY)
            }
            ForEach(list, id: \.self) { ref in
                if let i = list.firstIndex(of: ref), let device = store.device(ref.deviceID) {
                    let f = frame(i, grid)
                    let lifted = lift?.ref == ref
                    let center = lifted ? liftedCenter(f.size) : CGPoint(x: f.midX, y: f.midY)
                    GridTile(device: device, channelID: ref.channelID,
                             active: visible && scenePhase != .background && (page == i / grid.per || lifted),
                             showsDevice: grid.mixed, onArrange: canArrange ? { startArranging() } : nil)
                        .allowsHitTesting(!arranging)
                        .accessibilityHidden(arranging || page != i / grid.per)
                        .overlay { if arranging { handle(ref, index: i, count: list.count, onPage: page == i / grid.per) } }
                        .frame(width: f.width, height: f.height)
                        .modifier(Jiggle(on: arranging && !lifted, width: f.width, seed: Double(i)))
                        .scaleEffect(lifted ? 1.06 : 1)
                        .shadow(color: .black.opacity(lifted ? 0.45 : 0), radius: 12, y: 6)
                        .position(center)
                        .zIndex(lifted ? 1 : 0)
                }
            }
        }
        .frame(width: gridSize.width, height: gridSize.height)
    }

    /// 第 i 支攝影機的位置（後面的頁接在右邊）
    private func frame(_ i: Int, _ grid: Grid) -> CGRect {
        grid.frames[i % grid.per].offsetBy(dx: CGFloat(i / grid.per) * gridSize.width, dy: 0)
    }

    // MARK: 調整順序（像 iPhone 主畫面：格子晃動時按住就能拖，其他格子自動讓位，放開就儲存）

    private var arranging: Bool { order != nil }
    private var canArrange: Bool { if case .custom = source { cameras.count > 1 } else { false } }

    private func startArranging() {
        nav?.fullScreen = false   // 需要工具列上的「完成」
        withAnimation(.snappy) { order = cameras }
    }

    private func stopArranging() {
        guard arranging else { return }
        drop()
        withAnimation(.snappy) { order = nil }
    }

    /// 蓋在格子上接手拖曳；旁白改用「往前移／往後移」
    private func handle(_ ref: CameraRef, index i: Int, count: Int, onPage: Bool) -> some View {
        Color.clear
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                .updating($touching) { _, on, _ in on = true }
                .onChanged { dragged(ref, $0) })
            .accessibilityElement()
            .accessibilityLabel(store.device(ref.deviceID)?.displayName(ref.channelID) ?? "攝影機")
            .accessibilityValue("第 \(i + 1) 格，共 \(count) 格")
            .accessibilityHidden(!onPage)
            .accessibilityActions {
                if i > 0 { Button("往前移") { move(ref, to: i - 1); save() } }
                if i < count - 1 { Button("往後移") { move(ref, to: i + 1); save() } }
            }
    }

    private func dragged(_ ref: CameraRef, _ v: DragGesture.Value) {
        guard let order, let i = order.firstIndex(of: ref) else { return }
        if lift == nil {
            // 記住抓住格子的哪個位置（比例）：換到大小不同的格子時仍抓著同一處
            let f = frame(i, grid).offsetBy(dx: -CGFloat(page) * gridSize.width, dy: 0)
            guard f.width > 0 else { return }
            withAnimation(.snappy(duration: 0.2)) {
                lift = Lift(ref: ref, location: v.startLocation,
                            grab: CGSize(width: (v.startLocation.x - f.midX) / f.width, height: (v.startLocation.y - f.midY) / f.height))
            }
        }
        guard lift?.ref == ref else { return }   // 第二根手指
        lift?.location = v.location
        guard v.translation != .zero else { return }
        hover()
        turnPageAtEdge()
    }

    private func liftedCenter(_ size: CGSize) -> CGPoint {
        guard let lift else { return .zero }
        return CGPoint(x: CGFloat(page) * gridSize.width + lift.location.x - lift.grab.width * size.width,
                       y: lift.location.y - lift.grab.height * size.height)
    }

    /// 移到手指所在的那一格，中間的格子依序讓位
    private func hover() {
        guard let lift, let order else { return }
        let grid = grid
        guard let k = grid.frames.firstIndex(where: { $0.contains(lift.location) }) else { return }
        move(lift.ref, to: min(page * grid.per + k, order.count - 1))
    }

    private func move(_ ref: CameraRef, to i: Int) {
        guard var list = order, let from = list.firstIndex(of: ref), from != i else { return }
        list.remove(at: from)
        list.insert(ref, at: i)
        withAnimation(.snappy) { order = list }
    }

    /// 拖到左右邊緣停一下：換頁，停著不動就繼續換
    private func turnPageAtEdge() {
        let x = lift?.location.x ?? gridSize.width / 2
        let step = x < 28 ? -1 : (x > gridSize.width - 28 ? 1 : 0)
        guard step != edge else { return }
        edge = step
        edgeTask?.cancel()
        guard step != 0 else { return }
        edgeTask = Task {
            while true {
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled, lift != nil, (0..<grid.pages).contains(page + step) else { return }
                withAnimation(.snappy) { page += step }
                hover()
            }
        }
    }

    private func drop() {
        edgeTask?.cancel()
        edge = 0
        guard lift != nil else { return }
        withAnimation(.snappy) { lift = nil }
        save()
    }

    private func save() {
        guard case .custom(let shown) = source, let order, var v = store.customView(shown.id) else { return }
        // 排的時候其他裝置加了或拿掉攝影機：以最新的內容為準
        guard v.reorder(order) else { self.order = cameras; return }
        if v != store.customView(v.id) { store.save(v) }
    }

    /// 直放時的大小混排：每列一支（整個寬度）或兩支，回傳每列的格數。
    /// 在所有攝影機都看得到、不超出高度的前提下，整列的越多越好（例如 6 支：兩支整列＋兩列各兩支）。
    /// 沒有比平均分割好（一列都放大不了）時回傳 nil。
    static func mosaic(for size: CGSize, count n: Int) -> [Int]? {
        guard size.height > size.width, size.width > 0, n > 1 else { return nil }
        let full = size.width * 9 / 16, half = (size.width - spacing) / 2 * 9 / 16
        for single in stride(from: n, through: 1, by: -1) where (n - single) % 2 == 0 {
            let double = (n - single) / 2
            let height = CGFloat(single) * full + CGFloat(double) * half + CGFloat(single + double - 1) * spacing
            if height <= size.height { return Array(repeating: 1, count: single) + Array(repeating: 2, count: double) }
        }
        return nil
    }

    /// 橫向、數量除不盡時（3、5、7 支…）：第一列放少一點、放大，例如 3 支「上一下二」，不要排成一長條。
    /// 最小的那格不比平均分割小才採用，否則回傳 nil
    static func uneven(for size: CGSize, count n: Int, than g: (cols: Int, rows: Int)) -> [Int]? {
        guard n > 2, size.width > 0, size.height > 0 else { return nil }
        // 最多格的那一列決定最小格的寬度（與 frames 的縮放相同）
        func smallest(_ rows: [Int]) -> CGFloat {
            let widths = rows.map { (size.width - spacing * CGFloat($0 - 1)) / CGFloat($0) }
            let scale = min(1, (size.height - spacing * CGFloat(rows.count - 1)) / (widths.reduce(0, +) * 9 / 16))
            return (widths.min() ?? 0) * scale
        }
        var best: (rows: [Int], w: CGFloat)?
        for c in 2..<min(n, 6) where n % c != 0 {
            let rows = [n % c] + Array(repeating: c, count: n / c)
            let w = smallest(rows)
            if w >= max(smallest(Array(repeating: g.cols, count: g.rows)), best?.w ?? 0) { best = (rows, w) }
        }
        return best?.rows
    }

    /// 左右滑換頁：拖超過三分之一頁，或快速一撥
    private func pageDrag(count: Int) -> some Gesture {
        DragGesture(minimumDistance: 15)
            .updating($drag) { v, state, _ in
                let atEdge = (page == 0 && v.translation.width > 0) || (page >= count - 1 && v.translation.width < 0)
                state = v.translation.width / (atEdge ? 3 : 1)   // 第一頁與最後一頁：拉得動一點，但不換頁
            }
            .onEnded { v in
                let w = gridSize.width
                guard w > 0 else { return }
                let step = abs(v.translation.width) > w / 3 || abs(v.predictedEndTranslation.width) > w / 2
                    ? (v.translation.width < 0 ? 1 : -1) : 0
                withAnimation(.snappy) { page = min(max(page + step, 0), count - 1) }
            }
    }

    /// 決定欄數與列數：
    /// - 自動：在格子寬度 ≥ minTile（預設 180 pt）的前提下，一頁放最多頻道（不超過 16、不超過頻道總數），同數量時選格子較大的
    /// - 指定格數：找出放得下該數量、格子最大的欄列組合
    static func layout(for size: CGSize, total: Int, capacity: Int, minTile: CGFloat = 180) -> (cols: Int, rows: Int) {
        func tileWidth(_ c: Int, _ r: Int) -> CGFloat {
            let byW = (size.width - CGFloat(c - 1) * spacing) / CGFloat(c)
            let byH = (size.height - CGFloat(r - 1) * spacing) / CGFloat(r) * 16 / 9
            return max(min(byW, byH), 0)
        }
        var best = (cols: 2, rows: 2, shown: 0, w: CGFloat(0))
        for c in 1...5 {
            for r in 1...5 {
                let cap = c * r
                if capacity > 0 {
                    // 指定格數：欄列剛好容納（不多出一整排空格）
                    guard cap >= capacity, cap - capacity < min(c, r) else { continue }
                    let w = tileWidth(c, r)
                    if w > best.w { best = (c, r, capacity, w) }
                } else {
                    guard cap <= 16 else { continue }
                    let w = tileWidth(c, r)
                    let shown = min(cap, total)
                    guard w >= minTile || (c == 1 && r == 1) else { continue }
                    // 頻道數相同時，不要多出用不到的格子；其次選格子較大的
                    if shown > best.shown || (shown == best.shown && (cap < best.cols * best.rows || (cap == best.cols * best.rows && w > best.w))) {
                        best = (c, r, shown, w)
                    }
                }
            }
        }
        return (best.cols, best.rows)
    }

    @ViewBuilder private var emptyState: some View {
        switch source {
        case .device(let d):
            deviceState(d)
        case .custom(let v):
            ContentUnavailableView {
                Label("沒有攝影機", systemImage: "square.grid.2x2")
            } description: {
                Text("選擇要放在「\(v.name)」的攝影機。")
            } actions: {
                Button("選擇攝影機") { editing = v }.buttonStyle(.glassProminent)
            }
        }
    }

    @ViewBuilder private func deviceState(_ device: DeviceModel) -> some View {
        switch device.status {
        case .online:
            ContentUnavailableView("沒有頻道", systemImage: "video.slash")
        case .error(let e):
            ContentUnavailableView {
                Label("無法連線", systemImage: "exclamationmark.triangle")
            } description: {
                Text(e)
            } actions: {
                Button("重新連線") { device.reconnect(retryLogin: true) }
            }
        default:
            ProgressView("連線中…")
        }
    }
}

/// 調整順序時輕微晃動，像 iPhone 主畫面。開啟「減少動態效果」時改用外框表示
private struct Jiggle: ViewModifier {
    let on: Bool
    let width: CGFloat
    let seed: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !on || reduceMotion)) { t in
            // 格子越寬角度越小，邊緣晃動的幅度才會一致；各格錯開，不要整齊劃一
            let angle = on && !reduceMotion ? sin(t.date.timeIntervalSinceReferenceDate * 20 + seed * 2) * min(1.2, 180 / max(width, 1)) : 0
            content.rotationEffect(.degrees(angle))
        }
        .overlay {
            if on, reduceMotion { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 2).allowsHitTesting(false) }
        }
    }
}

struct GridTile: View {
    let device: DeviceModel
    let channelID: String
    let active: Bool
    /// 名稱前加上 DVR（自訂畫面混放多台 DVR 時）
    var showsDevice = false
    /// 固定用子串流（iPad 主畫面下方的小畫面）
    var preferSubStream = false
    /// 點一下的動作；沒有設定時進入單一攝影機畫面
    var onSelect: (() -> Void)?
    /// 長按選單的「調整順序」（只有自訂畫面）
    var onArrange: (() -> Void)?
    @State private var controller = LiveTileController()
    @AppStorage(PhoneSettings.advancedFeatures) private var advanced = false
    @AppStorage(PhoneSettings.gridSubStream) private var gridSubStream = false

    private var ref: CameraRef { CameraRef(deviceID: device.id, channelID: channelID) }
    private var online: Bool { device.isOnline(channelID) }
    private var label: String {
        // 還沒連上過、也沒取別名：不知道頻道名稱，只標是哪台 DVR
        if device.channels.isEmpty, device.config.channelAliases[channelID] == nil { return device.config.name }
        return (showsDevice ? "\(device.config.name)・" : "") + device.displayName(channelID)
    }
    private var useMain: Bool { !preferSubStream && !(advanced && gridSubStream) }

    var body: some View {
        Group {
            if let onSelect {
                Button(action: onSelect) { picture }.accessibilityHint("換到主畫面")
            } else {
                NavigationLink(value: PhoneRoute.live(ref)) { picture }
            }
        }
        .buttonStyle(.plain)
        .disabled(!online)
        .contextMenu {
            NavigationLink(value: PhoneRoute.live(ref)) { Label("放大觀看", systemImage: "arrow.up.left.and.arrow.down.right") }
            NavigationLink(value: PhoneRoute.playback(ref)) { Label("錄影回放", systemImage: "clock.arrow.circlepath") }
            if let onArrange {
                Divider()
                Button(action: onArrange) { Label("調整順序", systemImage: "hand.draw") }
            }
        }
        .task(id: Key(channelID: channelID, active: active && online, ready: device.webStreaming != nil,
                      conn: ObjectIdentifier(device.connection), main: useMain)) {
            guard active, online, device.webStreaming != nil else { return }
            await LiveStreamPool.shared.borrow(connection: device.connection, channelID: channelID,
                                               mainStream: useMain) { controller = $0 }
        }
        .reportsEmptyChannel(controller, device: device, channelID: channelID)
    }

    private var picture: some View {
        ZStack(alignment: .bottomLeading) {
            VideoSurface(renderer: controller.renderer, aspect: .fill)
            overlay.frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(label)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .videoLabelStyle()
                .padding(4)
        }
        .background(.black)
        .clipShape(.rect(cornerRadius: 8))
    }

    @ViewBuilder private var overlay: some View {
        if device.channels.isEmpty, device.status != .online {
            // 自訂畫面：DVR 還沒連上
            if case .error = device.status {
                Label("無法連線", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.white.opacity(0.7))
            } else {
                ProgressView().tint(.white.opacity(0.7))
            }
        } else if !online {
            Label("離線", systemImage: "video.slash").font(.caption).foregroundStyle(.white.opacity(0.7))
        } else {
            switch controller.phase {
            case .playing: EmptyView()
            case .reconnecting(let why) where why.contains("序號不符"):
                // 影像服務 Port 指向另一台 DVR：提示修正設定（不顯示別台的畫面）
                Label("影像服務 Port 設定錯誤", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2).foregroundStyle(.yellow).multilineTextAlignment(.center).padding(4)
            case .reconnecting: ProgressView().tint(.white.opacity(0.7))
            case .undecodable:
                Label("無法解碼", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2).foregroundStyle(.yellow)
            case .idle, .connecting: ProgressView().tint(.white.opacity(0.7))
            }
        }
    }

    private struct Key: Hashable {
        let channelID: String
        let active: Bool
        let ready: Bool
        let conn: ObjectIdentifier
        let main: Bool
    }
}
