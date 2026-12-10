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

/// 新主题：选一个颜色，上面当场看到配出来的样子，点「完成」换上
struct NewTheme: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var color = Palette.seeds[2]
    @State private var name = ""
    let done: (Look) -> Void

    private var draft: Look { Palette.look(from: color, dark: scheme == .dark) }

    /// 没起名字的：叫「我的主题」，重了就往后排号
    private var title: String {
        let typed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
        if !typed.isEmpty { return typed }
        let taken = Set(home.looks.compactMap(\.name))
        var n = "我的主题", i = 2
        while taken.contains(n) { n = "我的主题 \(i)"; i += 1 }
        return n
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Sample(look: draft, paint: Paint(draft, dark: scheme == .dark), on: false)
                        .frame(width: 150).frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(Array(Palette.seeds.enumerated()), id: \.offset) { _, c in
                                Button { color = c } label: {
                                    Circle().fill(c.color).frame(width: 34, height: 34)
                                        .overlay { Circle().strokeBorder(Color(.separator), lineWidth: 0.5) }
                                        .padding(4)
                                        .overlay { if c == color { Circle().strokeBorder(Color.primary, lineWidth: 2) } }
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("颜色 " + c.hex)
                                .accessibilityAddTraits(c == color ? .isSelected : [])
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    ColorPicker("颜色", selection: Binding { color.color } set: { if let r = RGB($0) { color = r } }, supportsOpacity: false)
                }
                Section { TextField("名称", text: $name) }
            }
            .navigationTitle("新主题").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        var l = draft
                        l.name = title
                        done(l)
                        dismiss()
                    }
                    .accessibilityIdentifier("新主题完成")
                }
            }
        }
    }
}
