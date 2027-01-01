import SwiftUI

nonisolated struct RGB: Equatable, Sendable {
    var r, g, b: Double

    static let white = RGB(r: 1, g: 1, b: 1), black = RGB(r: 0, g: 0, b: 0)

    init(r: Double, g: Double, b: Double) { (self.r, self.g, self.b) = (r, g, b) }

    /// #RRGGBB 或 #RGB，后面带透明度也认
    init?(_ s: String) {
        var h = s.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        if h.count == 3 || h.count == 4 { h = h.map { "\($0)\($0)" }.joined() }
        guard h.count == 6 || h.count == 8, let n = UInt32(h.prefix(6), radix: 16) else { return nil }
        self.init(r: Double(n >> 16) / 255, g: Double(n >> 8 & 255) / 255, b: Double(n & 255) / 255)
    }

    func mix(_ o: RGB, _ t: Double) -> RGB { RGB(r: r + (o.r - r) * t, g: g + (o.g - g) * t, b: b + (o.b - b) * t) }

    var light: Double {
        func f(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b)
    }

    func contrast(_ o: RGB) -> Double { (max(light, o.light) + 0.05) / (min(light, o.light) + 0.05) }

    /// 同一个色相，换成指定的鲜艳程度和明暗（都是 0 到 1）。灰色没有色相，只改明暗
    func toned(vivid s: Double, bright v: Double) -> RGB {
        let hi = max(r, g, b), lo = min(r, g, b), d = hi - lo
        guard d > 0.01 else { return RGB(r: v, g: v, b: v) }
        var h = hi == r ? (g - b) / d : hi == g ? 2 + (b - r) / d : 4 + (r - g) / d
        h = (h * 60).truncatingRemainder(dividingBy: 360)
        if h < 0 { h += 360 }
        let c = v * s, x = c * (1 - abs((h / 60).truncatingRemainder(dividingBy: 2) - 1)), m = v - c
        let (r1, g1, b1): (Double, Double, Double) = switch Int(h / 60) {
        case 0: (c, x, 0)
        case 1: (x, c, 0)
        case 2: (0, c, x)
        case 3: (0, x, c)
        case 4: (x, 0, c)
        default: (c, 0, x)
        }
        return RGB(r: r1 + m, g: g1 + m, b: b1 + m)
    }

    /// 有多鲜艳（0 是灰）
    var vivid: Double { let hi = max(r, g, b); return hi == 0 ? 0 : (hi - min(r, g, b)) / hi }

    /// 色相转过去多少度（明暗、鲜艳程度不变）
    func turned(_ degrees: Double) -> RGB {
        let hi = max(r, g, b), lo = min(r, g, b), d = hi - lo
        guard d > 0 else { return self }
        var h = hi == r ? (g - b) / d : hi == g ? 2 + (b - r) / d : 4 + (r - g) / d
        h = (h * 60 + degrees).truncatingRemainder(dividingBy: 360)
        if h < 0 { h += 360 }
        let c = d, x = c * (1 - abs((h / 60).truncatingRemainder(dividingBy: 2) - 1))
        let (r1, g1, b1): (Double, Double, Double) = switch Int(h / 60) {
        case 0: (c, x, 0)
        case 1: (x, c, 0)
        case 2: (0, c, x)
        case 3: (0, x, c)
        case 4: (x, 0, c)
        default: (c, 0, x)
        }
        return RGB(r: r1 + lo, g: g1 + lo, b: b1 + lo)
    }

    /// 放在这些底色上看不清，就往黑或白靠，靠到看得清
    func clear(on grounds: [RGB], _ need: Double = 4.5) -> RGB {
        func worst(_ c: RGB) -> Double { grounds.map(c.contrast).min() ?? 21 }
        let pole = worst(.white) > worst(.black) ? RGB.white : .black
        return stride(from: 0, through: 1, by: 0.1).map { mix(pole, $0) }.first { worst($0) >= need } ?? pole
    }

    var color: Color { Color(red: r, green: g, blue: b) }
    /// 压在这个颜色上的图标用黑还是白：白的看得清就用白的（跟系统的蓝按钮一样）
    var mark: RGB { contrast(.white) >= 3 ? .white : .black }
    var hex: String { "#" + [r, g, b].map { String(format: "%02x", Int((min(max($0, 0), 1) * 255).rounded())) }.joined() }
}

