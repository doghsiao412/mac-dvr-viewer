import DVRKit
import SwiftUI

/// 分割畫面：n×n，或自動分割（依數量與視窗大小排列，見 `AutoGrid`）。右鍵選「調整位置」後（`store.arrangingTiles`），像 iPhone 版那樣格子晃動、
/// 按住就能拖：拿起來的格子放大跟著滑鼠，目標格亮框、裡面的畫面先讓到原位，放開就儲存。
///
/// 不用系統的拖放（`.draggable`）：它會把整格畫面連同玻璃按鈕重畫成拖曳縮圖，
/// macOS 27.3 的 RenderBox 畫這張圖時會存取無效的記憶體而當掉，縮圖也看不出正在拖哪一格。
struct ArrangeableGrid<Tile: View>: View {
    @Environment(AppStore.self) private var store
    /// 欄數；0＝自動分割
    let columns: Int
    /// 要排出來的格子（自動分割時略過空格）
    let slots: [Int]
    /// 每一格的攝影機（nil＝空格或不能搬動），以格子編號對應
    let refs: [CameraRef?]
    var inset: CGFloat = 0
    /// 把一格移到另一格：兩格對調，目標是空格時就是移過去
    let onMove: (Int, Int) -> Void
    @ViewBuilder let tile: (Int) -> Tile

    private struct Lift {
        let ref: CameraRef
        let slot: Int
        /// 抓住的位置離格子中心多遠
        let grab: CGSize
        var location: CGPoint
        var target: Int
    }
    /// 以攝影機識別：換位置時格子跟著移動，影像不會重新連線
    private struct Cell: Identifiable {
        enum ID: Hashable { case camera(CameraRef), slot(Int) }
        let id: ID
        let slot: Int
    }

    @State private var lift: Lift?
    @GestureState private var pressing = false

    private static var space: String { "arrange" }
    private static var spacing: CGFloat { 2 }

    private var cells: [Cell] {
        var seen = Set<CameraRef>()
        return slots.map { i in
            // 萬一同一支重複出現，後面的改用格子序號，識別才不會相同
            guard let ref = ref(i), seen.insert(ref).inserted else { return Cell(id: .slot(i), slot: i) }
            return Cell(id: .camera(ref), slot: i)
        }
    }

    var body: some View {
        GeometryReader { geo in
            // 以固定大小的格子排列（不用 Grid：欄數變少時 Grid 可能沿用舊的欄寬）
            let frames = frames(in: geo.size)
            ZStack {
                ForEach(cells) { cell in
                    let lifted = lift?.slot == cell.slot
                    let home = frames[cell.slot] ?? .zero
                    // 目標格的畫面先讓到拿起來的那一格的原位，放開前就看得到結果
                    let shown = lift.flatMap { $0.target == cell.slot ? frames[$0.slot] : nil } ?? home
                    tile(cell.slot)
                        .allowsHitTesting(!store.arrangingTiles)
                        .overlay { if store.arrangingTiles { handle(cell.slot, frames) } }
                        .frame(width: home.width, height: home.height)
                        .overlay {
                            if lifted { Rectangle().strokeBorder(Color.accentColor, lineWidth: 3).allowsHitTesting(false) }
                        }
                        .modifier(Jiggle(on: store.arrangingTiles && !lifted && movable(cell.slot), width: home.width,
                                         seed: Double(cell.slot), cornerRadius: 0))
                        .scaleEffect(lifted ? 1.05 : 1)
                        .shadow(color: .black.opacity(lifted ? 0.6 : 0), radius: 16, y: 8)
                        .position(lifted ? liftedCenter : CGPoint(x: shown.midX, y: shown.midY))
                        .zIndex(lifted ? 2 : 0)
                }
                if let lift, let f = frames[lift.target] {
                    Rectangle().fill(Color.accentColor.opacity(0.25))
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                        .frame(width: f.width, height: f.height)
                        .position(x: f.midX, y: f.midY)
                        .zIndex(1)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .coordinateSpace(.named(Self.space))
            .onChange(of: columns == 0 ? frames : [:], initial: true) { _, f in store.autoFrames = f }
        }
        .overlay(alignment: .bottom) { if store.arrangingTiles { banner } }
        // 放開滑鼠，或手勢被系統中斷
        .onChange(of: pressing) { _, on in if !on { drop() } }
        .onChange(of: columns) { store.arrangingTiles = false }
        .onChange(of: store.arrangingTiles) { _, on in if !on { lift = nil } }
        .onDisappear { store.arrangingTiles = false }
    }

    private var banner: some View {
        HStack(spacing: 12) {
            Label("按住畫面拖到想要的位置", systemImage: "hand.draw")
            Button("完成") { withAnimation(.snappy) { store.arrangingTiles = false } }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.cancelAction)
                .help("結束調整（Esc）")
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 8)
        // 影像可能很亮，玻璃上的字會看不清楚：用深色底、淺色字
        .background(.black.opacity(0.7), in: .capsule)
        .environment(\.colorScheme, .dark)
        .padding(.bottom, 12)
    }

    // MARK: 拖曳

    private func movable(_ i: Int) -> Bool { ref(i).map { store.device($0.deviceID) != nil } ?? false }

    private func ref(_ i: Int) -> CameraRef? { refs.indices.contains(i) ? refs[i] : nil }

    /// 蓋在格子上接手拖曳；旁白改用「往左移」等動作
    @ViewBuilder private func handle(_ i: Int, _ frames: [Int: CGRect]) -> some View {
        if let ref = ref(i), movable(i) {
            Color.clear
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                    .updating($pressing) { _, on, _ in on = true }
                    .onChanged { dragged(ref, i, $0, frames) })
                .pointerStyle(lift == nil ? .grabIdle : .grabActive)
                .accessibilityElement()
                .accessibilityLabel(store.name(of: ref))
                .accessibilityValue("第 \((slots.firstIndex(of: i) ?? 0) + 1) 格，共 \(slots.count) 格")
                .accessibilityActions {
                    if let n = neighbor(i, .left, frames) { Button("往左移") { move(i, n) } }
                    if let n = neighbor(i, .right, frames) { Button("往右移") { move(i, n) } }
                    if let n = neighbor(i, .up, frames) { Button("往上移") { move(i, n) } }
                    if let n = neighbor(i, .down, frames) { Button("往下移") { move(i, n) } }
                }
        } else {
            Color.clear.contentShape(.rect)
        }
    }

