import EventKit
import SwiftUI
import PhotosUI

/// 首页的板子：时间线、照片、便签、倒数日、贴纸、小应用、小组件，一块块排在四列格子上。
/// 一块都没摆的时候首页还是原来那样（日期加今天的事）。长按日期或今天的事 →「编辑首页」开始摆
nonisolated struct Slab: Codable, Identifiable, Equatable, Sendable {
    nonisolated enum Kind: String, Codable, Sendable, CaseIterable { case timeline, photo, note, countdown, app, card, sticker }
    var id = UUID().uuidString
    var kind: Kind
    var w = 2                    // 占几格宽（2 或 4；贴纸是 1 到 4 的正方形）
    var h = 2                    // 占几格高（1、2 或 4）
    var text: String? = nil      // 便签的字、倒数日的名字、拍立得下边写的一句、贴纸的 emoji
    var date: Date? = nil        // 倒数到哪天
    var day: String? = nil       // 同一天写成 2027-01-10：换了时区还是这天
    var photo: String? = nil     // pictures/ 里的文件名
    var app: Int? = nil          // 哪个小应用（root）
    var card: String? = nil      // 哪个小组件
    var turn: Double? = nil      // 歪多少度（往左是负的）
    var x: Double? = nil         // 手账排法：左上角在第几格（可以是小数，能叠着放）
    var y: Double? = nil
    var z: Int? = nil            // 换成网格时记下的手账里第几层（网格按位置排，次序会变）；换回手账照它叠
    var plate: Bool? = nil       // 垫不垫背景（不写：今天的日程不垫，跟原来的首页一样；别的垫）
    var style: String? = nil     // 照片的样式：不写是铺满，border 白边，polaroid 拍立得，film 胶片，stamp 邮票。贴纸：edge 描白边
                                 // 便签：不写是卡片，sticky 便利贴，lined 横线，grid 方格，torn 撕边，loose 活页
    var paper: String? = nil     // 相纸、便签纸的颜色 #RRGGBB（不写按样式来）
    var tape: String? = nil      // 照片、便签上边贴一条胶带：它的颜色（不写没有）
    var fx: Double? = nil        // 照片取景：哪一点放在中间（0 到 1）
    var fy: Double? = nil
    var zoom: Double? = nil      // 照片放大多少（1 到 4）
    var ai: Bool? = nil          // AI 放上来的（home_board）：它自己拿掉、改字不用先问

    /// 编辑页开着的这会儿 AI 也改了这一块：old 是打开时的样子，now 是现在的。自己动过的照自己的，没动的照现在的
    static func merge(_ old: Slab, _ mine: Slab, _ now: Slab) -> Slab {
        func parts(_ s: Slab) -> [String: Any]? { (try? JSONEncoder().encode(s)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }
        guard old != now, let a = parts(old), let b = parts(mine), var c = parts(now) else { return mine }
        func moved(_ k: String) -> Bool { (a[k] as? NSObject) != (b[k] as? NSObject) }
        let size: Set<String> = ["w", "h"], aim: Set<String> = ["photo", "fx", "fy", "zoom"]
        for k in Set(a.keys).union(b.keys) where !size.contains(k) && !aim.contains(k) && moved(k) { c[k] = b[k] }
        if size.contains(where: moved) { for k in size { c[k] = b[k] } }      // 宽高是一套，拆开会配出没有的大小
        if aim.contains(where: moved), old.photo == now.photo || moved("photo") { for k in aim { c[k] = b[k] } }      // 取景跟着照片走：AI 换了照片，原来那张的取景用不上
        return (try? JSONSerialization.data(withJSONObject: c)).flatMap { try? JSONDecoder().decode(Slab.self, from: $0) } ?? mine
    }
}

extension Slab {
    /// 手账里横着摆在第几格：变宽了会探出右边的，收回来一点（存着的 x 不动）
    nonisolated var left: Double? { x.map { min($0, Double(4 - w)) } }
    /// 倒数到的那天，当地零点
    nonisolated var when: Date? { DayKey.date(day) ?? date }
    nonisolated mutating func aim(_ d: Date) { (date, day) = (d, DayKey.key(d)) }
}

nonisolated enum Slabs {
    static let key = "home.board"
    /// 能有的几种大小：宽 × 高（按格子数）
    static let sizes: [(w: Int, h: Int, name: String)] = [(2, 1, String(localized: "窄条")), (2, 2, String(localized: "小")), (4, 1, String(localized: "长条")), (4, 2, String(localized: "中")), (4, 4, String(localized: "大"))]
    /// 贴纸是正方形的，能做得很小
    static func sizes(_ k: Slab.Kind) -> [(w: Int, h: Int, name: String)] { k == .sticker ? [(1, 1, String(localized: "小")), (2, 2, String(localized: "中")), (3, 3, String(localized: "大")), (4, 4, String(localized: "特大"))] : sizes }

    static func load() -> [Slab] {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Slab].self, from: $0) } ?? []
    }
    /// 换回手账：照原来的叠法排，在网格里新加的放最上面
    static func stacked(_ s: [Slab]) -> [Slab] {
        s.enumerated().sorted { ($0.element.z ?? .max, $0.offset) < ($1.element.z ?? .max, $1.offset) }.map { var t = $0.element; t.z = nil; return t }
    }
    static func save(_ s: [Slab]) {
        guard !demo else { return }
        let s = s.map { var t = $0; if t.day == nil { t.day = t.date.map(DayKey.key) }; return t }      // 以前存的、刚加的：补上是哪天
        UserDefaults.standard.set(try? JSONEncoder().encode(s), forKey: key)
    }

    /// 测试截图用：摆好一板手账样子的（拍立得、白边、便签），只在这一次打开里，不存
    static let demo = CommandLine.arguments.contains("-boardDemo") || CommandLine.arguments.contains("-noteDemo") || Shop.on
    static let notes = CommandLine.arguments.contains("-noteDemo")      // 测试截图用：六种便签各一张
    static func sample(_ photo: String) -> [Slab] {
        if notes { return sampleNotes() }
        return [Slab(kind: .photo, text: String(localized: "今天也很好"), photo: photo, turn: -6, x: 0, y: 0.2, style: "polaroid", tape: "#F2D6A2"),
         Slab(kind: .photo, photo: photo, turn: 5, x: 1.95, y: 0.5, style: "stamp"),
         Slab(kind: .countdown, text: String(localized: "纪念日"), date: Calendar.current.date(byAdding: .day, value: 30, to: .now), turn: -3, x: 0.2, y: 2.5),
         Slab(kind: .note, h: 1, text: String(localized: "今天也要好好吃饭"), turn: 4, x: 1.4, y: 2.3),
         Slab(kind: .photo, h: 1, photo: photo, turn: 3, x: 2, y: 3.6, style: "film"),
         Slab(kind: .sticker, w: 1, h: 1, text: "🌙", turn: 12, x: 1.45, y: 0)]
    }

    private static func sampleNotes() -> [Slab] {
        let turns: [Double?] = [nil, -2, 1.5, -1, 1, nil], tapes: [String?] = [nil, nil, nil, "#F4B6B6", nil, "#F2D6A2"]
        var out: [Slab] = []
        for (i, s) in NoteFace.styles.enumerated() {
            var one = Slab(kind: .note, text: String(localized: "下午三点取快递\n顺路买牛奶\n晚上给妈妈打电话"))
            (one.turn, one.tape, one.style) = (turns[i], tapes[i], s.key == "card" ? nil : s.key)
            (one.x, one.y) = (Double(i % 2) * 2, Double(i / 2) * 2.1)
            out.append(one)
        }
        out.append(Slab(kind: .note, h: 1, text: String(localized: "买牛奶"), x: 0, y: 6.3, style: "loose", paper: "#2E3340"))
        out.append(Slab(kind: .note, h: 1, text: String(localized: "买牛奶"), x: 2, y: 6.3, style: "sticky", paper: "#F9C6D3"))
        return out
    }

    /// 拖出来是多大（按格子数，可以是小数）：就近挑一种
    static func nearest(_ w: Double, _ h: Double, _ k: Slab.Kind = .note) -> (w: Int, h: Int) {
        let best = sizes(k).min { a, b in hypot(Double(a.w) - w, Double(a.h) - h) < hypot(Double(b.w) - w, Double(b.h) - h) }
        return (best?.w ?? 2, best?.h ?? 2)
    }

    static func name(_ s: Slab) -> String { sizes(s.kind).first { $0.w == s.w && $0.h == s.h }?.name ?? "" }

    /// 手账排法：还没有自己位置的（自动补上的日程、早先存的）当场定下来。不定的话它的位置是按第几个算的，别的块一挪，它就跟着跳，能跳到别的卡片底下去
    static func pinned(_ all: [Slab]) -> [Slab] {
        var out = all
        let spots = place(all.map { ($0.w, $0.h) })
        for i in out.indices where (out[i].x == nil || out[i].y == nil) && spots.indices.contains(i) {
            let set = out.filter { $0.x != nil && $0.y != nil }
            func clash(_ x: Double, _ y: Double) -> Bool {
                set.contains { s in
                    let sx = s.left ?? 0, sy = s.y ?? 0
                    return x < sx + Double(s.w) && sx < x + Double(out[i].w) && y < sy + Double(s.h) && sy < y + Double(out[i].h)
                }
            }
            let x = Double(spots[i].col), y = Double(spots[i].row)
            if clash(x, y) { (out[i].x, out[i].y) = (0, set.map { ($0.y ?? 0) + Double($0.h) }.max() ?? 0) } else { (out[i].x, out[i].y) = (x, y) }      // 那儿有东西了：放到最下面，不叠上去
        }
        return out
    }

    /// 里面有自己写的、放的东西：移走就没了，要先问
    static func holds(_ s: Slab) -> Bool {
        s.kind == .photo || s.kind == .countdown || s.kind == .sticker && s.photo != nil || s.kind == .note && !(s.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty      // 抠图贴纸：那张抠出来的图删了就没了
    }

    /// 这块垫不垫背景
    static func plated(_ s: Slab) -> Bool { papered(s) || s.kind != .sticker && s.plate ?? (s.kind != .timeline) }
    /// 便签写在自己的纸上（不是卡片那种底）
    static func papered(_ s: Slab) -> Bool { s.kind == .note && s.style != nil }
    /// 上面这块盖住的地方，底下的要不要藏掉：卡片的底是半透明的，不藏字会透上来；照片、便签纸本来就不透，贴纸是镂空的，都不用藏
    static func covers(_ s: Slab) -> Bool { plated(s) && s.kind != .photo && !papered(s) }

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
            let w = min(max(w0, 1), 4), h = min(max(h0, 1), 8), before = out.count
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
            if out.count == before { out.append((0, r)) }      // 四百行都满了：放在最底下，位置跟块一一对上
        }
        return out
    }

    /// 倒数日那块写什么：还有几天 / 就是今天 / 已经过了几天
    static func countdown(_ d: Date?) -> (lead: String, number: String, unit: String) {
        let n = Board.days(to: d ?? .now)
        if n > 0 { return (String(localized: "还有"), "\(n)", String(localized: "天")) }
        if n == 0 { return (String(localized: "就是"), String(localized: "今天"), "") }
        return (String(localized: "已经过了"), "\(-n)", String(localized: "天"))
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
    @State private var stretch: (id: String, base: CGSize, was: Slab, from: CGPoint)?      // 正拖着角改大小的那块：开始时多大、原来什么样、手从哪儿按下的
    @State private var voided: CGPoint?      // 这一下拖角不算了（其实是在拧）：记着它从哪儿按下的，手抬起来才清
    @State private var opened: Slab?        // 轻点了哪块：改它
    @State private var dropped = Date.distantPast      // 上一回拖完松手是什么时候
    @State private var tossing: Slab?       // 要移除的、里面有自己写的放的东西：先问一声
    @State private var thenOpen: Slab?      // 刚加的便签、倒数日：加完接着改
    @State private var newborn: String?     // 接着改的就是刚加的那块：点「取消」就是不加了
    @AppStorage("home.board.free") private var free = false      // 手账排法
    @GestureState private var twist: (id: String, angle: Double)? = nil      // 两指正拧着的那块，拧了多少度
    @State private var twisted: (id: String, at: Date)?      // 刚才拧的是哪块、什么时候：拧完抬起来的那一指，不算「轻点」

    private var cell: CGFloat { max((width - 3 * gap) / 4, 1) }
    private func len(_ n: Int) -> CGFloat { CGFloat(n) * cell + CGFloat(n - 1) * gap }

    private func rect(_ i: Int, _ spots: [(col: Int, row: Int)]) -> CGRect {
        guard slabs.indices.contains(i), spots.indices.contains(i) else { return .zero }
        let s = slabs[i], p = spots[i]
        let x = free ? s.left ?? Double(p.col) : Double(p.col), y = free ? s.y ?? Double(p.row) : Double(p.row)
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
        let glass = paint.surface == "liquid"
        ZStack(alignment: .topLeading) {
            Color.clear.frame(height: max(bottom, 1))
            ForEach(Array(slabs.enumerated()), id: \.element.id) { i, s in
                let r = rect(i, spots)
                let up = lifted == s.id
                let turn = angle(s)
                piece(s, holes: glass ? nil : holes(i, spots), still: glass || s.kind == .timeline)      // 玻璃自己会把底下的糊掉，不用挖，也不能套遮罩（套了就不透了）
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
        .onChange(of: sizing) { _, now in
            guard !now else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(120))      // 等一下 onEnded：好好松手的它会清掉 stretch；还在就是被来电打断的，大小退回去
                if !sizing, let was = stretch, let k = slabs.firstIndex(where: { $0.id == was.id }) { withAnimation(Motion.pick(Motion.layout)) { (slabs[k].w, slabs[k].h) = (was.was.w, was.was.h) } }
                if !sizing { stretch = nil; voided = nil }
            }
        }
        .onChange(of: twist?.id) { _, now in      // 拧起来了：有一指正好压在拖大小的角上的话，那一指不算，已经变了的大小退回去
            guard now != nil, let was = stretch else { return }
            voided = was.from
            stretch = nil
            guard let k = slabs.firstIndex(where: { $0.id == was.id }), (slabs[k].w, slabs[k].h) != (was.was.w, was.was.h) || slabs[k].x != was.was.x else { return }
            withAnimation(Motion.pick(Motion.layout)) { (slabs[k].w, slabs[k].h, slabs[k].x) = (was.was.w, was.was.h, was.was.x) }
        }
        .onChange(of: arranging ? slabs.map(\.id) : [], initial: true) { if free, arranging { let now = Slabs.pinned(slabs); if now != slabs { slabs = now } } }
        .onChange(of: free) { _, on in
            let spots = Slabs.place(slabs.map { ($0.w, $0.h) })
            withAnimation(Motion.pick(Motion.layout)) {
                if on {      // 换成手账：以前在手账里摆过的回到原来的地方；没摆过的待在网格里原来的地方，不跳
                    if slabs.allSatisfy({ $0.x == nil || $0.y == nil }) {
                        for i in slabs.indices where spots.indices.contains(i) { slabs[i].x = Double(spots[i].col); slabs[i].y = Double(spots[i].row) }
                    } else { slabs = Slabs.pinned(slabs) }
                    slabs = Slabs.stacked(slabs)
                } else {      // 换回网格：照手账里从上到下、从左到右的顺序排进格子
                    for i in slabs.indices { slabs[i].z = i }
                    slabs.sort { ($0.y ?? 0, $0.x ?? 0) < ($1.y ?? 0, $1.x ?? 0) }
                }
            }
        }
        .askDelete($tossing, title: { String(localized: "从首页移除\(label($0))？") }, message: { _ in String(localized: "其中的内容也会一起删除，删除后无法恢复。") }, button: String(localized: "移除")) { drop($0) }
        .sheet(item: $opened, onDismiss: { newborn = nil }) { s in
            SlabEdit(slab: s, cell: cell, words: !arranging, fresh: newborn == s.id) { new in
                if let new, let k = slabs.firstIndex(where: { $0.id == new.id }) {
                    slabs[k] = Slab.merge(s, new, slabs[k])
                    if new != s { slabs[k].ai = nil }      // 自己改过的就是自己的了：AI 再要改、要拿掉，先问
                    if new.photo != s.photo { letGo(s.photo) }      // 换了照片：原来那张
                }
                else if new == nil { slabs.removeAll { $0.id == s.id }; letGo(s.photo) }
            }
            .modifier(Follow())
        }
        .sheet(isPresented: $adding, onDismiss: { if let t = thenOpen { thenOpen = nil; newborn = t.id; opened = t } }) {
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

    /// 这块现在的中心：正拖着的跟着手指
    private func center(_ i: Int, _ r: CGRect) -> CGPoint {
        lifted == slabs[i].id ? CGPoint(x: finger.x - grab.width * 1.03, y: finger.y - grab.height * 1.03) : CGPoint(x: r.midX, y: r.midY)
    }

    /// 压在这块上面的卡片，各挡住它哪里（换算成这块自己没转过的坐标）。没被压着回 nil
    private func holes(_ i: Int, _ spots: [(col: Int, row: Int)]) -> Path? {
        guard slabs.indices.contains(i), lifted != slabs[i].id else { return nil }      // 正拖着的在最上面
        let me = rect(i, spots), c = center(i, me), mine = CGRect(origin: .zero, size: me.size).insetBy(dx: -30, dy: -30)
        var out = Path()
        for j in slabs.indices where j != i && (j > i || lifted == slabs[j].id) && Slabs.covers(slabs[j]) {
            let r = rect(j, spots), o = center(j, r)
            let move = CGAffineTransform(rotationAngle: angle(slabs[j]) * .pi / 180)
                .concatenating(CGAffineTransform(translationX: o.x - c.x, y: o.y - c.y))
                .concatenating(CGAffineTransform(rotationAngle: -angle(slabs[i]) * .pi / 180))
                .concatenating(CGAffineTransform(translationX: me.width / 2, y: me.height / 2))
            let k: CGFloat = lifted == slabs[j].id ? 1.03 : 1, w = r.width * k, h = r.height * k      // 抬起来的放大了一点
            let p = Path(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerRadius: 22 * k, style: .continuous).applying(move)
            if p.boundingRect.intersects(mine) { out = out.union(p) }
        }
        return out.isEmpty ? nil : out
    }

    // MARK: 一块

    @ViewBuilder private func piece(_ s: Slab, holes: Path?, still: Bool) -> some View {
        let out: CGFloat = s.w == 1 ? 22 : 16      // 一格大的贴纸：减号和把手往外挪，中间才点得到、拖得动
        face(s)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(Covered(holes: holes, still: still))      // 只挖卡片本身，减号和把手照样在
            .allowsHitTesting(!arranging)
            .overlay { if arranging, !Slabs.plated(s), s.kind != .photo { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [5, 4])).padding(Slabs.plated(s) || s.kind == .sticker ? 0 : -8) } }
            .overlay {
                if arranging {
                    Color.clear.contentShape(.rect)
                        .onTapGesture { if tapped, twist == nil, twisted.map({ $0.id != s.id || Date.now.timeIntervalSince($0.at) > 0.35 }) ?? true { opened = s } }
                        .gesture(move(s))
                        .accessibilityElement().accessibilityLabel(label(s)).accessibilityAddTraits(.isButton).accessibilityHint("轻点进行编辑，按住拖动可调整位置")
                        .accessibilityIdentifier("板子." + s.kind.rawValue)
                        .accessibilityActions {      // 旁白拖不了：给几个动作
                            if free {
                                Button("上移") { nudge(s, 0, -0.5) }
                                Button("下移") { nudge(s, 0, 0.5) }
                                Button("左移") { nudge(s, -0.5, 0) }
                                Button("右移") { nudge(s, 0.5, 0) }
                            } else {
                                Button("前移") { shift(s, -1) }
                                Button("后移") { shift(s, 1) }
                            }
                        }
                }
            }
            .overlay(alignment: .topLeading) {
                if arranging {
                    // 不用 Button：它按得到的范围伸进卡片左上角里，按住那个角拖一小段再松手，系统也算点了，整块当场就没了（12-20 她的便签就是在编辑里移着移着没的）
                    Image(systemName: "minus").font(.ui(.caption).weight(.bold)).foregroundStyle(.white)
                        .frame(width: 24, height: 24).background(Color(.systemGray), in: .circle)
                        .frame(width: 44, height: 44).contentShape(.rect)
                        .onTapGesture { if tapped { toss(s) } }
                        .gesture(move(s, hold: 0.35))      // 比卡片上长一点：点得慢也算点
                    .offset(x: Slabs.plated(s) || s.kind == .sticker ? -out : -28, y: Slabs.plated(s) || s.kind == .sticker ? -out : -28)      // 没框的字顶着角：减号往外挪，别压着字
                    .accessibilityElement().accessibilityLabel(String(localized: "从首页移除\(label(s))")).accessibilityAddTraits(.isButton)
                    .accessibilityAction { toss(s) }
                    .accessibilityIdentifier("板子.移除")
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
                        .offset(x: out - 16, y: out - 16)
                        .accessibilityElement().accessibilityLabel(String(localized: "调整大小，当前为\(Slabs.name(s))"))
                        .accessibilityIdentifier("板子.大小." + s.kind.rawValue)
                        .transition(.opacity)
                }
            }
            .simultaneousGesture(rotate(s), isEnabled: arranging)      // 挂在整块上，连右下角的把手也算：一指压在把手上时也数得到两指，知道是在拧，不是在拖大小
            .modifier(SlabMenu(on: !arranging, arrange: { withAnimation(Motion.pick(Motion.layout)) { arranging = true } }, remove: { toss(s) }))
    }

    /// 真的是点了一下。拖了一小段松手时系统也会算成点（四十来点以内都算），那一下不理（测试里抓到的：挪是挪了，还弹出来问要不要移除）
    private var tapped: Bool { lifted == nil && Date.now.timeIntervalSince(dropped) > 0.35 }

    /// 移除一块。便签、照片、倒数日里是自己写的、放的东西，移走就没了：先问
    private func toss(_ s: Slab) { if Slabs.holds(s) { tossing = s } else { drop(s) } }
    private func drop(_ s: Slab) {
        withAnimation(Motion.pick(Motion.layout)) { slabs.removeAll { $0.id == s.id } }
        letGo(s.photo)
    }
    /// 这张图首页上没有别的块在用了：文件也删掉（以前一直留在手机里占地方）
    private func letGo(_ name: String?) { if let name, !slabs.contains(where: { $0.photo == name }) { home.dropPicture(name) } }

    private func label(_ s: Slab) -> String {
        switch s.kind {
        case .timeline: String(localized: "今天")
        case .photo: String(localized: "照片")
        case .note: String(localized: "便签")
        case .countdown: String(localized: "倒数日")
        case .sticker: String(localized: "贴纸")
        case .app: home.apps.first { $0.root == s.app }?.name ?? String(localized: "小应用")
        case .card: Board.cards.first { $0.id == s.card }?.name ?? String(localized: "小组件")
        }
    }

    /// 按住一下再拖：跟着手指走，压在哪块上就描一圈，松手跟它换位置（拖的时候不动别的块，不会来回跳）。
    /// 直接划是滚动，轻点是改内容
    private func move(_ s: Slab, hold: Double = 0.2) -> some Gesture {
        LongPressGesture(minimumDuration: hold)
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
                    dropped = .now
                    withAnimation(Motion.pick(Motion.layout)) { lifted = nil }
                    target = nil
                }
                guard case .second(true, let d?) = v else { return }
                let spots = Slabs.place(slabs.map { ($0.w, $0.h) })
                if free, let i = slabs.firstIndex(where: { $0.id == s.id }) {      // 手账：放在松手的地方，压在最上面
                    var t = slabs[i]
                    let left = d.location.x - grab.width * 1.03 - len(t.w) / 2, top = d.location.y - grab.height * 1.03 - len(t.h) / 2
                    t.x = min(max(Double(left / (cell + gap)), 0), Double(4 - t.w))
                    let low = slabs.filter { $0.id != s.id }.map { ($0.y ?? 0) + Double($0.h) }.max() ?? 0
                    t.y = min(max(Double(top / (cell + gap)), 0), max(low + 2, 8))      // 别甩到老远的底下去，看着像没了
                    withAnimation(Motion.pick(Motion.layout)) { slabs.remove(at: i); slabs.append(t) }
                    return
                }
                guard let i = slabs.firstIndex(where: { $0.id == s.id }), let j = slabs.indices.first(where: { $0 != i && rect($0, spots).contains(d.location) }) else { return }
                withAnimation(Motion.pick(Motion.layout)) { slabs.move(fromOffsets: [i], toOffset: j > i ? j + 1 : j) }
            }
    }

    /// 不用拖也能挪：网格里跟前一块、后一块换
    private func shift(_ s: Slab, _ by: Int) {
        guard let i = slabs.firstIndex(where: { $0.id == s.id }), slabs.indices.contains(i + by) else { return }
        withAnimation(Motion.pick(Motion.layout)) { slabs.swapAt(i, i + by) }
    }
    /// 手账里一次挪半格
    private func nudge(_ s: Slab, _ x: Double, _ y: Double) {
        guard let i = slabs.firstIndex(where: { $0.id == s.id }) else { return }
        withAnimation(Motion.pick(Motion.layout)) {
            slabs[i].x = min(max((slabs[i].left ?? 0) + x, 0), Double(4 - slabs[i].w))
            slabs[i].y = max((slabs[i].y ?? 0) + y, 0)
        }
    }

    /// 拖右下角：拉大、推小，按格子就近换成一种大小
    private func resize(_ s: Slab) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("board"))
            .updating($sizing) { _, state, _ in state = true }
            .onChanged { v in
                if twist != nil { voided = v.startLocation }      // 正拧着，这一指是拧的那两指之一
                guard voided != v.startLocation else { return }
                if stretch?.id != s.id { stretch = (s.id, CGSize(width: len(s.w), height: len(s.h)), s, v.startLocation) }
                guard let base = stretch?.base, let k = slabs.firstIndex(where: { $0.id == s.id }) else { return }
                let n = Slabs.nearest((base.width + v.translation.width + gap) / (cell + gap), (base.height + v.translation.height + gap) / (cell + gap), s.kind)
                guard n.w != slabs[k].w || n.h != slabs[k].h else { return }
                withAnimation(Motion.pick(Motion.layout)) { (slabs[k].w, slabs[k].h) = (n.w, n.h) }      // 横的位置不改，画的时候收住（left）：缩回去还在原来的地方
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
        RotateGesture(minimumAngleDelta: .zero)      // 两指一动就算，别等拧出角度：那一会儿大小已经被拖变了
            .updating($twist) { v, state, _ in state = (id: s.id, angle: v.rotation.degrees) }
            .onChanged { _ in twisted = (s.id, Date.now) }
            .onEnded { v in
                twisted = (s.id, Date.now)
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
            .padding(plated ? (s.h > 1 ? 16 : 12) : 0)
            .frame(maxHeight: s.h > 1 ? nil : .infinity)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipShape(Rectangle().inset(by: plated ? 0 : -24))      // 没垫背景时：「允许访问」那颗玻璃按钮的影子别被切出一条直边
            .modifier(Plate(on: plated))
        case .photo:
            SlabPhoto(slab: s)
        case .sticker:
            SlabSticker(slab: s)
        case .note:
            NoteFace(slab: s).contentShape(.rect).onTapGesture { opened = s }
        case .countdown:
            let c = Slabs.countdown(s.when)
            Group {
                if s.h <= 1 {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(s.text ?? String(localized: "倒数日")).font(.ui(.subheadline)).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(c.number).font(.ui(.title2).weight(.semibold)).monospacedDigit()
                        Text(c.unit).font(.ui(.footnote)).foregroundStyle(.secondary)
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.text ?? String(localized: "倒数日")).font(.ui(.subheadline)).foregroundStyle(.secondary).lineLimit(2)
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
            SlabApp(root: s.app, small: s.h <= 1, plated: Slabs.plated(s), beat: Int(Date.now.timeIntervalSince1970 / 60))
        case .card:
            SlabCard(id: s.card, w: s.w, h: s.h, plated: Slabs.plated(s), beat: Int(Date.now.timeIntervalSince1970 / 60))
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
                Divider()
                Button("从首页移除", systemImage: "minus.circle", role: .destructive, action: remove)
            }
        } else {
            content
        }
    }
}

