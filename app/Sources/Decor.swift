import SwiftUI
import PhotosUI
import Vision
import CoreImage

/// 贴在聊天背景上的小东西：emoji、苹果的符号、一句话，或者从照片里抠出来的
nonisolated struct Sticker: Codable, Equatable, Hashable, Sendable {
    var mark: String       // 「🌙」这种 emoji；sf:star.fill 是苹果符号；pic:文件名 是抠出来的图；txt:一句话 是文字
    var x: Double          // 0 到 1，从左到右
    var y: Double          // 0 到 1，从上到下
    var size: Int          // 24 到 160
    var turn: Int = 0      // 歪一点：-45 到 45 度
    var border: Bool? = nil      // 白边（像真贴纸）
    var shadow: Bool? = nil      // 底下一点影子
    var color: String? = nil     // 文字贴纸的颜色 #RRGGBB，不写跟字色
    var font: String? = nil      // 文字贴纸的字体：plain、round、serif、mono

    var text: String? { mark.hasPrefix("txt:") ? String(mark.dropFirst(4)) : nil }

    init(mark: String, x: Double, y: Double, size: Int, turn: Int = 0) {
        (self.mark, self.x, self.y, self.size, self.turn) = (mark, min(max(x, 0), 1), min(max(y, 0), 1), min(max(size, 24), 160), min(max(turn, -180), 180))
    }

    /// AI 写来的，认得的留下
    init?(_ d: [String: Any]) {
        guard let m = (d["mark"] as? String)?.trimmingCharacters(in: .whitespaces), !m.isEmpty, m.count <= 60, !m.hasPrefix("pic:") else { return nil }
        func num(_ k: String, _ v: Double) -> Double {      // 写得再离谱（无穷大、1e30）也先收进 ±10000，转整数不崩
            let n = (d[k] as? NSNumber)?.doubleValue ?? (d[k] as? String).flatMap(Double.init) ?? v
            return n.isFinite ? min(max(n, -10_000), 10_000) : v
        }
        self.init(mark: m, x: num("x", 0.85), y: num("y", 0.15), size: Int(num("size", 56)), turn: Int(num("turn", 0)))
        border = (d["border"] as? Bool).flatMap { $0 ? true : nil }
        shadow = (d["shadow"] as? Bool).flatMap { $0 ? true : nil }
        color = (d["color"] as? String).flatMap { RGB($0) == nil ? nil : $0 }
        font = (d["font"] as? String).flatMap { ["plain", "round", "serif", "mono"].contains($0) ? $0 : nil }
    }

    var design: Font.Design { switch font { case "round": .rounded; case "serif": .serif; case "mono": .monospaced; default: .default } }
}

/// 气泡上的花纹
enum Pattern: String, CaseIterable {
    case plain, dots, stripes, grid, paper, hearts, stars
    var title: String { ["plain": String(localized: "纯色"), "dots": String(localized: "圆点"), "stripes": String(localized: "条纹"), "grid": String(localized: "格子"), "paper": String(localized: "纸纹"), "hearts": String(localized: "心形"), "stars": String(localized: "星星")][rawValue] ?? rawValue }
}

/// 气泡的底：颜色上叠一层花纹（花纹用字的颜色、很淡，不挡字）
struct BubbleFill: View {
    @Environment(\.paint) private var paint
    let color: Color
    let ink: Color
    let pattern: String?
    let corner: Double
    var style = "solid"      // 哪一种材质，见 styles
    var alpha = 1.0
    var who = 0              // 0 你的、1 AI 的：霓虹「按种类」时各一个颜色，尾巴朝自己那边

    /// 气泡的材质。霓虹、浮雕也能单独给气泡用，不用整个面板跟着变
    nonisolated static let styles: [(key: String, name: String)] = [
        ("solid", String(localized: "实色")), ("gradient", String(localized: "渐变")), ("material", String(localized: "磨砂")), ("glass", String(localized: "玻璃")),
        ("outline", String(localized: "描边")), ("shadow", String(localized: "投影")), ("raised", String(localized: "浮雕")), ("neon", String(localized: "霓虹")),
        ("tail", String(localized: "尾巴")), ("note", String(localized: "便签")),
    ]

    /// 后面透得上来的几种：字滚到顶栏底下时不用淡掉
    nonisolated static func through(_ style: String) -> Bool { ["material", "glass", "outline"].contains(style) }

