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

    private static let spacing: CGFloat = 4
    private static let capacities = [1, 4, 6, 9, 16]

    var body: some View {
        Group {
            if !hasContent {
                emptyState
            } else {
                Group {
                    let chs = cameras
                    let mixed = Set(chs.map(\.deviceID)).count > 1   // 混放多台 DVR：名稱前加上 DVR
                    let area = CGSize(width: gridSize.width - 8, height: gridSize.height)
                    // 分欄（iPhone Duo 展開）時右側約 550 pt：格子放寬到 120 pt，16 路一頁看完（收起左側清單會自動變大）
                    let g = Self.layout(for: area, total: chs.count, capacity: capacity, minTile: hSize == .regular ? 120 : 180)
                    let per = g.cols * g.rows
                    // 自動分割、直放、一頁放得下：高度有剩時把前幾支攝影機放大成整列
                    let mosaic = capacity == 0 && chs.count <= per ? Self.mosaic(for: area, count: chs.count) ?? Self.uneven(for: area, count: chs.count, than: g) : nil
                    let rows = mosaic ?? Array(repeating: g.cols, count: g.rows)
                    let pages = stride(from: 0, to: chs.count, by: per).map { Array(chs[$0..<min($0 + per, chs.count)]) }
                    // 自己排頁面，不用 TabView 或 ScrollView：兩者都會自行避開側邊欄與 iPhone Duo 右側的欄，
                    // 全畫面時無法置中，寬度改變後也會停在兩頁之間。這裡的位置只由頁碼與寬度決定
                    // （頁面疊在透明底上：頁寬取自容器，不可反過來撐大容器）
                    Color.clear.overlay(alignment: .leading) {
                        HStack(spacing: 0) {
                            ForEach(Array(pages.enumerated()), id: \.offset) { i, list in
                                GridPage(cameras: list, showsDevice: mixed, rows: rows,
                                         active: visible && page == i && scenePhase != .background)
                                    .padding(.horizontal, 4)
                                    .frame(width: gridSize.width, height: gridSize.height)
                                    .accessibilityHidden(page != i)
                            }
                        }
                        .offset(x: -CGFloat(page) * gridSize.width + drag)
                    }
                    .clipped()
                    .contentShape(.rect)
                    .highPriorityGesture(pageDrag(count: pages.count), including: pages.count > 1 ? .all : .subviews)
                    .onChange(of: pages.count) { _, n in page = min(page, max(n - 1, 0)) }
                    .toolbar {
                        if pages.count > 1, showsToolbar {
                            // 換頁：可以左右滑，也可以按按鈕（旁白、切換控制使用者無法用滑的）
                            ToolbarItemGroup(placement: .topBarTrailing) {
                                Button { withAnimation { page = max(page - 1, 0) } } label: {
                                    Label("上一頁", systemImage: "chevron.left")
                                }
                                .disabled(page == 0)
                                Text("\(min(page, pages.count - 1) + 1)／\(pages.count)")
                                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                                    .accessibilityLabel("第 \(min(page, pages.count - 1) + 1) 頁，共 \(pages.count) 頁")
                                Button { withAnimation { page = min(page + 1, pages.count - 1) } } label: {
                                    Label("下一頁", systemImage: "chevron.right")
                                }
                                .disabled(page >= pages.count - 1)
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
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(fullScreen ? .hidden : .automatic, for: .navigationBar)
        .statusBarHidden(fullScreen)
        .fullScreenSystemGestures(fullScreen)
        .fullScreenExitButton(visible: fullScreen) {
            withAnimation(.snappy) { nav?.fullScreen = false }
        }
        .toolbar {
            if hasContent, showsToolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { withAnimation(.snappy) { nav?.fullScreen = true } } label: {
                        Label("全畫面", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                }
            }
            if showsToolbar { ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if case .custom(let v) = source {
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
        .onDisappear { visible = false }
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
        // 最多格的那一列決定最小格的寬度（與 GridPage 的縮放相同）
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

/// 一頁的格子：rows 為每列的格數，各列都用滿寬度（16:9），超出高度時整體等比縮小
private struct GridPage: View {
    @Environment(PhoneStore.self) private var store
    let cameras: [CameraRef]
    let showsDevice: Bool
    let rows: [Int]
    let active: Bool

    var body: some View {
        GeometryReader { geo in
            let spacing: CGFloat = 4
            let natural = rows.map { (geo.size.width - spacing * CGFloat($0 - 1)) / CGFloat($0) }
            let scale = min(1, (geo.size.height - spacing * CGFloat(rows.count - 1)) / max(natural.reduce(0, +) * 9 / 16, 1))
            VStack(spacing: spacing) {
                ForEach(rows.indices, id: \.self) { row in
                    let w = max(natural[row] * scale, 0), h = w * 9 / 16
                    let first = rows[..<row].reduce(0, +)
                    HStack(spacing: spacing) {
                        ForEach(0..<rows[row], id: \.self) { col in
                            let i = first + col
                            if i < cameras.count, let device = store.device(cameras[i].deviceID) {
                                // 以攝影機識別格子：版面改變（例如摺疊／展開）後，同一位置換成別的頻道時重建播放器，
                                // 否則會留著前一個頻道的影像、只換名稱
                                GridTile(device: device, channelID: cameras[i].channelID, active: active, showsDevice: showsDevice)
                                    .id(cameras[i])
                                    .frame(width: w, height: h)
                            } else {
                                RoundedRectangle(cornerRadius: 8).fill(.quaternary).frame(width: w, height: h)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
