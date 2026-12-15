import SwiftUI
import PhotosUI

/// 首页的板子：时间线、照片、便签、倒数日、小应用、小组件，一块块排在四列格子上。
/// 一块都没摆的时候首页还是原来那样（日期加今天的事）。长按日期或今天的事 →「编辑首页」开始摆
nonisolated struct Slab: Codable, Identifiable, Equatable, Sendable {
    nonisolated enum Kind: String, Codable, Sendable, CaseIterable { case timeline, photo, note, countdown, app, card }
    var id = UUID().uuidString
    var kind: Kind
    var w = 2                    // 占几格宽（2 或 4）
    var h = 2                    // 占几格高（1、2 或 4）
    var text: String? = nil      // 便签的字、倒数日的名字
    var date: Date? = nil        // 倒数到哪天
    var photo: String? = nil     // pictures/ 里的文件名
    var app: Int? = nil          // 哪个小应用（root）
    var card: String? = nil      // 哪个小组件
    var turn: Double? = nil      // 歪多少度（往左是负的）
    var x: Double? = nil         // 手账排法：左上角在第几格（可以是小数，能叠着放）
    var y: Double? = nil
    var plate: Bool? = nil       // 垫不垫背景（不写：今天的日程不垫，跟原来的首页一样；别的垫）
    var style: String? = nil     // 照片的样式：不写是铺满，border 白边，polaroid 拍立得
    var fx: Double? = nil        // 照片取景：哪一点放在中间（0 到 1）
    var fy: Double? = nil
    var zoom: Double? = nil      // 照片放大多少（1 到 4）
}

nonisolated enum Slabs {
    static let key = "home.board"
    /// 能有的几种大小：宽 × 高（按格子数）
    static let sizes: [(w: Int, h: Int, name: String)] = [(2, 1, "窄条"), (2, 2, "小"), (4, 1, "长条"), (4, 2, "中"), (4, 4, "大")]

    static func load() -> [Slab] {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Slab].self, from: $0) } ?? []
    }
    static func save(_ s: [Slab]) { if !demo { UserDefaults.standard.set(try? JSONEncoder().encode(s), forKey: key) } }

    /// 测试截图用：摆好一板手账样子的（拍立得、白边、便签），只在这一次打开里，不存
    static let demo = CommandLine.arguments.contains("-boardDemo")
    static func sample(_ photo: String) -> [Slab] {
        [Slab(kind: .photo, photo: photo, turn: -6, x: 0, y: 0.2, style: "polaroid"),
         Slab(kind: .photo, photo: photo, turn: 5, x: 1.95, y: 0.5, style: "border"),
         Slab(kind: .countdown, text: "纪念日", date: Calendar.current.date(byAdding: .day, value: 30, to: .now), turn: -3, x: 0.2, y: 2.5),
         Slab(kind: .note, h: 1, text: "今天也要好好吃饭", turn: 4, x: 1.7, y: 2.9)]
    }

    /// 拖出来是多大（按格子数，可以是小数）：就近挑一种
    static func nearest(_ w: Double, _ h: Double) -> (w: Int, h: Int) {
        let best = sizes.min { a, b in hypot(Double(a.w) - w, Double(a.h) - h) < hypot(Double(b.w) - w, Double(b.h) - h) }
        return (best?.w ?? 2, best?.h ?? 2)
    }

    static func name(_ s: Slab) -> String { sizes.first { $0.w == s.w && $0.h == s.h }?.name ?? "" }

    /// 这块垫不垫背景
    static func plated(_ s: Slab) -> Bool { s.plate ?? (s.kind != .timeline) }

    /// 最多能歪多少度：占满一屏宽的大块歪多了，左右会探出屏幕
    static func most(_ s: Slab) -> Double { s.w >= 4 && s.h >= 4 ? 8 : 20 }

    /// 歪的角度：左右最多 20 度，离摆正不到 2 度就吸回摆正
    static func tilt(_ d: Double, most: Double = 20) -> Double? {
        let t = min(max(d, -most), most)
        return abs(t) < 2 ? nil : (t * 2).rounded() / 2
    }

    /// 一块块按顺序往四列里填，哪里先放得下就放哪（跟手机桌面一样）。回每块的列、行
    static func place(_ spans: [(w: Int, h: Int)]) -> [(col: Int, row: Int)] {
        var taken = Set<Int>()
        var out: [(col: Int, row: Int)] = []
        for (w0, h0) in spans {
            let w = min(max(w0, 1), 4), h = min(max(h0, 1), 8)
            var r = 0
            search: while r < 400 {
                for c in 0...(4 - w) {
                    let free = (0..<h).allSatisfy { dy in (0..<w).allSatisfy { dx in !taken.contains((r + dy) * 4 + c + dx) } }
                    if free {
                        for dy in 0..<h { for dx in 0..<w { taken.insert((r + dy) * 4 + c + dx) } }
                        out.append((c, r))
                        break search
                    }
                }
                r += 1
            }
        }
        return out
    }

    /// 倒数日那块写什么：还有几天 / 就是今天 / 已经过了几天
    static func countdown(_ d: Date?) -> (lead: String, number: String, unit: String) {
        let n = Board.days(to: d ?? .now)
        if n > 0 { return ("还有", "\(n)", "天") }
        if n == 0 { return ("就是", "今天", "") }
        return ("已经过了", "\(-n)", "天")
    }
}