    /// 不透明度拉满时染多重：实底的就是它自己；磨砂以前染四成，照片上看着跟实色一样（12-19）
    nonisolated static func veil(_ style: String, _ kind: String = "standard") -> Double {
        switch style {
        case "material": kind == "thin" ? 0.05 : kind == "thick" ? 0.25 : 0.16
        case "glass": kind == "clear" ? 0.15 : kind == "tinted" ? 0.75 : 0.4
        case "outline": 0.35
        default: 1
        }
    }

    /// 渐变的两头：自己挑了另一头就从气泡的颜色到那个颜色；没挑，从浅一点到带一点按钮的颜色
    /// 两头差得太远、黑字白字都有一头看不清的：往气泡自己的颜色收一收
    /// over、by：半透明的时候，底下的颜色会透上来，按透出来的样子量
    nonisolated static func ends(_ c: RGB, _ tip: RGB, own: Bool = false, over: [RGB] = [], by: Double = 1) -> [RGB] {
        for k in [1, 0.75, 0.5, 0.25] {
            let two = own ? [c, c.mix(tip, k)] : [c.mix(.white, 0.3 * k), c.mix(tip, 0.28 * k)]
            let seen = over.isEmpty ? two : two.flatMap { t in over.map { $0.mix(t, by) } }
            if [RGB.white, .black].contains(where: { ink in seen.allSatisfy { ink.contrast($0) >= 4.5 } }) { return two }
        }
        return [c, c]
    }

    /// 外面亮不亮灯、鼓不鼓起来：只看气泡自己选的，不跟着卡片的材质（12-20 她说的：跟着走的话，气泡里挑的就没意义了）
    private var lamp: String { ["neon", "raised"].contains(style) ? style : "native" }
    private var kind: String { paint.bubbleKind }
    private var round: Double { style == "note" ? min(corner, 5) : corner }
    /// 尾巴朝哪边：你的朝右；排成左对齐、或者是 AI 的，朝左
    private var rightward: Bool { who == 0 && !paint.left }

