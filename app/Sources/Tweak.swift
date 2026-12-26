import SwiftUI
import PhotosUI

/// 改外观时能点的几块：按页面上看得见的东西分，点到哪块就只出哪块的选项
nonisolated enum Bit: String, CaseIterable, Identifiable, Sendable {
    case ground = "背景", mine = "你的消息", theirs = "AI 回复", words = "文字", thinking = "思考", time = "时间", header = "头像和名字", bar = "输入框", accent = "按钮和链接", surface = "卡片", layout = "排版", page = "页面背景", decor = "贴纸", colors = "颜色"
    var id: Self { self }
    var title: String { String(localized: String.LocalizationValue(rawValue)) }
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
                    .accessibilityElement().accessibilityLabel(String(localized: "编辑\(bit.title)")).accessibilityAddTraits(.isButton)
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
        page == "chat" ? [.ground, .mine, .theirs, .words, .thinking, .time, .header, .bar, .accent, .surface, .layout, .decor] : [.page, .ground, .surface, .words, .accent]
    }

    var body: some View {
        HStack(spacing: 10) {
            Button("撤销", systemImage: "arrow.uturn.backward") { home.undoTweak() }
                .labelStyle(.iconOnly).buttonStyle(.glass).controlSize(.large)
                .disabled(home.tweakSteps.isEmpty)
            Menu {
                Picker("编辑区域", selection: Binding { home.bit } set: { home.bit = $0 }) {
                    ForEach(Parts.bits(on: page)) { b in Text(b.title).tag(Optional(b)) }
                }
            } label: {
                Label(home.bit?.title ?? String(localized: "选择区域"), systemImage: "square.dashed")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass).controlSize(.large)
            .accessibilityIdentifier("编辑区域")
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
                .toolbar(.hidden, for: .tabBar)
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
    @State private var shown = false      // 这一页还在不在（照片读完要看一眼，人走了就不换）
    @State private var importing = false
    @State private var mark = ""
    @State private var cut: PhotosPickerItem?
    @State private var cutting: CutImage?
    @State private var iconFor: String?           // 正在给哪个按钮换图
    @State private var pickingIcon = false
    @State private var iconPhoto: PhotosPickerItem?
    @State private var iconCutting: CutImage?
    @State private var swatch: UIImage?           // 气泡材质小样后面垫的那张照片

    @State private var thinkMark = ""
    private func useThinkMark() {
        if let c = thinkMark.trimmingCharacters(in: .whitespaces).first, Look.emoji(String(c)) { home.tweak { $0.think = String(c) } }
        thinkMark = ""
    }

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

    var sections: [Bit]? = nil      // 外观页底下的几页：一次摆好几块，不弹小框
    init(sections: [Bit]? = nil) { self.sections = sections }
    @State private var height: PresentationDetent = .height(300)

    var body: some View {
        if let sections {
            form(sections)
        } else {
            let bit = home.bit ?? .ground
            NavigationStack {
                form([bit])
                    .navigationTitle(bit.title).navigationBarTitleDisplayMode(.inline)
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
                Section { fields(bit) } header: { Group { if bits.count > 1 { Text(bit.title) } }.head() }
            }
          }
          .themedRow()      // 行底跟着「表面」走
        }
        .modifier(Floor(bare: sections != nil))
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self), let small = await Task.detached(operation: { Home.slim(d, side: 1600) }).value,
                   shown, photo == item, let name = home.keepPicture(small) {      // 读的时候人走了、又挑了别的：这张不要了
                    home.tweak { ($0.photo, $0.scene) = (name, nil) }      // 动态背景盖在照片上面：不撤掉，看着像没换
                }
                if photo == item { photo = nil }
            }
        }
        .onAppear { shown = true }
        .onDisappear { shown = false }
        .photosPicker(isPresented: $pickingIcon, selection: $iconPhoto, matching: .images)
        .onChange(of: iconPhoto) { _, item in
            guard let item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self), let img = await Task.detached(operation: { Home.shrink(d) }).value { iconCutting = CutImage(image: img) }
                iconPhoto = nil
            }
        }
        .sheet(item: $iconCutting) { c in
            CutoutSheet(image: c.image) { png in
                guard let key = iconFor, let name = home.keepCutout(png) else { return }
                home.tweak { var all = $0.icons ?? [:]; all[key] = name; $0.icons = all }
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
            if case .success(let u) = r, let name = home.importFont(u) { home.tweak { $0.font = "custom:" + name } } else { home.flash(String(localized: "未能导入此字体")) }
        }
    }

    /// 一块的控件。每块最后：改过才有「恢复默认」，只回这一块
    @ViewBuilder private func fields(_ bit: Bit) -> some View {
        let look = home.look, p = Paint(look, dark: scheme == .dark)
        switch bit {
        case .ground: groundFields(look, p)
        case .mine:
            if sections == nil { ColorPicker("颜色", selection: shade(p.mine) { $0.my_bubble = $1 }, supportsOpacity: false) }
            pattern(look.my_pattern) { l, v in l.my_pattern = v }
            shape(look, p)
            round(p)
        case .theirs:
            Toggle("气泡", isOn: Binding { p.theirs != nil } set: { on in home.tweak { $0.ai_bubble = on ? p.soft.hex : "none" } })
            if p.theirs != nil {
                if sections == nil { ColorPicker("颜色", selection: shade(p.theirs ?? p.soft) { $0.ai_bubble = $1 }, supportsOpacity: false) }
                pattern(look.ai_pattern) { l, v in l.ai_pattern = v }
            }
        case .words: wordsFields(look, p)
        case .thinking:
            let own = !ThinkMark.styles.contains { $0.key == p.think }
            tiles(p.think, ThinkMark.styles.map { ($0.key, $0.name) } + (own ? [(p.think, "Emoji")] : [])) { key in
                AnyView(ThinkMark(style: key).foregroundStyle(p.ink.color.opacity(0.7)).allowsHitTesting(false))
            } pick: { v in home.tweak { $0.think = v == "dots" ? nil : v } }
            HStack {
                TextField("Emoji", text: $thinkMark).onSubmit(useThinkMark).accessibilityIdentifier("思考.Emoji")
                Button("使用", action: useThinkMark).disabled(thinkMark.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Toggle("流光", isOn: Binding { look.shimmer ?? true } set: { v in home.tweak { $0.shimmer = v ? nil : false } })
        case .time:
            Picker("显示", selection: Binding<String> { look.time ?? "gap" } set: { v in home.tweak { $0.time = v == "gap" ? nil : v } }) {
                Text("间隔显示").tag("gap")
                Text("每段显示").tag("group")
                Text("不显示").tag("none")
            }
            .pickerStyle(.menu)
        case .header:
            Toggle("头像", isOn: Binding<Bool> { look.avatar ?? false } set: { v in home.tweak { $0.avatar = v ? true : nil } })
            Toggle("名字", isOn: Binding<Bool> { look.names ?? false } set: { v in home.tweak { $0.names = v ? true : nil } })
        case .bar: barFields(look)
        case .accent:
            if sections == nil {
                let picked = look.accent.flatMap { RGB($0) } ?? p.accent
                ColorPicker(selection: shade(picked) { $0.accent = $1 }, supportsOpacity: false) { shown(String(localized: "颜色"), picked, p.accent) }
            }
            Picker("发送按钮", selection: Binding { look.button_style ?? "fill" } set: { v in home.tweak { $0.button_style = v == "fill" ? nil : v } }) {
                Text("实心").tag("fill")
                Text("玻璃").tag("glass")
                Text("描边").tag("outline")
            }
            .pickerStyle(.menu)
            // 按钮换成自己的图：挑一张照片，抠出想要的部分
            ForEach(Tweak.iconSpots, id: \.key) { spot in
                let on = look.icons?[spot.key]
                Menu {
                    Button("更换为图片…", systemImage: "photo") { iconFor = spot.key; pickingIcon = true }
                    if on != nil { Button("恢复默认", systemImage: "arrow.uturn.backward") { home.tweak { $0.icons?[spot.key] = nil; if $0.icons?.isEmpty == true { $0.icons = nil } } } }
                } label: {
                    HStack {
                        Text(spot.name).foregroundStyle(.primary)
                        Spacer()
                        if let on { ButtonPic(name: on, side: 26) } else { Image(systemName: spot.icon).foregroundStyle(.secondary) }
                    }
                    .contentShape(.rect)
                }
                .accessibilityIdentifier("按钮图." + spot.name)
            }
        case .surface: surfaceFields(look, p)
        case .layout:
            LabeledContent("间距") {
                Slider(value: Binding { p.gap } set: { v in home.tweak(animated: false) { $0.gap = Int(v.rounded()) == 26 ? nil : Int(v.rounded()) } }, in: 8...40, step: 2) { Text("间距") }
            }
            Picker("对齐", selection: Binding { look.align ?? "sides" } set: { a in home.tweak { $0.align = a == "sides" ? nil : a } }) {
                Text("左右").tag("sides")
                Text("左对齐").tag("left")
            }
            .pickerStyle(.menu)
        case .page:
            let page = home.tweakOn ?? "home"
            Button { home.endTweak(); home.startDecor(page) } label: { row(String(localized: "照片和贴纸"), "photo.on.rectangle", look.decor?[page] != nil ? String(localized: "已设置") : "") }
                .buttonStyle(.plain)
        case .decor:
            let n = (look.stickers ?? []).count
            Button { home.decorateChat() } label: { row(String(localized: "贴纸"), "face.smiling", n > 0 ? String(localized: "\(n) 个") : "") }
                .buttonStyle(.plain)
        case .colors: colorFields(look, p)
        }
        if sections != nil, bit == .ground {
            // 外观页的壁纸：恢复默认只动壁纸自己的（底色、照片、遮罩），不连带把气泡、按钮的颜色也清掉
            if look.background != nil || look.photo != nil || look.mesh != nil || look.angle != nil || home.thing(look.scene) != nil {
                Button("恢复默认", role: .destructive) {
                    home.tweak { ($0.background, $0.photo, $0.photo_blur, $0.photo_dim, $0.mesh, $0.angle, $0.scene) = (nil, nil, nil, nil, nil, nil, nil) }
                }
            }
        } else if Tweak.changed(bit, look, page: home.tweakOn) {
            Button("恢复默认", role: .destructive) { let on = home.tweakOn; home.tweak { Tweak.restore(bit, &$0, page: on) } }
        }
    }

    /// 一排样子：每格画的就是选了以后的真样子（垫着现在的背景，材质透不透看得出来），下面一行名字，点一下换上
    private func tiles(_ now: String, _ all: [(String, String)], scene: Bool = false, draw: @escaping (String) -> AnyView, pick: @escaping (String) -> Void) -> some View {
        let p = Paint(home.look, dark: scheme == .dark)
        return ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 10) {
            ForEach(all, id: \.0) { key, name in
                Button { pick(key) } label: {
                    VStack(spacing: 6) {
                        ZStack {
                            if scene { SwatchScene(photo: swatch) } else { LinearGradient(colors: p.ground.map(\.color), startPoint: .top, endPoint: .bottom) }
                            draw(key).padding(scene ? 9 : 6)
                        }
                        .frame(height: 48)
                        .clipShape(.rect(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(key == now ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.separator)), lineWidth: key == now ? 2 : 0.5) }
                        Text(name).font(.ui(.caption)).foregroundStyle(key == now ? .primary : .secondary)
                    }
                    .frame(width: 62)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(name)
                .accessibilityAddTraits(key == now ? .isSelected : [])
            }
          }
          .padding(.vertical, 4).padding(.horizontal, 2)
        }
    }

    /// 点了进下一步的一行：名字、右边一句状态、小箭头
    private func row(_ name: String, _ icon: String, _ state: String) -> some View {
        HStack {
            Label(name, systemImage: icon).foregroundStyle(.primary)
            Spacer()
            if !state.isEmpty { Text(state).foregroundStyle(.secondary) }
            Image(systemName: "chevron.right").font(.ui(.footnote).weight(.semibold)).foregroundStyle(.tertiary)
        }
        .contentShape(.rect)
    }

    /// 背景：默认、纯色、渐变、网格、动态网格，或者一张照片
    @ViewBuilder private func groundFields(_ look: Look, _ p: Paint) -> some View {
        // 按存着的颜色改，只动这一头；算出来的颜色会为了看得清收一收，不能拿它回写
        let raw = (look.background ?? []).compactMap { RGB($0) }
        let ends = raw.isEmpty ? [p.ground[0], p.ground[2]] : [raw[0], raw[raw.count - 1]]
        let kind = look.mesh ?? Tweak.groundKind(raw)
        // 放了照片：底色的事不在这儿出现（照片上蒙的那层跟着外观模式：浅色蒙白、深色蒙黑）。照片的事全在这一页
        if !(sections != nil && look.photo != nil) {
            Picker("样式", selection: Binding<String> { kind } set: { v in setGround(v, raw: raw, ends: ends, dark: p.dark) }) {
                Text("默认").tag("plain")
                Text("纯色").tag("solid")
                if kind == "gradient" { Text("渐变").tag("gradient") }
                if kind == "still" { Text("网格渐变").tag("still") }
                if kind == "flow" { Text("动态网格").tag("flow") }
            }
            .pickerStyle(.menu)
            if kind == "solid" {
                ColorPicker("颜色", selection: shade(ends[0]) { l, c in l.background = [c] }, supportsOpacity: false)
            } else if kind == "gradient" {
                ColorPicker("顶部", selection: shade(ends[0]) { l, c in l.background = Tweak.ends(raw, top: c, bottom: nil, fallback: ends) }, supportsOpacity: false)
                ColorPicker("底部", selection: shade(ends[1]) { l, c in l.background = Tweak.ends(raw, top: nil, bottom: c, fallback: ends) }, supportsOpacity: false)
                if look.photo == nil {
                    LabeledContent("方向") {
                        Slider(value: Binding<Double> { p.angle } set: { v in home.tweak(animated: false) { $0.angle = Int(v.rounded()) == 180 ? nil : Int(v.rounded()) } }, in: 0...360, step: 15) { Text("方向") }
                    }
                }
            }
        }
        if home.tweakOn == "home" {
            Toggle("流动", isOn: Binding<Bool> { look.home_ground == "flow" } set: { v in home.tweak { $0.home_ground = v ? "flow" : nil } })
        }
        PhotosPicker(selection: $photo, matching: .images) { Label(look.photo == nil ? "照片" : "更换照片", systemImage: "photo") }
        if look.photo != nil {
            LabeledContent("模糊") { Slider(value: Binding { p.blur } set: { v in home.tweak(animated: false) { $0.photo_blur = Int(v.rounded()) } }, in: 0...30) }
            LabeledContent("遮罩") { Slider(value: Binding { p.dim * 100 } set: { v in home.tweak(animated: false) { $0.photo_dim = Int(v.rounded()) } }, in: 0...90) }
            Button("移除照片") { home.tweak { ($0.photo, $0.photo_blur, $0.photo_dim) = (nil, nil, nil) } }
        }
        if sections != nil, home.things.contains(where: \.scene) {      // AI 做过会动的背景才有这一行
            NavigationLink("动态背景") { ScenesPage() }
        }
    }

    /// 精调里的「颜色」：全 app 的几个颜色都在这一处
    @ViewBuilder private func colorFields(_ look: Look, _ p: Paint) -> some View {
        if look.photo == nil {      // 放了照片：这个颜色是盖在照片上的那层，挪到壁纸页跟照片放一起了
            ColorPicker("背景", selection: shade(p.ground[1]) { l, c in (l.background, l.mesh) = ([c], nil) }, supportsOpacity: false)
        }
        ColorPicker("文字", selection: shade(look.text.flatMap { RGB($0) } ?? p.ink) { $0.text = $1 }, supportsOpacity: false)
        ColorPicker("你的消息", selection: shade(p.mine) { $0.my_bubble = $1 }, supportsOpacity: false)
        if p.theirs != nil {
            ColorPicker("AI 回复", selection: shade(p.theirs ?? p.soft) { $0.ai_bubble = $1 }, supportsOpacity: false)
        }
        ColorPicker("按钮和链接", selection: shade(look.accent.flatMap { RGB($0) } ?? p.accent) { $0.accent = $1 }, supportsOpacity: false)
    }

    @ViewBuilder private func wordsFields(_ look: Look, _ p: Paint) -> some View {
        if sections == nil {
            // 色块显示自己选的；屏幕上为了看得清可能深一点浅一点，旁边说一声
            let picked = look.text.flatMap { RGB($0) } ?? p.ink
            ColorPicker(selection: shade(picked) { $0.text = $1 }, supportsOpacity: false) { shown(String(localized: "颜色"), picked, p.ink) }
        }
        Picker("字体", selection: Binding { look.font ?? "plain" } set: { f in home.tweak { $0.font = f == "plain" ? nil : f } }) {
            Text("默认").tag("plain")
            Text("圆体").tag("round")
            Text("宋体").tag("serif")
            Text("楷体").tag("kai")
            Text("等宽").tag("mono")
            ForEach(home.fonts, id: \.self) { (name: String) in
                let tag: String = "custom:" + name
                Text(name).tag(tag)
            }
        }
        .pickerStyle(.menu)
        if let f = look.font, Faces.shared.loading.contains(f) {
            HStack { Text("正在下载字体").foregroundStyle(.secondary); Spacer(); ProgressView() }
        } else if let f = look.font, Faces.shared.failed.contains(f) {
            Button("字体下载失败，轻点重试") { Faces.shared.fetch(f) }
        }
        Button("导入字体…", systemImage: "square.and.arrow.down") { importing = true }      // textformat 在中文里会画成「格式」两个字
        if sections == nil {      // 外观页上已经有字号那根滑杆了，底下这页不再放一遍
            Stepper(value: Binding { look.text_size ?? 0 } set: { n in home.tweak { $0.text_size = n == 0 ? nil : n } }, in: -2...4) {
                let n = look.text_size ?? 0
                LabeledContent("字号", value: n == 0 ? String(localized: "标准") : n > 0 ? String(localized: "大 \(n) 号") : String(localized: "小 \(-n) 号"))
            }
        }
        LabeledContent("行距") {
            Slider(value: Binding<Double> { p.line } set: { v in home.tweak(animated: false) { $0.line = Int(v.rounded()) == 4 ? nil : Int(v.rounded()) } }, in: 0...12, step: 1) { Text("行距") }
        }
        Picker("动作描写", selection: Binding { look.act ?? "small" } set: { v in home.tweak { $0.act = v == "small" ? nil : v } }) {
            Text("小字").tag("small")
            Text("斜体").tag("italic")
            Text("小字斜体").tag("smallItalic")
            Text("正文").tag("plain")
            Text("隐藏").tag("hide")
        }
        .pickerStyle(.menu)
    }

    @ViewBuilder private func barFields(_ look: Look) -> some View {
        Picker("位置", selection: Binding { look.bar ?? "float" } set: { b in home.tweak { $0.bar = b == "float" ? nil : b } }) {
            Text("悬浮").tag("float")
            Text("底栏").tag("flat")
        }
        .pickerStyle(.menu)
        Picker("材质", selection: Binding { look.glass ?? "regular" } set: { g in home.tweak { $0.glass = g == "regular" ? nil : g } }) {
            Text("标准").tag("regular")
            Text("透明").tag("clear")
            Text("着色").tag("tinted")
        }
        .pickerStyle(.menu)
        Picker("发送图标", selection: Binding { look.send_icon ?? "arrow.up" } set: { v in home.tweak { $0.send_icon = v == "arrow.up" ? nil : v } }) {
            ForEach(Look.sendIcons, id: \.self) { Label(Look.sendIconNames[$0] ?? $0, systemImage: $0).tag($0) }
            if let own = look.send_icon, !Look.sendIcons.contains(own) { Text(own).tag(own) }
        }
        .pickerStyle(.menu)
        HStack {
            TextField("Emoji", text: $sendMark).onSubmit(useSendMark)
            Button("使用", action: useSendMark).disabled(sendMark.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    /// 这一块有没有改过（改过才出「恢复默认」）
    nonisolated static func changed(_ bit: Bit, _ l: Look, page: String? = nil) -> Bool {
        var c = l
        restore(bit, &c, page: page)
        return c != l
    }

    /// 这一块回到默认，别的块不动
    nonisolated static func restore(_ bit: Bit, _ l: inout Look, page: String? = nil) {
        switch bit {
        case .ground:
            if l.background != nil { l.plainGround() }      // 有背景颜色才连着配色一起回；只改过按钮颜色的，不算背景改过
            (l.photo, l.photo_blur, l.photo_dim, l.angle, l.mesh, l.scene) = (nil, nil, nil, nil, nil, nil)
            if page == "home" { l.home_ground = nil }
        case .mine:
            (l.bubble_neon_style, l.bubble_neon_colors, l.bubble_neon_flow, l.bubble_neon_alpha) = (nil, nil, nil, nil)
            (l.my_bubble, l.my_pattern, l.bubble_style, l.bubble_kind, l.bubble_tip, l.corner, l.pad, l.bubble_alpha) = (nil, nil, nil, nil, nil, nil, nil, nil)
        case .theirs: (l.ai_bubble, l.ai_pattern) = (nil, nil)
        case .words: (l.text, l.font, l.text_size, l.line, l.act) = (nil, nil, nil, nil, nil)
        case .thinking: (l.think, l.shimmer) = (nil, nil)
        case .time: l.time = nil
        case .header: (l.avatar, l.names) = (nil, nil)
        case .bar: (l.bar, l.glass, l.send_icon) = (nil, nil, nil)
        case .accent: (l.accent, l.button_style) = (nil, nil)
        case .surface: (l.surface, l.surface_kind, l.surface_alpha, l.neon_style, l.neon_colors, l.neon_flow) = (nil, nil, nil, nil, nil, nil)
        case .layout: (l.gap, l.align) = (nil, nil)
        case .page:
            if let page { l.decor?[page] = nil; if l.decor?.isEmpty == true { l.decor = nil } }
        case .decor: l.stickers = nil
        case .colors:
            (l.text, l.my_bubble, l.accent) = (nil, nil, nil)
            if l.photo == nil { l.background = nil }      // 放了照片：这个颜色是照片上的遮罩，归壁纸管，这里不动
            if l.ai_bubble != "none" { l.ai_bubble = nil }
        }
    }

    /// 现在的背景颜色算哪一种：plain 默认（没设）、solid 纯色、gradient 渐变
    nonisolated static func groundKind(_ raw: [RGB]) -> String {
        raw.isEmpty ? "plain" : Set(raw.map(\.hex)).count == 1 ? "solid" : "gradient"
    }

    /// 换一种背景：默认、纯色、渐变、网格、动态网格。纯色用现在顶上那个颜色；渐变没有第二个颜色时，底下配一个深一点（浅一点）的
    private func setGround(_ kind: String, raw: [RGB], ends: [RGB], dark: Bool) {
        home.tweak { l in
            l.scene = nil      // 动态背景盖在最上面：挑了别的壁纸就撤掉
            switch kind {
            case "solid": (l.background, l.mesh, l.photo) = ([ends[0].hex], nil, nil)      // 照片盖在颜色上面：选了颜色就把照片拿掉，不然看不出变化
            case "gradient":
                let two = raw.count > 1 && ends[1].hex != ends[0].hex
                (l.background, l.mesh, l.photo) = ([ends[0].hex, (two ? ends[1] : ends[0].mix(dark ? .black : .white, 0.3)).hex], nil, nil)
            case "still", "flow": (l.mesh, l.photo) = (kind, nil)
            default:
                if sections != nil { l.background = nil } else { l.plainGround() }      // 外观的壁纸页只管壁纸，另外调好的气泡、按钮颜色不动（跟底下的「恢复默认」一样）
                l.mesh = nil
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
            if picked.hex != used.hex { Text("已自动调整对比度").font(.ui(.footnote)).foregroundStyle(.secondary) }
        }
    }

    private func round(_ p: Paint) -> some View {
        LabeledContent("圆角") {
            Slider(value: Binding { p.corner } set: { v in home.tweak(animated: false) { $0.corner = Int(v.rounded()) } }, in: 0...28, step: 1) {
                Text("圆角")
            } minimumValueLabel: { Image(systemName: "square") } maximumValueLabel: { Image(systemName: "circle") }
        }
    }

    /// 能换成自己图片的按钮
    static let iconSpots: [(key: String, name: String, icon: String)] = [("send", String(localized: "发送按钮图标"), "arrow.up.circle"), ("plus", String(localized: "加号按钮"), "plus"), ("home", String(localized: "首页标签"), "house"), ("chats", String(localized: "对话标签"), "bubble.left.and.bubble.right"), ("works", String(localized: "作品标签"), "square.grid.2x2")]

    /// 卡片和列表用什么材质（全 app 一起变）
    /// 材质四格：两行两列，画得大。每格后面垫两团颜色、上面压一张带字的卡片——
    /// 透不透（玻璃）、白不白（纸张）、鼓不鼓（浮雕），一眼分得出来。纯色底上光画四个空格子是分不清的
    @ViewBuilder private func surfaceFields(_ look: Look, _ p: Paint) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            ForEach(AppearancePage.materials, id: \.key) { m in
                materialTile(m.key, m.name, look, p)
            }
        }
        .padding(.vertical, 6)
        if p.surface == "liquid" { glassKind(p.surfaceKind) { $0.surface_kind = $1 } }
        if p.surface == "neon" { neonFields(look, p) }
    }

    /// 液态玻璃三种（跟输入框的一样叫法）：标准的会糊开后面；透明的看得清后面；着色的颜色浓
    private func glassKind(_ now: String, _ set: @escaping (inout Look, String?) -> Void) -> some View {
        Picker("液态玻璃", selection: Binding { ["clear", "tinted"].contains(now) ? now : "standard" } set: { v in home.tweak { set(&$0, v == "standard" ? nil : v) } }) {
            Text("标准").tag("standard")
            Text("透明").tag("clear")
            Text("着色").tag("tinted")
        }
        .pickerStyle(.menu)
    }

    /// 霓虹的灯：怎么排、什么颜色、动不动、多亮。面板和气泡共用一套灯
    @ViewBuilder private func neonFields(_ look: Look, _ p: Paint, bubble: Bool = false) -> some View {
        let now = bubble ? p.bubbleNeon : .init(style: p.neonStyle, colors: p.neonColors, flow: p.neonFlow, alpha: p.surfaceAlpha)
        Picker("灯光", selection: Binding { now.style } set: { v in home.tweak { if bubble { $0.bubble_neon_style = v } else { $0.neon_style = v == "fade" ? nil : v } } }) {
            ForEach(Neon.styles.filter { !bubble || ["fade", "one"].contains($0.key) || $0.key == now.style }, id: \.key) { Text($0.name).tag($0.key) }      // 轮流换色、按种类分色是给一张张卡片的
        }
        .pickerStyle(.menu)
        ForEach(0..<(now.style == "one" ? 1 : 3), id: \.self) { i in
            ColorPicker(now.style == "one" ? "颜色" : "颜色 \(i + 1)", selection: shade(i < now.colors.count ? now.colors[i] : RGB(Neon.defaults[i])!) { l, hex in
                var all = (bubble ? l.bubble_neon_colors : l.neon_colors) ?? Neon.defaults
                while all.count < 3 { all.append(Neon.defaults[all.count]) }
                all[i] = hex
                if bubble { l.bubble_neon_colors = all } else { l.neon_colors = all }
            }, supportsOpacity: false)
        }
        Toggle("流动", isOn: Binding { now.flow } set: { v in home.tweak { if bubble { $0.bubble_neon_flow = v } else { $0.neon_flow = v ? true : nil } } })
        if now.flow, let why = Neon.halted { Text(why).foot() }
        LabeledContent("亮度") {
            Slider(value: Binding { now.alpha * 100 } set: { v in
                let n = Int(v.rounded())
                home.tweak(animated: false) { if bubble { $0.bubble_neon_alpha = n } else { $0.surface_alpha = n >= 100 ? nil : n } }
            }, in: 10...100)
        }
    }

    private func materialTile(_ key: String, _ name: String, _ look: Look, _ p: Paint) -> some View {
        let on = p.surface == key
        let blocked = false
        var l = look
        (l.surface, l.surface_alpha) = (key == "native" ? nil : key, nil)
        let sample = Paint(l, dark: p.dark)
        return Button { if !on { home.tweak { ($0.surface, $0.surface_alpha) = (key == "native" ? nil : key, nil) } } } label: {      // 点已经选着的：不动（不然调好的亮度又回去了）
            VStack(spacing: 6) {
                ZStack {
                    LinearGradient(colors: sample.ground.map(\.color), startPoint: .top, endPoint: .bottom)      // 浮雕换了底：格子里照换以后的画
                    Circle().fill(p.accent.color).frame(width: 40, height: 40).offset(x: -36, y: 10)
                    Circle().fill(p.mine.color).frame(width: 30, height: 30).offset(x: 34, y: -14)
                    Text("Aa").font(.ui(.headline)).foregroundStyle(p.ink.color)
                        .frame(maxWidth: .infinity).frame(height: 46)
                        .background { SurfaceFill(shape: RoundedRectangle(cornerRadius: 14, style: .continuous)).environment(\.paint, sample).environment(\.frosted, false) }
                        .padding(.horizontal, 20)
                }
                .frame(height: 84)
                .clipShape(.rect(cornerRadius: 14, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(on ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.separator)), lineWidth: on ? 2 : 0.5) }
                Text(name).font(.ui(.caption)).foregroundStyle(on ? .primary : .secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(blocked)
        .opacity(blocked ? 0.4 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    /// 气泡的材质、留白、不透明度（你的和 AI 的气泡一起变）
    @ViewBuilder private func shape(_ look: Look, _ p: Paint) -> some View {
        tiles(p.bubbleStyle, BubbleFill.styles.map { ($0.key, $0.name) }, scene: true) { key in
            AnyView(BubbleFill(color: p.mine.color, ink: p.mineInk.color, pattern: nil, corner: 12, style: key, alpha: p.alpha))
        } pick: { v in if v != p.bubbleStyle { home.tweak { ($0.bubble_style, $0.bubble_kind) = (v == "solid" ? nil : v, nil) } } }
        .task(id: p.photo) {      // 小样后面垫的照片：只读、缩一次，十格共用
            guard let n = p.photo, let d = home.picture(n) else { swatch = nil; return }
            swatch = await Task.detached { Home.slim(d, side: 240) }.value.flatMap(UIImage.init(data:))
        }
        switch p.bubbleStyle {      // 选了哪种，下面才出来它自己的小选项
        case "glass": glassKind(p.bubbleKind) { $0.bubble_kind = $1 }
        case "material":
            Picker("厚度", selection: Binding { ["thin", "thick"].contains(p.bubbleKind) ? p.bubbleKind : "standard" } set: { v in home.tweak { $0.bubble_kind = v == "standard" ? nil : v } }) {
                Text("薄").tag("thin")
                Text("标准").tag("standard")
                Text("厚").tag("thick")
            }
            .pickerStyle(.menu)
        case "gradient": ColorPicker("渐变颜色", selection: shade(p.bubbleTip) { $0.bubble_tip = $1 }, supportsOpacity: false)
        default: EmptyView()
        }
        if p.bubbleStyle == "neon" { neonFields(look, p, bubble: true) }      // 气泡自己的灯，跟卡片的各管各的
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

/// 气泡材质小样后面垫的：用着照片就是那张照片，没有就画一小片有深有浅的——白底上实色、磨砂、玻璃看着一个样，没法挑
private struct SwatchScene: View {
    @Environment(\.paint) private var paint
    let photo: UIImage?

    var body: some View {
        Color.clear
            .overlay {
                if let photo { Image(uiImage: photo).resizable().scaledToFill() }
                else {
                    LinearGradient(colors: [paint.accent.color.opacity(0.55), paint.ground[0].color], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Circle().fill(paint.accent.color).frame(width: 30).offset(x: 12, y: 10)
                }
            }
            .clipped()
    }
}