/// 板子本身：排好的一块块。改的时候（arranging）：每块左上角减号移除，右下角拖着改大小，按住拖动换位置，两指拧着歪，轻点改内容。
/// 两种排法：网格（一格格挨着排，跟手机桌面一样）；手账（放在哪就在哪，能叠着，后挪的压在上面）
struct BoardView<Line: View>: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    @Binding var slabs: [Slab]
    @Binding var arranging: Bool
    @Binding var adding: Bool
    let timeline: (Int) -> Line      // 时间线那块：放得下几行，就给几行
    private let gap: CGFloat = 14
    @State private var width: CGFloat = 0
    @State private var lifted: String?      // 正拖着换位置的那块
    @State private var finger = CGPoint.zero
    @State private var grab = CGSize.zero   // 手指离那块中心多远
    @State private var target: String?      // 拖着的那块现在压在谁上面：松手就跟它换位置
    @GestureState private var holding = false      // 手还按着（中途被打断也会变回 false，好把抬起来的放回去）
    @GestureState private var sizing = false
    @State private var stretch: (id: String, base: CGSize)?      // 正拖着角改大小的那块，开始时多大
    @State private var opened: Slab?        // 轻点了哪块：改它
    @State private var thenOpen: Slab?      // 刚加的便签、倒数日：加完接着改
    @AppStorage("home.board.free") private var free = false      // 手账排法
    @GestureState private var twist: (id: String, angle: Double)? = nil      // 两指正拧着的那块，拧了多少度

    private var cell: CGFloat { max((width - 3 * gap) / 4, 1) }
    private func len(_ n: Int) -> CGFloat { CGFloat(n) * cell + CGFloat(n - 1) * gap }

    private func rect(_ i: Int, _ spots: [(col: Int, row: Int)]) -> CGRect {
        guard slabs.indices.contains(i), spots.indices.contains(i) else { return .zero }
        let s = slabs[i], p = spots[i]
        let x = free ? s.x ?? Double(p.col) : Double(p.col), y = free ? s.y ?? Double(p.row) : Double(p.row)
        return CGRect(x: CGFloat(x) * (cell + gap), y: CGFloat(y) * (cell + gap), width: len(s.w), height: len(s.h))
    }

    var body: some View {
        let spots = Slabs.place(slabs.map { ($0.w, $0.h) })
        // 歪着的块，转过以后上下会探出来：按外框给板子上下留够地方
        let reach = slabs.indices.map { i -> (top: CGFloat, bottom: CGFloat) in
            let r = rect(i, spots), a = CGFloat(abs(angle(slabs[i])) * .pi / 180)
            let out = max((r.width * sin(a) + r.height * cos(a) - r.height) / 2, 0)
            return (r.minY - out, r.maxY + out)
        }
        let top = max(0, -(reach.map(\.top).min() ?? 0))
        let bottom = reach.map(\.bottom).max() ?? 0
        ZStack(alignment: .topLeading) {
            Color.clear.frame(height: max(bottom, 1))
            ForEach(Array(slabs.enumerated()), id: \.element.id) { i, s in
                let r = rect(i, spots)
                let up = lifted == s.id
                let turn = angle(s)
                piece(s)
                    .environment(\.neonSlot, i)
                    .environment(\.neonKind, Slab.Kind.allCases.firstIndex(of: s.kind) ?? 0)
                    .frame(width: r.width, height: r.height)
                    .overlay { if target == s.id { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.tint, lineWidth: 2) } }
                    .rotationEffect(.degrees(turn))
                    .scaleEffect(up ? 1.03 : 1)
                    .shadow(color: .black.opacity(up ? 0.18 : 0), radius: 14, y: 6)
                    .offset(x: r.minX + (up ? finger.x - grab.width * 1.03 - r.midX : 0), y: r.minY + (up ? finger.y - grab.height * 1.03 - r.midY : 0))
                    .zIndex(up ? 1 : 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .coordinateSpace(.named("board"))
        .padding(.top, top)
        .animation(Motion.pick(Motion.layout), value: slabs)
        .onChange(of: holding) { _, now in if !now, lifted != nil { withAnimation(Motion.pick(Motion.layout)) { lifted = nil }; target = nil } }
        .onChange(of: sizing) { _, now in if !now { stretch = nil } }
        .onChange(of: free) { _, on in
            let spots = Slabs.place(slabs.map { ($0.w, $0.h) })
            withAnimation(Motion.pick(Motion.layout)) {
                if on {      // 换成手账：每块先待在网格里原来的地方，不跳
                    for i in slabs.indices where spots.indices.contains(i) { slabs[i].x = Double(spots[i].col); slabs[i].y = Double(spots[i].row) }
                } else {      // 换回网格：照手账里从上到下、从左到右的顺序排进格子
                    slabs.sort { ($0.y ?? 0, $0.x ?? 0) < ($1.y ?? 0, $1.x ?? 0) }
                }
            }
        }
        .sheet(item: $opened) { s in
            SlabEdit(slab: s, cell: cell) { new in
                if var new, let k = slabs.firstIndex(where: { $0.id == new.id }) {
                    if let x = new.x, x > Double(4 - new.w) { new.x = Double(4 - new.w) }      // 手账：在编辑页改宽了别探出右边
                    slabs[k] = new
                }
                else if new == nil { slabs.removeAll { $0.id == s.id } }
            }
            .modifier(Follow())
        }
        .sheet(isPresented: $adding, onDismiss: { if let t = thenOpen { thenOpen = nil; opened = t } }) {
            BoardAdd(hasTimeline: slabs.contains { $0.kind == .timeline }) { added, edit in
                var new = added
                if free {      // 手账：新加的放在最下面，不压着别的
                    let spots = Slabs.place(slabs.map { ($0.w, $0.h) })
                    let low = slabs.indices.map { rect($0, spots).maxY }.max() ?? 0
                    new.x = Double(4 - new.w) / 2
                    new.y = slabs.isEmpty ? 0 : Double((low + gap) / (cell + gap))
                }
                slabs.append(new)
                if edit { thenOpen = new }
                adding = false
            }
            .modifier(Follow())
        }
    }

    // MARK: 一块

    @ViewBuilder private func piece(_ s: Slab) -> some View {
        face(s)
            // 手账里能叠着放：卡片的底大多是半透明的，垫一层磨砂，底下那块的字不会透上来（玻璃自己会糊，不用垫）
            .background { if free, Slabs.plated(s), s.kind != .photo, paint.surface != "liquid" { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.regularMaterial) } }
            .allowsHitTesting(!arranging)
            .overlay { if arranging, !Slabs.plated(s), s.kind != .photo { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [5, 4])) } }
            .overlay {
                if arranging {
                    Color.clear.contentShape(.rect)
                        .onTapGesture { opened = s }
                        .gesture(move(s))
                        .simultaneousGesture(rotate(s))
                        .accessibilityElement().accessibilityLabel(label(s)).accessibilityAddTraits(.isButton).accessibilityHint("轻点编辑，按住拖动可换位置")
                        .accessibilityIdentifier("板子." + s.kind.rawValue)
                }
            }
            .overlay(alignment: .topLeading) {
                if arranging {
                    Button { withAnimation(Motion.pick(Motion.layout)) { slabs.removeAll { $0.id == s.id } } } label: {
                        Image(systemName: "minus").font(.ui(.caption).weight(.bold)).foregroundStyle(.white)
                            .frame(width: 24, height: 24).background(Color(.systemGray), in: .circle)
                            .frame(width: 44, height: 44).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .offset(x: -16, y: -16)
                    .accessibilityLabel("从首页移除" + label(s)).accessibilityIdentifier("板子.移除")
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if arranging {
                    Corner().stroke(.secondary, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .frame(width: 22, height: 22)
                        .padding(6)
                        .frame(width: 44, height: 44, alignment: .bottomTrailing)
                        .contentShape(.rect)
                        .highPriorityGesture(resize(s))
                        .accessibilityElement().accessibilityLabel("调整大小，现在是" + Slabs.name(s))
                        .accessibilityIdentifier("板子.大小." + s.kind.rawValue)
                        .transition(.opacity)
                }
            }
            .modifier(SlabMenu(on: !arranging, arrange: { arranging = true }, remove: { slabs.removeAll { $0.id == s.id } }))
    }

    private func label(_ s: Slab) -> String {
        switch s.kind {
        case .timeline: "今天"
        case .photo: "照片"
        case .note: "便签"
        case .countdown: "倒数日"
        case .app: home.apps.first { $0.root == s.app }?.name ?? "小应用"
        case .card: Board.cards.first { $0.id == s.card }?.name ?? "小组件"
        }
    }

    /// 按住一下再拖：跟着手指走，压在哪块上就描一圈，松手跟它换位置（拖的时候不动别的块，不会来回跳）。
    /// 直接划是滚动，轻点是改内容
    private func move(_ s: Slab) -> some Gesture {
        LongPressGesture(minimumDuration: 0.2)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("board")))
            .updating($holding) { v, state, _ in if case .second(true, _) = v { state = true } }
            .onChanged { v in
                guard case .second(true, let d?) = v else { return }
                let spots = Slabs.place(slabs.map { ($0.w, $0.h) })
                guard let i = slabs.firstIndex(where: { $0.id == s.id }) else { return }
                if lifted != s.id {
                    let r = rect(i, spots)
                    grab = CGSize(width: d.startLocation.x - r.midX, height: d.startLocation.y - r.midY)
                    lifted = s.id
                    if home.look.haptics != false { Home.buzz("light") }
                }
                finger = d.location
                target = free ? nil : slabs.indices.first { $0 != i && rect($0, spots).contains(d.location) }.map { slabs[$0].id }      // 手账：不换位置，放哪是哪
            }
            .onEnded { v in
                defer {
                    withAnimation(Motion.pick(Motion.layout)) { lifted = nil }
                    target = nil
                }
                guard case .second(true, let d?) = v else { return }
                let spots = Slabs.place(slabs.map { ($0.w, $0.h) })
                if free, let i = slabs.firstIndex(where: { $0.id == s.id }) {      // 手账：放在松手的地方，压在最上面
                    var t = slabs[i]
                    let left = d.location.x - grab.width * 1.03 - len(t.w) / 2, top = d.location.y - grab.height * 1.03 - len(t.h) / 2
                    t.x = min(max(Double(left / (cell + gap)), 0), Double(4 - t.w))
                    t.y = max(Double(top / (cell + gap)), 0)
                    withAnimation(Motion.pick(Motion.layout)) { slabs.remove(at: i); slabs.append(t) }
                    return
                }
                guard let i = slabs.firstIndex(where: { $0.id == s.id }), let j = slabs.indices.first(where: { $0 != i && rect($0, spots).contains(d.location) }) else { return }
                withAnimation(Motion.pick(Motion.layout)) { slabs.move(fromOffsets: [i], toOffset: j > i ? j + 1 : j) }
            }
    }

    /// 拖右下角：拉大、推小，按格子就近换成一种大小
    private func resize(_ s: Slab) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("board"))
            .updating($sizing) { _, state, _ in state = true }
            .onChanged { v in
                if stretch?.id != s.id { stretch = (s.id, CGSize(width: len(s.w), height: len(s.h))) }
                guard let base = stretch?.base, let k = slabs.firstIndex(where: { $0.id == s.id }) else { return }
                let n = Slabs.nearest((base.width + v.translation.width + gap) / (cell + gap), (base.height + v.translation.height + gap) / (cell + gap))
                guard n.w != slabs[k].w || n.h != slabs[k].h else { return }
                withAnimation(Motion.pick(Motion.layout)) {
                    (slabs[k].w, slabs[k].h) = (n.w, n.h)
                    if let x = slabs[k].x, x > Double(4 - n.w) { slabs[k].x = Double(4 - n.w) }      // 手账：变宽了别探出右边
                }
                if home.look.haptics != false { Home.buzz("light") }
            }
            .onEnded { _ in stretch = nil }
    }

    /// 这块现在歪多少度（正拧着的算上手上这一下）
    private func angle(_ s: Slab) -> Double {
        Slabs.tilt((s.turn ?? 0) + (twist?.id == s.id ? twist?.angle ?? 0 : 0), most: Slabs.most(s)) ?? 0
    }

    /// 两指一拧：歪过去（离摆正很近就吸回摆正）
    private func rotate(_ s: Slab) -> some Gesture {
        RotateGesture()
            .updating($twist) { v, state, _ in state = (id: s.id, angle: v.rotation.degrees) }
            .onEnded { v in
                guard let k = slabs.firstIndex(where: { $0.id == s.id }) else { return }
                slabs[k].turn = Slabs.tilt((slabs[k].turn ?? 0) + v.rotation.degrees, most: Slabs.most(slabs[k]))
            }
    }

    // MARK: 每种块长什么样

    @ViewBuilder private func face(_ s: Slab) -> some View {
        switch s.kind {
        case .timeline:
            let plated = Slabs.plated(s)
            VStack(alignment: .leading, spacing: 12) {
                if s.h > 1, plated { Text("今天").font(.ui(.footnote).weight(.semibold)).foregroundStyle(.secondary) }      // 缩成一行、不垫背景：只放事，不放标题
                timeline(s.h <= 1 ? 1 : s.h == 2 ? 3 : 8)
            }
            .padding(plated ? (s.h > 1 ? 16 : 12) : 4)
            .frame(maxHeight: s.h > 1 ? nil : .infinity)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
            .modifier(Plate(on: plated))
        case .photo:
            SlabPhoto(slab: s)
        case .note:
            Group {
                if let t = s.text, !t.isEmpty { Text(t).font(.ui(.body)) } else { Text("便签").font(.ui(.body)).foregroundStyle(.tertiary) }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
            .modifier(Plate(on: Slabs.plated(s)))
            .onTapGesture { opened = s }
        case .countdown:
            let c = Slabs.countdown(s.date)
            Group {
                if s.h <= 1 {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(s.text ?? "倒数日").font(.ui(.subheadline)).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(c.number).font(.ui(.title2).weight(.semibold)).monospacedDigit()
                        Text(c.unit).font(.ui(.footnote)).foregroundStyle(.secondary)
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.text ?? "倒数日").font(.ui(.subheadline)).foregroundStyle(.secondary).lineLimit(2)
                        Spacer(minLength: 0)
                        Text(c.lead).font(.ui(.footnote)).foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(c.number).font(.system(size: s.w >= 4 ? 52 : 40, weight: .semibold)).monospacedDigit().minimumScaleFactor(0.5).lineLimit(1)
                            Text(c.unit).font(.ui(.subheadline)).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .padding(16)
            .modifier(Plate(on: Slabs.plated(s)))
            .onTapGesture { opened = s }
            .accessibilityElement(children: .combine)
        case .app:
            SlabApp(root: s.app, small: s.h <= 1, plated: Slabs.plated(s))
        case .card:
            SlabCard(id: s.card, w: s.w, h: s.h, plated: Slabs.plated(s))
        }
    }
}

/// 平常长按一块：编辑首页、移除。改的时候不挂（长按是拖动）
private struct SlabMenu: ViewModifier {
    let on: Bool
    let arrange: () -> Void
    let remove: () -> Void
    func body(content: Content) -> some View {
        if on {
            content.contextMenu {
                Button("编辑首页", systemImage: "square.grid.2x2", action: arrange)
                Button("从首页移除", systemImage: "minus.circle", role: .destructive, action: remove)
            }
        } else {
            content
        }
    }
}

/// 右下角那道弧：拖它改大小
private struct Corner: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.maxX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))
        return p
    }
}