    private func neighbor(_ i: Int, _ d: WallLayout.Direction, _ frames: [Int: CGRect]) -> Int? {
        guard let k = slots.firstIndex(of: i) else { return nil }
        return WallLayout.neighbor(of: k, d, in: slots.map { frames[$0] ?? .zero }).map { slots[$0] }
    }

    private func dragged(_ ref: CameraRef, _ i: Int, _ v: DragGesture.Value, _ frames: [Int: CGRect]) {
        guard store.arrangingTiles else { return }   // 拖到一半按了 Esc
        if lift == nil, let f = frames[i] {
            withAnimation(.snappy(duration: 0.2)) {
                lift = Lift(ref: ref, slot: i, grab: CGSize(width: v.startLocation.x - f.midX, height: v.startLocation.y - f.midY),
                            location: v.location, target: i)
            }
        }
        guard lift?.ref == ref else { return }
        lift?.location = v.location
        // 拖到畫面外：回到原位
        let over = frames.first { $0.value.insetBy(dx: -Self.spacing / 2, dy: -Self.spacing / 2).contains(v.location) }?.key ?? i
        if lift?.target != over { withAnimation(.snappy) { lift?.target = over } }
    }

    private var liftedCenter: CGPoint {
        guard let lift else { return .zero }
        return CGPoint(x: lift.location.x - lift.grab.width, y: lift.location.y - lift.grab.height)
    }

    private func drop() {
        guard let l = lift else { return }
        withAnimation(.snappy) {
            // 拖的時候其他裝置同步過來新的排列：這一格已經不是同一支，就不搬
            if l.target != l.slot, refs.indices.contains(l.slot), refs[l.slot] == l.ref { onMove(l.slot, l.target) }
            lift = nil
        }
    }

    private func move(_ from: Int, _ to: Int) { withAnimation(.snappy) { onMove(from, to) } }

    private func frames(in size: CGSize) -> [Int: CGRect] {
        if columns == 0 {
            let area = CGSize(width: max(1, size.width - inset * 2), height: max(1, size.height - inset * 2))
            let rows = AutoGrid.rows(count: slots.count, in: area, spacing: Self.spacing)
            return Dictionary(uniqueKeysWithValues: zip(slots, AutoGrid.frames(rows: rows, in: area, spacing: Self.spacing)
                .map { $0.offsetBy(dx: inset, dy: inset) }))
        }
        let n = CGFloat(columns)
        let w = max(1, (size.width - inset * 2 - Self.spacing * (n - 1)) / n)
        let h = max(1, (size.height - inset * 2 - Self.spacing * (n - 1)) / n)
        return Dictionary(uniqueKeysWithValues: slots.map { i in
            (i, CGRect(x: inset + CGFloat(i % columns) * (w + Self.spacing), y: inset + CGFloat(i / columns) * (h + Self.spacing), width: w, height: h))
        })
    }
}