/// app 的样子。没写的就照系统来。
nonisolated struct Look: Codable, Equatable, Sendable {
    /// 自带那套的名字，自己的主题不能也叫这个（中英文都算）
    static func plain(_ n: String) -> Bool { ["默认", "default"].contains(n.lowercased()) }
    var name: String?
    var background: [String]?
    var text: String?
    var my_bubble: String?
    var ai_bubble: String?
    var accent: String?
    var font: String?
    var text_size: Int?
    var corner: Int?
    var scene: String?      // 会动的背景：「#几」是哪一版，AI 那边写名字
    var gap: Int?           // 布局：一句和一句隔多远（8 到 40，平常 26）
    var align: String?      // 布局：sides 对方右、AI 左（平常）；left 都靠左，像读一篇
    var bar: String?        // 布局：输入框 float 浮着（平常）；flat 贴底一整条
    var pad: Int?           // 气泡留白：8 到 22（平常 16）
    var bubble_alpha: Int?  // 气泡不透明度：30 到 100（平常 100）
    var bubble_style: String?   // 气泡材质：solid 实色（平常），其他见 BubbleFill.styles
    var bubble_kind: String?    // 材质里再细分的一种：玻璃 clear 透明、tinted 着色；磨砂 thin 薄、thick 厚（不写是标准）
    var bubble_tip: String?     // 渐变的另一头是什么颜色（不写：带一点按钮的颜色）
    var surface_kind: String?   // 面板的玻璃：clear 透明、tinted 着色（不写是标准）
    var line: Int?          // 行距：0 到 12（平常 4）
    var angle: Int?         // 底色渐变的方向：0 到 360 度（平常 180，从上到下）
    var avatar: Bool?       // 每个回复前面放 AI 的头像（平常不放）
    var names: Bool?        // 每个回复上面写 AI 的名字（平常不写；群聊一直写）
    var time: String?       // 时间：gap 隔了一阵才在中间标一下（平常）、group 每段下面、none 不显示
    var surface: String?    // 材质（卡片、列表的行）：native 默认（平常）、liquid 玻璃、paper 纸张、raised 浮雕、neon 霓虹。老的 solid、clear 当默认，frosted 当玻璃
    var surface_alpha: Int? // 表面的浓淡：实色是不透明度，磨砂和玻璃是染色强度，霓虹是灯的亮度；0 到 100（平常 100）
    var neon_style: String? // 霓虹的灯：fade 渐变（平常）、one 单色、cycle 卡片轮流换色、kind 按种类分色
    var neon_colors: [String]?  // 霓虹灯的颜色，一到三个（不写是青、粉、紫）
    var bubble_neon_style: String?      // 气泡自己的霓虹灯：跟卡片的各管各的（都没写：早先存的，照卡片那套）
    var bubble_neon_colors: [String]?
    var bubble_neon_flow: Bool?
    var bubble_neon_alpha: Int?
    var neon_flow: Bool?    // 霓虹灯流动：渐变沿着边转，单色的一明一暗（平常不动）
    var home_ground: String?    // 首页的底：theme 跟聊天页一样（平常）、flow 跟着主色慢慢流动的颜色

    var bubbleNeonOwn: Bool { bubble_neon_style != nil || bubble_neon_colors != nil || bubble_neon_flow != nil || bubble_neon_alpha != nil }
    /// 早先气泡和卡片共用一套灯。要改样子之前先分开：气泡照现在看到的留一份，往后改卡片的灯就带不动它了
    mutating func splitNeon() {
        guard bubble_style == "neon", !bubbleNeonOwn else { return }
        (bubble_neon_style, bubble_neon_colors, bubble_neon_flow, bubble_neon_alpha) = (neon_style ?? "fade", neon_colors, neon_flow, surface_alpha)
        if surface != "neon" { (neon_style, neon_colors, neon_flow) = (nil, nil, nil); if surface == nil { surface_alpha = nil } }      // 那套灯本来就只给气泡用
    }

    /// 背景颜色回到默认：跟着这套背景配的气泡、强调色、字色一起回去。
    /// （只收背景的话，气泡还是那套颜色，落在默认的底上不搭，看着像「没还原干净」）
    mutating func plainGround() {
        background = nil
        (my_bubble, accent, text) = (nil, nil, nil)
        if ai_bubble != "none" { ai_bubble = nil }
    }
    var mesh: String?       // 质感：底色 flow 是流动的网格渐变，still 是不动的网格；不写是普通上下渐变
    var glass: String?      // 质感：输入框的玻璃 regular（平常）、clear 更透、tinted 染上按钮色
    var think: String?      // AI 还没开口时那个小动画：dots 圆点（平常）、bounce、wave……（ThinkMark.styles），或者一个 emoji
    var shimmer: Bool?      // 质感：在想的时候那行字有流光（平常开着）
    var haptics: Bool?      // 质感：发送、选中时轻轻震一下（平常开着）
    var photo: String?      // 自己的照片当背景（pictures/ 里的文件名）
    var photo_blur: Int?    // 照片糊一点：0 到 30
    var photo_dim: Int?     // 照片上蒙一层底色，字才看得清：0 到 90（平常 40）
    var my_pattern: String? // 对方气泡上的花纹（Pattern）
    var ai_pattern: String? // AI 气泡上的花纹
    var stickers: [Sticker]?      // 贴在聊天背景上的小东西
    var act: String?        // 括号里的动作、神态：plain 跟正文一样、small 小一号灰字（平常）、italic 灰色斜体、smallItalic 小一号灰色斜体、hide 不显示
    var call_style: String? // 通话界面：orb 一个会动的圆（平常）、avatar 大头像、minimal 只有名字和声音条
    var call_ground: String? // 通话背景：theme 跟聊天一样（平常）、dark 深色、plain 系统底色
    var call_words: Bool?   // 通话时显示字幕（平常开着）
    var works_view: String? // 作品页的应用：grid 小格子（平常）、large 大卡片、list 列表
    var button_style: String?         // 按钮：fill 实心圆（平常）、glass 玻璃、outline 描边
    var send_icon: String?            // 发送按钮的图标：苹果符号名（arrow.up 平常），或者一个 emoji
    var icons: [String: String]?      // 按钮换成自己的图（抠好的，pictures/ 里的文件名）：send 发送、plus 加号、home 首页、chats 对话、works 作品
    var decor: [String: PageLook]?    // 每一页的装饰：home 首页、past 对话、works 作品、notes 记忆、settings 设置、call 通话

    init() {}

    /// 不算外观的几样（触感、通话的样子和字幕、作品页显示方式、各页装饰）：换主题、恢复默认外观时，新的没写就照旧留着
    func keeping(_ old: Look) -> Look {
        var l = self
        (l.haptics, l.call_style, l.call_ground, l.call_words, l.works_view, l.decor) = (haptics ?? old.haptics, call_style ?? old.call_style, call_ground ?? old.call_ground, call_words ?? old.call_words, works_view ?? old.works_view, decor ?? old.decor)
        l.home_ground = home_ground ?? old.home_ground
        return l
    }

    /// 恢复默认外观：颜色、字体、气泡、每一页的背景和贴纸、通话的样子、首页背景，全部回到默认。
    /// 只留三个跟外观无关的习惯：触感、通话字幕、作品页的显示方式
    func reset() -> Look {
        var l = Look()
        (l.haptics, l.call_words, l.works_view) = (haptics, call_words, works_view)
        return l
    }

    /// 发送按钮能挑的图标
    /// 是不是正好一个 Emoji
    static func emoji(_ s: String) -> Bool { s.count == 1 && s.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.value == 0xFE0F } }

    static let sendIcons = ["arrow.up", "paperplane.fill", "heart.fill", "star.fill", "sparkles", "pawprint.fill", "moon.fill", "leaf.fill"]
    static let sendIconNames = ["arrow.up": String(localized: "箭头"), "paperplane.fill": String(localized: "纸飞机"), "heart.fill": String(localized: "爱心"), "star.fill": String(localized: "星星"), "sparkles": String(localized: "闪光"), "pawprint.fill": String(localized: "爪印"), "moon.fill": String(localized: "月亮"), "leaf.fill": String(localized: "叶子")]

    /// AI 写来的，认得的留下
    init(_ d: [String: Any]) {
        func color(_ k: String) -> String? { (d[k] as? String).flatMap { RGB($0) == nil ? nil : $0 } }
        func number(_ k: String, _ range: ClosedRange<Int>) -> Int? {
            ((d[k] as? NSNumber)?.intValue ?? (d[k] as? String).flatMap { Int($0) }).map { min(max($0, range.lowerBound), range.upperBound) }
        }
        name = d["name"] as? String
        let grounds = ((d["background"] as? [String]) ?? (d["background"] as? String).map { [$0] } ?? []).filter { RGB($0) != nil }
        background = grounds.isEmpty ? nil : Array(grounds.prefix(3))
        text = color("text")
        my_bubble = color("my_bubble")
        ai_bubble = d["ai_bubble"] as? String == "none" ? "none" : color("ai_bubble")
        accent = color("accent")
        font = (d["font"] as? String).flatMap { f in
            let f = f.trimmingCharacters(in: .whitespaces)
            if ["plain", "round", "serif", "kai", "mono"].contains(f) || f.hasPrefix("custom:") { return f }
            return f.isEmpty || f.count > 80 ? nil : "custom:" + f      // 对方导入的字体，写名字就行
        }
        text_size = number("text_size", -2...4)
        corner = number("corner", 0...28)
        scene = (d["scene"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        gap = number("gap", 8...40)
        pad = number("pad", 8...22)
        bubble_alpha = number("bubble_alpha", 30...100)
        bubble_style = (d["bubble_style"] as? String).flatMap { s in BubbleFill.styles.contains { $0.key == s } ? s : nil }
        bubble_kind = (d["bubble_kind"] as? String).flatMap { ["standard", "clear", "tinted", "thin", "thick"].contains($0) ? $0 : nil }
        bubble_tip = (d["bubble_tip"] as? String).flatMap { RGB($0)?.hex }
        surface_kind = (d["surface_kind"] as? String).flatMap { ["standard", "clear", "tinted"].contains($0) ? $0 : nil }
        line = number("line", 0...12)
        angle = number("angle", 0...360)
        avatar = d["avatar"] as? Bool
        names = d["names"] as? Bool
        time = (d["time"] as? String).flatMap { ["gap", "group", "none"].contains($0) ? $0 : nil }
        surface = (d["surface"] as? String).flatMap { ["native", "solid", "frosted", "liquid", "clear", "raised", "paper", "neon"].contains($0) ? $0 : nil }
        surface_alpha = number("surface_alpha", 0...100)
        neon_style = (d["neon_style"] as? String).flatMap { ["fade", "one", "cycle", "kind"].contains($0) ? $0 : nil }
        if let list = d["neon_colors"] as? [String] { let ok = list.filter { RGB($0) != nil }; neon_colors = ok.isEmpty ? nil : Array(ok.prefix(3)) }
        neon_flow = d["neon_flow"] as? Bool
        bubble_neon_alpha = number("bubble_neon_alpha", 10...100)
        bubble_neon_style = (d["bubble_neon_style"] as? String).flatMap { ["fade", "one"].contains($0) ? $0 : nil }
        if let list = d["bubble_neon_colors"] as? [String] { let ok = list.filter { RGB($0) != nil }; bubble_neon_colors = ok.isEmpty ? nil : Array(ok.prefix(3)) }
        bubble_neon_flow = d["bubble_neon_flow"] as? Bool
        home_ground = (d["home_ground"] as? String).flatMap { ["flow", "theme"].contains($0) ? $0 : nil }
        align = (d["align"] as? String).flatMap { ["sides", "left"].contains($0) ? $0 : nil }
        bar = (d["bar"] as? String).flatMap { ["float", "flat"].contains($0) ? $0 : nil }
        mesh = (d["mesh"] as? String).flatMap { ["flow", "still", "none"].contains($0) ? $0 : nil }
        glass = (d["glass"] as? String).flatMap { ["regular", "clear", "tinted"].contains($0) ? $0 : nil }
        shimmer = d["shimmer"] as? Bool
        think = (d["think"] as? String).flatMap(ThinkMark.clean)
        haptics = d["haptics"] as? Bool
        photo = (d["photo"] as? String).flatMap { ["last", "drawn", "none"].contains($0) ? $0 : nil }      // last：对方最近发的那张；drawn：AI 刚画的那张；none：不用照片
        photo_blur = number("photo_blur", 0...30)
        photo_dim = number("photo_dim", 0...90)
        my_pattern = (d["my_pattern"] as? String).flatMap { Pattern(rawValue: $0) }?.rawValue
        ai_pattern = (d["ai_pattern"] as? String).flatMap { Pattern(rawValue: $0) }?.rawValue
        if let list = d["stickers"] as? [[String: Any]] { stickers = Array(list.compactMap(Sticker.init).prefix(12)) }
        act = (d["act"] as? String).flatMap { ["plain", "small", "italic", "smallItalic", "hide"].contains($0) ? $0 : nil }
        call_style = (d["call_style"] as? String).flatMap { ["orb", "avatar", "minimal"].contains($0) ? $0 : nil }
        call_ground = (d["call_ground"] as? String).flatMap { ["theme", "dark", "plain"].contains($0) ? $0 : nil }
        call_words = d["call_words"] as? Bool
        works_view = (d["works_view"] as? String).flatMap { ["grid", "large", "list"].contains($0) ? $0 : nil }
        button_style = (d["button_style"] as? String).flatMap { ["fill", "glass", "outline"].contains($0) ? $0 : nil }
        send_icon = (d["send_icon"] as? String).flatMap { s in
            let s = s.trimmingCharacters(in: .whitespaces)
            return Look.sendIcons.contains(s) || Look.emoji(s) ? s : nil
        }
        if let pages = d["decor"] as? [String: Any] {
            var out: [String: PageLook] = [:]
            func read(_ v: [String: Any], into base: PageLook = PageLook()) -> PageLook {
                var p = base
                if let list = v["stickers"] as? [[String: Any]] { p.stickers = Array(list.compactMap(Sticker.init).prefix(12)) }
                if v["photo"] as? String == "none" { p.photo = "none" }      // AI 只能撤掉照片，换照片要她自己挑
                if let c = v["colors"] as? [String] { p.colors = Array(c.filter { RGB($0) != nil }.prefix(3)) }      // 空数组：撤掉颜色
                return p
            }
            if let all = pages["all"] as? [String: Any] { for k in PageLook.pages { out[k] = read(all) } }      // all：每一页都这样，下面写到的页再单独改
            for (k, v) in pages where PageLook.pages.contains(k) {
                guard let v = v as? [String: Any] else { continue }
                out[k] = read(v, into: out[k] ?? PageLook())      // 在 all 的基础上改这一页
            }
            decor = out.isEmpty ? nil : out
        }
    }

    /// 只改写了的。换了底色就是换一整套颜色，旧颜色不留。
    func over(_ old: Look) -> Look {
        var l = old
        l.splitNeon()
        if background != nil { (l.text, l.my_bubble, l.ai_bubble, l.accent, l.scene, l.photo) = (nil, nil, nil, nil, nil, nil) }      // 照片盖在底色上面：不撤掉，换了也看不见
        l.name = name ?? old.name
        l.background = background ?? l.background
        l.text = text ?? l.text
        l.my_bubble = my_bubble ?? l.my_bubble
        l.ai_bubble = ai_bubble ?? l.ai_bubble
        l.accent = accent ?? l.accent
        l.font = font ?? l.font
        l.text_size = text_size ?? l.text_size
        l.corner = corner ?? l.corner
        l.scene = scene == "none" ? nil : scene ?? l.scene
        l.gap = gap ?? l.gap
        l.pad = pad ?? l.pad
        l.bubble_alpha = bubble_alpha ?? l.bubble_alpha
        l.bubble_style = bubble_style ?? l.bubble_style
        l.line = line ?? l.line
        l.angle = angle ?? l.angle
        l.avatar = avatar ?? l.avatar
        l.names = names ?? l.names
        l.time = time ?? l.time
        if let surface, surface != l.surface { l.surface_alpha = nil }      // 换了材质：浓淡从头来，别把霓虹的亮度当成玻璃的染色
        l.surface = surface ?? l.surface
        l.surface_alpha = surface_alpha ?? l.surface_alpha
        l.neon_style = neon_style ?? l.neon_style
        l.neon_colors = neon_colors ?? l.neon_colors
        l.neon_flow = neon_flow ?? l.neon_flow
        l.bubble_neon_alpha = bubble_neon_alpha ?? l.bubble_neon_alpha
        l.bubble_neon_style = bubble_neon_style ?? l.bubble_neon_style
        l.bubble_neon_colors = bubble_neon_colors ?? l.bubble_neon_colors
        l.bubble_neon_flow = bubble_neon_flow ?? l.bubble_neon_flow
        l.bubble_kind = bubble_kind ?? l.bubble_kind
        l.bubble_tip = bubble_tip ?? l.bubble_tip
        l.surface_kind = surface_kind ?? l.surface_kind
        l.home_ground = home_ground ?? l.home_ground
        l.align = align ?? l.align
        l.bar = bar ?? l.bar
        l.mesh = mesh == "none" ? nil : mesh ?? l.mesh
        l.glass = glass ?? l.glass
        l.shimmer = shimmer ?? l.shimmer
        l.think = think ?? l.think
        if l.think == "dots" { l.think = nil }
        l.haptics = haptics ?? l.haptics
        l.photo = photo == "none" ? nil : photo ?? l.photo
        l.photo_blur = photo_blur ?? l.photo_blur
        l.photo_dim = photo_dim ?? l.photo_dim
        if l.photo == nil { (l.photo_blur, l.photo_dim) = (nil, nil) }
        l.my_pattern = my_pattern ?? l.my_pattern
        l.ai_pattern = ai_pattern ?? l.ai_pattern
        if l.my_pattern == "plain" { l.my_pattern = nil }
        if l.ai_pattern == "plain" { l.ai_pattern = nil }
        if let s = stickers { l.stickers = s.isEmpty ? nil : s }      // AI 写一整份；空的就是都撕掉
        l.act = act ?? l.act
        l.call_style = call_style ?? l.call_style
        l.call_ground = call_ground ?? l.call_ground
        l.call_words = call_words ?? l.call_words
        l.works_view = works_view ?? l.works_view
        if l.act == "small" { l.act = nil }
        if l.call_style == "orb" { l.call_style = nil }
        if l.call_ground == "theme" { l.call_ground = nil }
        if l.call_words == true { l.call_words = nil }
        if l.works_view == "grid" { l.works_view = nil }
        l.button_style = button_style ?? l.button_style
        l.send_icon = send_icon ?? l.send_icon
        if l.button_style == "fill" { l.button_style = nil }
        if l.send_icon == "arrow.up" { l.send_icon = nil }
        for (k, p) in decor ?? [:] {      // 写到的页才改，没写到的照旧
            var now = l.decor?[k] ?? PageLook()
            if let s = p.stickers { now.stickers = s.isEmpty ? nil : s }
            if let ph = p.photo { now.photo = ph == "none" ? nil : ph }
            if let c = p.colors { now.colors = c.isEmpty ? nil : c }
            var all = l.decor ?? [:]
            all[k] = now.empty ? nil : now
            l.decor = all.isEmpty ? nil : all
        }
        if l.glass == "regular" { l.glass = nil }
        if l.shimmer == true { l.shimmer = nil }
        if l.haptics == true { l.haptics = nil }
        if l.gap == 26 { l.gap = nil }      // 跟平常一样的不记（不然没变也算换过一次）
        if l.align == "sides" { l.align = nil }
        if l.bar == "float" { l.bar = nil }
        if l.pad == 16 { l.pad = nil }
        if l.bubble_alpha == 100 { l.bubble_alpha = nil }
        if l.bubble_style == "solid" { l.bubble_style = nil }
        if l.line == 4 { l.line = nil }
        if l.angle == 180 { l.angle = nil }
        if l.avatar == false { l.avatar = nil }
        if l.names == false { l.names = nil }
        if l.time == "gap" { l.time = nil }
        if l.surface == "native" { l.surface = nil }
        if l.surface_alpha == 100 || l.surface == nil { l.surface_alpha = nil }
        if l.neon_style == "fade" { l.neon_style = nil }
        if l.neon_flow == false { l.neon_flow = nil }
        if l.bubble_kind == "standard" { l.bubble_kind = nil }
        if l.surface_kind == "standard" { l.surface_kind = nil }
        if l.home_ground == "theme" { l.home_ground = nil }
        return l
    }

    var design: Font.Design {
        switch font { case "round": .rounded; case "serif": .serif; case "mono": .monospaced; default: .default }
    }

    /// 导入的字体名（装在手机里才算）
    var custom: String? {
        guard let f = font, f.hasPrefix("custom:") else { return nil }
        let name = String(f.dropFirst(7))
        return UIFont(name: name, size: 17) == nil ? nil : name
    }

    /// 字号偏几档：收在 -2 到 4 之间（导入的主题里写个天大的数也不会算爆）
    var sizeStep: Int { min(max(text_size ?? 0, -2), 4) }

    func size(from s: DynamicTypeSize) -> DynamicTypeSize {
        let all = DynamicTypeSize.allCases
        return all[min(max((all.firstIndex(of: s) ?? 3) + sizeStep, 0), all.count - 1)]
    }
}

/// 从样子算出来的颜色，保证都看得清
nonisolated struct Paint: Equatable, Sendable {
    var ground: [RGB]      // 总是三个，换的时候能平滑过渡
    var ink, mine, mineInk, accent, soft: RGB
    var mineFlat: RGB      // 你的气泡画成实色时（导出的图、候选预览）字用的颜色
    var theirs: RGB?
    var theirInk: RGB
    var corner: Double
    var face: String       // 网页里用的字体
    var fontName: String?  // 现在整个 app 用的字（圆体、宋体、楷体、导入的）。Skin 填，下好了它一变，读 paint 的页面都重画
    var dark, own: Bool      // own：底色是自己定的，不跟系统
    var gap: Double        // 一句和一句隔多远
    var left: Bool         // 都靠左
    var flat: Bool         // 输入框贴底一整条
    var mesh: String?      // 网格渐变：flow 流动、still 不动
    var glass: String      // 输入框玻璃
    var shimmer, haptics: Bool
    var think: String      // 还没开口时的小动画
    var pad, alpha, line, angle: Double      // 气泡留白、不透明度（0 到 1）、行距、渐变方向
    var bubbleStyle, time: String
    var surface: String            // 卡片、列表行用什么材质
    var surfaceAlpha: Double       // 它的浓淡（0 到 1）
    var neonStyle: String          // 霓虹的灯：fade 渐变、one 单色、cycle 轮流、kind 按种类
    var neonColors: [RGB]          // 霓虹灯的颜色（至少一个）
    var neonFlow: Bool
    var bubbleNeon: NeonSet        // 气泡自己的那套灯
    struct NeonSet: Equatable, Sendable { var style: String; var colors: [RGB]; var flow: Bool; var alpha: Double }
    /// 画气泡的灯时用：灯换成气泡那套，别的不动
    var bubbleLit: Paint {
        var p = self
        (p.neonStyle, p.neonColors, p.neonFlow, p.surfaceAlpha) = (bubbleNeon.style, bubbleNeon.colors, bubbleNeon.flow, bubbleNeon.alpha)
        return p
    }
    var bubbleKind: String         // 玻璃 clear；磨砂 thin、thick；平常 standard
    var bubbleTip: RGB             // 渐变的另一头
    var surfaceKind: String
    var avatar, names: Bool
    var homeFlow: Bool             // 首页的底是流动的颜色
    var photo: String?
    var blur, dim: Double
    var minePattern, theirPattern: String?
    var stickers: [Sticker]
    var act: String        // 动作、神态那一行怎么显示
    var callStyle, callGround, worksView: String
    var callWords: Bool
    var decor: [String: PageLook]
    var behind: [RGB]      // 气泡后面会透出来的几种底色（照片壁纸的话，是蒙过一层以后最暗、最亮的两头）
    var buttonStyle, sendIcon: String
    var icons: [String: String]    // 换成自己图片的按钮

    init(_ l: Look, dark system: Bool) {
        // 放了照片：照片上蒙的那层跟着浅色、深色走（浅色蒙白、深色蒙黑），不看存着的底色
        var c = l.photo == nil ? (l.background ?? []).compactMap { RGB($0) } : []
        own = !c.isEmpty || l.photo != nil
        // 浮雕要一块柔和的底才立得起来（白底上的白光看不见）：没配底色的，底换成浅灰、深灰。按钮颜色这些照默认走
        if l.surface == "raised", c.isEmpty, l.photo == nil { c = [system ? RGB(r: 0.17, g: 0.18, b: 0.21) : RGB(r: 0.89, g: 0.90, b: 0.93)] }
        ground = switch c.count { case 0: Array(repeating: system ? .black : .white, count: 3); case 1: [c[0], c[0], c[0]]; case 2: [c[0], c[0].mix(c[1], 0.5), c[1]]; default: c }
        let mid = ground[1], far = ground
        // 上下差太多，什么颜色的字都看不清，就收一收
        ground = stride(from: 0, through: 1, by: 0.1).map { t in far.map { $0.mix(mid, t) } }.first { g in
            let all = Paint.steps(g)
            return [RGB.white, .black].contains { c in all.allSatisfy { c.contrast($0) >= 4.5 } }
        } ?? [mid, mid, mid]
        let all = Paint.steps(ground)
        dark = mid.contrast(.white) > mid.contrast(.black)
        let pole = dark ? RGB.white : .black
        ink = (l.text.flatMap { RGB($0) } ?? mid.mix(pole, own ? 0.9 : 1)).clear(on: all)
        soft = mid.mix(ink, dark ? 0.12 : 0.055)
        mine = l.my_bubble.flatMap { RGB($0) } ?? soft
        theirs = l.ai_bubble.flatMap { RGB($0) }
        // 气泡半透明、磨砂、玻璃的时候，后面的底色会透上来：字按透出来以后的颜色配，照样看得清
        alpha = Double(l.bubble_alpha ?? 100) / 100
        bubbleStyle = l.bubble_style ?? "solid"
        bubbleKind = l.bubble_kind ?? "standard"
        let through = alpha * BubbleFill.veil(bubbleStyle, bubbleKind)
        // 照片壁纸：气泡后面透出来的不是一色的底，是蒙过一层的照片。蒙完最亮（深色）、最暗（浅色）到哪儿见 PhotoVeil.need
        behind = l.photo == nil ? all : [dark ? .black : .white, dark ? RGB(r: 0.46, g: 0.46, b: 0.46) : RGB(r: 0.58, g: 0.58, b: 0.58)]
        accent = (l.accent.flatMap { RGB($0) } ?? (own ? ink : RGB(r: 0, g: 0.48, b: 1))).clear(on: all, 2.5)
        bubbleTip = l.bubble_tip.flatMap { RGB($0) } ?? accent
        let mineNow = mine, tip = bubbleTip, own2 = l.bubble_tip != nil, two = bubbleStyle == "gradient"      // 闭包里不能碰还没填完的自己：先拿出来
        let under = behind      // 同上
        func shown(_ c: RGB) -> [RGB] { (two ? BubbleFill.ends(c, tip, own: own2, over: under, by: through) : [c]).flatMap { b in under.map { $0.mix(b, through) } } }      // 气泡渐变的：两头都要看得清
        mineFlat = ink.clear(on: [mineNow])
        mineInk = ink.clear(on: shown(mineNow))      // 渐变一路上每一处都要看得清，不只看中间
        theirInk = ink.clear(on: theirs.map(shown) ?? under)
        corner = Double(l.corner ?? 22)
        face = ["round": "ui-rounded", "serif": "ui-serif", "mono": "ui-monospace"][l.font ?? ""] ?? "-apple-system"
        gap = Double(l.gap ?? 26)
        left = l.align == "left"
        flat = l.bar == "flat"
        mesh = l.mesh
        glass = l.glass ?? "regular"
        shimmer = l.shimmer ?? true
        think = l.think.flatMap(ThinkMark.clean) ?? "dots"
        haptics = l.haptics ?? true
        photo = l.photo
        blur = Double(l.photo_blur ?? 0)
        dim = Double(l.photo_dim ?? 40) / 100
        minePattern = l.my_pattern
        theirPattern = l.ai_pattern
        stickers = l.stickers ?? []
        act = l.act ?? "small"
        callStyle = l.call_style ?? "orb"
        callGround = l.call_ground ?? "theme"
        callWords = l.call_words ?? true
        worksView = l.works_view ?? "grid"
        decor = l.decor ?? [:]
        buttonStyle = l.button_style ?? "fill"
        sendIcon = l.send_icon ?? "arrow.up"
        icons = l.icons ?? [:]
        pad = Double(l.pad ?? 16)
        line = Double(l.line ?? 4)
        angle = Double(l.angle ?? 180)
        avatar = l.avatar ?? false
        names = l.names ?? false
        time = l.time ?? "gap"
        // 材质五种：默认、玻璃、纸张、浮雕、霓虹。以前的实色、透明并进默认，磨砂并进玻璃（肉眼分不出）。
        // 浮雕放了照片也能用：卡片底是照片上那层蒙色，靠白光和影子立起来
        surface = switch l.surface { case "liquid", "frosted": "liquid"; case "paper": "paper"; case "raised": "raised"; case "neon": "neon"; default: "native" }
        surfaceAlpha = Double(l.surface_alpha ?? 100) / 100
        neonStyle = l.neon_style ?? "fade"
        let lights = (l.neon_colors ?? []).compactMap { RGB($0) }
        neonColors = lights.isEmpty ? Neon.defaults.compactMap { RGB($0) } : lights
        neonFlow = l.neon_flow ?? false
        if l.bubbleNeonOwn {
            let own = (l.bubble_neon_colors ?? []).compactMap { RGB($0) }
            bubbleNeon = NeonSet(style: l.bubble_neon_style ?? "fade", colors: own.isEmpty ? Neon.defaults.compactMap { RGB($0) } : own, flow: l.bubble_neon_flow ?? false, alpha: Double(l.bubble_neon_alpha ?? 100) / 100)
        } else { bubbleNeon = NeonSet(style: neonStyle, colors: neonColors, flow: neonFlow, alpha: surfaceAlpha) }      // 早先存的
        surfaceKind = l.surface_kind ?? "standard"
        homeFlow = l.home_ground == "flow"
    }

    /// 渐变从哪到哪（180 度是从上到下，90 度是从左到右）
    var sweep: (from: UnitPoint, to: UnitPoint) {
        let a = angle * .pi / 180, dx = sin(a) / 2, dy = -cos(a) / 2
        return (UnitPoint(x: 0.5 - dx, y: 0.5 - dy), UnitPoint(x: 0.5 + dx, y: 0.5 + dy))
    }

    /// 渐变一路上的颜色
    static func steps(_ g: [RGB]) -> [RGB] { stride(from: 0, through: 1, by: 0.1).flatMap { [g[0].mix(g[1], $0), g[1].mix(g[2], $0)] } }
}

private nonisolated struct PaintKey: EnvironmentKey { static let defaultValue = Paint(Look(), dark: false) }
private nonisolated struct OwnGroundKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    nonisolated var paint: Paint {
        get { self[PaintKey.self] }
        set { self[PaintKey.self] = newValue }
    }
    /// 这一页的底是自己画的（主题的底、单独设的底），不是系统的灰底
    nonisolated var ownGround: Bool {
        get { self[OwnGroundKey.self] }
        set { self[OwnGroundKey.self] = newValue }
    }
}