/// 垫不垫背景
private struct Plate: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View { if on { content.surface(22) } else { content } }
}

private struct SlabPhoto: View {
    @Environment(Home.self) private var home
    let slab: Slab
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image { PhotoFace(image: image, focus: CGPoint(x: slab.fx ?? 0.5, y: slab.fy ?? 0.5), zoom: CGFloat(slab.zoom ?? 1), style: slab.style) }
            else { Image(systemName: "photo").font(.ui(.title2)).foregroundStyle(.tertiary).frame(maxWidth: .infinity, maxHeight: .infinity).surface(22).clipShape(.rect(cornerRadius: 22, style: .continuous)) }
        }
        .accessibilityLabel("照片")
        .task(id: slab.photo) { image = slab.photo.flatMap { home.picture($0) }.flatMap(UIImage.init(data:)) }
    }
}

/// 照片那块的样子：铺满（圆角）、白边、拍立得（下边留宽一点）
struct PhotoFace: View {
    let image: UIImage
    var focus = CGPoint(x: 0.5, y: 0.5)
    var zoom: CGFloat = 1
    var style: String?

    var body: some View {
        GeometryReader { g in
            let m = min(g.size.width, g.size.height)
            let pic = Aimed(image: image, focus: focus, zoom: zoom)
            switch style ?? "" {
            case "border":
                pic.clipShape(.rect(cornerRadius: 14, style: .continuous))
                    .padding(max(5, m * 0.05))
                    .frame(width: g.size.width, height: g.size.height)
                    .background(.white, in: .rect(cornerRadius: 20, style: .continuous))
            case "polaroid":
                let side = max(6, m * 0.06)
                pic.clipShape(.rect(cornerRadius: 2))
                    .padding(.horizontal, side).padding(.top, side).padding(.bottom, max(14, m * 0.2))
                    .frame(width: g.size.width, height: g.size.height)
                    .background(Color(red: 0.98, green: 0.98, blue: 0.96), in: .rect(cornerRadius: 4))
            default:
                pic.clipShape(.rect(cornerRadius: 22, style: .continuous))
            }
        }
        .compositingGroup()      // 影子只给整张相片，里面的照片自己不再落一圈
        .shadow(color: .black.opacity(style == nil ? 0 : 0.2), radius: 6, y: 3)
    }
}

