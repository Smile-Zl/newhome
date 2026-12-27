import SwiftUI

/// 表面：盖在页面底上的卡片、列表的行、资料库的格子。跟着「外观 → 表面」走，选一档全 app 一起变：
/// native 原生（系统默认的样子）、solid 实色、frosted 磨砂、liquid 液态玻璃、clear 透明。
/// 页面的底（照片、颜色、纸）是另一回事，两样可以随便搭
struct SurfaceFill<S: Shape>: View {
    @Environment(\.paint) private var paint
    @Environment(\.accessibilityReduceTransparency) private var opaque      // 手机开了「降低透明度」：一律实底
    @Environment(\.frosted) private var frosted
    @Environment(\.overPhoto) private var overPhoto
    @Environment(\.colorScheme) private var scheme
    let shape: S
    var dense = false      // 长列表的行、成片的格子：不用真玻璃（一行一块滑起来会卡），用颜色相近的半透明底

    var body: some View {
        let k = paint.surfaceAlpha, tone = paint.soft.color
        switch frosted ? "frosted" : opaque && paint.surface != "native" ? "opaque" : paint.surface {
        case "frosted": shape.fill(Frost.row(scheme))      // 设置这一类页面：不跟材质
        case "opaque": shape.fill(tone)
        case "liquid":
            if dense { shape.fill(.ultraThinMaterial.opacity(0.75)).overlay { shape.fill(tone.opacity(0.22 * k)) } }
            else { Color.clear.glassEffect((paint.surfaceKind == "clear" ? Glass.clear : .regular).tint(tone.opacity((paint.surfaceKind == "clear" ? 0.12 : paint.surfaceKind == "tinted" ? 0.7 : 0.35) * k)), in: shape) }
        case "raised":
            // 浮雕（新拟态）：跟底一个颜色的一块，左上一层白光、右下一层灰影，边上一圈左上亮右下暗——鼓起来。
            // 底是 Paint 换好的柔和灰（或者自己配的纯色）；放了照片，底是照片上那层蒙色，再透一点照片，靠边和底下的影子立起来
            let rim = LinearGradient(colors: [.white.opacity(paint.dark ? 0.25 : 0.95), .clear, .black.opacity(paint.dark ? 0.5 : 0.14)], startPoint: .topLeading, endPoint: .bottomTrailing)
            shape.fill(paint.ground[1].color.opacity(paint.photo == nil && !overPhoto ? 1 : 0.82))
                .overlay { shape.stroke(rim, lineWidth: dense ? 1 : 1.4) }
                .modifier(Embossed(dense: dense))
        case "neon": NeonFill(shape: shape, dense: dense)
        case "paper":
            // 纸张：比底色白一点的一张纸，底下一道很轻的影子，像贴上去的
            shape.fill(paint.dark ? paint.soft.color : Color.white.opacity(0.94))
                .shadow(color: .black.opacity(paint.dark ? 0.4 : 0.1 * (0.4 + 0.6 * k)), radius: dense ? 1.5 : 3, x: 0, y: dense ? 1 : 2)
        default:
            // 默认：配了自己的底色，就用主题里那个浅一点的颜色；没配，用系统的
            if paint.own { shape.fill(tone) } else { shape.fill(.fill.tertiary) }
        }
    }
}

/// 浮雕的光影。纯色底：左上一点受光、右下一点影子，跟底一个颜色的块就鼓起来了。
/// 照片上不能打白光：照片有明有暗，白光看着像在发光，只留底下一道影子。范围都收得小，列表每一行会把超出去的切掉
struct Embossed: ViewModifier {
    @Environment(\.paint) private var paint
    @Environment(\.overPhoto) private var overPhoto
    var dense = false
    func body(content: Content) -> some View {
        if paint.photo != nil || overPhoto {
            content.shadow(color: .black.opacity(paint.dark ? 0.5 : 0.28), radius: dense ? 2 : 5, x: 0, y: dense ? 1 : 3)
        } else {
            let r: CGFloat = dense ? 3 : 6, o: CGFloat = dense ? 2 : 4
            content
                .shadow(color: .white.opacity(paint.dark ? 0.06 : 0.85), radius: r, x: -o, y: -o)
                .shadow(color: .black.opacity(paint.dark ? 0.55 : 0.18), radius: r, x: o, y: o)
        }
    }
}