/// 右下角那道弧：拖它改大小
nonisolated private struct Corner: Shape {      // 系统会在别的线程上画：Xcode 27 不许它跟着主线程
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.maxX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))
        return p
    }
}

/// 被上面的卡片盖住的地方挖掉
private struct Covered: ViewModifier {
    let holes: Path?
    let still: Bool      // 没被盖住时不套遮罩：日程那块里有玻璃按钮，套了遮罩就不透了
    func body(content: Content) -> some View {
        if still, holes == nil { content } else { content.mask { Rest(holes: holes).padding(-Rest.room) } }
    }
    private nonisolated struct Rest: Shape {
        static let room: CGFloat = 90      // 减号、影子、灯的光晕都在块外面：遮罩放大一圈，不把它们切掉
        let holes: Path?
        func path(in r: CGRect) -> Path {
            let all = Path(r)
            guard let holes else { return all }
            let cut = holes.applying(CGAffineTransform(translationX: Rest.room, y: Rest.room)), left = all.subtracting(cut)
            return left.isEmpty && !cut.boundingRect.contains(r) ? all : left      // 算不出来时系统会回一个空的：整块就不见了。宁可不挖
        }
    }
}

/// 垫不垫背景
struct Plate: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View { if on { content.surface(22) } else { content } }
}