/// 套在最外面，整个 app 一起变
struct Skin: ViewModifier {
    @Environment(Home.self) private var home
    @AppStorage("appearance.mode") private var mode = "system"      // 外观模式：跟随系统、浅色、深色（自己配色的主题由主题颜色定）
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var size

    func body(content: Content) -> some View {
        let look = home.look, p = Paint(look, dark: scheme == .dark)
        let want: ColorScheme? = look.photo == nil && look.background != nil ? (p.dark ? .dark : .light) : (mode == "light" ? .light : mode == "dark" ? .dark : nil)
        let face = look.custom ?? Faces.shared.face(look.font)      // 圆体、宋体、楷体：下好了才换，没下好先用系统的
        FontFace.now = face
        var shown = p
        shown.fontName = face
        return content
            .environment(\.paint, shown)
            .environment(\.shownScheme, want ?? scheme)
            .tint(p.accent.color)
            .foregroundStyle(p.ink.color)
            .fontDesign(look.design)
            .modifier(OwnFont(name: face))
            .dynamicTypeSize(look.size(from: size))
            .preferredColorScheme(want)
            .task(id: look.font) { Faces.shared.fetch(look.font) }      // 自己配了底色：明暗由底色定；放了照片照样能选浅色深色
    }
}

extension EnvironmentValues {
    /// 主页面现在实际是浅色还是深色：弹出来的页面照它明确设一遍
    @Entry var shownScheme: ColorScheme = .light
}