extension PhotoFace {
    /// 照片真正露出来的那一块多大（白边、拍立得要扣掉边）。首页和取景框用同一套算法
    nonisolated static func inner(_ s: CGSize, _ style: String?) -> CGSize {
        let m = min(s.width, s.height)
        switch style ?? "" {
        case "border":
            let p = max(5, m * 0.05)
            return CGSize(width: max(s.width - 2 * p, 1), height: max(s.height - 2 * p, 1))
        case "polaroid":
            let side = max(6, m * 0.06)
            return CGSize(width: max(s.width - 2 * side, 1), height: max(s.height - side - max(14, m * 0.2), 1))
        default:
            return s
        }
    }
}

/// 照片铺满一块：按选好的那一点放在中间、放大多少取景，边上不露空
struct Aimed: View {
    let image: UIImage
    var focus = CGPoint(x: 0.5, y: 0.5)
    var zoom: CGFloat = 1

    var body: some View {
        Canvas { ctx, size in ctx.draw(Image(uiImage: image), in: Aimed.place(image.size, in: size, focus: focus, zoom: zoom)) }
    }

    /// 照片画在哪
    nonisolated static func place(_ i: CGSize, in f: CGSize, focus: CGPoint, zoom: CGFloat) -> CGRect {
        guard i.width > 0, i.height > 0 else { return .zero }
        let k = max(f.width / i.width, f.height / i.height) * max(zoom, 1)
        let w = i.width * k, h = i.height * k
        return CGRect(x: min(max(f.width / 2 - focus.x * w, f.width - w), 0), y: min(max(f.height / 2 - focus.y * h, f.height - h), 0), width: w, height: h)
    }