/// 小应用：它往小组件上放的那一条（没放就只有图标和名字），轻点打开
private struct SlabApp: View {
    @Environment(Home.self) private var home
    let root: Int?
    let small: Bool
    var plated = true
    var beat = 0      // 第几分钟：首页一直开着时每分钟重画一次，过了零点那一条要换
    @State private var kept: Glance.Note?

    var body: some View {
        let note = kept?.shown()
        if let t = home.apps.first(where: { $0.root == root }) {
            Button { home.play(t) } label: {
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
            .task { kept = Board.glance.notes[String(t.root)] }
            .onReceive(NotificationCenter.default.publisher(for: Board.changed)) { _ in kept = Board.glance.notes[String(t.root)] }      // 从这里打开应用、关掉回来，这块没消失过：那一条换了要跟着换
        } else {
            Text("此小应用已删除").font(.ui(.footnote)).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity).surface(22)
        }
    }
}

/// 小组件：跟 iOS 主屏幕上那个画法一样
private struct SlabCard: View {
    let id: String?
    let w: Int
    let h: Int
    var plated = true
    var beat = 0      // 第几分钟（见 SlabApp）；天气、日程跟桌面上一样半小时换一次
    @State private var card: Card?
    @State private var glance = Glance()
    @State private var outside = Outside()
    @State private var round = 0      // 换过积木、日历变过：天气和日程重新取