/// 霓虹：半透明的暗底，边上一圈细灯管，外面一层光晕（亮度跟着「浓淡」）。
/// 灯的颜色四种排法：渐变（一圈从第一个颜色过渡到最后一个）、单色、轮流（卡片挨个换色）、按种类（同一类一个颜色）
struct NeonFill<S: Shape>: View {
    @Environment(\.paint) private var paint
    @Environment(\.neonSlot) private var slot
    @Environment(\.neonKind) private var kind
    @Environment(\.accessibilityReduceMotion) private var still
    let shape: S
    let dense: Bool
    var ring = false      // 只画灯，不画底

    var body: some View {
        if paint.neonFlow, !still, !ProcessInfo.processInfo.isLowPowerModeEnabled {
            TimelineView(.animation(minimumInterval: 1 / 30)) { t in lit(t.date.timeIntervalSinceReferenceDate) }
        } else { lit(nil) }
    }

    private func lit(_ t: Double?) -> some View {
        let cs = paint.neonColors.map(\.color)
        let k = paint.surfaceAlpha
        var pulse = 1.0
        let tube: AnyShapeStyle
        if paint.neonStyle == "fade", cs.count > 1 {
            if let t { tube = AnyShapeStyle(AngularGradient(colors: cs + [cs[0]], center: .center, angle: .degrees(t.truncatingRemainder(dividingBy: 6) * 60))) }      // 流动：沿着边转，六秒一圈
            else { tube = AnyShapeStyle(LinearGradient(colors: cs, startPoint: .topLeading, endPoint: .bottomTrailing)) }
        } else {
            let n = paint.neonStyle == "one" ? 0 : paint.neonStyle == "kind" ? (kind ?? slot) : slot
            tube = AnyShapeStyle(cs[((n % cs.count) + cs.count) % cs.count])
            if let t { pulse = 0.6 + 0.4 * (sin(t * 2.2 + Double(n)) + 1) / 2 }      // 流动：一明一暗，几张卡错开
        }
        return ZStack {
            if !ring { shape.fill(paint.dark ? Color.black.opacity(0.45) : Color.white.opacity(0.72)) }
            shape.stroke(tube, lineWidth: dense ? 2.5 : 3).blur(radius: dense ? 1.5 + 4 * k : 2 + 10 * k).opacity((paint.dark ? 0.95 : 0.55) * k * pulse)      // 光晕：浅色底上收一点，不然发脏；亮度调低光晕跟着淡。成片的行光晕小一点，不糊成一片
            shape.stroke(tube, lineWidth: dense ? 1.1 : 1.4).opacity((0.45 + 0.55 * k) * (0.6 + 0.4 * pulse))
        }
    }
}

nonisolated enum Neon {
    /// 开了「流动」却不会动：是系统那边停的，告诉一声是哪一个
    @MainActor static var halted: String? {
        if UIAccessibility.isReduceMotionEnabled { return String(localized: "系统已开启“减弱动态效果”，灯光不会流动。") }
        return ProcessInfo.processInfo.isLowPowerModeEnabled ? String(localized: "低电量模式下，灯光不会流动。") : nil
    }
    static let room: CGFloat = 30      // 光晕散到哪儿才看不出来（模糊 12）：放在列表一行里的卡片，上下要留这么多，不然光被这一行的边齐齐切断（12-20 她在 iPad 上看见的）
    static let defaults = ["#22D3EE", "#F472B6", "#A78BFA"]      // 青、粉、紫
    static let styles: [(key: String, name: String)] = [("fade", String(localized: "渐变")), ("one", String(localized: "单色")), ("cycle", String(localized: "轮流")), ("kind", String(localized: "按种类"))]
}