/// 弹出来的页面不会自己跟着换字号
struct Follow: ViewModifier {
    @Environment(Home.self) private var home
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.shownScheme) private var shown
    func body(content: Content) -> some View {
        content
            .dynamicTypeSize(home.look.size(from: size))
            .modifier(ToastLayer())
            .preferredColorScheme(shown)      // 明确跟着主页面：不给 nil（给 nil 时弹出来的那层会卡在上一次的深浅）
    }
}

/// 底下一闪而过的那句
struct ToastLabel: View {
    let words: String
    let ok: Bool
    var body: some View {
        Label(words, systemImage: ok ? "checkmark" : "exclamationmark.circle").font(.ui(.subheadline).weight(.medium))
            .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 40)
            .glassEffect(.regular, in: .rect(cornerRadius: 20))
            .padding(.horizontal, 16).padding(.bottom, 12)
            .transition(.opacity)
            .accessibilityAddTraits(.isStaticText)
    }
}

/// 弹出来的一层：那句出在最上面这层，不埋在底下看不见
struct ToastLayer: ViewModifier {
    @Environment(Home.self) private var home
    @State private var mine = UUID()
    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) { if let t = home.toast, home.layers.last == mine { ToastLabel(words: t, ok: home.toastOK) } }
            .onAppear { home.layers.removeAll { $0 == mine }; home.layers.append(mine) }
            .onDisappear { home.layers.removeAll { $0 == mine } }
    }
}

