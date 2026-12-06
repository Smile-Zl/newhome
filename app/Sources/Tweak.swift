import SwiftUI

/// 自己调样子时能点的几块
enum Bit: String, CaseIterable, Identifiable {
    case ground = "背景", mine = "我说的", theirs = "它说的", words = "字", accent = "按钮", layout = "排版", feel = "质感"
    var id: Self { self }
}

extension RGB {
    /// 转不出来就不认，别存成黑色
    init?(_ c: Color) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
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

/// 调一块的小框，开着的时候还能看见后面在变。换一块不重开，只换里面
struct Tweak: View {
    @Environment(Home.self) private var home
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let look = home.look, p = Paint(look, dark: scheme == .dark), bit = home.bit ?? .ground
        NavigationStack {
            Form {
                switch bit {
                case .ground:
                    // 按存着的颜色改，只动这一头；算出来的颜色会为了看得清收一收，不能拿它回写
                    let raw = (look.background ?? []).compactMap { RGB($0) }
                    let ends = raw.isEmpty ? [p.ground[0], p.ground[2]] : [raw[0], raw[raw.count - 1]]
                    ColorPicker("上面", selection: shade(ends[0]) { l, c in l.background = Tweak.ends(raw, top: c, bottom: nil, fallback: ends) }, supportsOpacity: false)
                    ColorPicker("下面", selection: shade(ends[1]) { l, c in l.background = Tweak.ends(raw, top: nil, bottom: c, fallback: ends) }, supportsOpacity: false)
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
                    // 色块显示自己选的；屏幕上为了看得清可能深一点浅一点，旁边说一声
                    let picked = look.text.flatMap { RGB($0) } ?? p.ink
                    ColorPicker(selection: shade(picked) { $0.text = $1 }, supportsOpacity: false) { shown("颜色", picked, p.ink) }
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
                case .layout:
                    LabeledContent("一句和一句隔多远") {
                        Slider(value: Binding { p.gap } set: { v in home.tweak(animated: false) { $0.gap = Int(v.rounded()) == 26 ? nil : Int(v.rounded()) } }, in: 8...40, step: 2) {
                            Text("间距")
                        } minimumValueLabel: { Image(systemName: "arrow.down.right.and.arrow.up.left") } maximumValueLabel: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    }
                    Picker("我说的放哪边", selection: Binding { look.align ?? "sides" } set: { a in home.tweak { $0.align = a == "sides" ? nil : a } }) {
                        Text("右边").tag("sides")
                        Text("都靠左").tag("left")
                    }
                    .pickerStyle(.segmented)
                    Picker("输入框", selection: Binding { look.bar ?? "float" } set: { b in home.tweak { $0.bar = b == "float" ? nil : b } }) {
                        Text("浮着").tag("float")
                        Text("贴底").tag("flat")
                    }
                    .pickerStyle(.segmented)
                case .feel:
                    Picker("底色", selection: Binding { look.mesh ?? "none" } set: { m in home.tweak { $0.mesh = m == "none" ? nil : m } }) {
                        Text("渐变").tag("none")
                        Text("网格").tag("still")
                        Text("会流动").tag("flow")
                    }
                    .pickerStyle(.segmented)
                    Picker("输入框玻璃", selection: Binding { look.glass ?? "regular" } set: { g in home.tweak { $0.glass = g == "regular" ? nil : g } }) {
                        Text("平常").tag("regular")
                        Text("更透").tag("clear")
                        Text("染色").tag("tinted")
                    }
                    .pickerStyle(.segmented)
                    Toggle("在想时的流光", isOn: Binding { look.shimmer ?? true } set: { v in home.tweak { $0.shimmer = v ? nil : false } })
                    Toggle("轻轻震一下", isOn: Binding { look.haptics ?? true } set: { v in home.tweak { $0.haptics = v ? nil : false } })
                case .accent:
                    let picked = look.accent.flatMap { RGB($0) } ?? p.accent
                    ColorPicker(selection: shade(picked) { $0.accent = $1 }, supportsOpacity: false) { shown("按钮和链接的颜色", picked, p.accent) }
                }
            }
            .modifier(Floor())
            .navigationTitle(bit.rawValue).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("好", systemImage: "checkmark") { home.bit = nil } } }
        }
        .presentationDetents([.height(300), .medium])
        .presentationBackgroundInteraction(.enabled(upThrough: .height(300)))
    }

    /// 只换一头，另一头和中间照旧
    static func ends(_ raw: [RGB], top: String?, bottom: String?, fallback: [RGB]) -> [String] {
        var all = raw.isEmpty ? fallback.map(\.hex) : raw.map(\.hex)
        if all.count == 1 { all.append(all[0]) }      // 原来是一个颜色：分成上下两头
        if let top { all[0] = top }
        if let bottom { all[all.count - 1] = bottom }
        return all
    }

    private func shown(_ name: String, _ picked: RGB, _ used: RGB) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name)
            if picked.hex != used.hex { Text("太浅或太深会看不清，屏幕上稍微调了一点").font(.footnote).foregroundStyle(.secondary) }
        }
    }

    private func round(_ p: Paint) -> some View {
        LabeledContent("圆角") {
            Slider(value: Binding { p.corner } set: { v in home.tweak(animated: false) { $0.corner = Int(v.rounded()) } }, in: 0...28, step: 1) {
                Text("圆角")
            } minimumValueLabel: { Image(systemName: "square") } maximumValueLabel: { Image(systemName: "circle") }
        }
    }

    private func shade(_ now: RGB, _ set: @escaping (inout Look, String) -> Void) -> Binding<Color> {
        Binding { now.color } set: { c in if let r = RGB(c) { home.tweak(animated: false) { set(&$0, r.hex) } } }
    }
}
