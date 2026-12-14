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
}

nonisolated enum Slabs {
    static let key = "home.board"
    /// 能有的几种大小：宽 × 高（按格子数）
    static let sizes: [(w: Int, h: Int, name: String)] = [(2, 1, "窄条"), (2, 2, "小"), (4, 1, "长条"), (4, 2, "中"), (4, 4, "大")]

    static func load() -> [Slab] {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Slab].self, from: $0) } ?? []
    }
    static func save(_ s: [Slab]) { UserDefaults.standard.set(try? JSONEncoder().encode(s), forKey: key) }

    /// 拖出来是多大（按格子数，可以是小数）：就近挑一种
    static func nearest(_ w: Double, _ h: Double) -> (w: Int, h: Int) {
        let best = sizes.min { a, b in hypot(Double(a.w) - w, Double(a.h) - h) < hypot(Double(b.w) - w, Double(b.h) - h) }
        return (best?.w ?? 2, best?.h ?? 2)
    }

    static func name(_ s: Slab) -> String { sizes.first { $0.w == s.w && $0.h == s.h }?.name ?? "" }

    /// 歪的角度：左右最多 20 度，离摆正不到 2 度就吸回摆正
    static func tilt(_ d: Double) -> Double? {
        let t = min(max(d, -20), 20)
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
        let bottom = (slabs.indices.map { rect($0, spots).maxY }.max() ?? 0) + (slabs.contains { $0.turn != nil } ? 16 : 0)      // 歪着的角会探出来一点
        ZStack(alignment: .topLeading) {
            Color.clear.frame(height: max(bottom, 1))
            ForEach(Array(slabs.enumerated()), id: \.element.id) { i, s in
                let r = rect(i, spots)
                let up = lifted == s.id
                let turn = twist?.id == s.id ? Slabs.tilt((s.turn ?? 0) + (twist?.angle ?? 0)) ?? 0 : s.turn ?? 0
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
            SlabEdit(slab: s) { new in
                if let new, let k = slabs.firstIndex(where: { $0.id == new.id }) { slabs[k] = new }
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
            .allowsHitTesting(!arranging)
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

    /// 两指一拧：歪过去（离摆正很近就吸回摆正）
    private func rotate(_ s: Slab) -> some Gesture {
        RotateGesture()
            .updating($twist) { v, state, _ in state = (id: s.id, angle: v.rotation.degrees) }
            .onEnded { v in
                guard let k = slabs.firstIndex(where: { $0.id == s.id }) else { return }
                slabs[k].turn = Slabs.tilt((slabs[k].turn ?? 0) + v.rotation.degrees)
            }
    }

    // MARK: 每种块长什么样

    @ViewBuilder private func face(_ s: Slab) -> some View {
        switch s.kind {
        case .timeline:
            VStack(alignment: .leading, spacing: 12) {
                if s.h > 1 { Text("今天").font(.ui(.footnote).weight(.semibold)).foregroundStyle(.secondary) }      // 缩成一行：只放事，不放标题
                timeline(s.h <= 1 ? 1 : s.h == 2 ? 3 : 8)
            }
            .padding(s.h > 1 ? 16 : 12)
            .frame(maxHeight: s.h > 1 ? nil : .infinity)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
            .surface(22)
        case .photo:
            SlabPhoto(name: s.photo)
        case .note:
            Group {
                if let t = s.text, !t.isEmpty { Text(t).font(.ui(.body)) } else { Text("便签").font(.ui(.body)).foregroundStyle(.tertiary) }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
            .surface(22)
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
            .surface(22)
            .onTapGesture { opened = s }
            .accessibilityElement(children: .combine)
        case .app:
            SlabApp(root: s.app, small: s.h <= 1)
        case .card:
            SlabCard(id: s.card, w: s.w, h: s.h)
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

private struct SlabPhoto: View {
    @Environment(Home.self) private var home
    let name: String?
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image { Filled(image: image) } else { Image(systemName: "photo").font(.ui(.title2)).foregroundStyle(.tertiary).frame(maxWidth: .infinity, maxHeight: .infinity).surface(22) }
        }
        .clipShape(.rect(cornerRadius: 22, style: .continuous))
        .accessibilityLabel("照片")
        .task(id: name) { image = name.flatMap { home.picture($0) }.flatMap(UIImage.init(data:)) }
    }
}

/// 小应用：它往小组件上放的那一条（没放就只有图标和名字），轻点打开
private struct SlabApp: View {
    @Environment(Home.self) private var home
    let root: Int?
    let small: Bool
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
                .surface(22)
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
        .surface(22)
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
            .onAppear { cards = Board.cards }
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

/// 改一块：大小，和它自己的内容；也能从首页移除
private struct SlabEdit: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    let slab: Slab
    let done: (Slab?) -> Void      // nil：移除
    @State private var draft: Slab
    @State private var photo: PhotosPickerItem?
    @State private var loading = false      // 换的照片还在读：先别保存

    init(slab: Slab, done: @escaping (Slab?) -> Void) {
        self.slab = slab
        self.done = done
        _draft = State(initialValue: slab)
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("大小", selection: Binding { "\(draft.w)x\(draft.h)" } set: { v in
                    if let s = Slabs.sizes.first(where: { "\($0.w)x\($0.h)" == v }) { (draft.w, draft.h) = (s.w, s.h) }
                }) {
                    ForEach(Slabs.sizes.indices, id: \.self) { i in Text(Slabs.sizes[i].name).tag("\(Slabs.sizes[i].w)x\(Slabs.sizes[i].h)") }
                }
                LabeledContent("角度") {
                    Slider(value: Binding { draft.turn ?? 0 } set: { draft.turn = Slabs.tilt($0) }, in: -20...20, step: 1)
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
                    PhotosPicker(selection: $photo, matching: .images) { Text("更换照片") }
                default:
                    EmptyView()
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
            }
        }
        .presentationDetents([.medium, .large])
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