/// 主页面：聊天页自己有（在输入框上面），别的页出在这儿。「可以吗」也一样：回到列表以后它才走到要问的那一步，就在列表上问，不在看不见的页面上干等
struct ToastFloor: ViewModifier {
    @Environment(Home.self) private var home
    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let t = home.toast, home.layers.isEmpty, !home.looking { ToastLabel(words: t, ok: home.toastOK).padding(.bottom, 64) }      // 让开底下那一排
        }
        .modifier(Asks(on: home.layers.isEmpty && !home.looking && !home.calling && home.playing == nil))
    }
}

/// 导入的字体：正文都用它，跟着字号缩放
struct OwnFont: ViewModifier {
    let name: String?
    func body(content: Content) -> some View {
        // 不能写成「有就这样、没有就那样」两支：它套在整个 App 外面，换一下字体就把整棵界面拆了重搭，开着的设置页会掉回第一页（12-20 在「夜雪」上新建主题时撞上）
        content.transformEnvironment(\.font) { if let name { $0 = .custom(name, size: 17, relativeTo: .body) } }
    }
}

/// 首页的底：跟着主色慢慢流动的颜色（主色、它两边的邻近色、底色），早上偏暖一点，夜里压深一点。开了「减弱动态效果」就不动
struct Flow: View {
    @Environment(\.paint) private var paint
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.scenePhase) private var phase
    var paused = false      // 页面被盖住、切到别的标签时停下，不白耗电

    var body: some View {
        let c = Flow.colors(paint, hour: Calendar.current.component(.hour, from: .now))
        Group {
            if still { Flow.mesh(c, 0) }
            else { TimelineView(.animation(minimumInterval: 1 / 24, paused: paused || phase != .active)) { t in Flow.mesh(c, t.date.timeIntervalSinceReferenceDate) } }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    /// 四个颜色：主色、两个邻近色、底色。都往底色里掺，字照样看得清
    static func colors(_ p: Paint, hour: Int) -> [RGB] {
        let base = p.ground[1]
        let seed = p.accent.vivid > 0.2 ? p.accent : RGB(r: 0.42, g: 0.36, b: 0.9)      // 主色是黑白灰的时候，用一个默认的靛色
        let pole = p.dark ? RGB.black : .white
        let k = p.dark ? 0.6 : 0.42
        func tone(_ x: RGB, _ k: Double) -> RGB { base.mix(x.mix(pole, p.dark ? 0.3 : 0.4), k) }
        var all = [tone(seed, k), tone(seed.turned(48), k * 0.92), tone(seed.turned(-42), k * 0.85), base]
        if (5..<11).contains(hour) { all = all.map { $0.mix(RGB(r: 1, g: 0.72, b: 0.5), 0.1) } }                 // 早上：暖一点
        else if hour >= 22 || hour < 5 { all = all.map { $0.mix(p.dark ? RGB(r: 0.04, g: 0.03, b: 0.12) : RGB(r: 0.86, g: 0.86, b: 0.96), 0.16) } }      // 深夜：沉一点
        return all
    }

    static func mesh(_ c: [RGB], _ t: Double) -> MeshGradient {
        func w(_ k: Double, _ s: Double = 0.12) -> Float { Float(sin(t / 5 + k) * s) }
        let pts: [SIMD2<Float>] = [
            [0, 0], [0.5 + w(1), 0], [1, 0],
            [0, 0.5 + w(2)], [0.5 + w(3, 0.2), 0.5 + w(4, 0.2)], [1, 0.5 + w(5)],
            [0, 1], [0.5 + w(6), 1], [1, 1],
        ]
        let cols = [c[0], c[3].mix(c[0], 0.35), c[1],
                    c[3].mix(c[0], 0.5), c[1].mix(c[2], 0.5), c[3].mix(c[1], 0.3),
                    c[2], c[3].mix(c[2], 0.45), c[0].mix(c[1], 0.5)]
        return MeshGradient(width: 3, height: 3, points: pts, colors: cols.map(\.color))
    }
}

/// 照片上蒙的那层至少要多厚：浅色模式蒙白、深色模式蒙黑，蒙完以后最亮（深色）、最暗（浅色）的地方也要跟字分得开。
/// 用户调的「遮罩」比这个薄就按这个来——字看得清这件事系统自己管，不交给用户。照片按名字算一次记着
enum PhotoVeil {
    private static var seen: [String: (dim: Double, bright: Double)] = [:]

    static func least(_ name: String, _ image: UIImage, dark: Bool) -> Double {
        let s = seen[name] ?? spread(image)
        seen[name] = s
        return need(dim: s.dim, bright: s.bright, dark: dark)
    }

    /// 蒙完的亮度 = 照片 ×（1 − a）+ 蒙层 × a。深色：亮的那些地方压到 0.18 以下（白字够清楚）；浅色：暗的那些地方提到 0.3 以上（黑字够清楚）
    nonisolated static func need(dim: Double, bright: Double, dark: Bool) -> Double {
        let a = dark ? (bright <= 0.18 ? 0 : 1 - 0.18 / bright) : (dim >= 0.3 ? 0 : (0.3 - dim) / (1 - dim))
        return min(max(a, 0), 0.85)
    }

    /// 照片的亮度分布：暗的那头（四分之一处）和亮的那头（四分之三处），按人眼的亮度算
    nonisolated static func spread(_ image: UIImage) -> (dim: Double, bright: Double) {
        let w = 24, h = 24
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let cg = image.cgImage else { return (0.5, 0.5) }
        px.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        func lin(_ v: UInt8) -> Double { let c = Double(v) / 255; return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let lum = stride(from: 0, to: px.count, by: 4).map { 0.2126 * lin(px[$0]) + 0.7152 * lin(px[$0 + 1]) + 0.0722 * lin(px[$0 + 2]) }.sorted()
        return (lum[lum.count / 4], lum[lum.count * 3 / 4])
    }
}

struct Ground: View {
    @Environment(\.paint) private var paint
    @Environment(Home.self) private var home
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        if let n = paint.photo, let d = home.picture(n), let img = UIImage(data: d) {
            // 自己的照片：铺满、按说的糊一点，再蒙一层底色，字才看得清
            Color.clear
                .overlay { Image(uiImage: img).resizable().scaledToFill().blur(radius: paint.blur) }
                .overlay { paint.ground[1].color.opacity(max(paint.dim, PhotoVeil.least(n, img, dark: paint.dark))) }
                .clipped()
                .ignoresSafeArea()
                .accessibilityHidden(true)
        } else {
            plain
        }
    }

    private var plain: some View {
        Group {
            if let m = paint.mesh {
                if m == "flow" && !still {
                    TimelineView(.animation(minimumInterval: 1 / 30)) { t in Ground.mesh(paint, t.date.timeIntervalSinceReferenceDate) }
                } else {
                    Ground.mesh(paint, 0)
                }
            } else {
                LinearGradient(colors: paint.ground.map(\.color), startPoint: paint.sweep.from, endPoint: paint.sweep.to)
            }
        }
        .ignoresSafeArea()
    }

    /// 3×3 的网格：上中下三排用底色的三段，中间几点慢慢游，边上钉住
    static func mesh(_ p: Paint, _ t: Double) -> MeshGradient {
        let g = p.ground, s = 0.06
        func wob(_ k: Double) -> Float { Float(sin(t / 7 + k) * s) }
        let pts: [SIMD2<Float>] = [
            [0, 0], [0.5 + wob(1), 0], [1, 0],
            [0, 0.5 + wob(2)], [0.5 + wob(3), 0.5 + wob(4)], [1, 0.5 + wob(5)],
            [0, 1], [0.5 + wob(6), 1], [1, 1],
        ]
        let row = { (c: RGB, k: Double) -> [Color] in [c.mix(g[1], 0.15 + 0.1 * sin(t / 9 + k)).color, c.color, c.mix(g[1], 0.2).color] }
        return MeshGradient(width: 3, height: 3, points: pts, colors: row(g[0], 0) + row(g[1], 2) + row(g[2], 4))
    }
}

/// 列表和表单的底
struct Floor: ViewModifier {
    @Environment(\.paint) private var paint
    @Environment(\.shownScheme) private var shown
    @Environment(\.frosted) private var frosted
    @Environment(Home.self) private var home
    var page = ""      // 用哪一页的装饰（不写：不带哪一页的；设置不跟主题，以前存的设置页装饰也不再画到别处）
    var bare = false           // 嵌在别的页面里（主题页下半截）：自己不画底，跟外面用同一个底
    var top = false            // 标签上的顶层页（作品）：默认外观下也跟首页、对话页用同一个底，不用分组列表自带的灰底，三个标签切过去底色不跳
    func body(content: Content) -> some View {
        // 设置这一类页面：底是毛玻璃，不铺主题的底。导航里每一页自己还有一层不透明的系统底，也要撤掉，不然毛玻璃全被它挡住
        // 浅色压暗一点点：后面要是白页面，白格子也看得出边
        if frosted { content.scrollContentBackground(.hidden).background { Color.black.opacity(shown == .dark ? 0 : 0.035).ignoresSafeArea() }.containerBackground(.clear, for: .navigation).environment(\.ownGround, false) }
        else { themed(content) }
    }

    @ViewBuilder private func themed(_ content: Content) -> some View {
        let d = paint.decor[page]
        let soft = paint.surface == "raised"      // 浮雕换了柔和的底：列表页也铺它，不用系统的灰
        let ground = page == "past" ? Poster.own(paint, good: { Poster.good($0, in: home) }) : d.flatMap { $0.ground ? $0 : nil }      // 对话列表没单独设过：跟首页
        let own = paint.own || d != nil || ground != nil || soft
        let flat = top && !own
        content.scrollContentBackground(own || bare || flat ? .hidden : .automatic).environment(\.ownGround, own || bare).environment(\.overPhoto, ground?.photo != nil).background {
            if own || flat, !bare {
                ZStack {
                    if let ground { PageGround(look: ground) } else if paint.own || soft || flat { Ground().ignoresSafeArea() } else { Color(.systemGroupedBackground).ignoresSafeArea() }
                    if let s = d?.stickers, !s.isEmpty, home.decorating != page { Stickers(stickers: s) }
                }
            }
        }
    }
}

/// AI 动过手以后，聊天里留下的：样子有几个就摆出来挑，换了一个就能改回去，记了事能点开看
struct Trace: View {
    @Environment(Home.self) private var home
    @Environment(\.colorScheme) private var scheme
    let bubble: Bubble
    let act: Act

    var body: some View {
        let looks = act.looks
        if let m = act.meme {
            MemeView(id: m)
        } else if looks.count > 1, !act.refused {
            VStack(alignment: .leading, spacing: 14) {
                LazyVGrid(columns: [GridItem(spacing: 14), GridItem()], spacing: 18) {
                    ForEach(Array(looks.enumerated()), id: \.offset) { _, l in
                        let next = home.fixed(l, copy: false, at: bubble).over(home.look)      // 只是摆出来看：点中了才拷一份图
                        Spot { home.pick(home.fixed(l, at: bubble).over(home.look), act, in: bubble, from: $0) } label: { Sample(look: next, paint: Paint(next, dark: scheme == .dark), on: next == home.look) }
                    }
                }
                .disabled(home.tweaking)
                .sensoryFeedback(.selection, trigger: home.look) { _, new in new.haptics != false }
                if home.worn == bubble.key(act) { changed }
            }
        } else if Home.mute(act) {
            HStack(spacing: 14) {
                Text("提醒未设置：Yowo 没有通知权限").foregroundStyle(.secondary)
                Button("前往设置") { if let u = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(u) } }
            }
            .font(.ui(.subheadline))
        } else if act.job != nil {
            JobCard(bubble: bubble, act: act)
        } else if act.ticket != nil {
            Receipt(bubble: bubble, act: act)
        } else if act.result.hasPrefix("对方还没同意"), let w = Home.asked(act.result) {
            AskCard(act: act, kind: w.kind, id: w.id, ai: w.ai, name: w.kind == "carried" ? (home.hold.all().first { $0.id == w.id }?.about ?? String(localized: "此资料")) : w.kind == "mcp" ? (Mcp.servers.first { $0.id == w.id }?.name ?? String(localized: "MCP 服务")) : (home.things.first { "\($0.root)" == w.id }.map { String(localized: "\($0.name) 中存储的数据") } ?? String(localized: "此数据")))
        } else if act.name == "make_file", let name = Home.madeFile(act.result) {
            FileCard(name: name, uid: act.uid, far: bubble.far)
        } else if act.name == "make" {
            if let u = act.uid, let t = home.things.last(where: { $0.uid == u }) { Cover(thing: t) }
            else if act.uid != nil, bubble.far { if act.result.hasPrefix("做好了") { Away(name: act.thing, icon: "square.grid.2x2").padding(12).card() } }      // 没过来、在别处删了的：不拿这台上同名的顶
            else if let r = act.root { if let t = home.things.last(where: { $0.root == r }) { Cover(thing: t) } }
            else if let t = home.made(act.thing), home.first(t.root) < (bubble.at ?? .now).addingTimeInterval(1800) { Cover(thing: t) }      // 说这句以后才做的同名应用，不是这一个（原来那个删掉了）
        } else if act.name == "change_data", act.result.hasPrefix("改好了") {
            if act.result.contains("对方撤销了") { Label("已撤销，数据已恢复到修改前", systemImage: "arrow.uturn.backward").font(.ui(.subheadline)).foregroundStyle(.secondary) }
            else {
                VStack(alignment: .leading, spacing: 4) {
                    Button("撤销此次修改", systemImage: "arrow.uturn.backward") { Task { await home.undoData(act, in: bubble) } }.font(.ui(.subheadline))
                    if let n = home.undoNote { Text(n).font(.ui(.caption)).foregroundStyle(.red) }
                }
            }
        } else if act.name == "photos" || act.name.hasPrefix(Mcp.prefix), let shot = act.shot {
            PictureStrip(names: [shot], leading: true)
        } else if act.name == "draw", let shot = act.shot {
            DrawnPicture(name: shot)
        } else if act.name == "film", let name = Reel.named(act.result) {
            if bubble.far { Away(name: name).padding(12).card() } else { FilmCard(name: name) }
        } else if act.name == "start_group", let g = Home.groupMade(act.result) {
            if home.entries.contains(where: { $0.id == g }) || home.id == g { Button("打开群聊", systemImage: "person.2") { home.open(g) }.font(.ui(.subheadline)) }
            else { Label("群聊已删除", systemImage: "person.2").font(.ui(.subheadline)).foregroundStyle(.secondary) }
        } else if act.name == "remember", act.result.hasPrefix("记下了") {
            SavedChip(act: act, bubble: bubble)
        } else if home.worn == bubble.key(act) { changed }
    }

    /// 刚换了样子：能撤、能自己调。次要的：小字、灰的，不抢正文
    private var changed: some View {
        HStack(spacing: 16) {
            Button("撤销", systemImage: "arrow.uturn.backward") { home.back() }
            Button("手动调整", systemImage: "slider.horizontal.3") { home.styling = true }
        }
        .font(.ui(.footnote)).foregroundStyle(.secondary).buttonStyle(.plain)
        .disabled(home.tweaking)
    }
}

