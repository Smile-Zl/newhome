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
    let clear: Bool      // 原生档下这一行本来就是透明的（对话列表那种直接铺在页面上的行）

    func body(content: Content) -> some View {
        if paint.surface == "neon" { content.listRowBackground(NeonRow()) }      // 霓虹：一组连着的行只在外面亮一圈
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
/// 每行把自己在列表里的上下边记进 NeonRows，上面紧挨着别的行就不画上边，下面紧挨着就不画下边
struct NeonEdge: Equatable { var top = true, bottom = true }

@Observable final class NeonRows {
    @ObservationIgnored private var spots: [UUID: (top: CGFloat, bottom: CGFloat)] = [:]
    private(set) var edges: [UUID: NeonEdge] = [:]

    func put(_ id: UUID, _ top: CGFloat, _ bottom: CGFloat) { spots[id] = (top, bottom); settle() }
    func drop(_ id: UUID) { spots[id] = nil; settle() }

    private func settle() {
        var e: [UUID: NeonEdge] = [:]
        for (id, s) in spots {
            let above = spots.contains { $0.key != id && abs($0.value.bottom - s.top) < 1.5 }
            let below = spots.contains { $0.key != id && abs($0.value.top - s.bottom) < 1.5 }
            e[id] = NeonEdge(top: !above, bottom: !below)
        }
        if e != edges { edges = e }      // 滚动时位置在变、上下关系没变：不惊动各行
    }
}

private struct NeonRow: View {
    @Environment(\.paint) private var paint
    @Environment(NeonRows.self) private var rows: NeonRows?
    @State private var id = UUID()

    var body: some View {
        let e = rows?.edges[id] ?? NeonEdge()
        ZStack {
            Rectangle().fill(paint.dark ? Color.black.opacity(0.45) : Color.white.opacity(0.72))
            NeonFill(shape: RowEdge(top: e.top, bottom: e.bottom), dense: true, ring: true)
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("neonList")) } action: { f in rows?.put(id, f.minY, f.maxY) }
        .onDisappear { rows?.drop(id) }
    }
}

/// 一行的灯：两边的竖线一直有；是一组的第一行才画上边和上面两个圆角，最后一行才画下边
private struct RowEdge: Shape {
    var top: Bool, bottom: Bool
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let r: CGFloat = 22, x0 = rect.minX + 1, x1 = rect.maxX - 1
        let y0 = top ? rect.minY + 1 : rect.minY - 4, y1 = bottom ? rect.maxY - 1 : rect.maxY + 4      // 中间的行竖线多伸一点，接缝处不断
        if bottom { p.move(to: CGPoint(x: x0 + r, y: y1)); p.addArc(tangent1End: CGPoint(x: x0, y: y1), tangent2End: CGPoint(x: x0, y: y1 - r), radius: r) }
        else { p.move(to: CGPoint(x: x0, y: y1)) }
        if top {
            p.addArc(tangent1End: CGPoint(x: x0, y: y0), tangent2End: CGPoint(x: x0 + r, y: y0), radius: r)
            p.addArc(tangent1End: CGPoint(x: x1, y: y0), tangent2End: CGPoint(x: x1, y: y0 + r), radius: r)
        } else {
            p.addLine(to: CGPoint(x: x0, y: y0))
            p.move(to: CGPoint(x: x1, y: y0))
        }
        if bottom {
            p.addArc(tangent1End: CGPoint(x: x1, y: y1), tangent2End: CGPoint(x: x1 - r, y: y1), radius: r)
            p.addLine(to: CGPoint(x: x0 + r, y: y1))
        } else { p.addLine(to: CGPoint(x: x1, y: y1)) }
        return p
    }
}