    /// 取景点收在挪得到的范围里（再往边上拖也不会卡住、要拖回来半天）
    nonisolated static func reach(_ i: CGSize, in f: CGSize, focus: CGPoint, zoom: CGFloat) -> CGPoint {
        guard i.width > 0, i.height > 0 else { return CGPoint(x: 0.5, y: 0.5) }
        let k = max(f.width / i.width, f.height / i.height) * max(zoom, 1)
        func fit(_ v: CGFloat, _ half: CGFloat, _ len: CGFloat) -> CGFloat { let lo = half / len; return lo >= 0.5 ? 0.5 : min(max(v, lo), 1 - lo) }
        return CGPoint(x: fit(focus.x, f.width / 2, i.width * k), y: fit(focus.y, f.height / 2, i.height * k))
    }
}

/// 照片那块的取景：在这里拖着挪、两指捏着放大，首页上就显示这一块。照首页的实际大小画好再缩小，拖的距离换回首页上的
private struct PhotoAim: View {
    let image: UIImage
    let w: Int
    let h: Int
    let cell: CGFloat
    let style: String?
    @Binding var focus: CGPoint
    @Binding var zoom: CGFloat
    @GestureState private var from: CGPoint? = nil      // 这一下拖之前在哪（手势被打断会自己清掉）
    @GestureState private var fromZoom: CGFloat? = nil