extension EnvironmentValues {
    @Entry var overPhoto = false       // 这一页自己放了照片当背景（主题没放）
    @Entry var flowing = false         // 这一条正往外写着
    @Entry var frosted = false         // 设置这一类页面：不跟主题，毛玻璃底上用系统的样子
    @Entry var groundBehind = false    // iPad 左右分栏：聊天的底由外面整屏铺（列表那块玻璃底下也是它），聊天自己不画
    @Entry var neonSlot: Int = 0       // 霓虹「轮流」：这张卡排第几
    @Entry var neonKind: Int? = nil    // 霓虹「按种类」：这张卡是哪一类（不写按排第几）
}

/// 列表里的一行（或者一整组）：原生档不动系统的行底；选了别的档，行底跟着表面走
private struct ThemedRow: ViewModifier {
    @Environment(\.paint) private var paint
    @Environment(\.ownGround) private var ownGround
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.frosted) private var frosted
    @Environment(\.colorScheme) private var scheme
    let clear: Bool      // 原生档下这一行本来就是透明的（对话列表那种直接铺在页面上的行）

    func body(content: Content) -> some View {
        if frosted { content.listRowBackground(clear ? Color.clear : Frost.row(scheme)) }      // 设置这一类页面：系统的行，半透明透出毛玻璃
        else if paint.surface == "neon", !opaque { content.listRowBackground(NeonRow()) }      // 霓虹：一组连着的行只在外面亮一圈（开了「降低透明度」走下面的实底）
        else if paint.surface != "native" { content.listRowBackground(SurfaceFill(shape: Rectangle(), dense: true)) }
        else if clear { content.listRowBackground(Color.clear) }
        else if ownGround { content.listRowBackground(paint.soft.color) }      // 底是自己画的：系统的白卡片落在白底上看不见，换成比底色深一点点的
        else { content }
    }
}

extension View {
    /// 一张卡片、一个格子的底
    func surface(_ corner: CGFloat = 18, dense: Bool = false) -> some View {
        background { SurfaceFill(shape: RoundedRectangle(cornerRadius: corner, style: .continuous), dense: dense) }
    }

    /// 列表的行底跟着表面走。写在行上，或者写在包着几个 Section 的 Group 上
    func themedRow(clear: Bool = false) -> some View { modifier(ThemedRow(clear: clear)) }
}

/// 设置、外观这一类页面：颜色、材质、壁纸都不跟主题（主题配坏了，也能进来改回去）。
/// 底是毛玻璃，透出后面的页面；行是系统的样子，半透明一点；开关这些用系统的蓝。字体、字号、深浅色照旧跟着
struct Frosted: ViewModifier {
    @Environment(\.shownScheme) private var shown
    func body(content: Content) -> some View {
        content.environment(\.frosted, true).tint(.blue).foregroundStyle(Color.primary)
            .presentationBackground(shown == .dark ? AnyShapeStyle(.thickMaterial) : AnyShapeStyle(.ultraThinMaterial))      // 深色用厚一档：后面要是有白便签、白照片，薄的会透出一团亮，白字压在上面看不清。 直接给材质：自己画一块材质垫上去，透出来的颜色会发灰
    }
}

enum Frost {
    /// 一格的颜色：比底亮一档，看得出是一格一格的。深色不能用系统那个深灰，跟毛玻璃差不多黑，会糊成一片
    static func row(_ s: ColorScheme) -> Color { .white.opacity(s == .dark ? 0.11 : 0.6) }
}

/// 选了霓虹：输入框外面也亮一圈灯（底下照旧是玻璃）。别的材质什么都不画
struct NeonRing<S: Shape>: View {
    @Environment(\.paint) private var paint
    let shape: S
    var body: some View { if paint.surface == "neon" { NeonFill(shape: shape, dense: false, ring: true).allowsHitTesting(false) } }
}

