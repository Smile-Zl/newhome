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
            // 浮雕：跟底色一个颜色，从底板上轻轻鼓起来——左上一道亮边、右下一道软影子。
            // 成片的行（dense）挤在一起放不下影子：只描一圈左上亮、右下暗的边
            if dense {
                shape.fill(paint.ground[1].color).overlay {
                    shape.stroke(LinearGradient(colors: [.white.opacity(paint.dark ? 0.1 : 0.8), .black.opacity(paint.dark ? 0.5 : 0.12)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                }
            } else {
                // 左上那道白光要底是一整片颜色才看得出是「鼓起来」；底是照片时它只是一团虚影，不画，换成卡片自己左上一道亮边
                let flat = paint.photo == nil
                shape.fill(paint.ground[1].color)
                    .overlay { shape.stroke(LinearGradient(colors: [.white.opacity(paint.dark ? 0.18 : 0.9), .clear], startPoint: .topLeading, endPoint: .center), lineWidth: 1) }
                    .shadow(color: .white.opacity(flat ? (paint.dark ? 0.07 : 0.9) : 0), radius: 6, x: -4, y: -4)
                    .shadow(color: .black.opacity((paint.dark ? 0.55 : 0.16) * (0.4 + 0.6 * k)), radius: 8, x: 5, y: 5)
            }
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

/// 列表里的一行（或者一整组）：原生档不动系统的行底；选了别的档，行底跟着表面走
private struct ThemedRow: ViewModifier {
    @Environment(\.paint) private var paint
    @Environment(\.ownGround) private var ownGround
    let clear: Bool      // 原生档下这一行本来就是透明的（对话列表那种直接铺在页面上的行）

    func body(content: Content) -> some View {
        if paint.surface != "native" { content.listRowBackground(SurfaceFill(shape: Rectangle(), dense: true)) }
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
