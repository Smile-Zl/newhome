import SwiftUI

/// 聊天里的各种卡片（提醒回执、陪睡记录、代码、表格、文件）：跟着外观走，底色和圆角都随主题变
struct CardFill: ViewModifier {
    @Environment(\.paint) private var paint
    var strong = false
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: max(8, min(paint.corner, 24) * 0.75), style: .continuous)
        content.background {
            if paint.surface == "native" { shape.fill((paint.theirs ?? paint.soft).color).overlay { shape.fill(paint.theirInk.color.opacity(strong ? 0.08 : 0.05)) } }
            else { SurfaceFill(shape: shape, dense: true) }      // 选了表面材质：卡片跟着走（聊天里卡片多，不用真玻璃）
        }
    }
}

extension View {
    func card(strong: Bool = false) -> some View { modifier(CardFill(strong: strong)) }
}

/// 按下去轻轻一缩、松手弹回（弹簧动画）。开了「减弱动态效果」只变淡
struct Press: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var still
    var depth: CGFloat = 0.95
    var on = true      // 编辑、拖动的时候关掉（不然拖起来的样子是缩小那一下）
    func makeBody(configuration: Configuration) -> some View {
        let down = on && configuration.isPressed
        configuration.label
            .scaleEffect(still ? 1 : (down ? depth : 1))
            .opacity(still && down ? 0.7 : 1)
            .animation(still ? .easeOut(duration: 0.12) : .spring(duration: 0.28, bounce: 0.35), value: down)
    }
}

/// 共享元素转场：点应用图标，图标放大成整个应用；关的时候缩回那个图标里
private nonisolated struct ZoomSpaceKey: EnvironmentKey { static let defaultValue: Namespace.ID? = nil }
extension EnvironmentValues {
    nonisolated var zoomSpace: Namespace.ID? {
        get { self[ZoomSpaceKey.self] }
        set { self[ZoomSpaceKey.self] = newValue }
    }
}

/// 套在最外面：整个 App 共用一个转场空间
struct ZoomSpace: ViewModifier {
    @Namespace private var ns
    func body(content: Content) -> some View { content.environment(\.zoomSpace, ns) }
}

/// 从哪儿放大出来（图标、卡片）
struct ZoomSource<ID: Hashable>: ViewModifier {
    @Environment(\.zoomSpace) private var ns
    let id: ID
    func body(content: Content) -> some View {
        if let ns { content.matchedTransitionSource(id: id, in: ns) } else { content }
    }
}

/// 放大成的那一页（不知道从哪点进来的、或者开了减弱动态效果：用平常的转场）
struct ZoomTarget: ViewModifier {
    @Environment(\.zoomSpace) private var ns
    @Environment(\.accessibilityReduceMotion) private var still
    let id: String?
    func body(content: Content) -> some View {
        if let ns, let id, !still { content.navigationTransition(.zoom(sourceID: id, in: ns)) } else { content }
    }
}

extension View {
    func zoomSource(_ id: some Hashable) -> some View { modifier(ZoomSource(id: id)) }
    func zoomTarget(_ id: String?) -> some View { modifier(ZoomTarget(id: id)) }
}

extension AnyTransition {
    /// 聊天里办成了一件事摆出来的卡：淡入、轻轻往上浮，下面的字一起让开；收走只淡出。开了「减弱动态效果」就只淡
    static var rise: AnyTransition { UIAccessibility.isReduceMotionEnabled ? .opacity : .asymmetric(insertion: .offset(y: 14).combined(with: .opacity).animation(Motion.settle.delay(0.07)), removal: .opacity) }

    /// 卡里面换内容：进来的等卡先长出地方再淡入，走的先淡掉、卡再缩。不然半秒里新的旧的两层字叠在一起（12-28 录像里一帧帧看出来的）
    static var swap: AnyTransition { .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.12)), removal: .opacity.animation(.easeOut(duration: 0.07))) }
}

/// 全 App 一套动效节奏（系统导航、sheet、键盘、轻扫返回由系统管，这里只给 App 自己的状态变化用）
nonisolated enum Motion {
    /// 按下：符号、选中标记、局部填充
    static let control = Animation.spring(duration: 0.20, bounce: 0.05)
    /// 收展、插入、移动：确实要变高度时
    static let layout = Animation.spring(duration: 0.28, bounce: 0)
    /// 松手后落位、回到最新
    static let settle = Animation.spring(duration: 0.34, bounce: 0)
    /// 出现、消失、换颜色
    static let fade = Animation.easeInOut(duration: 0.18)
    /// 开了「减弱动态效果」：只淡入，不位移
    static let reduced = Animation.easeOut(duration: 0.12)

    /// 按「减弱动态效果」挑：开着就换成只淡入
    @MainActor static func pick(_ a: Animation) -> Animation { UIAccessibility.isReduceMotionEnabled ? reduced : a }
}
