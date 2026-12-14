import SwiftUI

/// 表面：盖在页面底上的卡片、列表的行、资料库的格子。跟着「外观 → 表面」走，选一档全 app 一起变：
/// native 原生（系统默认的样子）、solid 实色、frosted 磨砂、liquid 液态玻璃、clear 透明。
/// 页面的底（照片、颜色、纸）是另一回事，两样可以随便搭
struct SurfaceFill<S: Shape>: View {
    @Environment(\.paint) private var paint
    @Environment(\.accessibilityReduceTransparency) private var opaque      // 手机开了「降低透明度」：一律实底
    let shape: S
    var dense = false      // 长列表的行、成片的格子：不用真玻璃（一行一块滑起来会卡），用颜色相近的半透明底

    var body: some View {
        let k = paint.surfaceAlpha, tone = paint.soft.color
        switch opaque && paint.surface != "native" ? "opaque" : paint.surface {
        case "opaque": shape.fill(tone)
        case "liquid":
            if dense { shape.fill(.ultraThinMaterial.opacity(0.75)).overlay { shape.fill(tone.opacity(0.22 * k)) } }
            else { Color.clear.glassEffect(.regular.tint(tone.opacity(0.35 * k)), in: shape) }
        case "raised":
            // 浮雕（新拟态）：跟底一个颜色的一块，左上一层白光、右下一层灰影，靠这两层光影鼓起来。
            // 底是 Paint 换好的柔和灰（或者自己配的纯色）；照片上做不出来，Paint 已经改成按纸张画
            let r: CGFloat = dense ? 3 : 10, o: CGFloat = dense ? 2 : 7
            shape.fill(paint.ground[1].color)
                .shadow(color: .white.opacity(paint.dark ? 0.06 : 0.85), radius: r, x: -o, y: -o)
                .shadow(color: .black.opacity(paint.dark ? 0.55 : 0.17), radius: r, x: o, y: o)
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
    static let defaults = ["#22D3EE", "#F472B6", "#A78BFA"]      // 青、粉、紫
    static let styles: [(key: String, name: String)] = [("fade", "渐变"), ("one", "单色"), ("cycle", "轮流"), ("kind", "按种类")]
}

extension EnvironmentValues {
    @Entry var neonSlot: Int = 0       // 霓虹「轮流」：这张卡排第几
    @Entry var neonKind: Int? = nil    // 霓虹「按种类」：这张卡是哪一类（不写按排第几）
}

/// 列表里的一行（或者一整组）：原生档不动系统的行底；选了别的档，行底跟着表面走
private struct ThemedRow: ViewModifier {
    @Environment(\.paint) private var paint
    @Environment(\.ownGround) private var ownGround
    @Environment(\.accessibilityReduceTransparency) private var opaque
    let clear: Bool      // 原生档下这一行本来就是透明的（对话列表那种直接铺在页面上的行）

    func body(content: Content) -> some View {
        if paint.surface == "neon", !opaque { content.listRowBackground(NeonRow()) }      // 霓虹：一组连着的行只在外面亮一圈（开了「降低透明度」走下面的实底）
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

/// 选了霓虹：输入框外面也亮一圈灯（底下照旧是玻璃）。别的材质什么都不画
struct NeonRing<S: Shape>: View {
    @Environment(\.paint) private var paint
    let shape: S
    var body: some View { if paint.surface == "neon" { NeonFill(shape: shape, dense: false, ring: true).allowsHitTesting(false) } }
}

/// 霓虹的列表：同一组连着的几行只在外面亮一圈，行和行之间不亮。
/// 列表底下是系统的格子列表：直接问它「我是这一组的第几行」——第一行画上边和上面两个圆角，最后一行画下边，中间的只画两边
private struct NeonRow: View {
    @Environment(\.paint) private var paint
    var body: some View {
        ZStack {
            Rectangle().fill(paint.dark ? Color.black.opacity(0.45) : Color.white.opacity(0.72))
            NeonRowLine(colors: (paint.neonStyle == "one" ? Array(paint.neonColors.prefix(1)) : paint.neonColors).map { UIColor($0.color) }, k: paint.surfaceAlpha, dark: paint.dark)
        }
    }
}

private struct NeonRowLine: UIViewRepresentable {
    let colors: [UIColor]
    let k: Double
    let dark: Bool

    func makeUIView(context: Context) -> LineView { LineView() }
    func updateUIView(_ v: LineView, context: Context) { (v.colors, v.k, v.dark) = (colors, k, dark); v.setNeedsLayout() }

    final class LineView: UIView {
        var colors: [UIColor] = []
        var k = 1.0
        var dark = true
        private let glow = CAShapeLayer(), line = CAShapeLayer(), tube = CAGradientLayer()

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
            glow.fillColor = nil; glow.lineWidth = 2.5; glow.shadowOffset = .zero
            line.fillColor = nil; line.lineWidth = 1.2; line.strokeColor = UIColor.white.cgColor
            tube.mask = line
            layer.addSublayer(glow); layer.addSublayer(tube)
        }
        required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() { super.didMoveToWindow(); setNeedsLayout() }

        override func layoutSubviews() {
            super.layoutSubviews()
            let s = spot()
            let path = LineView.edge(bounds, top: s.top, bottom: s.bottom, r: s.r)
            CATransaction.begin(); CATransaction.setDisableActions(true)
            let c0 = colors.first ?? .systemTeal
            glow.path = path.cgPath
            glow.strokeColor = c0.cgColor; glow.shadowColor = c0.cgColor
            glow.shadowRadius = 2 + 5 * k; glow.shadowOpacity = Float((dark ? 0.95 : 0.55) * k); glow.opacity = Float(0.55 * k)
            // 渐变铺满整一组（不是这一行）：一组上下颜色是连着过渡的，不会每行从头来一遍、一段一段的
            let whole = s.group ?? bounds
            tube.frame = whole; line.frame = tube.bounds
            let shifted = UIBezierPath(cgPath: path.cgPath); shifted.apply(CGAffineTransform(translationX: -whole.minX, y: -whole.minY)); line.path = shifted.cgPath
            tube.colors = (colors.count > 1 ? colors : [c0, c0]).map(\.cgColor)
            tube.startPoint = CGPoint(x: 0, y: 0); tube.endPoint = CGPoint(x: 1, y: 1)
            tube.opacity = Float(0.45 + 0.55 * k)
            CATransaction.commit()
        }

        /// 往上找到这一行的格子和整个列表，问是这一组的第几行、这一组在哪儿。找不到（不在列表里）就当一整块，四边都画
        private func spot() -> (top: Bool, bottom: Bool, r: CGFloat, group: CGRect?) {
            var v = superview, round: CGFloat = 0
            while let x = v, !(x is UICollectionViewCell) { round = max(round, x.layer.cornerRadius); v = x.superview }
            guard let cell = v as? UICollectionViewCell else { return (true, true, 26, nil) }
            round = max(round, cell.layer.cornerRadius, cell.backgroundView?.layer.cornerRadius ?? 0)
            var w = cell.superview
            while let x = w, !(x is UICollectionView) { w = x.superview }
            guard let list = w as? UICollectionView, let at = list.indexPath(for: cell) else { return (true, true, 26, nil) }
            let n = list.numberOfItems(inSection: at.section)
            // 圆角照列表自己切的那个来（找不到就按 26），线比它略收一点：角上不被切掉半边，粗细跟直边一样
            let r = (round > 4 ? round : 26) + 1
            var group: CGRect?
            if let a = list.layoutAttributesForItem(at: IndexPath(item: 0, section: at.section)), let b = list.layoutAttributesForItem(at: IndexPath(item: n - 1, section: at.section)) {
                group = convert(a.frame.union(b.frame), from: list)
            }
            return (at.item == 0, at.item == n - 1, r, group)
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