    var body: some View {
        let gap: CGFloat = 14
        let full = CGSize(width: CGFloat(w) * cell + CGFloat(w - 1) * gap, height: CGFloat(h) * cell + CGFloat(h - 1) * gap)
        let k = min(280 / full.width, 220 / full.height, 1)
        let area = PhotoFace.inner(full, style)
        PhotoFace(image: image, focus: focus, zoom: zoom, style: style)
            .frame(width: full.width, height: full.height)
            .scaleEffect(k)
            .frame(width: full.width * k, height: full.height * k)
            .contentShape(.rect)
            .highPriorityGesture(DragGesture(minimumDistance: 0)
                .updating($from) { _, start, _ in if start == nil { start = focus } }
                .onChanged { v in
                    let f0 = from ?? focus
                    let r = Aimed.place(image.size, in: area, focus: f0, zoom: zoom)
                    focus = Aimed.reach(image.size, in: area, focus: CGPoint(x: f0.x - v.translation.width / k / max(r.width, 1), y: f0.y - v.translation.height / k / max(r.height, 1)), zoom: zoom)
                })
            .simultaneousGesture(MagnifyGesture()
                .updating($fromZoom) { _, start, _ in if start == nil { start = zoom } }
                .onChanged { v in
                    zoom = min(max((fromZoom ?? zoom) * v.magnification, 1), 4)
                    focus = Aimed.reach(image.size, in: area, focus: focus, zoom: zoom)
                })
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .accessibilityElement()
            .accessibilityLabel("照片取景")
            .accessibilityHint("拖动选择显示的部分，双指缩放")
            .accessibilityIdentifier("板子.取景")
    }
}

/// 小应用：它往小组件上放的那一条（没放就只有图标和名字），轻点打开
private struct SlabApp: View {
    @Environment(Home.self) private var home
    let root: Int?
    let small: Bool
    var plated = true
    @State private var note: Glance.Note?

