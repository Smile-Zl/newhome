import SwiftUI
import UniformTypeIdentifiers

/// 配好的整套主题：背景、你的气泡、按钮和链接的颜色一起配过，点一下就是成品。
/// 每套浅色、深色各一份，换上的是跟手机现在明暗对应的那份
nonisolated struct Preset: Identifiable, Sendable {
    let name: String
    let light: [String]      // 背景上、背景下、你的气泡、按钮和链接
    let dark: [String]
    var id: String { name }

    func look(dark d: Bool) -> Look {
        let c = d ? dark : light
        var l = Look()
        l.name = name
        l.background = [c[0], c[1]]
        l.my_bubble = c[2]
        l.accent = c[3]
        return l
    }

    static let all: [Preset] = [
        Preset(name: "奶油", light: ["#F6EFE3", "#EFE4D2", "#E3D3B8", "#775229"], dark: ["#1F1A14", "#17130E", "#4A3D2B", "#E0B36A"]),
        Preset(name: "雾蓝", light: ["#E8EEF4", "#D9E3EE", "#C3D3E6", "#335A84"], dark: ["#141B24", "#0F141B", "#2F4157", "#8FB5E6"]),
        Preset(name: "樱粉", light: ["#FBEFF1", "#F5E1E5", "#F2C9D0", "#98364B"], dark: ["#221619", "#191012", "#5A2F38", "#F0A3B3"]),
        Preset(name: "抹茶", light: ["#EEF3E8", "#E0EAD6", "#CADBB8", "#39632B"], dark: ["#151B13", "#0F140E", "#34482C", "#A6D28C"]),
        Preset(name: "薰衣草", light: ["#F1EEF8", "#E5DFF2", "#D5CBEC", "#6045A3"], dark: ["#19161F", "#120F17", "#3F3559", "#BBA6EE"]),
        Preset(name: "海盐", light: ["#E6F2F1", "#D5E8E6", "#B9DAD6", "#1E635C"], dark: ["#101A19", "#0B1312", "#25423F", "#7FD3C8"]),
        Preset(name: "落日", light: ["#FBEFE6", "#F7DFCF", "#F3C6A8", "#87411D"], dark: ["#21160F", "#18100B", "#5A3520", "#F2A672"]),
        Preset(name: "石墨", light: ["#F0F1F2", "#E3E5E8", "#CED2D8", "#4A5568"], dark: ["#17181A", "#101113", "#34373C", "#AEB6C2"]),
    ]
}

/// 外观页顶上固定的那一小块：现在这套样子画出来的三行（你的一句、AI 的一句、一个链接）。
/// 就三行，改什么都立刻看得到，也不卡（以前是拿一整页样例聊天当预览）
struct LookPreview: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    @State private var photo: (name: String, image: UIImage)?      // 背景照片解一次留着：拖滑杆的时候不重解

    var body: some View {
        let look = home.look
        VStack(alignment: .leading, spacing: 10) {
            Text("今晚想听点轻松的")
                .foregroundStyle(paint.mineInk.color)
                .padding(.horizontal, paint.pad).padding(.vertical, paint.pad * 0.6)
                .background { BubbleFill(color: paint.mine.color, ink: paint.mineInk.color, pattern: look.my_pattern, corner: paint.corner, style: paint.bubbleStyle, alpha: paint.alpha) }
                .frame(maxWidth: .infinity, alignment: paint.left ? .leading : .trailing)
            Text("好，给你挑了两首。")
                .foregroundStyle(paint.theirInk.color)
                .padding(.horizontal, paint.theirs == nil ? 0 : paint.pad).padding(.vertical, paint.theirs == nil ? 0 : paint.pad * 0.6)
                .background {
                    if let t = paint.theirs {
                        BubbleFill(color: t.color, ink: paint.theirInk.color, pattern: look.ai_pattern, corner: paint.corner, style: paint.bubbleStyle, alpha: paint.alpha)
                    }
                }
            Text("查看歌单").foregroundStyle(paint.accent.color)
        }
        .fontDesign(look.design).modifier(OwnFont(name: look.custom))
        .lineLimit(1)
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { ground(look) }
        .clipShape(.rect(cornerRadius: 18, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color(.separator), lineWidth: 0.5) }
        .accessibilityElement(children: .ignore).accessibilityLabel("预览").accessibilityIdentifier("外观预览")
        .task(id: paint.photo) {
            guard let n = paint.photo else { photo = nil; return }
            if photo?.name != n, let d = home.picture(n), let img = UIImage(data: d) { photo = (n, img) }
        }
    }

    @ViewBuilder private func ground(_ look: Look) -> some View {
        ZStack {
            if let n = paint.photo, let p = photo, p.name == n {
                Color.clear
                    .overlay { Image(uiImage: p.image).resizable().scaledToFill().blur(radius: paint.blur) }
                    .overlay { paint.ground[1].color.opacity(paint.dim) }
                    .clipped()
            } else if paint.mesh != nil {
                Ground.mesh(paint, 0)      // 预览里不动
            } else {
                LinearGradient(colors: paint.ground.map(\.color), startPoint: paint.sweep.from, endPoint: paint.sweep.to)
            }
            if let t = home.thing(look.scene) { Still(thing: t) }      // 动态背景盖在最上面，跟聊天页一样
        }
    }
}

