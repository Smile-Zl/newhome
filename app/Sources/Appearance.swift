import SwiftUI
import UniformTypeIdentifiers

extension Home {
    /// 自己的主题起个不重样的名字：「我的主题」「我的主题 2」……
    func freshThemeName(_ base: String = String(localized: "theme.defaultName", defaultValue: "我的主题")) -> String {      // 跟「我的主题」那个列表标题分开翻：这里是一个主题的名字
        let taken = Set(themes.compactMap(\.name) + ["默认"])
        var n = base, i = 2
        while taken.contains(n) { n = base + " \(i)"; i += 1 }
        return n
    }

    /// 新建一个主题：从默认开始，起好名字、存上、换上。接着改什么，都记在它身上
    func newTheme() {
        var l = look.reset()
        l.name = freshThemeName()
        wear(l)
    }

    /// 给一个主题改名。空的、重名的不收
    func renameTheme(_ old: String, to name: String) {
        let n = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
        guard !n.isEmpty, !Look.plain(n), n != old, !themes.contains(where: { $0.name == n }), let i = themes.firstIndex(where: { $0.name == old }) else { return }
        themes[i].name = n
        saveThemes()
        renameLooks(old, n)      // 正用着的、换过的样子里都跟着改名：不然一撤销，旧名字那份又冒出来
    }

    /// 删掉一个主题。正用着它：回到默认
    func dropTheme(_ name: String) {
        endTweak()
        themes.removeAll { $0.name == name }
        saveThemes()
        if look.name == name { wear(look.reset()) }
        forgetLooks { $0.name == name }      // 换过的样子里也去掉：不然一撤销，删掉的又回来了
    }
}