/// 选了霓虹：大标题像一块灯牌，字外面一圈彩色的光，颜色、流动、亮度跟着霓虹的设置。
/// 深色底上字芯发白（灯管亮着的样子）；浅色底上字还是正文色，只留光，不然看不清。别的材质原样
struct NeonSign: ViewModifier {
    @Environment(\.paint) private var paint
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        if paint.surface != "neon" { content }
        else if paint.neonFlow, !still, !ProcessInfo.processInfo.isLowPowerModeEnabled {
            TimelineView(.animation(minimumInterval: 1 / 30)) { t in lit(content, t.date.timeIntervalSinceReferenceDate) }
        } else { lit(content, nil) }
    }

    private func lit(_ content: Content, _ t: Double?) -> some View {
        let cs = paint.neonColors.map(\.color)
        let k = paint.surfaceAlpha
        var pulse = 1.0
        let tube: AnyShapeStyle
        if paint.neonStyle == "fade", cs.count > 1 {
            let p = t.map { ($0 / 6).truncatingRemainder(dividingBy: 1) } ?? 0      // 流动：颜色从右往左走，六秒一轮
            tube = AnyShapeStyle(LinearGradient(colors: cs + cs + [cs[0]], startPoint: UnitPoint(x: -p, y: 0.5), endPoint: UnitPoint(x: 2 - p, y: 0.5)))
        } else {
            tube = AnyShapeStyle(cs.first ?? paint.accent.color)
            if let t { pulse = 0.6 + 0.4 * (sin(t * 2.2) + 1) / 2 }      // 流动：一明一暗
        }
        let glow = (paint.dark ? 0.95 : 0.6) * k * pulse
        return ZStack {
            content.foregroundStyle(tube).blur(radius: 6 + 10 * k).opacity(glow).accessibilityHidden(true)      // 远处的光晕
            content.foregroundStyle(tube).blur(radius: 2).opacity(glow).accessibilityHidden(true)               // 贴着字的光
            if paint.dark {
                content.foregroundStyle(tube).overlay { content.foregroundStyle(.white.opacity(0.55)).accessibilityHidden(true) }
            } else {
                content
            }
        }
    }
}

/// 霓虹的列表：同一组连着的几行只在外面亮一圈，行和行之间不亮。
/// 列表底下是系统的格子列表：直接问它「我是这一组的第几行」——第一行画上边和上面两个圆角，最后一行画下边，中间的只画两边
private struct NeonRow: View {
    @Environment(\.paint) private var paint
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        NeonRowLine(colors: (paint.neonStyle == "one" ? Array(paint.neonColors.prefix(1)) : paint.neonColors).map { UIColor($0.color) },
                    k: paint.surfaceAlpha, dark: paint.dark, flow: paint.neonFlow && !still && !ProcessInfo.processInfo.isLowPowerModeEnabled)
    }
}

private struct NeonRowLine: UIViewRepresentable {
    let colors: [UIColor]
    let k: Double
    let dark: Bool
    let flow: Bool

    func makeUIView(context: Context) -> LineView { LineView() }
    func updateUIView(_ v: LineView, context: Context) { (v.colors, v.k, v.dark, v.flow) = (colors, k, dark, flow); v.setNeedsLayout() }

    /// 一行的底和灯都在这里画：底只铺到灯管里面（外面不留一圈白边），灯是一整组连着的渐变，开了「流动」颜色顺着转
    final class LineView: UIView {
        var colors: [UIColor] = []
        var k = 1.0
        var dark = true
        var flow = false
        private let fill = CAShapeLayer(), glow = CAShapeLayer(), line = CAShapeLayer(), tube = CAGradientLayer()
        private var watching: NSKeyValueObservation?
        private weak var list: UICollectionView?
        private var made = ""      // 现在的动画是照哪套颜色、浓淡做的

