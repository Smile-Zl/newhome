import SwiftUI
import PhotosUI

/// 自己调样子时能点的几块
enum Bit: String, CaseIterable, Identifiable {
    case ground = "背景", mine = "你的消息气泡", theirs = "AI 回复", words = "字体", accent = "强调色", layout = "布局", feel = "材质", surface = "卡片和列表", page = "这一页的背景和贴纸", decor = "贴纸"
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

/// 调的时候：只给正在调的那一块描一圈虚线（满屏都是线太乱）；别的块看不见线，点一下照样换过去
struct Tappable: ViewModifier {
    @Environment(Home.self) private var home
    let bit: Bit
    var page = "chat"      // 这一块在哪一页上
    var corner: Double = 12

    func body(content: Content) -> some View {
        content.overlay {
            if home.editing(page) {
                RoundedRectangle(cornerRadius: corner)
                    .strokeBorder(home.bit == bit ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                    .padding(-5)
                    .contentShape(.rect)
                    .onTapGesture { home.bit = bit }
                    .accessibilityElement().accessibilityLabel("编辑" + bit.rawValue).accessibilityAddTraits(.isButton)
                    .transition(.opacity)
            }
        }
    }
}

/// 调的时候顶替输入框：能调的几块都在这儿，点一下就开
struct Parts: View {
    @Environment(Home.self) private var home
    var page = "chat"

    /// 这一页上能改的几块
    static func bits(on page: String) -> [Bit] {
        page == "chat" ? [.ground, .mine, .theirs, .words, .accent, .layout, .feel, .surface, .decor] : [.page, .ground, .surface, .words, .accent, .feel]
    }

    var body: some View {
        HStack(spacing: 10) {
            Button("撤销", systemImage: "arrow.uturn.backward") { home.undoTweak() }
                .labelStyle(.iconOnly).buttonStyle(.glass).controlSize(.large)
                .disabled(home.tweakSteps.isEmpty)
            Menu {
                Picker("编辑区域", selection: Binding { home.bit } set: { home.bit = $0 }) {
                    ForEach(Parts.bits(on: page)) { b in Text(b == .ground && page != "chat" ? "整体背景" : b.rawValue).tag(Optional(b)) }
                }
            } label: {
                Label("编辑区域：" + (home.bit?.rawValue ?? "选择"), systemImage: "square.dashed")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass).controlSize(.large)
            .accessibilityIdentifier("编辑区域")
            .accessibilityHint("选要调的地方，也可以直接点页面上的那一块")
            Menu {
                Button("还原本次更改", systemImage: "arrow.counterclockwise", role: .destructive) { home.revertTweak() }
                    .disabled(!home.canRevertTweak)
            } label: { Label("更多", systemImage: "ellipsis") }
            .labelStyle(.iconOnly).buttonStyle(.glass).controlSize(.large)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }
}

/// 除聊天页以外的页面：进了「点着改」以后，底下出那一条（撤销、选区域、更多），右上角出「完成」，点到哪块就出哪块的小框
struct TweakHost: ViewModifier {
    @Environment(Home.self) private var home
    let page: String?

    func body(content: Content) -> some View {
        if let page {
            let on = home.editing(page)
            content
                .safeAreaInset(edge: .bottom) { if on { Parts(page: page).transition(.move(edge: .bottom).combined(with: .opacity)) } }
                .toolbar(on ? .hidden : .automatic, for: .tabBar)
                .toolbar { if on { ToolbarItem(placement: .confirmationAction) { Button("完成") { home.endTweak() }.buttonStyle(.glassProminent).accessibilityIdentifier("改完了") } } }
                .sheet(isPresented: Binding { on && home.bit != nil } set: { if !$0 { home.bit = nil } }) { Tweak().modifier(Follow()) }
                .onAppear { home.front = page }
                .onDisappear { if home.editing(page) { home.endTweak() } }      // 离开这一页：改的照样存下
        } else {
            content
        }
    }
}

/// 调一块的小框，开着的时候还能看见后面在变。换一块不重开，只换里面
struct Tweak: View {
    @Environment(Home.self) private var home
    @Environment(\.colorScheme) private var scheme
    @State private var photo: PhotosPickerItem?
    @State private var importing = false
    @State private var mark = ""
    @State private var cut: PhotosPickerItem?
    @State private var cutting: CutImage?

