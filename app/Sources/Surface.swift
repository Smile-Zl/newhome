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
            // 浮雕：跟底色一个颜色的一块，四周一圈看得见的细边（左上亮、右下带一点字的颜色），
            // 边里面左上一道亮、右下一道暗，整块往外投一道软影子——像从底板上压出来的。
            // 底是照片也一样立得住（不靠底色上的白光，那个放在照片上成了一团虚影）
            // 面本身左上亮、右下暗一点（鼓起来的那种过渡），白底上也看得出来
            let base = paint.ground[1].color
            let rim = LinearGradient(colors: [.white.opacity(paint.dark ? 0.30 : 1), paint.ink.color.opacity(paint.dark ? 0.35 : 0.22)], startPoint: .topLeading, endPoint: .bottomTrailing)
            let face = LinearGradient(colors: [base.mix(with: .white, by: paint.dark ? 0.10 : 0.6), base.mix(with: .black, by: paint.dark ? 0.18 : 0.09)], startPoint: .topLeading, endPoint: .bottomTrailing)
                .shadow(.inner(color: .white.opacity(paint.dark ? 0.16 : 0.95), radius: 1.5, x: 2, y: 2))
                .shadow(.inner(color: .black.opacity(paint.dark ? 0.50 : 0.16), radius: 4, x: -3, y: -3))
            if dense {      // 成片的行挤在一起放不下影子：只要边和里面那道明暗
                shape.fill(face).overlay { shape.stroke(rim, lineWidth: 1) }
            } else {
                shape.fill(face)
                    .overlay { shape.stroke(rim, lineWidth: 1.2) }
                    .shadow(color: .black.opacity(paint.dark ? 0.5 : 0.12), radius: 1.5, x: 0, y: 1)
                    .shadow(color: .black.opacity((paint.dark ? 0.6 : 0.24) * (0.4 + 0.6 * k)), radius: 14, x: 6, y: 10)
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