/// 外观页顶上固定的那一小块预览。只画几样东西，改什么都立刻看得到，也不卡
/// （以前拿一整页样例聊天当预览，卡）。kind 是精调里正在调哪一类：只画那一类的东西
struct LookPreview: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    var kind: FinePage.Kind? = nil
    var shown: Look? = nil      // 画哪一套：不给就是现在用着的（导入主题前先看一眼，画的是发来的那套）
    @State private var photo: (name: String, image: UIImage)?      // 背景照片解一次留着：拖滑杆的时候不重解

    init(kind: FinePage.Kind? = nil, look: Look? = nil) { self.kind = kind; self.shown = look }

    var body: some View { inner.environment(\.frosted, false).foregroundStyle(paint.ink.color) }      // 设置页本身不跟主题，这块预览照着主题画

    @ViewBuilder private var inner: some View {
        let look = shown ?? home.look
        VStack(alignment: .leading, spacing: kind == .layout ? paint.gap * 0.5 : 12) {      // 间距滑到头也看得出在变（以前到 32 就封顶了）
            switch kind {
            case .panel:
                card
                bar(look)
            case .layout:
                if paint.time == "gap" { Text("19:28").font(.ui(.caption2)).foregroundStyle(paint.ink.color.opacity(0.5)).frame(maxWidth: .infinity) }
                mine(look)
                theirs(look, named: true)
                if paint.time == "group" { Text("19:28").font(.ui(.caption2)).foregroundStyle(paint.ink.color.opacity(0.5)) }      // 每段显示：标在这一段下面
            case .bubble:
                mine(look)
                theirs(look, named: false)
            default:
                mine(look)
                theirs(look, named: false)
                Text("查看歌单").foregroundStyle(paint.accent.color)
            }
        }
        .fontDesign(look.design).modifier(OwnFont(name: look.custom))
        .lineLimit(1)
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { ground(look).allowsHitTesting(false) }
        .clipShape(.rect(cornerRadius: 18, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color(.separator), lineWidth: 0.5) }
        .accessibilityElement(children: .ignore).accessibilityLabel("预览").accessibilityIdentifier("外观预览")
        .task(id: paint.photo) {
            guard let n = paint.photo else { photo = nil; return }
            if photo?.name != n, let d = home.picture(n), let img = UIImage(data: d) { photo = (n, img) }
        }
    }

    private func mine(_ look: Look) -> some View {
        Text("今晚想听点轻松的")
            .foregroundStyle(paint.mineInk.color)
            .padding(.horizontal, paint.pad).padding(.vertical, paint.pad * 0.6)
            .background { BubbleFill(color: paint.mine.color, ink: paint.mineInk.color, pattern: look.my_pattern, corner: paint.corner, style: paint.bubbleStyle, alpha: paint.alpha) }
            .frame(maxWidth: .infinity, alignment: paint.left ? .leading : .trailing)
    }

    private func theirs(_ look: Look, named: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if named, paint.avatar {
                if let m = home.mind { Avatar(mind: m, side: 26) }      // 用正在聊的那个 AI 的头像
                else { Circle().fill(paint.soft.color).frame(width: 26, height: 26) }
            }
            VStack(alignment: .leading, spacing: 3) {
                if named, paint.names { Text(home.mind?.name ?? "AI").font(.ui(.caption)).foregroundStyle(paint.ink.color.opacity(0.6)) }
                VStack(alignment: .leading, spacing: 2) {
                    if named { act }      // 排布那一类：带一句动作，看得出动作描写换成了什么样
                    Text("好，给你挑了两首。")
                }
                    .foregroundStyle(paint.theirInk.color)
                    .padding(.horizontal, paint.theirs == nil ? 0 : paint.pad).padding(.vertical, paint.theirs == nil ? 0 : paint.pad * 0.6)
                    .background {
                        if let t = paint.theirs {
                            BubbleFill(color: t.color, ink: paint.theirInk.color, pattern: look.ai_pattern, corner: paint.corner, style: paint.bubbleStyle, alpha: paint.alpha, who: 1)
                        }
                    }
            }
        }
    }

    /// 括号里的动作那一行：跟聊天里一样四种显示
    @ViewBuilder private var act: some View {
        switch paint.act {
        case "plain": Text("（笑了一下）")
        case "italic": Text("笑了一下").modifier(Oblique()).foregroundStyle(paint.theirInk.color.opacity(0.55))
        case "smallItalic": Text("笑了一下").modifier(Oblique(style: .footnote)).foregroundStyle(paint.theirInk.color.opacity(0.55))
        case "hide": EmptyView()
        default: Text("笑了一下").font(.ui(.footnote)).foregroundStyle(paint.theirInk.color.opacity(0.55))
        }
    }

    /// 一张文件卡：卡片、面板用的就是这个底
    private var card: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(paint.ink.color.opacity(0.1)).frame(width: 36, height: 36)
                .overlay { Image(systemName: "doc").foregroundStyle(paint.ink.color.opacity(0.7)) }
            VStack(alignment: .leading, spacing: 2) {
                Text("歌单.pdf").foregroundStyle(paint.ink.color)
                Text("PDF · 26 KB").font(.ui(.caption)).foregroundStyle(paint.ink.color.opacity(0.6))
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background { SurfaceFill(shape: RoundedRectangle(cornerRadius: 16, style: .continuous)) }
    }

    /// 发送按钮的底：实心、玻璃、描边
    @ViewBuilder private func sendBack(_ look: Look) -> some View {
        if look.button_style == "outline" {
            Circle().strokeBorder(paint.accent.color, lineWidth: 1.5)
        } else if look.button_style == "glass" {
            Circle().fill(.clear).glassEffect(.regular.tint(paint.accent.color.opacity(0.25)), in: .circle)
        } else {
            Circle().fill(paint.accent.color)
        }
    }

    /// 输入框的底：悬浮的玻璃条，或者贴底一整条
    @ViewBuilder private var barBack: some View {
        if paint.flat {
            Rectangle().fill(.ultraThinMaterial)
        } else if paint.glass == "clear" {
            Color.clear.glassEffect(.clear, in: .capsule)
        } else if paint.glass == "tinted" {
            Color.clear.glassEffect(.regular.tint(paint.accent.color.opacity(0.35)), in: .capsule)
        } else {
            Color.clear.glassEffect(.regular, in: .capsule)
        }
    }

    /// 输入框的样子：位置、玻璃、发送按钮
    private func bar(_ look: Look) -> some View {
        let icon = look.send_icon ?? "arrow.up"
        let solid = look.button_style == nil      // 实心的发送键：图标压在按钮色上，要配个看得清的颜色
        return HStack(spacing: 10) {
            Image(systemName: "plus").foregroundStyle(paint.ink.color.opacity(0.6))
            Text("输入消息").foregroundStyle(paint.ink.color.opacity(0.45))
            Spacer(minLength: 0)
            Group {
                if Look.sendIcons.contains(icon) { Image(systemName: icon).font(.ui(.footnote).weight(.bold)) } else { Text(icon).font(.ui(.footnote)) }
            }
            .foregroundStyle(solid ? paint.accent.mark.color : paint.accent.color)
            .frame(width: 30, height: 30)
            .background { sendBack(look) }
        }
        .padding(.leading, 14).padding(.trailing, 7).padding(.vertical, 7)
        .padding(.horizontal, paint.flat ? 16 : 0).padding(.bottom, paint.flat ? 8 : 0)
        .background { barBack }
        .overlay { if !paint.flat { NeonRing(shape: Capsule()) } }
        .padding(.horizontal, paint.flat ? -16 : 0).padding(.bottom, paint.flat ? -14 : 0)      // 底栏：贴着预览的左右和底边，跟聊天里贴底一样
    }

    @ViewBuilder private func ground(_ look: Look) -> some View {
        ZStack {
            if let n = paint.photo, let p = photo, p.name == n {
                Color.clear
                    .overlay { Filled(image: p.image).blur(radius: paint.blur) }
                    .overlay { paint.ground[1].color.opacity(max(paint.dim, PhotoVeil.least(n, p.image, dark: paint.dark))) }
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
struct WithPreview: ViewModifier {
    @Environment(Home.self) private var home
    func body(content: Content) -> some View {
        content
            .safeAreaBar(edge: .top) { LookPreview().padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 8) }
            .onDisappear { home.endTweak() }
    }
}

/// 外观：一页普通的设置。先挑一整套主题；壁纸、字号在这页；想一样样细调，进「精调」。
/// 同一样东西只出现一次：颜色、气泡、面板、排布都在精调里，不在这页重复
struct AppearancePage: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    @AppStorage("layout.tabs") private var tabs = true
    @AppStorage("appearance.mode") private var mode = "system"
    @State private var cardsOpen = false
    @State private var staging = false      // 通话界面的样板（摆贴纸用）
    @State private var resetting = false      // 恢复默认外观：先问一声
    @State private var sharing: Works.Shared?
    @State private var packing: Look?      // 正要分享哪一套：先填名称、作者
    @State private var packName = ""
    @State private var packed: URL?        // 打好的包：等填名称那页收下去再分享
    @AppStorage("theme.author") private var author = ""      // 作者填过一次就记着
    @State private var taking = false
    @State private var note: String?
    @State private var renaming: String?      // 要改名的那个主题
    @State private var dropping: String?      // 要删的那个：先问一声
    @State private var newName = ""
    @State private var undo: (now: Look, words: String, id: UUID)?      // 刚换的主题：几秒内能撤销。now 是换上以后的样子，之后又改过别的就不给撤了

    /// 材质只有四种（卡片、面板用的）
    static let materials: [(key: String, name: String)] = [("native", String(localized: "默认")), ("liquid", String(localized: "玻璃")), ("paper", String(localized: "纸张")), ("raised", String(localized: "浮雕")), ("neon", String(localized: "霓虹"))]

    private var plain: Look { var l = home.look.reset(); l.name = "默认"; return l }

    /// 换上一个主题，底下留几秒「撤销」
    private func apply(_ l: Look, keep: Bool = true) {
        let before = home.look
        guard before != (keep ? l.keeping(before) : l) else { return }
        home.wear(l, keep: keep)
        let shown = l.name.map { $0 == "默认" ? String(localized: "默认") : $0 } ?? String(localized: "默认")
        undo = (home.look, String(localized: "已应用「\(shown)」"), UUID())
        drop()
    }

    private func drop() {
        let w = undo?.id
        Task { try? await Task.sleep(for: .seconds(6)); if undo?.id == w { undo = nil } }
    }

    /// 一张主题小卡的样子：底色、一条气泡、两行字、一个按钮色的点
    private func chipFace(_ l: Look, dark: Bool, on: Bool) -> some View {
        let p = Paint(l, dark: dark)
        return VStack(spacing: 6) {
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
            Text(l.name == "默认" ? String(localized: "默认") : l.name ?? "").font(.ui(.caption)).lineLimit(1).foregroundStyle(on ? .primary : .secondary)
        }
        .frame(width: 76)
        .contentShape(.rect)
    }

    private func chip(_ l: Look, dark: Bool, on: Bool, pick: @escaping () -> Void) -> some View {
        Button(action: pick) { chipFace(l, dark: dark, on: on) }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(l.name == "默认" ? String(localized: "默认") : l.name ?? String(localized: "主题")).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier("主题." + (l.name ?? ""))
    }

    /// 主题那一排：默认、自己的、新建。自己的那几张：点一下换上，长按改名、分享、删除
    /// （它们挤在列表的同一行里，用 contextMenu 的话系统会把整行提起来，所以用带主操作的菜单）
    private var themeRow: some View {
        let look = home.look
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                chip(plain, dark: paint.dark, on: look == look.reset()) { apply(look.reset(), keep: false) }
                ForEach(home.themes, id: \.name) { l in
                    Menu {
                        Button("重命名", systemImage: "pencil") { newName = l.name ?? ""; renaming = l.name }
                        Button("分享", systemImage: "square.and.arrow.up") { if home.look.name == l.name { home.endTweak() }; packName = l.name ?? ""; packing = home.themes.first { $0.name == l.name } ?? l }      // 刚调的还没记进主题里：先定下来
                        Button("删除", systemImage: "trash", role: .destructive) { dropping = l.name }
                    } label: {
                        chipFace(l, dark: paint.dark, on: look.name == l.name)
                    } primaryAction: { apply(l) }
                    .menuStyle(.button).buttonStyle(.plain).menuOrder(.fixed)
                    .accessibilityLabel(l.name == "默认" ? String(localized: "默认") : l.name ?? String(localized: "主题")).accessibilityIdentifier("主题." + (l.name ?? ""))
                }
                Button { home.newTheme() } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "plus").font(.ui(.title3)).foregroundStyle(.secondary)
                            .frame(width: 76, height: 100)
                            .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4])) }
                        Text("新建").font(.ui(.caption)).foregroundStyle(.secondary)
                    }
                    .frame(width: 76)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("新建主题").accessibilityIdentifier("主题.新建")
            }
            .padding(.horizontal, 20).padding(.vertical, 6)
        }
        .listRowInsets(.init()).listRowBackground(Color.clear)
    }

    /// 点了进下一页的一行：名字、右边一句现在是什么
    private func link<D: View>(_ name: String, _ state: String, id: String, @ViewBuilder to: @escaping () -> D) -> some View {
        NavigationLink(destination: to) { LabeledContent(name, value: state) }
            .accessibilityIdentifier("外观." + id)
    }

    private var wallpaper: String {
        let look = home.look
        if home.thing(look.scene) != nil { return String(localized: "动态背景") }      // 它盖在最上面
        if look.photo != nil { return String(localized: "照片") }
        switch look.mesh ?? Tweak.groundKind((look.background ?? []).compactMap { RGB($0) }) {
        case "solid": return String(localized: "纯色")
        case "gradient", "still", "flow": return String(localized: "渐变")
        default: return String(localized: "默认")
        }
    }

    /// 壁纸和字号那一栏
    private var basics: some View {
        let look = home.look
        return Section {
            link(String(localized: "壁纸"), wallpaper, id: "壁纸") {
                Tweak(sections: [.ground]).navigationTitle("壁纸").navigationBarTitleDisplayMode(.inline).modifier(WithPreview())
            }
            LabeledContent("字号") {
                Slider(value: Binding<Double> { Double(look.sizeStep) } set: { v in
                    let n = Int(v.rounded())
                    home.tweak(animated: false) { $0.text_size = n == 0 ? nil : n }
                }, in: -2...4, step: 1) { Text("字号") } minimumValueLabel: { Text("A").font(.ui(.footnote)) } maximumValueLabel: { Text("A").font(.ui(.title3)) }
            }
        }
    }

    /// 精调、贴纸那一栏
    private var deeper: some View {
        let n = (["chat"] + DecorStudio.names.map(\.0)).reduce(0) { $0 + (home.look.allDecor[$1]?.stickers?.count ?? 0) }      // 各页加起来（设置页以前贴的不算，那页不再装饰）
        return Section {
            link(String(localized: "精调"), "", id: "精调") { FinePage() }
            Menu {      // 贴纸要摆位置：先选哪一页，到那一页上弄
                Section(header: Text("选择页面").head()) {
                    ForEach([("chat", String(localized: "聊天"))] + DecorStudio.names, id: \.0) { key, name in
                        Button(name, systemImage: DecorStudio.icons[key] ?? "rectangle") { decorate(key) }
                    }
                }
            } label: {
                HStack {
                    Text("贴纸").foregroundStyle(.primary)
                    Spacer()
                    if n > 0 { Text("\(n) 个").foregroundStyle(.secondary) }
                    Image(systemName: "chevron.right").font(.ui(.footnote).weight(.semibold)).foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("外观.贴纸")
        } footer: { Group { if let note { Text(note) } }.foot() }
    }

    /// 去某一页上摆贴纸：外观页先收起来，到那一页再进装饰
    private func decorate(_ key: String) {
        switch key {
        case "chat": home.decorateChat()
        case "call": home.endTweak(); staging = true      // 通话不是一页：摆一张样板
        default:
            home.bit = nil
            home.styling = false
            home.endTweak()
            home.decorPage(key)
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
                .disabled(look.photo == nil && look.background != nil)      // 自己配了底色：明暗由底色定（放了照片的能选：浅色蒙白、深色蒙黑）
            }
            Section(header: Text("主题").head()) { themeRow }
            basics
            deeper
            Section {
                Button { cardsOpen = true } label: {
                    HStack { Text("桌面小组件").foregroundStyle(.primary); Spacer(); Image(systemName: "chevron.right").font(.ui(.footnote).weight(.semibold)).foregroundStyle(.tertiary) }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .sheet(isPresented: $cardsOpen) { NavigationStack { CardsPage() }.modifier(Follow()).modifier(Frosted()) }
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
                    Button("导入主题", systemImage: "square.and.arrow.down") {
                        if Home.demoImport { if let u = home.demoPack() { home.showIncoming(u) } } else { taking = true }
                    }
                    Button("分享当前主题", systemImage: "square.and.arrow.up") { packName = home.look.name ?? ""; packing = home.look }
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
        } message: { Text("颜色、字体、气泡及每个页面的背景和贴纸都将恢复为默认。恢复后几秒内可以撤销。") }
        .askDelete($dropping, title: { String(localized: "删除「\($0)」？") }, message: { $0 == home.look.name ? String(localized: "正在使用此主题，删除后将恢复为默认主题。删除后无法恢复。") : String(localized: "删除后无法恢复。") }) { undo = nil; home.dropTheme($0) }
        .alert("重命名", isPresented: Binding { renaming != nil } set: { if !$0 { renaming = nil } }) {
            TextField("名称", text: $newName)
            Button("取消", role: .cancel) { renaming = nil }
            Button("保存") {
                if let old = renaming { home.renameTheme(old, to: newName) }
                renaming = nil
            }
        }
        .overlay(alignment: .bottom) {
            if let u = undo {
                HStack(spacing: 16) {
                    Text(u.words).font(.ui(.subheadline)).lineLimit(1)
                    Button("撤销") { if home.look == u.now { home.back() }; undo = nil }.font(.ui(.subheadline).weight(.semibold))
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
        .fullScreenCover(isPresented: $staging) { CallStage() }
        .fileImporter(isPresented: $taking, allowedContentTypes: [.json, .data]) { r in
            guard case .success(let u) = r else { note = String(localized: "未能读取所选文件，请重试"); return }
            note = home.showIncoming(u) ? nil : String(localized: "此文件不是 Yowo 主题。")      // 先摆出来看一眼，点「使用」才换上
        }
        .sheet(isPresented: Binding { packing != nil } set: { if !$0 { packing = nil } }, onDismiss: {
            if let u = packed { packed = nil; Share.present(u) }      // 这一页收干净了再弹分享面板
        }) {
            NavigationStack {
                Form {
                    LabeledContent("名称") { TextField(String(localized: "theme.defaultName", defaultValue: "我的主题"), text: $packName).multilineTextAlignment(.trailing) }
                    LabeledContent("作者") { TextField("选填", text: $author).multilineTextAlignment(.trailing) }
                }
                .navigationTitle("分享主题").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { packing = nil } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("分享") {
                            packed = packing.flatMap { home.packLook($0, name: packName, author: author) }
                            if packed == nil { note = String(localized: "此主题中的图片过大，无法分享。") }
                            packing = nil
                        }
                        .accessibilityIdentifier("主题.分享出去")
                    }
                }
            }
            .presentationDetents([.medium])
            .modifier(Follow())
        }
    }
}

/// 精调：一样样亲手调。分四类，顶上一条切换；预览只画正在调的那一类（调气泡就只画气泡，所以不卡）。
/// 同一个选项只在一处：颜色全在「颜色」里，气泡那一类里就不再放颜色
struct FinePage: View {
    enum Kind: String, CaseIterable, Identifiable {
        case bubble = "气泡", color = "颜色", panel = "面板", layout = "排布"
        var id: Self { self }
        var bits: [Bit] {
            switch self {
            case .bubble: [.mine, .theirs, .thinking]
            case .color: [.colors]
            case .panel: [.surface, .bar, .accent]
            case .layout: [.layout, .header, .time, .words]
            }
        }
    }

    @Environment(Home.self) private var home
    @State private var kind = Kind.bubble

    var body: some View {
        Tweak(sections: kind.bits)
            .id(kind)
            .safeAreaBar(edge: .top) {
                VStack(spacing: 10) {
                    Picker("类别", selection: $kind) {
                        ForEach(Kind.allCases) { Text(String(localized: String.LocalizationValue($0.rawValue))).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    LookPreview(kind: kind)
                }
                .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 8)
            }
            .navigationTitle("精调").navigationBarTitleDisplayMode(.inline)
            .onDisappear { home.endTweak() }
    }
}

/// 动态背景：AI 做过的会动的背景都在这儿，点一个先看一眼再铺上
struct ScenesPage: View {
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
            }
          }
          .themedRow()
        }
        .modifier(Floor())
        .navigationTitle("动态背景").navigationBarTitleDisplayMode(.inline)
        .modifier(WithPreview())
        .askDelete($binning, title: { String(localized: "删除「\($0.name)」？") }, message: { _ in DeleteNote.app }) { home.bin($0) }
        .sheet(item: $peek) { ThingPreview(thing: $0).modifier(Follow()) }
    }
}