    var body: some View {
        Group {
            if let card {
                CardFace(card: card.groundless, glance: glance, size: w <= 2 ? .small : h <= 2 ? .medium : .large, outside: outside, inApp: true)
                    .padding(14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .clipped()
            } else {
                Text("此小组件已删除").font(.ui(.footnote)).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .modifier(Plate(on: plated))
        .task(id: "\(id ?? "") \(beat / 30) \(round)") {
            card = Board.cards.first { $0.id == id }
            glance = Board.glance
            if let card {
                let got = await Outside.fetch(for: card)
                if !Task.isCancelled { outside = got }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Board.changed)) { _ in
            glance = Board.glance
            let new = Board.cards.first { $0.id == id }
            if new != card { card = new; round += 1 }
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in round += 1 }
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
    @State private var cut: PhotosPickerItem?      // 要抠图的照片
    @State private var cutting: CutImage?
    @State private var asking = false
    @State private var mark = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if !hasTimeline { row("今天的日程", "calendar") { add(Slab(kind: .timeline, w: 4, h: 2), false) } }
                    PhotosPicker(selection: $photo, matching: .images) { Label { Text("照片").foregroundStyle(.primary) } icon: { Image(systemName: "photo") } }      // 这里的标签在别的线程上画：不调本页的方法
                        .accessibilityIdentifier("板子.加照片")
                    row("便签", "note.text") { add(Slab(kind: .note, w: 2, h: 2), true) }
                    Menu {
                        Button("Emoji", systemImage: "face.smiling") { asking = true }
                        PhotosPicker(selection: $cut, matching: .images) { Label("从照片抠图", systemImage: "scissors") }
                    } label: { label("贴纸", "face.dashed").frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("板子.加.贴纸")
                    row("倒数日", "hourglass") { add(Slab(kind: .countdown, w: 2, h: 2, text: String(localized: "纪念日"), date: Calendar.current.date(byAdding: .day, value: 30, to: .now)), true) }
                }
                if !media.isEmpty {
                    Section(header: Text("媒体").head()) {      // 资料库里的图：点一张放上首页，跟照片一样能取景、换样式
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                            ForEach(media.prefix(24), id: \.self) { n in
                                Button {      // 复制一份归首页：原来那条对话删了，首页这张还在
                                    guard let d = home.picture(n), let mine = home.keepPicture(d) else { home.flash(String(localized: "未能添加图片")); return }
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
                    Section(header: Text("小应用").head()) {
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
                    Section(header: Text("小组件").head()) {
                        ForEach(cards) { c in row(c.name, c.bricks.first?.kind.icon ?? "square.dashed") { add(Slab(kind: .card, w: 4, h: 2, card: c.id), false) } }
                    }
                }
            }
            .navigationTitle("添加到首页").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
            .onAppear { cards = Board.cards; media = home.media() }
            .task { await home.findMedia(); media = home.media() }
            .task(id: photo) {      // 跟着这一页：关掉了就不再往首页加
                guard let item = photo else { return }
                let d = try? await item.loadTransferable(type: Data.self)
                guard !Task.isCancelled else { return }
                photo = nil
                guard let d, let name = home.keepPicture(d) else { home.flash(String(localized: "未能添加照片")); return }
                add(Slab(kind: .photo, w: 2, h: 2, photo: name), false)
            }
            .task(id: cut) {
                guard let item = cut else { return }
                let d = try? await item.loadTransferable(type: Data.self)
                guard !Task.isCancelled else { return }
                cut = nil
                guard let d, let img = await Task.detached(operation: { Home.shrink(d) }).value else { home.flash(String(localized: "未能打开照片")); return }
                cutting = CutImage(image: img)
            }
            .sheet(item: $cutting) { c in
                CutoutSheet(image: c.image) { png in
                    guard let n = home.keepCutout(png) else { home.flash(String(localized: "未能添加贴纸")); return }
                    add(Slab(kind: .sticker, w: 2, h: 2, photo: n), false)
                }
            }
            .alert("添加 Emoji", isPresented: $asking) {
                TextField("例如 🌙", text: $mark)
                Button("添加") {
                    let m = String(mark.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1))
                    mark = ""
                    if !m.isEmpty { add(Slab(kind: .sticker, w: 1, h: 1, text: m), false) }
                }
                Button("取消", role: .cancel) { mark = "" }
            }
        }
    }

    private func label(_ name: String, _ icon: String) -> some View {
        Label { Text(String(localized: String.LocalizationValue(name))).foregroundStyle(.primary) } icon: { Image(systemName: icon) }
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
    var words = false      // 平常点开的：只改内容。大小、角度、背景、移除在「编辑首页」里
    var fresh = false      // 刚加上的：点「取消」就是不加了
    let done: (Slab?) -> Void      // nil：移除
    @FocusState private var typing: Bool
    @State private var draft: Slab
    @State private var photo: PhotosPickerItem?
    @State private var loading = false      // 换的照片还在读：先别保存
    @State private var picture: UIImage?      // 照片那块：取景用
    @State private var tossing: Slab?

    init(slab: Slab, cell: CGFloat = 72, words: Bool = false, fresh: Bool = false, done: @escaping (Slab?) -> Void) {
        self.slab = slab
        self.fresh = fresh
        self.cell = cell
        self.words = words
        self.done = done
        _draft = State(initialValue: slab)
    }

    var body: some View {
        NavigationStack {
            Form {
                if draft.kind == .photo, let picture {
                    Section { PhotoAim(image: picture, slab: $draft, cell: cell) }.listRowBackground(Color.clear)
                }
                content
                if !words {
                    Section {
                        Picker("大小", selection: Binding { "\(draft.w)x\(draft.h)" } set: { v in
                            if let s = Slabs.sizes(draft.kind).first(where: { "\($0.w)x\($0.h)" == v }) { (draft.w, draft.h) = (s.w, s.h) }
                        }) {
                            ForEach(Slabs.sizes(draft.kind), id: \.name) { z in Text(z.name).tag("\(z.w)x\(z.h)") }
                        }
                        LabeledContent("角度") {
                            Slider(value: Binding { draft.turn ?? 0 } set: { draft.turn = Slabs.tilt($0) }, in: -Slabs.most(draft)...Slabs.most(draft), step: 1)
                                .accessibilityIdentifier("板子.角度")
                        }
                        if draft.kind != .photo, draft.kind != .sticker, !Slabs.papered(draft) {
                            Toggle("卡片背景", isOn: Binding { Slabs.plated(draft) } set: { draft.plate = $0 == (draft.kind != .timeline) ? nil : $0 })
                                .accessibilityIdentifier("板子.背景")
                        }
                    }
                    Section {
                        Button("从首页移除", role: .destructive) { if Slabs.holds(slab) || Slabs.holds(draft) { tossing = slab } else { done(nil); dismiss() } }
                            .askDelete($tossing, title: { _ in String(localized: "从首页移除此内容？") }, message: { _ in String(localized: "其中的内容也会一起删除，删除后无法恢复。") }, button: String(localized: "移除")) { _ in done(nil); dismiss() }
                    }
                }
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { if let p = draft.photo, p != slab.photo { home.dropPicture(p) }; if fresh { done(nil) }; dismiss() } }      // 换了照片又不要了：新挑的那张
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
                guard let d, let name = home.keepPicture(d) else { home.flash(String(localized: "未能更换照片")); return }
                if let old = draft.photo, old != slab.photo { home.dropPicture(old) }      // 这一页里先换过一张的：那张也用不上了
                draft.photo = name
                draft.fx = nil; draft.fy = nil; draft.zoom = nil      // 换了照片：取景从中间重来
            }
            .task(id: draft.photo) { picture = draft.photo.flatMap { home.picture($0) }.flatMap(UIImage.init(data:)) }
        }
        .presentationDetents(draft.kind == .photo ? [.large] : [.medium, .large])
        .interactiveDismissDisabled(fresh || draft.kind == .photo || draft != slab)      // 在取景框里往下拖是挪照片，不是关掉这页；改过了往下拉不关，点「完成」或「取消」，不悄悄丢掉
    }

    /// 上边贴不贴胶带、什么颜色（照片和便签都有）
    @ViewBuilder private var tape: some View {
        Toggle("胶带", isOn: Binding { draft.tape != nil } set: { draft.tape = $0 ? "#F2D6A2" : nil })
            .accessibilityIdentifier("相片.胶带")
        if let t = draft.tape {
            ColorPicker("胶带颜色", selection: Binding { (RGB(t) ?? .white).color } set: { draft.tape = AppGlyph.hex($0) }, supportsOpacity: false)
        }
    }

    /// 这块自己的内容
    @ViewBuilder private var content: some View {
        switch draft.kind {
        case .note:
            Section {
                TextField("便签", text: Binding { draft.text ?? "" } set: { draft.text = $0 }, axis: .vertical)
                    .lineLimit(3...10)
                    .focused($typing)
                    .accessibilityIdentifier("便签内容")
            }
            .onAppear { if words { typing = true } }      // 平常点开就是要写字：键盘直接上来
            if !words {
                Section(header: Text("样式").head()) {
                    NoteStyles(slab: $draft)
                    if draft.style != nil {
                        ColorPicker("纸张颜色", selection: Binding { NoteFace.sheet(draft).color } set: { draft.paper = AppGlyph.hex($0) }, supportsOpacity: false)
                    }
                    tape
                }
            }
        case .countdown:
            Section {
                TextField("名称", text: Binding { draft.text ?? "" } set: { draft.text = String($0.prefix(20)) })
                DatePicker("日期", selection: Binding { draft.when ?? .now } set: { draft.aim($0) }, displayedComponents: .date)
                    .environment(\.locale, .shown)
            }
        case .photo:
            Section(header: Text("样式").head()) {
                if let picture { PhotoStyles(image: picture, slab: $draft) }
                if draft.style == "polaroid" {
                    TextField("输入文字", text: Binding { draft.text ?? "" } set: { draft.text = $0.isEmpty ? nil : String($0.prefix(20)) })
                        .accessibilityIdentifier("相片.写一句")
                }
                if draft.style != nil {
                    ColorPicker("相纸颜色", selection: Binding { PhotoFace.sheet(draft).color } set: { draft.paper = AppGlyph.hex($0) }, supportsOpacity: false)
                }
                tape
            }
            Section { PhotosPicker(selection: $photo, matching: .images) { Text("更换照片") } }
        case .sticker:
            if draft.photo != nil {
                Section { Toggle("白边", isOn: Binding { draft.style == "edge" } set: { draft.style = $0 ? "edge" : nil }) }
            }
        default:
            EmptyView()
        }
    }

    private var title: String {
        switch draft.kind {
        case .timeline: String(localized: "今天的日程")
        case .photo: String(localized: "照片")
        case .note: String(localized: "便签")
        case .countdown: String(localized: "倒数日")
        case .sticker: String(localized: "贴纸")
        case .app: String(localized: "小应用")
        case .card: String(localized: "小组件")
        }
    }
}
