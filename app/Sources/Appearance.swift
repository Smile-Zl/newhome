import SwiftUI
import UniformTypeIdentifiers

extension Home {
    /// 自己的主题起个不重样的名字：「我的主题」「我的主题 2」……
    func freshThemeName(_ base: String = "我的主题") -> String {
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
        guard !n.isEmpty, n != "默认", n != old, !themes.contains(where: { $0.name == n }), let i = themes.firstIndex(where: { $0.name == old }) else { return }
        themes[i].name = n
        saveThemes()
        if look.name == old { tweak { $0.name = n }; endTweak() }      // 正用着它：现在这套样子跟着改名
    }

    /// 删掉一个主题。正用着它：回到默认
    func dropTheme(_ name: String) {
        themes.removeAll { $0.name == name }
        saveThemes()
        if look.name == name { wear(look.reset()) }
    }

    /// 一句话配一套主题：问现在用着的 AI，回来的是从默认开始的一套新样子（还没换上，看过点「使用」才换）。
    /// 它能动的就是精调里那些（颜色、材质、字体、气泡、排布、贴纸），页面怎么排、按钮在哪碰不到
    func designLook(_ words: String) async -> Result<Look, DesignTrouble> {
        let base = look.reset()
        var got = ""
        if Home.demoImport {      // 自动测试：不问 AI（接着的是假的那家），给一套现成的
            try? await Task.sleep(for: .milliseconds(600))
            got = ##"{"name": "霓虹夜", "background": ["#14102A", "#0B0B18"], "my_bubble": "#3A2A6B", "accent": "#F472B6", "font": "mono", "surface": "neon", "neon_flow": true, "align": "left"}"##
        } else {
            guard let m = mind else { return .failure(.init(words: "先连接一个 AI，再用一句话生成主题。")) }
            let fields = Tool.all.first { $0.name == "change_look" }.flatMap { (($0.fields["looks"] as? [String: Any])?["items"] as? [String: Any])?["properties"] } ?? [String: Any]()
            let system = "你在给一个手机 app 配一整套主题。照对方的描述配：颜色、材质、字体、气泡、排布，想加贴纸也行。整体要统一、好看，字要看得清。"
                + "只回一个 JSON 对象，别的什么都不写；字段只写要用的，name 写一个两到六个字的主题名。不要写 scene 和 photo。可用的字段：\n" + JSON.text(fields)
            do {
                for try await news in m.client.reply([Turn(mine: true, text: "想要的样子：" + words)], model: m.model, system: system, hands: false) {
                    if case .end(let said) = news { spend(said.usage, on: nil, model: m.model, base: m.base); got = said.text }
                }
            } catch { return .failure(.init(words: "AI 没回上：" + Trouble(error).words)) }
        }
        guard let a = got.firstIndex(of: "{"), let b = got.lastIndex(of: "}"), a < b, let d = JSON.read(String(got[a...b])) else { return .failure(.init(words: "没有配出来，换个说法再试一次。")) }
        var l = Look(d).over(base)
        (l.scene, l.photo) = (nil, nil)      // 动态背景、照片是这台手机上的东西，生成的不带
        var l2 = l; l2.name = nil
        var b2 = base; b2.name = nil
        guard l2 != b2 else { return .failure(.init(words: "没有配出来，换个说法再试一次。")) }
        let n = (l.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        l.name = freshThemeName(n.isEmpty || n == "默认" ? "新主题" : String(n.prefix(12)))      // 跟已有的同名：另起一个，点了使用一定是新的一套
        return .success(l)
    }

    struct DesignTrouble: Error { let words: String }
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

    var body: some View {
        let look = shown ?? home.look
        VStack(alignment: .leading, spacing: kind == .layout ? min(paint.gap, 32) * 0.5 : 12) {
            switch kind {
            case .panel:
                card
                bar(look)
            case .layout:
                if paint.time == "gap" { Text("19:28").font(.caption2).foregroundStyle(paint.ink.color.opacity(0.5)).frame(maxWidth: .infinity) }
                mine(look)
                theirs(look, named: true)
                if paint.time == "group" { Text("19:28").font(.caption2).foregroundStyle(paint.ink.color.opacity(0.5)) }      // 每段显示：标在这一段下面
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
                if named, paint.names { Text(home.mind?.name ?? "AI").font(.caption).foregroundStyle(paint.ink.color.opacity(0.6)) }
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
        default: Text("笑了一下").font(.footnote).foregroundStyle(paint.theirInk.color.opacity(0.55))
        }
    }

    /// 一张文件卡：卡片、面板用的就是这个底
    private var card: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(paint.ink.color.opacity(0.1)).frame(width: 36, height: 36)
                .overlay { Image(systemName: "doc").foregroundStyle(paint.ink.color.opacity(0.7)) }
            VStack(alignment: .leading, spacing: 2) {
                Text("歌单.pdf").foregroundStyle(paint.ink.color)
                Text("PDF · 26 KB").font(.caption).foregroundStyle(paint.ink.color.opacity(0.6))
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
                if Look.sendIcons.contains(icon) { Image(systemName: icon).font(.footnote.weight(.bold)) } else { Text(icon).font(.footnote) }
            }
            .foregroundStyle(solid ? (paint.accent.contrast(.white) > paint.accent.contrast(.black) ? Color.white : Color.black) : paint.accent.color)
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
    @State private var resetting = false      // 恢复默认外观：先问一声
    @State private var sharing: Works.Shared?
    @State private var packing: Look?      // 正要分享哪一套：先填名称、作者
    @State private var packName = ""
    @State private var packed: URL?        // 打好的包：等填名称那页收下去再分享
    @AppStorage("theme.author") private var author = ""      // 作者填过一次就记着
    @State private var taking = false
    @State private var note: String?
    @State private var wish = ""            // 一句话描述想要的主题
    @State private var designing = false
    @State private var wishNote: String?
    @State private var designed: Home.Incoming?      // 生成出来的：先摆出来看，点「使用」才换
    @State private var renaming: String?      // 要改名的那个主题
    @State private var newName = ""
    @State private var undo: (now: Look, words: String, id: UUID)?      // 刚换的主题：几秒内能撤销。now 是换上以后的样子，之后又改过别的就不给撤了

    /// 材质只有四种（卡片、面板用的）
    static let materials: [(key: String, name: String)] = [("native", "默认"), ("liquid", "玻璃"), ("paper", "纸张"), ("raised", "浮雕"), ("neon", "霓虹")]

    private var plain: Look { var l = home.look.reset(); l.name = "默认"; return l }

    /// 照那一句话生成一套：出来先摆着看
    private func design() {
        let w = wish.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty, !designing else { return }
        designing = true
        wishNote = nil
        Task {
            let r = await home.designLook(String(w.prefix(200)))
            designing = false
            switch r {
            case .success(let l): designed = Home.Incoming(look: l, author: nil, files: [])
            case .failure(let t): wishNote = t.words
            }
        }
    }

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
            Text(l.name ?? "").font(.caption).lineLimit(1).foregroundStyle(on ? .primary : .secondary)
        }
        .frame(width: 76)
        .contentShape(.rect)
    }

