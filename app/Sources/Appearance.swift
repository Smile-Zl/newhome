import SwiftUI
import UniformTypeIdentifiers

/// 配好的整套主题。素净的路子：底色几乎不带颜色（近白、近黑），「你的气泡」跟底色差一个色相才浮得出来，
/// 最浓的那一点颜色只给按钮和链接。纯色，不用渐变。每套浅色、深色各一份
nonisolated struct ThemeSet: Identifiable, Sendable {
    let name: String
    let light: [String]      // 底色、你的气泡、按钮和链接
    let dark: [String]
    var id: String { name }

    func look(dark d: Bool) -> Look {
        let c = d ? dark : light
        var l = Look()
        l.name = name
        l.background = [c[0]]
        l.my_bubble = c[1]
        l.accent = c[2]
        return l
    }

    /// 这套样子是不是哪套配好的主题原样（颜色没动过）。浅深哪一份都算
    static func of(_ l: Look) -> ThemeSet? {
        guard let p = all.first(where: { $0.name == l.name }) else { return nil }
        return [false, true].contains { d in
            let v = p.look(dark: d)
            return l.background == v.background && l.my_bubble == v.my_bubble && l.accent == v.accent
        } ? p : nil
    }

    static let all: [ThemeSet] = [
        ThemeSet(name: "素笺", light: ["#F7F7F5", "#DDE3EA", "#314C67"], dark: ["#15171A", "#323C48", "#ACC8E6"]),
        ThemeSet(name: "晨雾", light: ["#F8F7F4", "#DCE9DF", "#3D6050"], dark: ["#171821", "#30483E", "#A7D4BE"]),
        ThemeSet(name: "海岸", light: ["#F6F8F8", "#EFE1CB", "#245C70"], dark: ["#10191D", "#493B2B", "#A0D6E8"]),
        ThemeSet(name: "柿灯", light: ["#FAF7F3", "#F1D9D5", "#814037"], dark: ["#1C1816", "#4D343A", "#F0AEA6"]),
        ThemeSet(name: "苔径", light: ["#F6F7F3", "#DDE5E9", "#4E6036"], dark: ["#171A16", "#303F4C", "#C1D89C"]),
        ThemeSet(name: "蓝调", light: ["#F6F7FA", "#E7DDF0", "#414E85"], dark: ["#131620", "#3D334D", "#B4C2F8"]),
    ]
}

extension Home {
    /// 现在该用深色那份吗：外观模式选了深色，或者跟随系统而系统是深色
    static var wantsDark: Bool {
        let mode = UserDefaults.standard.string(forKey: "appearance.mode") ?? "system"
        if mode != "system" { return mode == "dark" }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return scene?.screen.traitCollection.userInterfaceStyle == .dark
    }

    /// 配好的主题跟着明暗走：穿着的是配好的主题原样，明暗对不上了，就换成另一份
    func syncTheme() {
        guard !tweaking, let p = ThemeSet.of(look) else { return }
        let want = p.look(dark: Home.wantsDark)
        guard look.background != want.background else { return }
        var l = look
        (l.background, l.my_bubble, l.accent) = (want.background, want.my_bubble, want.accent)
        wear(l)
    }
}

/// 外观页顶上固定的那一小块预览。只画几样东西，改什么都立刻看得到，也不卡
/// （以前拿一整页样例聊天当预览，卡）。kind 是精调里正在调哪一类：只画那一类的东西
struct LookPreview: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    var kind: FinePage.Kind? = nil
    @State private var photo: (name: String, image: UIImage)?      // 背景照片解一次留着：拖滑杆的时候不重解

    init(kind: FinePage.Kind? = nil) { self.kind = kind }

    var body: some View {
        let look = home.look
        VStack(alignment: .leading, spacing: 12) {
            switch kind {
            case .panel:
                card
                bar(look)
            case .layout:
                Text("19:28").font(.caption2).foregroundStyle(paint.ink.color.opacity(0.5)).frame(maxWidth: .infinity)
                    .opacity(paint.time == "none" ? 0 : 1)
                mine(look)
                theirs(look, named: true)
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
        .background { ground(look) }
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
                Circle().fill(paint.soft.color).frame(width: 26, height: 26)
                    .overlay { Text("A").font(.caption.weight(.semibold)).foregroundStyle(paint.ink.color.opacity(0.7)) }
            }
            VStack(alignment: .leading, spacing: 3) {
                if named, paint.names { Text("AI").font(.caption).foregroundStyle(paint.ink.color.opacity(0.6)) }
                Text("好，给你挑了两首。")
                    .foregroundStyle(paint.theirInk.color)
                    .padding(.horizontal, paint.theirs == nil ? 0 : paint.pad).padding(.vertical, paint.theirs == nil ? 0 : paint.pad * 0.6)
                    .background {
                        if let t = paint.theirs {
                            BubbleFill(color: t.color, ink: paint.theirInk.color, pattern: look.ai_pattern, corner: paint.corner, style: paint.bubbleStyle, alpha: paint.alpha)
                        }
                    }
            }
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
        .background { barBack }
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
    @State private var taking = false
    @State private var note: String?
    @State private var naming = false         // 存为主题：起个名字
    @State private var newName = ""
    @State private var undo: (now: Look, words: String, id: UUID)?      // 刚换的主题：几秒内能撤销。now 是换上以后的样子，之后又改过别的就不给撤了

    /// 材质只有四种（卡片、面板用的）
    static let materials: [(key: String, name: String)] = [("native", "默认"), ("liquid", "玻璃"), ("paper", "纸张"), ("raised", "浮雕")]

    /// 自己存过的主题：起了名字的，每个名字留最近一次（配好的那几套不算）
    private var saved: [Look] {
        var seen = Set(ThemeSet.all.map(\.name) + ["默认"])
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

    /// 一张主题小卡：底色、一条气泡、两行字、一个按钮色的点
    private func chip(_ l: Look, dark: Bool, on: Bool, pick: @escaping () -> Void) -> some View {
        let p = Paint(l, dark: dark)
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

    /// 主题那一排：默认、配好的六套、自己存的
    private var themeRow: some View {
        let look = home.look, dark = Home.wantsDark
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                chip(plain, dark: paint.dark, on: look == look.reset()) { apply(look.reset(), keep: false) }
                ForEach(ThemeSet.all) { p in
                    let l = p.look(dark: dark)
                    chip(l, dark: dark, on: look.name == p.name) { apply(l) }
                }
                ForEach(saved, id: \.name) { l in
                    chip(l, dark: paint.dark, on: look.name == l.name) { apply(l) }
                        .contextMenu { Button("分享", systemImage: "square.and.arrow.up") { sharing = home.packLook(l).map(Works.Shared.init) } }
                }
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
        if look.photo != nil { return "照片" }
        if home.thing(look.scene) != nil { return "动态背景" }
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
                Slider(value: Binding<Double> { Double(look.text_size ?? 0) } set: { v in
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
                .disabled((look.background != nil || look.photo != nil) && ThemeSet.of(look) == nil)      // 自己配了底色、放了照片的：明暗由它定
                .onChange(of: mode) { home.syncTheme() }
            }
            Section("主题") { themeRow }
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
                if ThemeSet.all.contains(where: { $0.name == n }) || n == "默认" { n += " 2" }      // 跟配好的那几套重名：存上了却不显示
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