/// 知道自己在屏幕哪儿的按钮
private struct Spot<Label: View>: View {
    let act: (CGPoint) -> Void
    @ViewBuilder let label: Label
    @State private var at = CGPoint.zero

    var body: some View {
        Button { act(at) } label: { label }
            .buttonStyle(.plain).accessibilityIdentifier("样子")
            .onGeometryChange(for: CGPoint.self) { let f = $0.frame(in: .global); return CGPoint(x: f.midX, y: f.midY) } action: { at = $0 }
    }
}

struct Sample: View {
    @Environment(Home.self) private var home
    let look: Look
    let paint: Paint
    let on: Bool

    var body: some View {
        VStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 10) {
                Text("晚上吃什么").foregroundStyle(paint.mineFlat.color)
                    .padding(.horizontal, 11).padding(.vertical, 7)
                    .background(paint.mine.color, in: .rect(cornerRadius: min(paint.corner, 16)))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                Text("想吃热的，\n还是凉的？").foregroundStyle(paint.theirInk.color).lineSpacing(2)
                    .padding(.horizontal, paint.theirs == nil ? 2 : 11).padding(.vertical, paint.theirs == nil ? 0 : 7)
                    .background(paint.theirs?.color ?? .clear, in: .rect(cornerRadius: min(paint.corner, 16)))
                Spacer(minLength: 0)
                Circle().fill(paint.accent.color).frame(width: 22, height: 22).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(.ui(.footnote)).fontDesign(look.design).padding(13).frame(height: 168)
            .background {
                ZStack {
                    LinearGradient(colors: paint.ground.map(\.color), startPoint: .top, endPoint: .bottom)
                    if let t = home.thing(look.scene) { Still(thing: t) }
                }
                .clipShape(.rect(cornerRadius: 24))
            }
            .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(on ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.separator)), lineWidth: on ? 2.5 : 0.5) }
            Text(look.name ?? "").font(.ui(.subheadline))
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore).accessibilityLabel(look.name ?? String(localized: "外观")).accessibilityIdentifier("样子").accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