    @ViewBuilder private var base: some View {
        let shape = RoundedRectangle(cornerRadius: round)
        switch lamp {
        case "neon": plain(shape).overlay { NeonFill(shape: shape, dense: false, ring: true).environment(\.neonSlot, who).environment(\.neonKind, who).environment(\.paint, paint.bubbleLit) }      // 灯也是气泡自己的一套
        case "raised":
            plain(shape)
                .overlay { shape.stroke(LinearGradient(colors: [.white.opacity(paint.dark ? 0.25 : 0.95), .clear, .black.opacity(paint.dark ? 0.5 : 0.14)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.2) }
                .modifier(Embossed())
        default: plain(shape)
        }
    }

    @ViewBuilder private func plain(_ shape: RoundedRectangle) -> some View {
        switch style {
        case "material":      // 磨砂：后面糊开、看得出颜色，只薄薄染一层；边上一圈细亮线，像磨砂玻璃的边
            shape.fill(kind == "thick" ? Material.regular : .ultraThin)
                .overlay { shape.fill(color.opacity(BubbleFill.veil(style, kind) * alpha)) }
                .overlay { shape.strokeBorder(.white.opacity(paint.dark ? 0.16 : 0.55), lineWidth: 0.8) }
        case "glass": Color.clear.glassEffect((kind == "clear" ? Glass.clear : .regular).tint(color.opacity(BubbleFill.veil(style, kind) * alpha)), in: .rect(cornerRadius: round))
        case "outline": shape.fill(color.opacity(BubbleFill.veil(style) * alpha)).overlay { shape.strokeBorder(ink.opacity(0.8), lineWidth: 1.3) }
        case "gradient":
            let two = (RGB(color).map { BubbleFill.ends($0, paint.bubbleTip, own: paint.bubbleTip != paint.accent, over: paint.behind, by: paint.alpha * BubbleFill.veil("gradient", paint.bubbleKind)) } ?? []).map(\.color)
            shape.fill(LinearGradient(colors: two.isEmpty ? [color, color] : two, startPoint: .topLeading, endPoint: .bottomTrailing)).opacity(alpha)
        case "shadow": shape.fill(color.opacity(alpha)).shadow(color: .black.opacity(paint.dark ? 0.5 : 0.2), radius: 7, x: 0, y: 4)
        case "tail": Tailed(corner: round, right: rightward).fill(color.opacity(alpha))
        case "note":      // 便签：右下角折起来一点，歪一点点；只歪底下这张纸，字还是正的
            let fold = 13.0
            Folded(fold: fold).fill(color.opacity(alpha))
                .overlay(alignment: .bottomTrailing) { Flap().fill(ink.opacity(0.16)).frame(width: fold, height: fold) }
                .shadow(color: .black.opacity(paint.dark ? 0.45 : 0.16), radius: 3, x: 0, y: 2)
                .rotationEffect(.degrees(who == 0 ? 0.7 : -0.6))
        default: shape.fill(color.opacity(alpha))
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: round)
        base
            .overlay {
                if let p = pattern.flatMap(Pattern.init), p != .plain {
                    Canvas { ctx, size in BubbleFill.draw(p, in: &ctx, size: size, ink: ink) }
                        .clipShape(shape)
                        .allowsHitTesting(false)
                }
            }
    }

    static func draw(_ p: Pattern, in ctx: inout GraphicsContext, size: CGSize, ink: Color) {
        let faint = GraphicsContext.Shading.color(ink.opacity(0.09))
        switch p {
        case .dots:
            for x in stride(from: 6.0, to: size.width, by: 14) { for y in stride(from: 6.0, to: size.height, by: 14) { ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 3.5, height: 3.5)), with: faint) } }
        case .stripes:
            var path = Path()
            for x in stride(from: -size.height, to: size.width, by: 10) { path.move(to: CGPoint(x: x, y: size.height)); path.addLine(to: CGPoint(x: x + size.height, y: 0)) }
            ctx.stroke(path, with: faint, lineWidth: 3)
        case .grid:
            var path = Path()
            for x in stride(from: 0.0, to: size.width, by: 12) { path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height)) }
            for y in stride(from: 0.0, to: size.height, by: 12) { path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y)) }
            ctx.stroke(path, with: faint, lineWidth: 0.8)
        case .paper:
            var r = SystemRandomNumberGenerator()
            for _ in 0..<Int(size.width * size.height / 40) {
                let pt = CGPoint(x: .random(in: 0...size.width, using: &r), y: .random(in: 0...size.height, using: &r))
                ctx.fill(Path(ellipseIn: CGRect(origin: pt, size: CGSize(width: 1.2, height: 1.2))), with: faint)
            }
        case .hearts, .stars:
            let s = ctx.resolve(Text(p == .hearts ? "♥" : "★").font(.system(size: 9)).foregroundStyle(ink.opacity(0.12)))
            for (i, x) in stride(from: 8.0, to: size.width, by: 18).enumerated() {
                for (j, y) in stride(from: 8.0, to: size.height, by: 16).enumerated() { ctx.draw(s, at: CGPoint(x: x + ((i + j) % 2 == 0 ? 0 : 5), y: y)) }
            }
        case .plain: break
        }
    }
}

/// 圆角方块，底下一角拖出一条小尾巴（画在外面一点，不占字的地方）
nonisolated struct Tailed: Shape {
    var corner: Double
    var right: Bool

    func path(in r: CGRect) -> Path {
        let k = min(corner, r.height / 2, r.width / 2)
        let body = Path(roundedRect: r, cornerRadius: k)
        guard k >= 4 else { return body }      // 方的就没有尾巴
        var t = Path()
        t.move(to: CGPoint(x: r.maxX, y: r.maxY - k))
        t.addQuadCurve(to: CGPoint(x: r.maxX + 6, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY - 2))
        t.addQuadCurve(to: CGPoint(x: r.maxX - k * 0.7, y: r.maxY - k * 0.12), control: CGPoint(x: r.maxX - k * 0.2, y: r.maxY + 0.5))
        t.addLine(to: CGPoint(x: r.maxX - k, y: r.maxY - k))
        t.closeSubpath()
        if !right { t = t.applying(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: r.minX + r.maxX, ty: 0)) }
        return body.union(t)
    }
}

/// 一张纸，右下角缺一个小三角（折起来的那一角由 Flap 画）
nonisolated struct Folded: Shape {
    var fold: Double
    func path(in r: CGRect) -> Path {
        let f = min(fold, r.height / 2, r.width / 2)
        return Path { p in
            p.move(to: r.origin)
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - f))
            p.addLine(to: CGPoint(x: r.maxX - f, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            p.closeSubpath()
        }
    }
}

