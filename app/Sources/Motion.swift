import SwiftUI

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
