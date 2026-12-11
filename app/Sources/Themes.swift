import SwiftUI

/// 一个颜色配出一整套主题：背景、你的气泡、按钮的颜色。字色交给 Paint 自动算，保证看得清
nonisolated enum Palette {
    static let seeds: [RGB] = ["#E8DCC8", "#F2C9C4", "#C9D8E8", "#CFE3CF", "#D9CDEB", "#7A8B99", "#3E4A5C", "#2B2B2E"].compactMap { RGB($0) }

    /// 深色的一套里用的颜色：留住这个颜色的色相、带一点颜色，压到很暗。
    /// （直接往里掺黑，浅的颜色会变成发灰发浑的一片，米色出来是灰褐色）
    static func deep(_ c: RGB, _ bright: Double) -> RGB {
        c.toned(vivid: min(c.vivid * 2.4, 0.45), bright: bright)
    }

    /// dark：手机现在是深色模式。颜色本身很深的，也配深的一套
    static func look(from c: RGB, dark: Bool) -> Look {
        var l = Look()
        let deepSet = dark || c.contrast(.white) > c.contrast(.black)
        if deepSet {
            l.background = [deep(c, 0.17).hex, deep(c, 0.1).hex]
            l.my_bubble = deep(c, 0.36).hex
        } else {
            l.background = [c.mix(.white, 0.55).hex, c.mix(.white, 0.25).hex]
            l.my_bubble = c.mix(.black, 0.1).hex      // 比底色最深的那头还深一点：气泡才看得出来（原来夹在两头中间，下半屏上是隐形的）
        }
        // 按钮、开关的颜色：保住色相，提到够鲜艳（浅颜色直接压暗会发灰，开关看着像没开）
        l.accent = c.toned(vivid: max(0.55, min(c.vivid * 2.4, 0.8)), bright: deepSet ? 0.86 : 0.6).hex
        return l
    }
}