nonisolated struct Flap: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: r.origin)
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            p.closeSubpath()
        }
    }
}

/// 一页的装饰：自己的照片或颜色当背景，贴纸
nonisolated struct PageLook: Codable, Equatable, Sendable {
    var photo: String?
    var stickers: [Sticker]?
    var colors: [String]? = nil      // 纯色（一个）或渐变（两三个，从上到下）
    var blur: Int? = nil             // 照片模糊 0～30
    var dim: Int? = nil              // 照片上蒙一层 0～80（%），不写是 35
    var ground: Bool { photo != nil || !(colors ?? []).isEmpty }
    var empty: Bool { !ground && (stickers ?? []).isEmpty }
    static let pages: Set<String> = ["home", "past", "works", "notes", "settings", "call"]
}

extension Look {
    /// 每一页的装饰，连聊天页一起算：聊天页的贴纸存在 stickers 里，这里当成「chat」那一页，装饰用同一套（拖、捏、转、撤销）
    var allDecor: [String: PageLook] {
        get {
            var d = decor ?? [:]
            d["chat"] = nil      // 「chat」只从 stickers 来：旧数据里万一有同名的也不认
            if let s = stickers, !s.isEmpty { d["chat"] = PageLook(photo: nil, stickers: s) }
            return d
        }
        set {
            var d = newValue
            stickers = d["chat"]?.stickers.flatMap { $0.isEmpty ? nil : $0 }
            d["chat"] = nil
            decor = d.isEmpty ? nil : d
        }
    }
}