        /// 所有行按同一个钟走：起点对齐到整周期，新滚进来的行跟已经在亮的行颜色接得上
        static func inStep(_ a: CAAnimation, on l: CALayer) {
            let now = l.convertTime(CACurrentMediaTime(), from: nil)
            a.beginTime = now - fmod(CACurrentMediaTime(), a.duration * (a.autoreverses ? 2 : 1))
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
            glow.fillColor = nil; glow.lineWidth = 2.5; glow.shadowOffset = .zero
            line.fillColor = nil; line.lineWidth = 1.2; line.strokeColor = UIColor.white.cgColor
            tube.mask = line
            layer.addSublayer(fill); layer.addSublayer(glow); layer.addSublayer(tube)
        }
        required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() { super.didMoveToWindow(); setNeedsLayout() }

        override func layoutSubviews() {
            super.layoutSubviews()
            let s = spot()
            let path = LineView.edge(bounds, top: s.top, bottom: s.bottom, r: s.r)
            CATransaction.begin(); CATransaction.setDisableActions(true)
            fill.path = LineView.inside(bounds, top: s.top, bottom: s.bottom, r: s.r).cgPath
            fill.fillColor = (dark ? UIColor.black.withAlphaComponent(0.45) : UIColor.white.withAlphaComponent(0.72)).cgColor
            let c0 = colors.first ?? .systemTeal
            glow.path = path.cgPath
            glow.strokeColor = c0.cgColor; glow.shadowColor = c0.cgColor
            glow.shadowRadius = 2 + 5 * k; glow.shadowOpacity = Float((dark ? 0.95 : 0.55) * k); glow.opacity = Float(0.55 * k)
            // 渐变铺满整一组（不是这一行）：一组上下颜色是连着过渡的
            let whole = s.group ?? bounds
            tube.frame = whole; line.frame = tube.bounds
            let shifted = UIBezierPath(cgPath: path.cgPath); shifted.apply(CGAffineTransform(translationX: -whole.minX, y: -whole.minY)); line.path = shifted.cgPath
            let cs = (colors.count > 1 ? colors : [c0, c0]).map(\.cgColor)
            tube.colors = cs
            tube.startPoint = CGPoint(x: 0, y: 0); tube.endPoint = CGPoint(x: 1, y: 1)
            tube.opacity = Float(0.45 + 0.55 * k)
            CATransaction.commit()
            // 流动：颜色一格一格往前挪，六秒转一圈（单色就一明一暗）
            let key = colors.map(\.description).joined() + "\(k)\(flow)"
            if key != made {      // 换了颜色、浓淡：动画重做
                made = key
                tube.removeAnimation(forKey: "flow"); glow.removeAnimation(forKey: "flow")
                if flow, colors.count > 1 {
                    let a = CAKeyframeAnimation(keyPath: "colors")
                    a.values = (0...cs.count).map { i in (0..<cs.count).map { cs[($0 + i) % cs.count] } }
                    a.duration = 6; a.repeatCount = .infinity; a.calculationMode = .linear
                    LineView.inStep(a, on: tube)
                    tube.add(a, forKey: "flow")
                } else if flow {
                    let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0.25 * k; a.toValue = 0.7 * k
                    a.duration = 1.4; a.autoreverses = true; a.repeatCount = .infinity
                    LineView.inStep(a, on: glow)
                    glow.add(a, forKey: "flow")
                }
            }
        }