/// 「已保存到记忆」：按这条记忆现在的样子显示（在记忆页确认保留了，这里也跟着变）
private struct SavedChip: View {
    @Environment(Home.self) private var home
    let act: Act
    let bubble: Bubble
    @State private var pending: Bool?
    @State private var gone = false      // 后来删了
    @State private var now: String?      // 这条现在写着什么：存过以后可能改过

    var body: some View {
        let input = JSON.read(act.input)
        Button(gone ? "记忆已删除" : (pending ?? act.result.hasPrefix("记下了，但")) ? "已保存 · 待确认" : "已保存到记忆", systemImage: gone ? "bookmark.slash" : "bookmark") {
            home.recallFocus = (now ?? input?["text"] as? String).map { String(($0.split(whereSeparator: \.isNewline).first ?? "").prefix(24)) } ?? ""      // 只拿第一行：记忆里的换行还在，接起来就对不上了
            let who = bubble.who.isEmpty ? home.mind?.id : bubble.who
            if ["me", "us"].contains(input?["about"] as? String ?? ""), home.minds.contains(where: { $0.id == who }) { home.recallAI = who }      // 关于它自己、你们俩的：直接看「关于它」。那家断开了的列在「关于你」
            home.recalling = true
        }
        .font(.ui(.subheadline)).foregroundStyle(.secondary).disabled(gone)
        .task(id: home.memoryVersion) {      // 回执里写着编号：按编号看它现在确认了没有
            guard let hit = act.result.firstMatch(of: /#(\d+)·/), let n = Int(hit.output.1), let vault = home.vault,
                  let m = try? await vault.memo(n: n) else { return }
            gone = m.head.status == .forgotten
            (pending, now) = (m.head.facts.review != .accepted, m.text)
        }
    }
}

/// 现在整个 app 用哪个字（PostScript 名）。nil 用系统的。Skin 每次算好放进来，Font.ui 照它出字
enum FontFace {
    nonisolated(unsafe) static var now: String?
    /// 各种字号在默认大小下是几磅（跟系统一样），换了字也跟着「字号」缩放
    nonisolated static func size(_ s: Font.TextStyle) -> CGFloat {
        switch s {
        case .largeTitle: 34; case .title: 28; case .title2: 22; case .title3: 20; case .headline, .body: 17
        case .callout: 16; case .subheadline: 15; case .footnote: 13; case .caption: 12; case .caption2: 11
        @unknown default: 17
        }
    }
}

extension View {
    /// 列表里一组的小标题、底下的说明。系统本来会配好，可主题换了字体以后，它俩会跟着变成正文那一号（说明变得跟正文一样大、标题不粗了），自己写明
    func head() -> some View { font(.ui(.headline)) }
    func foot() -> some View { font(.ui(.footnote)).foregroundStyle(.secondary) }
}

extension Font {
    /// 跟着「字体」走的字：选了圆体、宋体、楷体或者导入的字，所有字一起换；没选就是系统的那一号
    nonisolated static func ui(_ s: Font.TextStyle) -> Font {
        guard let n = FontFace.now else { return .system(s) }
        let f = Font.custom(n, size: FontFace.size(s), relativeTo: s)
        return s == .headline ? f.weight(.semibold) : f
    }
}

/// 中文字体：手机上自带的只有苹方。圆体、宋体、楷体是苹果提供下载的系统字体，第一次选的时候下（几兆），下好以后一直能用
@Observable final class Faces {
    static let shared = Faces()
    static let families: [String: String] = ["round": "Yuanti SC", "serif": "Songti SC", "kai": "Kaiti SC"]
    private(set) var ready: [String: String] = [:]      // 哪一种 → 字的名字
    private(set) var loading: Set<String> = []
    private(set) var failed: Set<String> = []