/// 设置 → 外观 → 编辑外观：上面是「整体外观」（颜色、字体、气泡、背景，所有页面一起变，在聊天页上点选着改）；
/// 下面是「单独设置某一页」（换背景照片、贴贴纸，只管这一页；没设置的页面跟着整体走）
struct DecorStudio: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    @State private var staging = false
    @State private var clearing: String?      // 要恢复跟随整体的那一页
    var embedded = false      // 放在主题页「页面」栏里：不再放整体外观和聊天（主题页自己有）

    static let names: [(String, String)] = [("home", String(localized: "首页")), ("past", String(localized: "对话列表")), ("works", String(localized: "作品")), ("notes", String(localized: "记忆")), ("call", String(localized: "通话"))]      // 设置不跟主题，不在这里

    var body: some View {
        List {
          Group {
            if !embedded {
            Section {
                Button { editChat(nil) } label: {      // 回到聊天里点哪块改哪块
                    HStack(spacing: 16) {
                        ChatSwatch().frame(width: 76, height: 76)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("整体外观").font(.ui(.headline))
                            Text("颜色、字体、气泡、背景，所有页面同步更改").font(.ui(.footnote)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.ui(.footnote).weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 4)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("编辑整体外观")
            }
            }
            Section {
                ForEach([("chat", String(localized: "聊天"))] + DecorStudio.names, id: \.0) { key, name in pageRow(key, name) }
            } header: { Text("前往页面修改").head() } footer: { Group {
                Text("将返回该页面，轻点需要修改的位置即可编辑。背景和贴纸仅作用于该页面，长按可恢复为跟随整体外观。") }.foot() }
          }
          .themedRow()      // 行底跟着「表面」走
        }
        .confirmationDialog(clearing == "past" ? "恢复跟随首页？" : "恢复跟随整体？", isPresented: Binding { clearing != nil } set: { if !$0 { clearing = nil } }, titleVisibility: .visible, presenting: clearing) { key in
            Button(key == "past" ? "恢复跟随首页" : "恢复跟随整体", role: .destructive) { home.restyle { l in l.decor?[key] = nil; if l.decor?.isEmpty == true { l.decor = nil } } }
        } message: { key in Text(key == "past" ? "此页面的背景照片和贴纸将被移除，恢复为跟随首页。" : "此页面的背景照片和贴纸将被移除，恢复为跟随整体外观。") }
        .modifier(Floor(bare: embedded))
        .navigationTitle("编辑外观")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $staging) { CallStage() }
    }

    static let icons = ["chat": "bubble.left", "home": "house", "past": "bubble.left.and.bubble.right", "works": "square.grid.2x2", "notes": "bookmark", "settings": "gearshape", "call": "phone"]

    /// 一页一行：图标、名字、现在是跟随整体还是单独设置过；点进去到那一页上改，长按（或读屏动作）恢复跟随整体
    private func pageRow(_ key: String, _ name: String) -> some View {
        let own: Bool = key == "chat" ? !(home.look.stickers ?? []).isEmpty : home.look.decor?[key] != nil
        let status: String = key == "chat" ? (own ? String(localized: "有贴纸") : "") : own ? String(localized: "已单独设置") : key == "past" ? String(localized: "跟随首页") : String(localized: "跟随整体")
        return Button { open(key) } label: {
            HStack {
                Label(name, systemImage: DecorStudio.icons[key] ?? "rectangle").foregroundStyle(.primary)
                Spacer()
                Text(status).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.ui(.footnote).weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(status.isEmpty ? name : String(localized: "\(name)，\(status)"))
        .accessibilityIdentifier("page." + key)
        .accessibilityAction(named: key == "past" ? "恢复跟随首页" : "恢复跟随整体") { if own, key != "chat" { clearing = key } }
        .contextMenu { if own, key != "chat" { Button(key == "past" ? "恢复跟随首页" : "恢复跟随整体", systemImage: "arrow.counterclockwise") { clearing = key } } }
    }

    private func open(_ key: String) {
        if embedded, home.tweaking { home.endTweak() }      // 从主题页去装饰某一页：前面调好的先定下来
        switch key {
        case "chat", "home", "past", "works": home.tweakPage(key)      // 这四页：到页面上点哪里改哪里
        case "call": staging = true
        default: home.decorPage(key)      // 记忆、设置：先只能换背景、摆贴纸
        }
    }

    /// 回到聊天页、进入自定义（bit：先打开哪一块）
    private func editChat(_ bit: Bit?) {
        home.switching = false
        home.goChat += 1
        Task {
            try? await Task.sleep(for: .milliseconds((UserDefaults.standard.object(forKey: "layout.tabs") as? Bool ?? true) ? 1000 : 450))      // 等设置收起、聊天出来
            home.startTweak()
            if let bit { home.bit = bit }
        }
    }

    /// 一页一个缩略图：样子、名字、设置了没有
}

/// 整体外观的小样：底色上两句话（她的、AI 的），用现在的颜色和圆角
private struct ChatSwatch: View {
    @Environment(\.paint) private var paint
    var body: some View {
        ZStack {
            Ground()
            VStack(spacing: 6) {
                Capsule().fill((paint.theirs ?? paint.soft).color).frame(width: 40, height: 12).frame(maxWidth: .infinity, alignment: .leading)
                Capsule().fill(paint.mine.color).frame(width: 34, height: 12).frame(maxWidth: .infinity, alignment: .trailing)
                Capsule().fill((paint.theirs ?? paint.soft).color).frame(width: 46, height: 12).frame(maxWidth: .infinity, alignment: .leading)
                Circle().fill(paint.accent.color).frame(width: 12, height: 12).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(10)
        }
        .clipShape(.rect(cornerRadius: 18, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color(.separator), lineWidth: 0.5) }
        .accessibilityHidden(true)
    }
}

/// 通话界面的样板页：不打电话，直接在上面装饰、换样式
struct CallStage: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            Group {
                switch paint.callStyle {
                case "avatar": if let m = home.mind { Avatar(mind: m, side: 200) } else { Circle().fill(paint.accent.color).frame(width: 200, height: 200) }
                case "minimal": HStack(spacing: 5) { ForEach(0..<7, id: \.self) { i in Capsule().fill(paint.accent.color).frame(width: 6, height: 12 + CGFloat([0.5, 0.75, 0.9, 1, 0.9, 0.75, 0.5][i]) * 40) } }.frame(height: 80)
                default: Circle().fill(paint.accent.color).frame(width: 140, height: 140).background { Circle().fill(paint.accent.color.opacity(0.18)).frame(width: 220, height: 220) }
                }
            }
            Text(home.mind?.name ?? "AI").font(.ui(.title2).weight(.semibold))
            if paint.callWords { Text("通话时的字幕显示在这里").foregroundStyle(.secondary) }
            Spacer()
            HStack(spacing: 36) { ForEach(0..<3, id: \.self) { i in Circle().fill(i == 2 ? Color.red : Color(.secondarySystemFill)).frame(width: 72, height: 72) } }.padding(.bottom, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            ZStack {
                if let d = paint.decor["call"], d.ground { PageGround(look: d) }
                else {
                    switch paint.callGround {
                    case "dark": Color.black.ignoresSafeArea()
                    case "plain": Color(.systemBackground).ignoresSafeArea()
                    default: Ground().ignoresSafeArea()
                    }
                }
                if let s = paint.decor["call"]?.stickers, !s.isEmpty, home.decorating != "call" { Stickers(stickers: s) }
            }
        }
        .environment(\.colorScheme, paint.callGround == "dark" ? .dark : paint.callGround == "theme" ? (paint.dark ? .dark : .light) : .light)
        .decorEditing("call")
        .onAppear { home.startDecor("call") }
        .onChange(of: home.decorating) { _, now in if now == nil { dismiss() } }      // 点了完成：关掉样板页
    }
}

/// 一页的缩小预览：背景、贴纸，加上那一页大概的样子
struct PagePreview: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    let page: String

    var body: some View {
        let d = paint.decor[page]
        GeometryReader { g in
            let scale = g.size.height / 760      // 按一台手机的高度缩
            ZStack {
                Group {
                    if let d, d.ground { PageGround(look: d) }
                    else if page == "call", paint.callGround == "dark" { Color.black }
                    else if page == "call", paint.callGround == "plain" || ["past", "notes", "settings", "works"].contains(page) && !paint.own { Color(.systemGroupedBackground) }
                    else { Ground() }
                }
                mock.padding(20).frame(width: g.size.height * 0.46 / scale, height: 760).scaleEffect(scale).frame(width: g.size.height * 0.46, height: g.size.height)
                if let s = d?.stickers, !s.isEmpty { Stickers(stickers: s, scale: scale) }
            }
            .frame(width: g.size.height * 0.46, height: g.size.height)
            .clipShape(.rect(cornerRadius: 28 * max(scale, 0.5), style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 28 * max(scale, 0.5), style: .continuous).strokeBorder(Color(.separator), lineWidth: 1) }
            .frame(maxWidth: .infinity)
        }
        .accessibilityElement()
        .accessibilityLabel("「\(DecorStudio.names.first { $0.0 == page }?.1 ?? "")」页预览")
    }

    /// 那一页大概的样子（不是真的页面，只给看个意思）
    @ViewBuilder private var mock: some View {
        let ink = paint.ink.color
        VStack(alignment: .leading, spacing: 14) {
            Text(DecorStudio.names.first { $0.0 == page }?.1 ?? "").font(.ui(.title).bold()).foregroundStyle(page == "call" && paint.callGround == "dark" ? .white : ink)
            switch page {
            case "home", "works":
                let cols = page == "works" && paint.worksView == "large" ? 2 : 3
                LazyVGrid(columns: Array(repeating: GridItem(spacing: 14), count: cols), spacing: 14) {
                    ForEach(0..<(cols * 3), id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 18).fill(paint.soft.color).aspectRatio(page == "works" ? 0.7 : 1, contentMode: .fit)
                    }
                }
            case "call":
                Spacer()
                Circle().fill(paint.accent.color).frame(width: 160, height: 160).frame(maxWidth: .infinity)
                Spacer()
            default:
                ForEach(0..<7, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 12).fill(paint.soft.color.opacity(paint.own ? 0.9 : 1)).frame(height: 54)
                        .overlay(alignment: .leading) { Capsule().fill(ink.opacity(0.25)).frame(width: CGFloat(120 + i * 17 % 90), height: 10).padding(.leading, 16) }
                }
            }
            Spacer(minLength: 0)
        }
    }
}