    private func chip(_ l: Look, dark: Bool, on: Bool, pick: @escaping () -> Void) -> some View {
        Button(action: pick) { chipFace(l, dark: dark, on: on) }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(l.name ?? "主题").accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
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
                        Button("分享", systemImage: "square.and.arrow.up") { packName = l.name ?? ""; packing = l }
                        Button("删除", systemImage: "trash", role: .destructive) { if let n = l.name { home.dropTheme(n) } }
                    } label: {
                        chipFace(l, dark: paint.dark, on: look.name == l.name)
                    } primaryAction: { apply(l) }
                    .menuStyle(.button).buttonStyle(.plain).menuOrder(.fixed)
                    .accessibilityLabel(l.name ?? "主题").accessibilityIdentifier("主题." + (l.name ?? ""))
                }
                Button { home.newTheme() } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "plus").font(.title3).foregroundStyle(.secondary)
                            .frame(width: 76, height: 100)
                            .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4])) }
                        Text("新建").font(.caption).foregroundStyle(.secondary)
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
        if home.thing(look.scene) != nil { return "动态背景" }      // 它盖在最上面
        if look.photo != nil { return "照片" }
        switch look.mesh ?? Tweak.groundKind((look.background ?? []).compactMap { RGB($0) }) {
        case "solid": return "纯色"
        case "gradient", "still", "flow": return "渐变"
        default: return "默认"
        }
    }

    /// 壁纸和字号那一栏
    private var basics: some View {
        let look = home.look
        return Section {
            link("壁纸", wallpaper, id: "壁纸") {
                Tweak(sections: [.ground]).navigationTitle("壁纸").navigationBarTitleDisplayMode(.inline).modifier(WithPreview())
            }
            LabeledContent("字号") {
                Slider(value: Binding<Double> { Double(look.sizeStep) } set: { v in
                    let n = Int(v.rounded())
                    home.tweak(animated: false) { $0.text_size = n == 0 ? nil : n }
                }, in: -2...4, step: 1) { Text("字号") } minimumValueLabel: { Text("A").font(.footnote) } maximumValueLabel: { Text("A").font(.title3) }
            }
        }
    }

    /// 精调、贴纸那一栏
    private var deeper: some View {
        let n = (home.look.stickers ?? []).count
        return Section {
            link("精调", "", id: "精调") { FinePage() }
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
        } footer: { if let note { Text(note) } }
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
            Section("主题") { themeRow }
            Section {
                HStack(spacing: 12) {      // 一句话生成
                    TextField("描述想要的主题", text: $wish, prompt: Text("描述想要的主题，例如：赛博风、粉紫色").foregroundStyle(paint.ink.color.opacity(0.45)), axis: .vertical)
                        .lineLimit(1...3)
                        .submitLabel(.go)
                        .onSubmit(design)
                        .disabled(designing)
                        .accessibilityIdentifier("主题.描述")
                    if designing {
                        ProgressView().accessibilityLabel("正在生成")
                    } else {
                        Button("生成", action: design)
                            .disabled(wish.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .accessibilityIdentifier("主题.生成")
                    }
                }
            } footer: { if let wishNote { Text(wishNote) } }
            basics
            deeper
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
        } message: { Text("颜色、字体、气泡、每一页的背景和贴纸都会回到默认。恢复后几秒内可以撤销。") }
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
        .sheet(item: $designed) { item in
            IncomingTheme(item: item, taken: Home.Taken(), close: { designed = nil }, title: "生成的主题", taking: { wish = "" })
                .modifier(Follow())
        }
        .fileImporter(isPresented: $taking, allowedContentTypes: [.json, .data]) { r in
            if case .success(let u) = r { note = home.showIncoming(u) ? nil : "这个文件不是 Yowo 的主题。" }      // 先摆出来看一眼，点「使用」才换上
        }
        .sheet(isPresented: Binding { packing != nil } set: { if !$0 { packing = nil } }, onDismiss: {
            if let u = packed { packed = nil; Share.present(u) }      // 这一页收干净了再弹分享面板
        }) {
            NavigationStack {
                Form {
                    LabeledContent("名称") { TextField("我的主题", text: $packName).multilineTextAlignment(.trailing) }
                    LabeledContent("作者") { TextField("选填", text: $author).multilineTextAlignment(.trailing) }
                }
                .navigationTitle("分享主题").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { packing = nil } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("分享") {
                            packed = packing.flatMap { home.packLook($0, name: packName, author: author) }
                            if packed == nil { note = "这套主题里的图片太大，无法分享。" }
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
            case .bubble: [.mine, .theirs]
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
                        ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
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
        .askDelete($binning, title: { "删除「\($0.name)」？" }, message: { _ in DeleteNote.app }) { home.bin($0) }
        .sheet(item: $peek) { ThingPreview(thing: $0).modifier(Follow()) }
    }
}