    @State private var sendMark = ""
    private func useSendMark() {
        guard let c = sendMark.trimmingCharacters(in: .whitespaces).first, String(c).unicodeScalars.contains(where: { $0.properties.isEmojiPresentation }) else { sendMark = ""; return }
        home.tweak { $0.send_icon = String(c) }
        sendMark = ""
    }

    static let spots: [(String, Double, Double)] = [("左上", 0.15, 0.14), ("右上", 0.85, 0.14), ("左下", 0.15, 0.78), ("右下", 0.85, 0.78), ("中间", 0.5, 0.45)]

    private func addMark() {
        let m = String(mark.trimmingCharacters(in: .whitespaces).prefix(8))
        guard !m.isEmpty else { return }
        let n = (home.look.stickers ?? []).count
        home.tweak { $0.stickers = Array((($0.stickers ?? []) + [Sticker(mark: m, x: [0.85, 0.15, 0.82, 0.2][n % 4], y: [0.14, 0.2, 0.75, 0.7][n % 4], size: 56, turn: [-12, 8, 15, -6][n % 4])]).prefix(12)) }
        mark = ""
    }

    private func pattern(_ now: String?, _ set: @escaping (inout Look, String?) -> Void) -> some View {
        Picker("图案", selection: Binding { now ?? "plain" } set: { v in home.tweak { set(&$0, v == "plain" ? nil : v) } }) {
            ForEach(Pattern.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
        }
    }

    var sections: [Bit]? = nil      // 主题页里：一次摆好几块，不弹小框
    @State private var height: PresentationDetent = .height(300)

    var body: some View {
        if let sections {
            form(sections)
        } else {
            let bit = home.bit ?? .ground
            NavigationStack {
                form([bit])
                    .navigationTitle(bit.rawValue).navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭", systemImage: "xmark") { home.bit = nil } } }
            }
            .presentationDetents([.height(64), .height(300), .medium], selection: $height)      // 往下一拨收成一条（只剩名字），整页都看得见
            .presentationBackgroundInteraction(.enabled(upThrough: .height(300)))
            .presentationDragIndicator(.visible)
        }
    }

    /// 几块控件摆成一张表（主题页一栏放好几块，每块一个小标题）
    private func form(_ bits: [Bit]) -> some View {
        Form {
          Group {
            ForEach(bits) { bit in
                Section { fields(bit) } header: { if bits.count > 1 { Text(bit.rawValue) } }
            }
          }
          .themedRow()      // 行底跟着「表面」走
        }
        .modifier(Floor(bare: sections != nil))
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self), let small = await Task.detached(operation: { Home.slim(d) }).value, let name = home.keepPicture(small) {
                    home.tweak { $0.photo = name }
                }
                photo = nil
            }
        }
        .sheet(item: $cutting) { c in
            CutoutSheet(image: c.image) { png in
                guard let name = home.keepCutout(png) else { return }
                home.tweak { $0.stickers = Array((($0.stickers ?? []) + [Sticker(mark: "pic:" + name, x: 0.8, y: 0.78, size: 120)]).prefix(12)) }
            }
        }
        .onChange(of: cut) { _, item in
            guard let item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self), let img = await Task.detached(operation: { Home.shrink(d) }).value { cutting = CutImage(image: img) }
                cut = nil
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.font]) { r in
            if case .success(let u) = r, let name = home.importFont(u) { home.tweak { $0.font = "custom:" + name } }
        }
    }

    /// 一块的控件
    @ViewBuilder private func fields(_ bit: Bit) -> some View {
        let look = home.look, p = Paint(look, dark: scheme == .dark)
        switch bit {
        case .ground:
            // 按存着的颜色改，只动这一头；算出来的颜色会为了看得清收一收，不能拿它回写
            let raw = (look.background ?? []).compactMap { RGB($0) }
            let ends = raw.isEmpty ? [p.ground[0], p.ground[2]] : [raw[0], raw[raw.count - 1]]
            let kind = Tweak.groundKind(raw)
            Picker("背景颜色", selection: Binding<String> { kind } set: { v in setGround(v, raw: raw, ends: ends, dark: p.dark) }) {
                Text("默认").tag("plain")
                Text("纯色").tag("solid")
                Text("渐变").tag("gradient")
            }
            .pickerStyle(.menu)
            if kind == "solid" {
                ColorPicker("颜色", selection: shade(ends[0]) { l, c in l.background = [c] }, supportsOpacity: false)
            } else if kind == "gradient" {
                ColorPicker("顶部颜色", selection: shade(ends[0]) { l, c in l.background = Tweak.ends(raw, top: c, bottom: nil, fallback: ends) }, supportsOpacity: false)
                ColorPicker("底部颜色", selection: shade(ends[1]) { l, c in l.background = Tweak.ends(raw, top: nil, bottom: c, fallback: ends) }, supportsOpacity: false)
                if look.photo == nil, look.mesh == nil {
                    LabeledContent("渐变方向") {
                        Slider(value: Binding<Double> { p.angle } set: { v in home.tweak(animated: false) { $0.angle = Int(v.rounded()) == 180 ? nil : Int(v.rounded()) } }, in: 0...360, step: 15) { Text("渐变方向") }
                    }
                }
            }
            if look.scene != nil { Button("移除动态壁纸") { home.tweak { $0.scene = nil } } }
            PhotosPicker(selection: $photo, matching: .images) { Label(look.photo == nil ? "选择照片作为背景" : "更换照片", systemImage: "photo") }
            if look.photo != nil {
                LabeledContent("模糊") { Slider(value: Binding { p.blur } set: { v in home.tweak(animated: false) { $0.photo_blur = Int(v.rounded()) } }, in: 0...30) }
                LabeledContent("遮罩") { Slider(value: Binding { p.dim * 100 } set: { v in home.tweak(animated: false) { $0.photo_dim = Int(v.rounded()) } }, in: 0...90) }
                Button("移除照片") { home.tweak { $0.photo = nil; $0.photo_blur = nil; $0.photo_dim = nil } }
            }
        case .mine:
            ColorPicker("颜色", selection: shade(p.mine) { $0.my_bubble = $1 }, supportsOpacity: false)
            pattern(look.my_pattern) { l, v in l.my_pattern = v }
            round(p)
            shape(p)
        case .theirs:
            Toggle("显示气泡", isOn: Binding { p.theirs != nil } set: { on in home.tweak { $0.ai_bubble = on ? p.soft.hex : "none" } })
            if p.theirs != nil {
                ColorPicker("颜色", selection: shade(p.theirs ?? p.soft) { $0.ai_bubble = $1 }, supportsOpacity: false)
                pattern(look.ai_pattern) { l, v in l.ai_pattern = v }
                round(p)
            }
        case .words:
            // 色块显示自己选的；屏幕上为了看得清可能深一点浅一点，旁边说一声
            let picked = look.text.flatMap { RGB($0) } ?? p.ink
            ColorPicker(selection: shade(picked) { $0.text = $1 }, supportsOpacity: false) { shown("颜色", picked, p.ink) }
            Picker("字体", selection: Binding { look.font ?? "plain" } set: { f in home.tweak { $0.font = f == "plain" ? nil : f } }) {
                Text("默认").tag("plain")
                Text("圆体").tag("round")
                Text("衬线").tag("serif")
                Text("等宽").tag("mono")
                ForEach(home.fonts, id: \.self) { (name: String) in
                    let tag: String = "custom:" + name
                    Text(name).tag(tag)
                }
            }
            .pickerStyle(.menu)
            Picker("括号里的动作", selection: Binding { look.act ?? "small" } set: { v in home.tweak { $0.act = v == "small" ? nil : v } }) {
                Text("小字").tag("small")
                Text("斜体").tag("italic")
                Text("与正文相同").tag("plain")
                Text("不显示").tag("hide")
            }
            .pickerStyle(.menu)
            Button("导入字体…", systemImage: "square.and.arrow.down") { importing = true }      // textformat 在中文里会画成「格式」两个字
            LabeledContent("行距") {
                Slider(value: Binding<Double> { p.line } set: { v in home.tweak(animated: false) { $0.line = Int(v.rounded()) == 4 ? nil : Int(v.rounded()) } }, in: 0...12, step: 1) { Text("行距") }
            }
            Stepper(value: Binding { look.text_size ?? 0 } set: { n in home.tweak { $0.text_size = n == 0 ? nil : n } }, in: -2...4) {
                let n = look.text_size ?? 0
                LabeledContent("字号", value: n == 0 ? "标准" : n > 0 ? "大 \(n) 号" : "小 \(-n) 号")
            }
        case .layout:
            LabeledContent("消息间距") {
                Slider(value: Binding { p.gap } set: { v in home.tweak(animated: false) { $0.gap = Int(v.rounded()) == 26 ? nil : Int(v.rounded()) } }, in: 8...40, step: 2) {
                    Text("间距")
                } minimumValueLabel: { Image(systemName: "arrow.down.right.and.arrow.up.left") } maximumValueLabel: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
            }
            Picker("时间", selection: Binding<String> { look.time ?? "gap" } set: { v in home.tweak { $0.time = v == "gap" ? nil : v } }) {
                Text("隔一阵标一次").tag("gap")
                Text("每段下面").tag("group")
                Text("不显示").tag("none")
            }
            .pickerStyle(.menu)
            Toggle("显示 AI 头像", isOn: Binding<Bool> { look.avatar ?? false } set: { v in home.tweak { $0.avatar = v ? true : nil } })
            Toggle("显示 AI 名字", isOn: Binding<Bool> { look.names ?? false } set: { v in home.tweak { $0.names = v ? true : nil } })
            Picker("消息对齐", selection: Binding { look.align ?? "sides" } set: { a in home.tweak { $0.align = a == "sides" ? nil : a } }) {
                Text("左右").tag("sides")
                Text("左对齐").tag("left")
            }
            .pickerStyle(.menu)
            Picker("输入框位置", selection: Binding { look.bar ?? "float" } set: { b in home.tweak { $0.bar = b == "float" ? nil : b } }) {
                Text("悬浮").tag("float")
                Text("底栏").tag("flat")
            }
            .pickerStyle(.menu)
        case .feel:
            Picker("背景样式", selection: Binding { look.mesh ?? "none" } set: { m in home.tweak { $0.mesh = m == "none" ? nil : m } }) {
                Text("渐变").tag("none")
                Text("网格渐变").tag("still")
                Text("动态网格").tag("flow")
            }
            .pickerStyle(.menu)
            Picker("输入框材质", selection: Binding { look.glass ?? "regular" } set: { g in home.tweak { $0.glass = g == "regular" ? nil : g } }) {
                Text("标准").tag("regular")
                Text("透明").tag("clear")
                Text("着色").tag("tinted")
            }
            .pickerStyle(.menu)
            Toggle("思考流光效果", isOn: Binding { look.shimmer ?? true } set: { v in home.tweak { $0.shimmer = v ? nil : false } })
            Toggle("触感反馈", isOn: Binding { look.haptics ?? true } set: { v in home.tweak { $0.haptics = v ? nil : false } })
        case .surface:
            surfaceFields(look, p)
        case .page:
            let page = home.tweakOn ?? "home"
            let own = look.decor?[page] != nil
            Button { home.endTweak(); home.startDecor(page) } label: {
                HStack {
                    Label("背景和贴纸", systemImage: "photo.on.rectangle").foregroundStyle(.primary)
                    Spacer()
                    Text(own ? "已单独设置" : "跟随整体").foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Text("只影响这一页：换背景照片或颜色，摆贴纸。别的页面不变。").font(.footnote).foregroundStyle(.secondary)
            if own { Button("恢复跟随整体", role: .destructive) { home.tweak { l in l.decor?[page] = nil; if l.decor?.isEmpty == true { l.decor = nil } } } }
        case .decor:
            let n = (look.stickers ?? []).count
            Button { home.decorateChat() } label: {
                HStack {
                    Label(n == 0 ? "添加贴纸" : "摆放贴纸", systemImage: "face.smiling").foregroundStyle(.primary)
                    Spacer()
                    if n > 0 { Text("\(n) 个").foregroundStyle(.secondary) }
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Text("会回到聊天页，在页面上直接拖动、缩放、旋转，也可以添加 Emoji、文字和照片抠图。").font(.footnote).foregroundStyle(.secondary)
        case .accent:
            let picked = look.accent.flatMap { RGB($0) } ?? p.accent
            ColorPicker(selection: shade(picked) { $0.accent = $1 }, supportsOpacity: false) { shown("强调色", picked, p.accent) }
            Picker("按钮样式", selection: Binding { look.button_style ?? "fill" } set: { v in home.tweak { $0.button_style = v == "fill" ? nil : v } }) {
                Text("实心").tag("fill")
                Text("玻璃").tag("glass")
                Text("描边").tag("outline")
            }
            .pickerStyle(.menu)
            Picker("发送按钮图标", selection: Binding { look.send_icon ?? "arrow.up" } set: { v in home.tweak { $0.send_icon = v == "arrow.up" ? nil : v } }) {
                ForEach(Look.sendIcons, id: \.self) { Label(Look.sendIconNames[$0] ?? $0, systemImage: $0).tag($0) }
                if let own = look.send_icon, !Look.sendIcons.contains(own) { Text(own).tag(own) }
            }
            .pickerStyle(.menu)
            HStack {
                TextField("或输入一个 emoji", text: $sendMark).onSubmit(useSendMark)
                Button("使用", action: useSendMark).disabled(sendMark.trimmingCharacters(in: .whitespaces).isEmpty)
            }
                }
    }

    /// 现在的背景颜色算哪一种：plain 默认（没设）、solid 纯色、gradient 渐变
    nonisolated static func groundKind(_ raw: [RGB]) -> String {
        raw.isEmpty ? "plain" : Set(raw.map(\.hex)).count == 1 ? "solid" : "gradient"
    }

    /// 换一种背景颜色：默认、纯色、渐变。纯色用现在顶上那个颜色；渐变没有第二个颜色时，底下配一个深一点（浅一点）的
    private func setGround(_ kind: String, raw: [RGB], ends: [RGB], dark: Bool) {
        home.tweak { l in
            switch kind {
            case "solid": l.background = [ends[0].hex]
            case "gradient":
                let two = raw.count > 1 && ends[1].hex != ends[0].hex
                l.background = [ends[0].hex, (two ? ends[1] : ends[0].mix(dark ? .black : .white, 0.3)).hex]
            default: l.plainGround()
            }
        }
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
            if picked.hex != used.hex { Text("为保证可读性，显示颜色已自动微调").font(.footnote).foregroundStyle(.secondary) }
        }
    }

    private func round(_ p: Paint) -> some View {
        LabeledContent("圆角") {
            Slider(value: Binding { p.corner } set: { v in home.tweak(animated: false) { $0.corner = Int(v.rounded()) } }, in: 0...28, step: 1) {
                Text("圆角")
            } minimumValueLabel: { Image(systemName: "square") } maximumValueLabel: { Image(systemName: "circle") }
        }
    }

    /// 卡片和列表用什么材质（全 app 一起变）
    @ViewBuilder private func surfaceFields(_ look: Look, _ p: Paint) -> some View {
        Picker("材质", selection: Binding<String> { look.surface ?? "native" } set: { v in home.tweak { $0.surface = v == "native" ? nil : v } }) {
            Text("原生").tag("native")
            Text("实色").tag("solid")
            Text("磨砂").tag("frosted")
            Text("液态玻璃").tag("liquid")
            Text("透明").tag("clear")
        }
        .pickerStyle(.menu)
        if let s = look.surface, s != "clear" {
            LabeledContent(s == "solid" ? "不透明度" : "染色强度") {
                Slider(value: Binding<Double> { p.surfaceAlpha * 100 } set: { v in home.tweak(animated: false) { $0.surface_alpha = Int(v.rounded()) >= 100 ? nil : Int(v.rounded()) } }, in: 0...100, step: 5) { Text(s == "solid" ? "不透明度" : "染色强度") }
            }
        }
        Text("全 app 的卡片、列表一起变。").font(.footnote).foregroundStyle(.secondary)
    }

    /// 气泡的材质、留白、不透明度（你的和 AI 的气泡一起变）
    @ViewBuilder private func shape(_ p: Paint) -> some View {
        Picker("气泡材质", selection: Binding<String> { p.bubbleStyle } set: { v in home.tweak { $0.bubble_style = v == "solid" ? nil : v } }) {
            Text("实色").tag("solid")
            Text("磨砂").tag("material")
            Text("液态玻璃").tag("glass")
        }
        .pickerStyle(.menu)
        LabeledContent("留白") {
            Slider(value: Binding<Double> { p.pad } set: { v in home.tweak(animated: false) { $0.pad = Int(v.rounded()) == 16 ? nil : Int(v.rounded()) } }, in: 8...22, step: 1) { Text("留白") }
        }
        LabeledContent("不透明度") {
            Slider(value: Binding<Double> { p.alpha * 100 } set: { v in home.tweak(animated: false) { $0.bubble_alpha = Int(v.rounded()) >= 100 ? nil : Int(v.rounded()) } }, in: 30...100, step: 5) { Text("不透明度") }
        }
    }

    private func shade(_ now: RGB, _ set: @escaping (inout Look, String) -> Void) -> Binding<Color> {
        Binding { now.color } set: { c in if let r = RGB(c) { home.tweak(animated: false) { set(&$0, r.hex) } } }
    }
}