extension View {
    /// 这一页用自己的装饰（在 设置 → 外观 → 页面装饰 里改）
    func decorated(_ page: String) -> some View { modifier(Floor(page: page)) }
}

/// 一页自己的背景：照片（能糊一点、蒙一层），或者纯色、渐变。颜色跟字色深浅反着时蒙一层，字照样看得清
struct PageGround: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.paint) private var paint
    let look: PageLook
    var body: some View {
        if let p = look.photo {
            PhotoGround(name: p, blur: Double(min(max(look.blur ?? 0, 0), 30)), dim: Double(min(max(look.dim ?? 35, 0), 80)) / 100)
        } else if let c = look.colors?.compactMap({ RGB($0) }), !c.isEmpty {
            let mid = c[c.count / 2]
            let darkPage = mid.contrast(.white) > mid.contrast(.black)
            LinearGradient(colors: c.count == 1 ? [c[0].color, c[0].color] : c.map(\.color), startPoint: .top, endPoint: .bottom)
                .overlay { (scheme == .dark ? Color.black : Color.white).opacity(PageGround.veil(c, ink: paint.ink, dark: scheme == .dark, from: darkPage == (scheme == .dark) ? 0 : scheme == .dark ? 0.8 : 0.72)) }      // 浅底遇上深色模式（或反过来）：压到跟模式一致，字才看得清
                .ignoresSafeArea()
                .accessibilityHidden(true)
        }
    }
}