    /// 这一种现在能不能用：能用给名字
    func face(_ kind: String?) -> String? {
        guard let kind, let fam = Faces.families[kind] else { return nil }
        return ready[kind] ?? Faces.installed(fam)      // 以前下过：开一次就认得（这里只看不改，画界面的时候改状态会来回刷）
    }

    func fetch(_ kind: String?) {
        guard let kind, let fam = Faces.families[kind], face(kind) == nil, !loading.contains(kind) else { return }
        loading.insert(kind); failed.remove(kind)
        Faces.download(fam) { Task { @MainActor in Faces.shared.landed(kind, fam) } }
    }

    private func landed(_ kind: String, _ fam: String) {
        loading.remove(kind)
        if let n = Faces.installed(fam) { ready[kind] = n } else { failed.insert(kind) }
    }

    nonisolated static func installed(_ family: String) -> String? {
        let names = UIFont.fontNames(forFamilyName: family)
        return names.first { $0.hasSuffix("Regular") } ?? names.first
    }

    /// 请系统去下：下完（成不成都算）回 done。回调在别的线程上，所以这里不归主线程管
    nonisolated static func download(_ family: String, done: @escaping @Sendable () -> Void) {
        let once = Once(done)
        let d = UIFontDescriptor(fontAttributes: [.family: family])
        let started = CTFontDescriptorMatchFontDescriptorsWithProgressHandler([d] as CFArray, nil) { state, _ in
            if state == .didFinish { once.fire() }      // 出错也会走到这一步：成没成由 installed 去看
            return true
        }
        if !started { once.fire() }
    }

    /// 只回一次
    nonisolated private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done: (@Sendable () -> Void)?
        init(_ f: @escaping @Sendable () -> Void) { done = f }
        func fire() { lock.lock(); let f = done; done = nil; lock.unlock(); f?() }
    }
}

/// 换成自己图片的按钮：画那张抠好的图（透明的地方透出底下）
struct ButtonPic: View {
    @Environment(Home.self) private var home
    let name: String
    var side: CGFloat = 30
    private static var seen: [String: UIImage] = [:]      // 标签栏按着滑的时候一直重画：图解一次记着
    var body: some View {
        if let img = ButtonPic.seen[name] ?? home.picture(name).flatMap({ UIImage(data: $0) }) {
            Image(uiImage: img).resizable().scaledToFit().frame(width: side, height: side)
                .onAppear { ButtonPic.seen[name] = img }
        } else { Color.clear.frame(width: side, height: side) }
    }
}
