import SwiftUI

/// AI 还没开口时的那个小动画。一共九种，或者用自己挑的一个 Emoji 跳着等。外观 → 精调 → 气泡 → 思考 里换，也能让 AI 换
struct ThinkMark: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @ScaledMetric(relativeTo: .title2) private var grown: CGFloat = 1      // 字调大了，它跟着大
    let style: String

    nonisolated static let styles: [(key: String, name: String)] = [
        ("dots", String(localized: "圆点")), ("bounce", String(localized: "跳动")), ("wave", String(localized: "波浪")), ("breath", String(localized: "呼吸")),
        ("ring", String(localized: "圆环")), ("orbit", String(localized: "环绕")), ("bars", String(localized: "音律")), ("stars", String(localized: "星光")), ("cursor", String(localized: "光标")),
    ]

    /// 认得的才收：上面几种，或者一个 Emoji
    nonisolated static func clean(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces)
        return styles.contains { $0.key == t } || Look.emoji(t) ? t : nil
    }

    var body: some View {
        let k = min(max(grown, 0.9), 1.5)
        Group {
            if style == "dots" {
                Image(systemName: "ellipsis").font(.ui(.title2)).symbolEffect(.variableColor.iterative, isActive: !still)
            } else {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { t in
                    let s = still ? 0.35 : t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600)
                    Canvas { c, _ in
                        c.scaleBy(x: k, y: k)
                        ThinkMark.draw(style, s, &c, CGSize(width: 34, height: 24))
                    }
                }
                .frame(width: 34 * k, height: 24 * k)
            }
        }
        .accessibilityElement().accessibilityLabel("正在思考")
    }

    /// 画第 s 秒那一下。大小照 34×24 来
    nonisolated static func draw(_ style: String, _ s: Double, _ c: inout GraphicsContext, _ size: CGSize) {
        let wide = Double(size.width), mid = Double(size.height) / 2, full = 2 * Double.pi
        func dot(_ x: Double, _ y: Double, _ r: Double, _ a: Double = 1) {
            c.opacity = a
            c.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .foreground)
            c.opacity = 1
        }
        /// 一个接一个跳起来：第 i 个现在跳多高（0 到 1）
        func hop(_ i: Int) -> Double { max(0, sin((s / 1.1 - Double(i) * 0.14) * full)) }
        switch style {
        case "wave":
            var p = Path()
            for x in stride(from: 2.0, through: wide - 2, by: 1) {
                let tall: Double = 4.5 * sin(x / wide * Double.pi)      // 两头收住，中间起伏
                let turn: Double = (x / 16 - s * 1.1) * full
                let at = CGPoint(x: x, y: mid + sin(turn) * tall)
                if x == 2 { p.move(to: at) } else { p.addLine(to: at) }
            }
            c.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        case "breath":
            let k = (sin(s / 1.9 * full) + 1) / 2
            dot(12, mid, 5 + 5 * k, 0.25)
            dot(12, mid, 4 + 2 * k)
        case "ring":
            let from = s / 1.1 * 360
            var back = Path(), arc = Path()
            back.addArc(center: CGPoint(x: 12, y: mid), radius: 8, startAngle: .zero, endAngle: .degrees(360), clockwise: false)
            arc.addArc(center: CGPoint(x: 12, y: mid), radius: 8, startAngle: .degrees(from), endAngle: .degrees(from + 100), clockwise: false)
            c.opacity = 0.25
            c.stroke(back, with: .foreground, lineWidth: 2.5)
            c.opacity = 1
            c.stroke(arc, with: .foreground, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        case "orbit":
            for i in 0..<3 {
                let a: Double = (s / 1.5 + Double(i) / 3) * full
                dot(12 + cos(a) * 7.5, mid + sin(a) * 7.5, 2.6, 1 - Double(i) * 0.28)
            }
        case "bars":
            for i in 0..<5 {
                let h: Double = 5 + 13 * abs(sin((s / 1.3 + Double(i) * 0.17) * Double.pi))
                c.fill(Path(roundedRect: CGRect(x: 3 + Double(i) * 6, y: mid - h / 2, width: 3, height: h), cornerRadius: 1.5), with: .foreground)
            }
        case "stars":
            let spots: [(x: Double, y: Double, r: Double)] = [(8, 14, 7), (20, 7, 5), (28, 16, 4)]
            for (i, at) in spots.enumerated() {
                let up: Double = (sin((s / 1.5 - Double(i) * 0.3) * full) + 1) / 2
                let k: Double = 0.35 + 0.65 * up, r: Double = at.r * k
                var p = Path()      // 四个尖的小星星
                for j in 0..<8 {
                    let a: Double = Double(j) / 8 * full - Double.pi / 2, d: Double = j % 2 == 0 ? r : r * 0.34
                    let q = CGPoint(x: at.x + cos(a) * d, y: at.y + sin(a) * d)
                    if j == 0 { p.move(to: q) } else { p.addLine(to: q) }
                }
                p.closeSubpath()
                c.opacity = k
                c.fill(p, with: .foreground)
                c.opacity = 1
            }
        case "cursor":
            c.opacity = s.truncatingRemainder(dividingBy: 1.06) < 0.6 ? 1 : 0.12
            c.fill(Path(roundedRect: CGRect(x: 3, y: mid - 9, width: 3, height: 18), cornerRadius: 1.5), with: .foreground)
            c.opacity = 1
        case "bounce":
            for i in 0..<3 { dot(5 + Double(i) * 10, mid + 3 - hop(i) * 7, 3.2) }
        default:      // 一个 Emoji：三个一起，一个接一个跳
            let mark = c.resolve(Text(verbatim: style).font(.system(size: 11)))
            for i in 0..<3 { c.draw(mark, at: CGPoint(x: 6 + Double(i) * 11, y: mid + 3 - hop(i) * 6)) }
        }
    }
}