    var body: some View {
        if let t = home.apps.first(where: { $0.root == root }) {
            Button { home.playing = t } label: {
                Group {
                    if small {
                        HStack(spacing: 10) {
                            AppGlyph(thing: t, side: 32).clipShape(.rect(cornerRadius: 8, style: .continuous))
                            Text(t.name).font(.ui(.subheadline).weight(.medium)).lineLimit(1)
                            Spacer(minLength: 0)
                            if let note { Text(note.value).font(.ui(.subheadline)).foregroundStyle(.secondary).lineLimit(1) }
                        }
                        .frame(maxHeight: .infinity)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                AppGlyph(thing: t, side: 28).clipShape(.rect(cornerRadius: 7, style: .continuous))
                                Text(t.name).font(.ui(.footnote).weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            if let note {
                                Text(note.title).font(.ui(.footnote)).foregroundStyle(.secondary).lineLimit(1)
                                Text(note.value).font(.ui(.title2).weight(.semibold)).lineLimit(2).minimumScaleFactor(0.6)
                            } else {
                                Text("打开").font(.ui(.subheadline)).foregroundStyle(.tint)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
                .padding(16)
                .modifier(Plate(on: plated))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .task { note = Board.glance.notes[String(t.root)] }
        } else {
            Text("这个小应用已删除").font(.ui(.footnote)).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity).surface(22)
        }
    }
}

/// 小组件：跟 iOS 主屏幕上那个画法一样
private struct SlabCard: View {
    let id: String?
    let w: Int
    let h: Int
    var plated = true
    @State private var card: Card?
    @State private var glance = Glance()
    @State private var outside = Outside()

    var body: some View {
        Group {
            if let card {
                CardFace(card: card, glance: glance, size: w <= 2 ? .small : h <= 2 ? .medium : .large, outside: outside)
                    .padding(14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .clipped()
            } else {
                Text("这个小组件已删除").font(.ui(.footnote)).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .modifier(Plate(on: plated))
        .task(id: id) {
            card = Board.cards.first { $0.id == id }
            glance = Board.glance
            if let card { outside = await Outside.fetch(for: card) }
        }
    }
}

/// 「添加到首页」
private struct BoardAdd: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    let hasTimeline: Bool
    let add: (Slab, Bool) -> Void      // 加哪块；加完要不要接着改
    @State private var photo: PhotosPickerItem?
    @State private var cards: [Card] = []
    @State private var media: [String] = []      // 资料库里的图片

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if !hasTimeline { row("今天的日程", "calendar") { add(Slab(kind: .timeline, w: 4, h: 2), false) } }
                    PhotosPicker(selection: $photo, matching: .images) { Label { Text("照片").foregroundStyle(.primary) } icon: { Image(systemName: "photo") } }      // 这里的标签在别的线程上画：不调本页的方法
                        .accessibilityIdentifier("板子.加照片")
                    row("便签", "note.text") { add(Slab(kind: .note, w: 2, h: 2), true) }
                    row("倒数日", "hourglass") { add(Slab(kind: .countdown, w: 2, h: 2, text: "纪念日", date: Calendar.current.date(byAdding: .day, value: 30, to: .now)), true) }
                }
                if !media.isEmpty {
                    Section("媒体") {      // 资料库里的图：点一张放上首页，跟照片一样能取景、换样式
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                            ForEach(media.prefix(24), id: \.self) { n in
                                Button {      // 复制一份归首页：原来那条对话删了，首页这张还在
                                    guard let d = home.picture(n), let mine = home.keepPicture(d) else { home.flash("未能添加图片"); return }
                                    add(Slab(kind: .photo, w: 2, h: 2, photo: mine), false)
                                } label: { MediaThumb(name: n) }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("图片")
                                    .accessibilityIdentifier("板子.加媒体")
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                if !home.apps.isEmpty {
                    Section("小应用") {
                        ForEach(home.apps) { t in
                            Button { add(Slab(kind: .app, w: 2, h: 2, app: t.root), false) } label: {
                                HStack(spacing: 12) {
                                    AppGlyph(thing: t, side: 30).clipShape(.rect(cornerRadius: 7, style: .continuous))
                                    Text(t.name).foregroundStyle(.primary)
                                    Spacer()
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if !cards.isEmpty {
                    Section("小组件") {
                        ForEach(cards) { c in row(c.name, c.bricks.first?.kind.icon ?? "square.dashed") { add(Slab(kind: .card, w: 4, h: 2, card: c.id), false) } }
                    }
                }
            }
            .navigationTitle("添加到首页").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
            .onAppear { cards = Board.cards; media = home.media() }
            .task(id: photo) {      // 跟着这一页：关掉了就不再往首页加
                guard let item = photo else { return }
                let d = try? await item.loadTransferable(type: Data.self)
                guard !Task.isCancelled else { return }
                photo = nil
                guard let d, let name = home.keepPicture(d) else { home.flash("未能添加照片"); return }
                add(Slab(kind: .photo, w: 2, h: 2, photo: name), false)
            }
        }
    }

    private func label(_ name: String, _ icon: String) -> some View {
        Label { Text(name).foregroundStyle(.primary) } icon: { Image(systemName: icon) }
    }

    private func row(_ name: String, _ icon: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { label(name, icon).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }
            .buttonStyle(.plain)
            .accessibilityIdentifier("板子.加." + name)
    }
}

/// 资料库里一张图的小方块（只解小图，几十张也不卡）
private struct MediaThumb: View {
    @Environment(Home.self) private var home
    let name: String
    @State private var image: UIImage?

    var body: some View {
        Color.primary.opacity(0.06)
            .aspectRatio(1, contentMode: .fit)
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .clipShape(.rect(cornerRadius: 8, style: .continuous))
            .contentShape(.rect)
            .task(id: name) {
                guard let u = home.pictureURL(name) else { return }
                image = await Task.detached { (try? Data(contentsOf: u)).flatMap(UIImage.init(data:))?.preparingThumbnail(of: CGSize(width: 180, height: 180)) }.value      // 读和解都不占主线程
            }
    }
}

/// 改一块：大小，和它自己的内容；也能从首页移除
private struct SlabEdit: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    let slab: Slab
    var cell: CGFloat = 72      // 首页上一格多宽：取景框照着这个比例画
    let done: (Slab?) -> Void      // nil：移除
    @State private var draft: Slab
    @State private var photo: PhotosPickerItem?
    @State private var loading = false      // 换的照片还在读：先别保存
    @State private var picture: UIImage?      // 照片那块：取景用

    init(slab: Slab, cell: CGFloat = 72, done: @escaping (Slab?) -> Void) {
        self.slab = slab
        self.cell = cell
        self.done = done
        _draft = State(initialValue: slab)
    }

    var body: some View {
        NavigationStack {
            Form {
                if draft.kind == .photo, let picture {
                    Section {
                        PhotoAim(image: picture, w: draft.w, h: draft.h, cell: cell, style: draft.style,
                                 focus: Binding { CGPoint(x: draft.fx ?? 0.5, y: draft.fy ?? 0.5) } set: { draft.fx = Double($0.x); draft.fy = Double($0.y) },
                                 zoom: Binding { CGFloat(draft.zoom ?? 1) } set: { draft.zoom = $0 <= 1.001 ? nil : Double($0) })
                    }
                    .listRowBackground(Color.clear)
                }
                Picker("大小", selection: Binding { "\(draft.w)x\(draft.h)" } set: { v in
                    if let s = Slabs.sizes.first(where: { "\($0.w)x\($0.h)" == v }) { (draft.w, draft.h) = (s.w, s.h) }
                }) {
                    ForEach(Slabs.sizes.indices, id: \.self) { i in Text(Slabs.sizes[i].name).tag("\(Slabs.sizes[i].w)x\(Slabs.sizes[i].h)") }
                }
                LabeledContent("角度") {
                    Slider(value: Binding { draft.turn ?? 0 } set: { draft.turn = Slabs.tilt($0) }, in: -Slabs.most(draft)...Slabs.most(draft), step: 1)
                        .accessibilityIdentifier("板子.角度")
                }
                switch draft.kind {
                case .note:
                    TextField("便签", text: Binding { draft.text ?? "" } set: { draft.text = $0 }, axis: .vertical)
                        .lineLimit(3...10)
                        .accessibilityIdentifier("便签内容")
                case .countdown:
                    TextField("名称", text: Binding { draft.text ?? "" } set: { draft.text = String($0.prefix(20)) })
                    DatePicker("日期", selection: Binding { draft.date ?? .now } set: { draft.date = $0 }, displayedComponents: .date)
                        .environment(\.locale, Locale(identifier: "zh_CN"))
                case .photo:
                    Picker("样式", selection: Binding { draft.style ?? "fill" } set: { draft.style = $0 == "fill" ? nil : $0 }) {
                        Text("铺满").tag("fill"); Text("白边").tag("border"); Text("拍立得").tag("polaroid")
                    }
                    PhotosPicker(selection: $photo, matching: .images) { Text("更换照片") }
                default:
                    EmptyView()
                }
                if draft.kind != .photo {
                    Toggle("卡片背景", isOn: Binding { Slabs.plated(draft) } set: { draft.plate = $0 == (draft.kind != .timeline) ? nil : $0 })
                        .accessibilityIdentifier("板子.背景")
                }
                Section {
                    Button("从首页移除", role: .destructive) { done(nil); dismiss() }
                }
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { done(draft); dismiss() }.disabled(loading).accessibilityIdentifier("板子.保存")
                }
            }
            .task(id: photo) {
                guard let item = photo else { return }
                loading = true
                defer { loading = false }
                let d = try? await item.loadTransferable(type: Data.self)
                guard !Task.isCancelled else { return }
                photo = nil
                guard let d, let name = home.keepPicture(d) else { home.flash("未能更换照片"); return }
                draft.photo = name
                draft.fx = nil; draft.fy = nil; draft.zoom = nil      // 换了照片：取景从中间重来
            }
            .task(id: draft.photo) { picture = draft.photo.flatMap { home.picture($0) }.flatMap(UIImage.init(data:)) }
        }
        .presentationDetents(draft.kind == .photo ? [.large] : [.medium, .large])
        .interactiveDismissDisabled(draft.kind == .photo)      // 在取景框里往下拖是挪照片，不是关掉这页
    }

    private var title: String {
        switch draft.kind {
        case .timeline: "今天的日程"
        case .photo: "照片"
        case .note: "便签"
        case .countdown: "倒数日"
        case .app: "小应用"
        case .card: "小组件"
        }
    }
}