extension PageGround {
    /// 渐变的两头也得看得清字：从 from 起，蒙到每一处都够为止
    nonisolated static func veil(_ c: [RGB], ink: RGB, dark: Bool, from: Double) -> Double {
        guard let a = c.first, let z = c.last else { return from }
        let all = Paint.steps([a, c.count > 2 ? c[1] : a.mix(z, 0.5), z]), over = dark ? RGB.black : .white
        return stride(from: from, through: 0.9, by: 0.05).first { v in all.allSatisfy { $0.mix(over, v).contrast(ink) >= 4.5 } } ?? 0.9
    }
}

/// 自己的照片铺满当背景。蒙的那层可以自己调，但照片太亮（深色）、太暗（浅色）时最少蒙到看得清字，跟聊天壁纸一样
struct PhotoGround: View {
    @Environment(Home.self) private var home
    @Environment(\.colorScheme) private var scheme
    let name: String
    var blur: Double = 0
    var dim: Double = 0.35
    var body: some View {
        if let d = home.picture(name), let img = UIImage(data: d) {
            Color.clear
                .overlay { Image(uiImage: img).resizable().scaledToFill().blur(radius: blur, opaque: true) }
                .overlay { (scheme == .dark ? Color.black : Color.white).opacity(max(dim, PhotoVeil.least(name, img, dark: scheme == .dark))) }
                .clipped()
                .ignoresSafeArea()
                .accessibilityHidden(true)
        }
    }
}

/// 聊天背景上的贴纸层：不挡手，读屏不念
struct Stickers: View {
    @Environment(Home.self) private var home
    let stickers: [Sticker]
    var scale: CGFloat = 1

    var body: some View {
        GeometryReader { g in
            ForEach(Array(stickers.enumerated()), id: \.offset) { _, s in
                one(s).rotationEffect(.degrees(Double(s.turn))).position(x: g.size.width * s.x, y: g.size.height * s.y)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func one(_ s: Sticker) -> some View {
        let flat = { () -> Sticker in var t = s; t.turn = 0; return t }()      // 角度外面转
        StickerFace(sticker: flat, scale: scale)
    }
}

extension Home {
    /// 从照片里把主体抠出来，存成透明的图当贴纸（手机自己抠，不联网）
    func cutout(_ data: Data) async -> String? {
        let png = await Task.detached { () -> Data? in
            guard let cg = UIImage(data: data)?.cgImage else { return nil }
            let ask = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(cgImage: cg)
            guard (try? handler.perform([ask])) != nil, let r = ask.results?.first,
                  let buf = try? r.generateMaskedImage(ofInstances: r.allInstances, from: handler, croppedToInstancesExtent: true) else { return nil }
            let ci = CIImage(cvPixelBuffer: buf)
            guard let out = CIContext().createCGImage(ci, from: ci.extent) else { return nil }
            let img = UIImage(cgImage: out)
            let k = min(1, 512 / max(img.size.width, img.size.height))
            let size = CGSize(width: img.size.width * k, height: img.size.height * k)
            let f = UIGraphicsImageRendererFormat.default(); f.scale = 1
            return UIGraphicsImageRenderer(size: size, format: f).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }.pngData()
        }.value
        guard let png else { return nil }
        let name = UUID().uuidString + ".jpg"      // 名字沿用 .jpg（picture() 只认这个），里面是带透明的 PNG
        do {
            try FileManager.default.createDirectory(at: pictureDir, withIntermediateDirectories: true)
            try png.write(to: pictureDir.appending(path: name), options: .atomic)
            return name
        } catch { return nil }
    }
}