        /// 往上找到这一行的格子和整个列表，问是这一组的第几行、这一组在哪儿。找不到（不在列表里）就当一整块，四边都画
        private func spot() -> (top: Bool, bottom: Bool, r: CGFloat, group: CGRect?) {
            var v = superview, round: CGFloat = 0
            while let x = v, !(x is UICollectionViewCell) { round = max(round, x.layer.cornerRadius); v = x.superview }
            guard let cell = v as? UICollectionViewCell else { return (true, true, 26, nil) }
            round = max(round, cell.layer.cornerRadius, cell.backgroundView?.layer.cornerRadius ?? 0)
            var w = cell.superview
            while let x = w, !(x is UICollectionView) { w = x.superview }
            guard let found = w as? UICollectionView, let at = found.indexPath(for: cell) else { return (true, true, 26, nil) }
            if list !== found {      // 这一组多了、少了一行（比如改过以后冒出来的「恢复默认」）：列表内容一变就重画，首尾跟着对
                list = found
                watching = found.observe(\.contentSize, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated { self?.setNeedsLayout() }
                }
            }
            let n = found.numberOfItems(inSection: at.section)
            let r = max(1, min((round > 4 ? round : 26) + 1, (bounds.height - 3) / ((at.item == 0 && at.item == n - 1) ? 2 : 1)))      // 矮的单行组：上下圆角不重叠
            var group: CGRect?
            if let a = found.layoutAttributesForItem(at: IndexPath(item: 0, section: at.section)), let b = found.layoutAttributesForItem(at: IndexPath(item: n - 1, section: at.section)) {
                group = convert(a.frame.union(b.frame), from: found)
            }
            return (at.item == 0, at.item == n - 1, r, group)
        }

        /// 底：跟灯管同一个形状，铺到灯管中间为止
        static func inside(_ rect: CGRect, top: Bool, bottom: Bool, r: CGFloat) -> UIBezierPath {
            let box = CGRect(x: rect.minX + 1.5, y: top ? rect.minY + 1.5 : rect.minY, width: rect.width - 3, height: rect.height - (top ? 1.5 : 0) - (bottom ? 1.5 : 0))
            var corners: UIRectCorner = []
            if top { corners.formUnion([.topLeft, .topRight]) }
            if bottom { corners.formUnion([.bottomLeft, .bottomRight]) }
            return corners.isEmpty ? UIBezierPath(rect: box) : UIBezierPath(roundedRect: box, byRoundingCorners: corners, cornerRadii: CGSize(width: r, height: r))
        }

        static func edge(_ rect: CGRect, top: Bool, bottom: Bool, r: CGFloat) -> UIBezierPath {
            let p = UIBezierPath()
            let x0 = rect.minX + 1.5, x1 = rect.maxX - 1.5
            let y0 = top ? rect.minY + 1.5 : rect.minY - 4, y1 = bottom ? rect.maxY - 1.5 : rect.maxY + 4      // 中间的行竖线多伸一点，接缝处不断
            if bottom { p.move(to: CGPoint(x: x0 + r, y: y1)); p.addArc(withCenter: CGPoint(x: x0 + r, y: y1 - r), radius: r, startAngle: .pi / 2, endAngle: .pi, clockwise: true) }
            else { p.move(to: CGPoint(x: x0, y: y1)) }
            if top {
                p.addLine(to: CGPoint(x: x0, y: y0 + r))
                p.addArc(withCenter: CGPoint(x: x0 + r, y: y0 + r), radius: r, startAngle: .pi, endAngle: .pi * 1.5, clockwise: true)
                p.addLine(to: CGPoint(x: x1 - r, y: y0))
                p.addArc(withCenter: CGPoint(x: x1 - r, y: y0 + r), radius: r, startAngle: .pi * 1.5, endAngle: 0, clockwise: true)
            } else {
                p.addLine(to: CGPoint(x: x0, y: y0))
                p.move(to: CGPoint(x: x1, y: y0))
            }
            if bottom {
                p.addLine(to: CGPoint(x: x1, y: y1 - r))
                p.addArc(withCenter: CGPoint(x: x1 - r, y: y1 - r), radius: r, startAngle: 0, endAngle: .pi / 2, clockwise: true)
                p.addLine(to: CGPoint(x: x0 + r, y: y1))
            } else { p.addLine(to: CGPoint(x: x1, y: y1)) }
            return p
        }
    }
}
