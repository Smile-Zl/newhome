import SwiftUI

/// 自己调样子时能点的几块
enum Bit: String, CaseIterable, Identifiable {
    case ground = "背景", mine = "我说的", theirs = "它说的", words = "字", accent = "按钮"
    var id: Self { self }
}

extension RGB {
    init(_ c: Color) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(r: min(max(r, 0), 1), g: min(max(g, 0), 1), b: min(max(b, 0), 1))
    }
}

/// 调的时候，能点的地方描一圈虚线，点了打开那一块
struct Tappable: ViewModifier {
    @Environment(Home.self) private var home
    let bit: Bit
    var corner: Double = 12

    func body(content: Content) -> some View {
        content.overlay {
            if home.tweaking {
                RoundedRectangle(cornerRadius: corner)
                    .strokeBorder(.tint, style: StrokeStyle(lineWidth: home.bit == bit ? 2 : 1, dash: [5, 4]))
                    .padding(-5)
                    .contentShape(.rect)
                    .onTapGesture { home.bit = bit }
                    .accessibilityElement().accessibilityLabel("调" + bit.rawValue).accessibilityAddTraits(.isButton)
                    .transition(.opacity)
            }
        }
    }
}

/// 调的时候顶替输入框：能调的几块都在这儿，点一下就开
struct Parts: View {
    @Environment(Home.self) private var home

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Bit.allCases) { b in
                    Button(b.rawValue) { home.bit = b }
                        .buttonStyle(.glass).controlSize(.large)
                        .fontWeight(home.bit == b ? .semibold : .regular)
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollClipDisabled()
        .padding(.bottom, 8)
    }
}

/// 调一块的小框，开着的时候还能看见后面在变
struct Tweak: View {
    @Environment(Home.self) private var home
    @Environment(\.colorScheme) private var scheme
    let bit: Bit

    var body: some View {
        let look = home.look, p = Paint(look, dark: scheme == .dark)
        NavigationStack {
            Form {
                switch bit {
                case .ground:
                    ColorPicker("上面", selection: shade(p.ground[0]) { l, c in l.background = [c, p.ground[2].hex] }, supportsOpacity: false)
                    ColorPicker("下面", selection: shade(p.ground[2]) { l, c in l.background = [p.ground[0].hex, c] }, supportsOpacity: false)
                    if look.scene != nil { Button("不要会动的背景") { home.tweak { $0.scene = nil } } }
                    if look.background != nil { Button("回到系统的底色") { home.tweak { $0.background = nil } } }
                case .mine:
                    ColorPicker("颜色", selection: shade(p.mine) { $0.my_bubble = $1 }, supportsOpacity: false)
                    round(p)
                case .theirs:
                    Toggle("有气泡", isOn: Binding { p.theirs != nil } set: { on in home.tweak { $0.ai_bubble = on ? p.soft.hex : "none" } })
                    if p.theirs != nil {
                        ColorPicker("颜色", selection: shade(p.theirs ?? p.soft) { $0.ai_bubble = $1 }, supportsOpacity: false)
                        round(p)
                    }
                case .words:
                    ColorPicker("颜色", selection: shade(p.ink) { $0.text = $1 }, supportsOpacity: false)
                    Picker("字体", selection: Binding { look.font ?? "plain" } set: { f in home.tweak { $0.font = f == "plain" ? nil : f } }) {
                        Text("平常").tag("plain")
                        Text("圆圆的").tag("round")
                        Text("像书上").tag("serif")
                        Text("打字机").tag("mono")
                    }
                    .pickerStyle(.segmented)
                    Stepper(value: Binding { look.text_size ?? 0 } set: { n in home.tweak { $0.text_size = n == 0 ? nil : n } }, in: -2...4) {
                        let n = look.text_size ?? 0
                        LabeledContent("字号", value: n == 0 ? "平常" : n > 0 ? "大 \(n) 号" : "小 \(-n) 号")
                    }
                case .accent:
                    ColorPicker("按钮和链接的颜色", selection: shade(p.accent) { $0.accent = $1 }, supportsOpacity: false)
                }
            }
            .modifier(Floor())
            .navigationTitle(bit.rawValue).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("好", systemImage: "checkmark") { home.bit = nil } } }
        }
        .presentationDetents([.height(300), .medium])
        .presentationBackgroundInteraction(.enabled(upThrough: .height(300)))
    }

    private func round(_ p: Paint) -> some View {
        LabeledContent("圆角") {
            Slider(value: Binding { p.corner } set: { v in home.tweak { $0.corner = Int(v.rounded()) } }, in: 0...28, step: 1) {
                Text("圆角")
            } minimumValueLabel: { Image(systemName: "square") } maximumValueLabel: { Image(systemName: "circle") }
        }
    }

    private func shade(_ now: RGB, _ set: @escaping (inout Look, String) -> Void) -> Binding<Color> {
        Binding { now.color } set: { c in home.tweak { set(&$0, RGB(c).hex) } }
    }
}