/// 外观页和它底下几页共用：顶上固定那块预览；离开这一页，这次改的定下来
private struct WithPreview: ViewModifier {
    @Environment(Home.self) private var home
    func body(content: Content) -> some View {
        content
            .safeAreaBar(edge: .top) { LookPreview().padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 8) }
            .onDisappear { home.endTweak() }
    }
}

/// 外观：一页普通的设置。先挑一整套主题，再改几样改了不会翻车的——壁纸、一个颜色、字号、圆角、材质。
/// （以前是到真页面上点哪块改哪块，每块各有一套选项：预览卡、选项重复、越调越乱）
struct AppearancePage: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    @Environment(\.colorScheme) private var scheme
    @AppStorage("layout.tabs") private var tabs = true
    @AppStorage("appearance.mode") private var mode = "system"
    @State private var cardsOpen = false
    @State private var resetting = false      // 恢复默认外观：先问一声
    @State private var sharing: Works.Shared?
    @State private var taking = false
    @State private var note: String?
    @State private var naming = false         // 存为主题：起个名字
    @State private var newName = ""
    @State private var undo: (now: Look, words: String, id: UUID)?      // 刚换的主题：几秒内能撤销。now 是换上以后的样子，之后又改过别的就不给撤了

    static let materials: [(key: String, name: String)] = [("native", "默认"), ("liquid", "玻璃"), ("paper", "纸张"), ("raised", "浮雕")]

    /// 自己存过的主题：起了名字的，每个名字留最近一次（配好的那几套不算）
    private var saved: [Look] {
        var seen = Set(Preset.all.map(\.name) + ["默认"])
        return home.looks.reversed().filter { l in l.name.map { !$0.isEmpty && seen.insert($0).inserted } ?? false }
    }

    private var plain: Look { var l = home.look.reset(); l.name = "默认"; return l }

    /// 换上一个主题，底下留几秒「撤销」
    private func apply(_ l: Look, keep: Bool = true) {
        let before = home.look
        guard before != (keep ? l.keeping(before) : l) else { return }
        home.wear(l, keep: keep)
        undo = (home.look, "已应用「\(l.name ?? "默认")」", UUID())
        drop()
    }

    private func drop() {
        let w = undo?.id
        Task { try? await Task.sleep(for: .seconds(6)); if undo?.id == w { undo = nil } }
    }

    /// 一个颜色：只换你的气泡、按钮和链接，壁纸不动
    private func tint(_ c: RGB) {
        let d = Palette.look(from: c, dark: paint.dark)
        home.tweak { ($0.my_bubble, $0.accent) = (d.my_bubble, d.accent) }
    }

    private func setMaterial(_ key: String) {
        home.tweak { l in
            l.surface = key == "native" ? nil : key
            l.surface_alpha = nil
            l.bubble_style = key == "liquid" ? "glass" : nil      // 玻璃：气泡也跟着是玻璃
        }
    }

    /// 一张主题小卡：底色、一条气泡、两行字、一个按钮色的点
    private func chip(_ l: Look, on: Bool, pick: @escaping () -> Void) -> some View {
        let p = Paint(l, dark: scheme == .dark)
        return Button(action: pick) {
            VStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 7) {
                    Capsule().fill(p.mine.color).frame(width: 36, height: 13).frame(maxWidth: .infinity, alignment: .trailing)
                    Capsule().fill(p.ink.color.opacity(0.4)).frame(width: 44, height: 8)
                    Capsule().fill(p.ink.color.opacity(0.4)).frame(width: 28, height: 8)
                    Spacer(minLength: 0)
                    Circle().fill(p.accent.color).frame(width: 11, height: 11)
                }
                .padding(10).frame(width: 76, height: 100)
                .background {
                    ZStack {
                        LinearGradient(colors: p.ground.map(\.color), startPoint: .top, endPoint: .bottom)
                        if let t = home.thing(l.scene) { Still(thing: t) }
                    }
                }
                .clipShape(.rect(cornerRadius: 16, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(on ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.separator)), lineWidth: on ? 2.5 : 0.5) }
                Text(l.name ?? "").font(.caption).lineLimit(1).foregroundStyle(on ? .primary : .secondary)
            }
            .frame(width: 76)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(l.name ?? "主题").accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("主题." + (l.name ?? ""))
    }

    /// 点了进下一页的一行：名字、右边一句现在是什么
    private func link<D: View>(_ name: String, _ state: String, id: String, @ViewBuilder to: @escaping () -> D) -> some View {
        NavigationLink(destination: to) { LabeledContent(name, value: state) }
            .accessibilityIdentifier("外观." + id)
    }

    private var wallpaper: String {
        let look = home.look
        if look.photo != nil { return "照片" }
        switch look.mesh ?? Tweak.groundKind((look.background ?? []).compactMap { RGB($0) }) {
        case "solid": return "纯色"
        case "gradient": return "渐变"
        case "still": return "网格渐变"
        case "flow": return "动态网格"
        default: return "默认"
        }
    }

    /// 主题那一排：默认、配好的八套、自己存的
    private var themeRow: some View {
        let look = home.look
        return Group {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    chip(plain, on: look == look.reset()) { apply(look.reset(), keep: false) }
                    ForEach(Preset.all) { p in
                        let l = p.look(dark: scheme == .dark)
                        chip(l, on: look.name == p.name) { apply(l) }
                    }
                    ForEach(saved, id: \.name) { l in
                        chip(l, on: look.name == l.name) { apply(l) }
                            .contextMenu { Button("分享", systemImage: "square.and.arrow.up") { sharing = home.packLook(l).map(Works.Shared.init) } }
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 6)
            }
            .listRowInsets(.init()).listRowBackground(Color.clear)
        }
    }

    /// 颜色那一排
    private var colorRow: some View {
        let look = home.look
        return Group {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(Palette.seeds.enumerated()), id: \.offset) { _, c in
                        let on = look.my_bubble == Palette.look(from: c, dark: paint.dark).my_bubble
                        Button { tint(c) } label: {
                            Circle().fill(c.color).frame(width: 32, height: 32)
                                .overlay { Circle().strokeBorder(Color(.separator), lineWidth: 0.5) }
                                .padding(4)
                                .overlay { if on { Circle().strokeBorder(Color.primary, lineWidth: 2) } }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("颜色 " + c.hex)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    /// 材质那四格：每格画的就是选了以后卡片的真样子（垫着现在的背景）
    private var materialRow: some View {
        let look = home.look
        return Group {
            HStack(spacing: 10) {
                ForEach(AppearancePage.materials, id: \.key) { m in
                    let on = paint.surface == m.key
                    Button { setMaterial(m.key) } label: {
                        VStack(spacing: 6) {
                            ZStack {
                                LinearGradient(colors: paint.ground.map(\.color), startPoint: .top, endPoint: .bottom)
                                SurfaceFill(shape: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    .environment(\.paint, { var l = look; l.surface = m.key == "native" ? nil : m.key; l.surface_alpha = nil; return Paint(l, dark: paint.dark) }())
                                    .padding(9)
                            }
                            .frame(height: 54)
                            .clipShape(.rect(cornerRadius: 12, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.separator)), lineWidth: on ? 2 : 0.5) }
                            Text(m.name).font(.caption).foregroundStyle(on ? .primary : .secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(m.name).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                    .accessibilityIdentifier("材质." + m.name)
                }
            }
            .padding(.vertical, 4)
        }
    }

    var body: some View {
        let look = home.look
        List {
          Group {
            Section {
                Picker("外观模式", selection: $mode) {
                    Text("跟随系统").tag("system")
                    Text("浅色").tag("light")
                    Text("深色").tag("dark")
                }
                .pickerStyle(.segmented)
                .disabled(look.background != nil || look.photo != nil)
            }
            Section("主题") {
                themeRow
            }
            Section("背景") {
                link("壁纸", wallpaper, id: "壁纸") {
                    Tweak(sections: [.ground]).navigationTitle("壁纸").navigationBarTitleDisplayMode(.inline).modifier(WithPreview())
                }
                link("动态背景", home.thing(look.scene)?.name ?? "无", id: "动态背景") { ScenesPage() }
            }
            Section("颜色") {
                colorRow
                ColorPicker("其他颜色", selection: Binding { paint.mine.color } set: { if let r = RGB($0) { tint(r) } }, supportsOpacity: false)
            }
            Section("文字与气泡") {
                LabeledContent("字号") {
                    Slider(value: Binding<Double> { Double(look.text_size ?? 0) } set: { v in
                        let n = Int(v.rounded())
                        home.tweak(animated: false) { $0.text_size = n == 0 ? nil : n }
                    }, in: -2...4, step: 1) { Text("字号") } minimumValueLabel: { Text("A").font(.footnote) } maximumValueLabel: { Text("A").font(.title3) }
                }
                LabeledContent("圆角") {
                    Slider(value: Binding<Double> { paint.corner } set: { v in home.tweak(animated: false) { $0.corner = Int(v.rounded()) } }, in: 0...28, step: 1) {
                        Text("圆角")
                    } minimumValueLabel: { Image(systemName: "square") } maximumValueLabel: { Image(systemName: "circle") }
                }
                materialRow
            }
            Section {
                let n = (look.stickers ?? []).count
                Button { home.decorateChat() } label: {      // 贴纸要摆位置：这一样到真的聊天页上弄
                    HStack {
                        Text("贴纸").foregroundStyle(.primary)
                        Spacer()
                        if n > 0 { Text("\(n) 个").foregroundStyle(.secondary) }
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("外观.贴纸")
                link("更多", "", id: "更多") {
                    Tweak(sections: [.words, .theirs, .accent, .bar, .time, .header, .thinking, .layout])
                        .navigationTitle("更多").navigationBarTitleDisplayMode(.inline).modifier(WithPreview())
                }
            } footer: { if let note { Text(note) } }
            Section {
                Button { cardsOpen = true } label: {
                    HStack { Text("桌面小组件").foregroundStyle(.primary); Spacer(); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .sheet(isPresented: $cardsOpen) { NavigationStack { CardsPage() }.modifier(Follow()) }
                Picker("导航方式", selection: $tabs) {
                    Text("首页导航").tag(false)
                    Text("标签栏").tag(true)
                }
            }
          }
          .themedRow()      // 行底跟着材质走
        }
        .modifier(Floor())
        .navigationTitle("外观").navigationBarTitleDisplayMode(.inline)
        .modifier(WithPreview())
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("存为主题", systemImage: "plus.square.on.square") { newName = ""; naming = true }
                        .disabled(look == look.reset())
                    Button("导入主题", systemImage: "square.and.arrow.down") { taking = true }
                    Button("分享当前主题", systemImage: "square.and.arrow.up") { sharing = home.packLook(home.look).map(Works.Shared.init) }
                    if look != look.reset() {
                        Divider()
                        Button("恢复默认外观", systemImage: "arrow.counterclockwise", role: .destructive) { resetting = true }
                    }
                } label: { Image(systemName: "ellipsis") }
                .accessibilityLabel("更多操作")
            }
        }
        .confirmationDialog("恢复默认外观？", isPresented: $resetting, titleVisibility: .visible) {
            Button("全部恢复默认", role: .destructive) { apply(home.look.reset(), keep: false) }
        } message: { Text("颜色、字体、气泡、每一页的背景和贴纸都会回到默认。恢复后几秒内可以撤销。") }
        .alert("存为主题", isPresented: $naming) {
            TextField("名称", text: $newName)
            Button("取消", role: .cancel) {}
            Button("保存") {
                var n = String(newName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
                guard !n.isEmpty else { return }
                if Preset.all.contains(where: { $0.name == n }) || n == "默认" { n += " 2" }      // 跟配好的那几套重名：存上了却不显示
                home.tweak { $0.name = n }
                home.endTweak()
            }
        }
        .overlay(alignment: .bottom) {
            if let u = undo {
                HStack(spacing: 16) {
                    Text(u.words).font(.subheadline).lineLimit(1)
                    Button("撤销") { if home.look == u.now { home.back() }; undo = nil }.font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, 18).frame(minHeight: 44)
                .glassEffect(.regular, in: .capsule)
                .padding(.bottom, 12)
                .transition(.opacity)
            }
        }
        .animation(Motion.pick(Motion.fade), value: undo?.id)
        .onChange(of: home.look) { _, l in if let u = undo, l != u.now { undo = nil } }
        .share($sharing)
        .fileImporter(isPresented: $taking, allowedContentTypes: [.json, .data]) { r in
            if case .success(let u) = r {
                let before = home.look
                note = home.unpackLook(u)
                if home.look != before { undo = (home.look, "已导入主题", UUID()); note = nil; drop() }
            }
        }
    }
}

/// 动态背景：AI 做过的会动的背景都在这儿，点一个先看一眼再铺上
private struct ScenesPage: View {
    @Environment(Home.self) private var home
    @State private var peek: Thing?
    @State private var binning: Thing?      // 要删的：先问一声

    private var scenes: [Thing] {
        var seen = Set<Int>()
        return home.things.reversed().filter { seen.insert($0.root).inserted }.filter(\.scene)
    }

    var body: some View {
        let now = home.thing(home.look.scene)
        List {
          Group {
            Section {
                Button { home.tweak { $0.scene = nil } } label: {
                    HStack {
                        Text("无").foregroundStyle(.primary)
                        Spacer()
                        if now == nil { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                ForEach(scenes) { t in
                    Button { peek = t } label: {
                        HStack(spacing: 12) {
                            Still(thing: t).frame(width: 44, height: 64).clipShape(.rect(cornerRadius: 10))
                            Text(t.name).foregroundStyle(.primary)
                            Spacer()
                            if now?.root == t.root { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { Button("删除", systemImage: "trash", role: .destructive) { binning = t } }
                }
            } footer: { if scenes.isEmpty { Text("让 AI 做一个，比如「做个下雪的背景」，做好的动态背景放在这里。") } }
          }
          .themedRow()
        }
        .modifier(Floor())
        .navigationTitle("动态背景").navigationBarTitleDisplayMode(.inline)
        .modifier(WithPreview())
        .askDelete($binning, title: { "删除「\($0.name)」？" }, message: { _ in DeleteNote.app }) { home.bin($0) }
        .sheet(item: $peek) { ThingPreview(thing: $0).modifier(Follow()) }
    }
}
