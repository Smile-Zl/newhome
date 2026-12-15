import SwiftUI
import PhotosUI
import UserNotifications

@main struct NewhomeApp: App {
    @UIApplicationDelegateAdaptor(Spin.self) private var spin
    @State private var home: Home
    /// 打开就是「家」；聊天、对话列表从家里进去（UI 测试照老样子从聊天开始）
    @State private var path: [Route] = ProcessInfo.processInfo.arguments.contains("-chatFirst") ? [.past, .chat] : []
    @Environment(\.scenePhase) private var phase
    /// 导航方式：底部三个标签（首页、对话、作品，默认）或主屏幕。设置 → 外观 里换
    @AppStorage("layout.tabs") private var tabs = true
    @State private var tab = 0
    @State private var stacks: [[Route]] = [[], [], []]      // 标签版：三个标签各自的页面栈
    @State private var scrub: Int?      // 标签版：手按在底下那一排上，停在哪个标签
    @State private var pull: CGFloat = 0      // 标签版：手在底下那一排上滑出去多远
    @State private var keyboard = false  // 键盘开着：底下那一排先让开（不然输入框要排在它上面，挤掉一截）
    /// 标签版：聊天是推进当前标签里的一页（系统的返回按钮、左滑返回都有）
    private var chatting: Bool {
        get { useTabs && stacks.indices.contains(tab) && stacks[tab].last == .chat }
        nonmutating set {
            if newValue {
                if stacks.indices.contains(tab), stacks[tab].last != .chat { stacks[tab].append(.chat) }
            } else {
                for i in stacks.indices where stacks[i].contains(.chat) { stacks[i].removeAll { $0 == .chat } }
            }
        }
    }
    @State private var then: (() -> Void)?   // 等开着的页收下去再做的（系统说收好了才做，不靠固定等多久）
    @State private var waitChat = false       // 要等的是聊天那一页退回去（它退完没有回话，靠下面的计时）
    @State private var hop = 0                // 第几次跳转：兜底的计时只管自己那次
    private var useTabs: Bool {      // UI 测试用参数指定，不看存着的选择
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-tabs") { return true }
        if args.contains("-chatFirst") || args.contains("-desk") { return false }
        return tabs
    }

    /// 开着的页收下去以后再做 f：系统说收好了（onDismiss）就做；什么都没开着就马上做；万一没等到，过一会儿也做
    private func afterClose(chat: Bool, busy: Bool, _ f: @escaping () -> Void) {
        hop += 1
        let mine = hop
        guard busy else { then = nil; f(); return }
        then = f
        waitChat = chat
        Task { try? await Task.sleep(for: .seconds(chat ? 0.6 : 1.5)); if hop == mine { fire() } }
    }

    private func fire() {
        guard let t = then else { return }
        then = nil
        waitChat = false
        t()
    }

    init() {
        Backup.applyAtLaunch()      // 有等着换上的备份，先换，再读
        if Brief.on { Brief.on = false; Task { await Brief.schedule() } }      // 早间简报不做了：以前开过的，那条每天的通知撤掉
        let h = Home()
        Home.shared = h
        UNUserNotificationCenter.current().delegate = Bell.shared      // 点通知回到那段对话
        Notify.registerActions()      // 提醒上的「晚点再提醒」「完成」
        Scout.register()      // 跟进的事到点前在后台先查好
        Wrist.shared.start()      // 手表上的新家：说的话、要的东西从这里接
        _home = State(initialValue: h)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if useTabs { tabbed } else {
                    NavigationStack(path: $path) {
                        Desk(chat: { path = [.chat] }, past: { path = [.past] }, addApp: { path = [.works] })
                            .navigationDestination(for: Route.self) { r in
                                switch r {
                                case .chat: Talk()
                                case .past: Past { path = [.past, .chat] }
                                case .folder(let f): Past(folder: f) { path.append(.chat) }      // 从文件夹点进去的：返回还回到这个文件夹
                                case .works: Works()
                                }
                            }
                    }
                }
            }
            .sheet(isPresented: Binding { home.switching } set: { home.switching = $0 }, onDismiss: { if !waitChat { fire() } }) { Switches().modifier(Follow()).modifier(Frosted()) }
            .sheet(isPresented: Binding { home.recalling } set: { home.recalling = $0 }, onDismiss: { if !waitChat { fire() } }) { Notes().modifier(Follow()) }
            .fullScreenCover(item: Binding { home.playing } set: { home.playing = $0 }, onDismiss: { if !waitChat { fire() } }) { Play(thing: $0) }
            .modifier(Skin())
            .modifier(ZoomSpace())
            .modifier(CloudOffer())
            .modifier(LiveWatch())
            .environment(home)
            .task {      // 测试截图用：这一次打开里换成霓虹、开流动（不存，下次打开还是原来的）
                guard CommandLine.arguments.contains("-neonDemo") else { return }
                var l = home.look
                l.surface = "neon"
                l.neon_flow = true
                var pushed = false
                home.setLook(l, pushed: &pushed)
            }
            .onChange(of: home.goChat) {
                guard useTabs else { home.playing = nil; if path.last != .chat { path = [.chat] }; return }
                guard !chatting else { home.playing = nil; home.switching = false; home.recalling = false; return }      // 聊天已经开着：把上面盖着的收起就行
                // 先把开着的设置、记忆、作品收起来，等它们退下去再盖上聊天
                let busy = home.switching || home.recalling || home.playing != nil
                home.switching = false; home.recalling = false; home.playing = nil
                afterClose(chat: false, busy: busy) { chatting = true }
            }
            .onChange(of: home.pageAsk) {
                let page = home.pageWanted, tweak = home.tweakWanted      // 这一刻就记下是去改外观还是去摆贴纸：等的时候来了下一个请求也不会串
                home.tweakWanted = false
                let toChat = page == "chat"      // 去聊天页：开着的聊天不用先收
                let wasChat = chatting && !toChat
                let open = home.switching || home.recalling || home.playing != nil || wasChat
                home.switching = false; home.recalling = false; home.playing = nil
                if wasChat { chatting = false }
                afterClose(chat: wasChat, busy: open) { Task {      // 等收起来再去那一页
                    switch page {
                    case "chat": if useTabs { chatting = true } else if path.last != .chat { path = [.chat] }
                    case "home": if useTabs { tab = 0; stacks[0] = [] } else { path = [] }
                    case "past": if useTabs { tab = 1; stacks[1] = [] } else { path = [.past] }      // 停在文件夹里的：退回列表
                    case "works": if useTabs { tab = 2; stacks[2] = [] } else { path = [.works] }
                    case "notes": home.recalling = true
                    case "settings": home.switching = true
                    default: break
                    }
                    try? await Task.sleep(for: .milliseconds(450))
                    if useTabs, let want = ["home": 0, "past": 1, "works": 2][page], tab != want || chatting { return }      // 等的这一会儿自己切去了别处：不追着进装饰
                    if tweak { home.startTweak(on: page) } else { home.startDecor(page) }
                } }
            }
            .onOpenURL { home.open($0) }      // 点桌面小组件
            .onReceive(NotificationCenter.default.publisher(for: ControlInbox.note)) { _ in home.takeControl() }      // 点控制中心的按钮
            .task { home.takeControl() }      // App 是被控制中心叫起来的：一醒就照着走
            .onChange(of: phase) {
                if phase == .background { home.flush(); home.helperUnload(); home.cloudAuto(); home.publishGlance(force: true) }
                if phase == .active { home.freshenModels(); Task { await home.missedCalls() } }
                home.keepScouting(phase == .active)      // 开着的时候每分钟看一眼快到点的跟进
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in home.helperUnload() }
        }
    }
}

enum Route: Hashable { case chat, past, works, folder(Past.Folder) }

extension NewhomeApp {
    /// 标签版：首页、对话、作品三页；点开一段对话，推进当前标签里（底下那一排收起）。
    /// 底下那一排是自己画的（TabStrip）：系统的那条藏起来——它不让融进背景，也不能按住滑着换
    private var tabbed: some View {
        TabView(selection: $tab) {
            Tab("首页", systemImage: "house", value: 0) {
                NavigationStack(path: $stacks[0]) {
                    Desk(chat: { chatting = true }, past: { tab = 1 }, tabbed: true, addApp: { tab = 2 })
                        .navigationDestination(for: Route.self) { tabPage($0) }
                        .toolbarVisibility(.hidden, for: .tabBar)
                        .safeAreaInset(edge: .bottom, spacing: 0) { bar }      // 挂在页面本身上：页面里自己的底栏（首页输入框）会排在它上面
                }
            }
            Tab("对话", systemImage: "bubble.left.and.bubble.right", value: 1) {
                NavigationStack(path: $stacks[1]) {
                    Past(tabbed: true) { chatting = true }
                        .navigationDestination(for: Route.self) { tabPage($0) }
                        .toolbarVisibility(.hidden, for: .tabBar)
                        .safeAreaInset(edge: .bottom, spacing: 0) { bar }      // 挂在页面本身上：页面里自己的底栏（首页输入框）会排在它上面
                }
            }
            Tab("作品", systemImage: "square.grid.2x2", value: 2) {
                NavigationStack(path: $stacks[2]) {
                    Works(tabbed: true)
                        .navigationDestination(for: Route.self) { tabPage($0) }
                        .toolbarVisibility(.hidden, for: .tabBar)
                        .safeAreaInset(edge: .bottom, spacing: 0) { bar }      // 挂在页面本身上：页面里自己的底栏（首页输入框）会排在它上面
                }
            }
        }
        .environment(\.tabPull, strip ? pull : 0)
        .overlay { if let h = scrub, strip { TabGhost(tab: tab, hover: h, pull: pull).passThrough().transition(.opacity) } }
        .onChange(of: strip) { _, on in if !on { scrub = nil; pull = 0 } }
        .task {      // 测试截图用：停在「按着从首页往右滑了一大半、到了对话上」的样子（手势进行中截不到图）
            guard CommandLine.arguments.contains("-scrubDemo") else { return }
            try? await Task.sleep(for: .seconds(1))
            scrub = 1; pull = 0.7
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboard = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboard = false }
    }

    /// 底下那一排：挂在三个标签的第一页本身上（挂在 TabView 或导航外面，里面的页面不知道底下多了一排，首页的输入框会跟它叠在一起）
    @ViewBuilder private var bar: some View {
        if strip { TabStrip(tab: $tab, hover: $scrub, pull: $pull) }
    }

    /// 底下那一排要不要摆：聊天推出来、摆贴纸、点着改外观、键盘开着的时候收起
    private var strip: Bool { !chatting && home.decorating == nil && !(home.tweaking && home.tweakOn != nil) && !keyboard }


    /// 标签版里能推进去的页
    @ViewBuilder private func tabPage(_ r: Route) -> some View {
        switch r {
        case .chat: Talk().toolbarVisibility(.hidden, for: .tabBar)
        case .folder(let f): Past(tabbed: true, folder: f) { chatting = true }.toolbarVisibility(.hidden, for: .tabBar)
        case .past, .works: EmptyView()      // 标签版里这两页是标签，不推
        }
    }
}

/// 新手机第一次打开：iCloud 里有备份就问一声要不要换上（说过「暂不」的那份不再问）
private struct CloudOffer: ViewModifier {
    @Environment(Home.self) private var home
    @State private var found: URL?
    @State private var said: String?
    @State private var busy = false

    func body(content: Content) -> some View {
        content
            .task {
                // 新手机上 iCloud 的目录可能晚一会儿才同步下来：前半分钟每 5 秒看一次
                for _ in 0..<6 {
                    if let f = await home.cloudFound() {
                        // 只在新装、还什么都没有的时候问；用着的时候不弹（设置 → 备份 里看得到、能恢复）
                        if home.entries.isEmpty, home.minds.isEmpty, home.things.isEmpty, home.hold.all().isEmpty, UserDefaults.standard.string(forKey: "cloudOffered") != f.lastPathComponent { found = f }
                        return
                    }
                    guard home.entries.isEmpty else { return }
                    try? await Task.sleep(for: .seconds(5))
                    if Task.isCancelled { return }
                }
            }
            .alert("发现 iCloud 中的备份", isPresented: Binding { found != nil && !busy } set: { if !$0 { found = nil } }) {
                Button("恢复备份") {
                    guard let f = found else { return }
                    busy = true
                    Task { said = await home.cloudRestore(f); busy = false; found = nil }
                }
                Button("暂不恢复", role: .cancel) { UserDefaults.standard.set(found?.lastPathComponent, forKey: "cloudOffered"); found = nil }
            } message: {
                Text((found.flatMap(Cloud.when).map { "备份时间：" + $0.formatted(date: .abbreviated, time: .shortened) + "。" } ?? "") + "恢复后，聊天、记忆、作品和设置会换成这份备份。")
            }
            .alert("iCloud 备份", isPresented: Binding { said != nil } set: { if !$0 { said = nil } }) { Button("确定") {} } message: { Text(said ?? "") }
    }
}

struct Past: View {
    @Environment(Home.self) private var home
    @State private var find = ""
    @State private var lines: [Finder.Hit] = []      // 搜到的原话（各段对话里的）
    @State private var grouping = false
    @State private var dropping: Entry?      // 要删的那段：先问一声
    @State private var renaming: Entry?      // 要改名的那段
    @State private var newName = ""
    var tabbed = false
    var folder: Folder? = nil      // 点进某个 AI（或群聊）那一栏：只列它的
    @State private var pick: Folder?      // 顶上那排头像点了谁：只看它的（不点是全部）
    let enter: () -> Void

    /// 现在只看谁的：点进来的那一栏，或者顶上点的那个圈（它要是没了——AI 断开了、群聊删光了——就回到全部）
    private var scope: Folder? {
        if let folder { return folder }
        guard split, let pick else { return nil }
        switch pick {
        case .ai(let id): return home.minds.contains { $0.id == id } ? pick : nil
        case .groups, .loose: return home.entries.contains { inFolder($0, pick) } ? pick : nil
        }
    }

    /// 对话按谁分：每个 AI 一个文件夹，群聊一个，找不到是谁的放「其他」
    enum Folder: Hashable { case ai(String), groups, loose }

    private func inFolder(_ e: Entry, _ f: Folder) -> Bool {
        switch f {
        case .ai(let id): e.group == nil && e.who == id
        case .groups: e.group != nil
        case .loose: e.group == nil && !home.minds.contains { $0.id == e.who }
        }
    }

    private var pool: [Entry] { (find.isEmpty ? scope : folder).map { f in home.entries.filter { inFolder($0, f) } } ?? home.entries }      // 搜索时不管顶上点了谁，都在全部里找
    private var shown: [Entry] { find.isEmpty ? pool : pool.filter { $0.title.localizedCaseInsensitiveContains(find) } }

    var body: some View {
        List {
          Group {
            if split {
                // 顶上一排头像：全部、每个 AI、群聊。点谁，下面就只列它的对话（不跳页）
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 10) {
                            chip(nil, name: "全部") { symbol("bubble.left.and.bubble.right") }
                            ForEach(home.minds) { m in chip(.ai(m.id), name: m.name) { Avatar(mind: m, side: 40) } }
                            if home.entries.contains(where: { inFolder($0, .groups) }) { chip(.groups, name: "群聊") { symbol("person.2") } }
                            if home.entries.contains(where: { inFolder($0, .loose) }) { chip(.loose, name: "其他") { symbol("tray") } }
                        }
                        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 8)
                    }
                    .listRowInsets(.init()).listRowBackground(Color.clear).listRowSeparator(.hidden)
                }
            }
            if !shown.isEmpty { Section { ForEach(shown) { row($0) } } }
            // 一个搜索框：对话名字和聊过的原话一起找
            if !find.isEmpty, !lines.isEmpty {
                Section("消息") {
                    ForEach(lines.prefix(40)) { h in
                        Button { home.jump(chat: h.chat, line: h.line) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(Finder.mark(h.text, find)).font(.ui(.subheadline)).lineLimit(3)
                                HStack {
                                    Text(h.title).lineLimit(1)
                                    Spacer()
                                    if let at = h.at { Text(at.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: "zh_CN")))) }
                                }
                                .font(.ui(.caption)).foregroundStyle(.secondary)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
          }
          .listRowBackground(Color.clear)      // 对话一行行直接铺在页面上，不垫底：换了材质也不变成一整块板子压着
        }
        .listStyle(.plain)
        .task(id: "\(find)|\(home.entries.count)") {
            lines = []
            let w = find.trimmingCharacters(in: .whitespaces)
            guard !w.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(250))      // 停一下再搜，打字时不一直扫
            if Task.isCancelled { return }
            let got = await home.findLines(w)
            if !Task.isCancelled { lines = got }
        }
        .modifier(TabSlide())      // 按着底下那一排滑：列表跟着淡出去（底不动）
        .decorated("past")
        .modifier(TweakHost(page: folder == nil ? "past" : nil))
        .modifier(DecorIf(page: folder == nil ? "past" : nil))
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)      // 大标题滑回来时会压着第一行跳一下
        .modifier(SearchIf(on: !pool.isEmpty, text: $find))      // 平常收着，列表往下拉才出来；一条对话都没有时不摆
        .overlay {
            if pool.isEmpty { ContentUnavailableView("暂无对话", systemImage: "bubble.left.and.bubble.right", description: Text("轻点右上角的「新建对话」开始。")) }
            else if !find.isEmpty, shown.isEmpty, lines.isEmpty { ContentUnavailableView.search(text: find) }
        }
        .toolbar {
            if tabbed, folder == nil { ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) } }      // 底下的标签已经写着「对话」，顶上不再写一遍
            ToolbarItemGroup(placement: .topBarTrailing) {
                if folder == nil {      // 右上角只留「新建」，记忆和设置收进「更多」
                    Menu {
                        Button("记忆", systemImage: "bookmark") { home.recalling = true }
                        Button("设置", systemImage: "gearshape") { home.switching = true }
                    } label: { Label("更多", systemImage: "ellipsis") }
                }
                if case .ai(let id) = scope, let m = home.minds.first(where: { $0.id == id }) {      // 正看着某个 AI 的对话：直接跟它新建
                    Button("新建对话", systemImage: "square.and.pencil") { home.use(m, m.model); home.fresh(); enter() }
                } else if scope == .groups {
                    Button("新建群聊", systemImage: "square.and.pencil") { grouping = true }
                } else if home.minds.count > 1 {
                    Menu {
                        ForEach(home.minds) { m in Button("新建与 \(m.name) 的对话") { home.use(m, m.model); home.fresh(); enter() } }
                        Button("新建群聊", systemImage: "person.2") { grouping = true }
                    } label: { Label("新建对话", systemImage: "square.and.pencil") }
                } else {
                    Button("新建对话", systemImage: "square.and.pencil") { home.fresh(); enter() }
                }
            }
        }
        .sheet(isPresented: $grouping) { NewGroup { g in home.open(g); enter() }.modifier(Follow()) }
        .askDelete($dropping, title: { "删除「\($0.title)」？" }, message: { _ in DeleteNote.chat }) { home.drop($0.id) }
        .alert("重命名", isPresented: Binding { renaming != nil } set: { if !$0 { renaming = nil } }) {
            TextField("名称", text: $newName)
            Button("取消", role: .cancel) { renaming = nil }
            Button("保存") {
                if let e = renaming { home.rename(e.id, to: newName) }
                renaming = nil
            }
            .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    /// 两家以上，或者有群聊：顶上出一排头像，按 AI 筛（搜索时不出）
    private var split: Bool { find.isEmpty && folder == nil && (home.minds.count > 1 || home.entries.contains { $0.group != nil }) }

    private var title: String {
        switch folder {
        case .ai(let id): home.minds.first { $0.id == id }?.name ?? "对话"
        case .groups: "群聊"
        case .loose: "其他"
        case nil: "对话"
        }
    }

    /// 顶上的一个圈：头像、名字；选中的外面多一圈
    private func chip<Icon: View>(_ f: Folder?, name: String, @ViewBuilder icon: () -> Icon) -> some View {
        let on = scope == f
        return Button { withAnimation(Motion.pick(Motion.layout)) { pick = f } } label: {
            VStack(spacing: 6) {
                icon()
                    .padding(3)
                    .overlay { Circle().strokeBorder(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), lineWidth: 1.5) }
                Text(name).font(.ui(.caption2)).foregroundStyle(on ? .primary : .secondary).lineLimit(1).frame(width: 56)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("folder." + name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.ui(.callout)).foregroundStyle(.primary)
            .frame(width: 40, height: 40).background(.fill.tertiary, in: .circle)
    }

    /// 一段对话：像「信息」那样，左边头像，名字和时间一行，下面一行最后说的话
    /// 列表里那两行预览：Markdown 的记号（**、#、`、> 这些）不显示，几行并成一行
    nonisolated static func plain(_ s: String) -> String {
        let t = s.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "").replacingOccurrences(of: "`", with: "")
        return t.split(whereSeparator: \.isNewline).map { line -> String in
            var l = line.drop { $0 == " " }
            while let c = l.first, c == "#" || c == ">" { l = l.dropFirst() }
            if l.hasPrefix("- ") || l.hasPrefix("* ") { l = l.dropFirst(2) }
            return l.trimmingCharacters(in: .whitespaces)
        }
        .filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func row(_ e: Entry) -> some View {
        Button { home.open(e.id); enter() } label: {
            HStack(alignment: .center, spacing: 12) {
                face(e)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(e.title).font(.ui(.body).weight(.semibold)).lineLimit(1)
                        Spacer(minLength: 8)
                        when(e.date)
                    }
                    if let last = e.last.map(Past.plain), !last.isEmpty {
                        Text(last).font(.ui(.subheadline)).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            }
            .padding(.vertical, 5).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .modifier(Tappable(bit: .surface, page: "past", corner: 10))
        .listRowBackground(Color.clear)
        .contextMenu {
            Button("重命名", systemImage: "pencil") { newName = e.title; renaming = e }
            Button("删除", systemImage: "trash", role: .destructive) { dropping = e }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("删除", systemImage: "trash", role: .destructive) { dropping = e }
            Button("重命名", systemImage: "pencil") { newName = e.title; renaming = e }
        }
    }

    /// 时间：一分钟以内写「刚刚」，不写「16 秒钟前」；过了一分钟自己变
    private func when(_ d: Date) -> some View {
        TimelineView(.everyMinute) { ctx in
            if ctx.date.timeIntervalSince(d) < 60 { Text("刚刚") } else { Text(d, format: .relative(presentation: .named)) }
        }
        .font(.ui(.footnote)).foregroundStyle(.secondary)
    }

    /// 头像：单聊是那个 AI；群聊是前两位叠在一起
    @ViewBuilder private func face(_ e: Entry) -> some View {
        if let g = e.group {
            let ms = g.compactMap { id in home.minds.first { $0.id == id } }.prefix(2)
            ZStack(alignment: .bottomTrailing) {
                if let a = ms.first { Avatar(mind: a, side: 28).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading) }
                if ms.count > 1 { Avatar(mind: ms[ms.startIndex + 1], side: 28).overlay { Circle().strokeBorder(Color(.systemBackground), lineWidth: 2) } }
            }
            .frame(width: 40, height: 40)
            .accessibilityHidden(true)
        } else if let m = home.minds.first(where: { $0.id == e.who }) {
            Avatar(mind: m, side: 40).accessibilityHidden(true)
        } else {
            Image(systemName: "bubble.left").font(.ui(.title3)).foregroundStyle(.secondary)
                .frame(width: 46, height: 46).background(.fill.tertiary, in: .circle)
                .accessibilityHidden(true)
        }
    }
}

/// 工具：一个总开关，底下读取、写入两个。细的跟 AI 说一句就行
struct Grips: View {
    @Environment(Home.self) private var home
    @AppStorage("hass.url") private var hass = ""
    @AppStorage("search.kind") private var seek = "none"
    @AppStorage("engines") private var engines = false
    let part: Part

    private var reads: [Grip] { Part.make.grips.filter(\.reads) }
    private var writes: [Grip] { Part.make.grips.filter { !$0.reads } }

    /// 一组里有开有关：「部分开启：已关闭 某某、某某」；全开、全关回 nil
    private func partly(_ gs: [Grip], look: Bool = false) -> String? {
        var shut = gs.filter { home.gripsOff.contains($0) }.map(\.title)
        if look, home.off.contains(.look) { shut.append("调整外观") }
        let total = gs.count + (look ? 1 : 0)
        guard !shut.isEmpty, shut.count < total else { return nil }
        return "部分开启：已关闭" + shut.joined(separator: "、")
    }

    var body: some View {
        List {
          Group {
            Section {
                Toggle("允许 AI 使用工具", isOn: Binding { !home.off.contains(Part.make) } set: { home.flip(Part.make, $0) })
            } footer: { Text("关闭后 AI 只聊天：不联网、不做应用和文件、不动日历和设备。记忆不受影响。") }
            Section {
                Toggle(isOn: Binding { reads.allSatisfy { !home.gripsOff.contains($0) } } set: { v in reads.forEach { home.flip($0, v) } }) {
                    Text("读取")
                    if let note = partly(reads) { Text(note) }      // 部分开着：说清楚关了哪几样，不显示成「关」就完了
                }
                Toggle(isOn: Binding { writes.allSatisfy { !home.gripsOff.contains($0) } && !home.off.contains(.look) } set: { v in writes.forEach { home.flip($0, v) }; home.flip(.look, v) }) {
                    Text("写入")
                    if let note = partly(writes, look: true) { Text(note) }
                }
                DisclosureGroup("逐项设置") {
                    ForEach(reads + writes, id: \.self) { g in
                        Toggle(g.title, isOn: Binding { !home.gripsOff.contains(g) } set: { home.flip(g, $0) })
                    }
                    Toggle("调整外观", isOn: Binding { !home.off.contains(.look) } set: { home.flip(.look, $0) })
                }
            } footer: { Text("读取是查看应用、资料、日历和设备；写入是创建、修改和控制它们。") }
            .disabled(home.off.contains(Part.make))
            Section {
                Toggle("游戏开发", isOn: $engines)
            } header: { Text("开发") } footer: { Text("开启后 AI 可以做 2D、3D 游戏，支持横屏和手柄。不做游戏时关掉，发给 AI 的内容更少。") }
            .disabled(home.off.contains(Part.make))
            if !home.grants.filter({ $0.kind != "no" }).isEmpty {
                Section {
                    ForEach(home.grants.filter { $0.kind != "no" }, id: \.self) { g in
                        Text(g.name + " · 给 " + home.aiName(g.ai)).swipeActions { Button("撤销授权", role: .destructive) { home.revoke(g) } }
                    }
                } header: { Text("已授权的内容") } footer: { Text("向左轻扫可撤销授权。撤销后，AI 再次读取时会重新请求许可。") }
                .id(home.consentVersion)
            }
          }
          .themedRow()      // 行底跟着「表面」走
        }
        .modifier(Floor())
        .navigationTitle("工具权限").navigationBarTitleDisplayMode(.inline)
    }
}

/// 外部连接：新家接了哪些外面的系统（智能家居、MCP）
struct Links: View {
    @AppStorage("hass.url") private var hass = ""

    var body: some View {
        List {
          Group {
            Section {
                NavigationLink { HassPage() } label: {
                    LabeledContent { Text(hass.isEmpty ? "未连接" : "已连接") } label: { Label("Home Assistant", systemImage: "house") }
                }
                NestRow()
            } header: { Text("智能家居") }
            Section {
                NavigationLink { McpPage() } label: {
                    LabeledContent { Text(Mcp.servers.isEmpty ? "未添加" : "\(Mcp.servers.filter(\.on).count) 个") } label: { Label("MCP 服务", systemImage: "puzzlepiece.extension") }
                }
            } header: { Text("工具服务") } footer: { Text("通过 MCP 接入网络上的工具服务，AI 可以调用它们完成任务。") }
            Section {
                NavigationLink { BackstagePage() } label: {
                    LabeledContent { Text(Backstage.paired ? "已连接" : "未连接") } label: { Label("Yowo 后台", systemImage: "desktopcomputer") }
                }
            } header: { Text("电脑") } footer: { Text("连接一台一直开着的电脑或服务器，让 AI 在那边长时间替你干活。") }
          }
          .themedRow()      // 行底跟着「表面」走
        }
        .modifier(Floor())
        .navigationTitle("外部连接").navigationBarTitleDisplayMode(.inline)
    }
}

/// 设置：四行。别的要么在各自的页里，要么跟 AI 说一句
struct Switches: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
              Group {
                Section {      // 最上面一张：现在用的 AI（像系统设置顶上的账户卡）
                    NavigationLink { MindsPage() } label: { MindCard() }
                        .accessibilityIdentifier("AI 连接")
                }
                Section {
                    NavigationLink { AbilityPage() } label: { Label("服务配置", systemImage: "slider.horizontal.3") }
                    NavigationLink { Links() } label: { Label("外部连接", systemImage: "point.3.connected.trianglepath.dotted") }
                } header: { Text("AI 与服务") }
                Section {
                    NavigationLink { Grips(part: .make) } label: {
                        LabeledContent {
                            Text(home.off.contains(.make) ? "关闭" : Part.make.grips.contains(where: home.gripsOff.contains) || home.off.contains(.look) ? "部分允许" : "允许")
                        } label: { Label("工具权限", systemImage: "hand.raised") }
                    }
                } header: { Text("权限与隐私") }
                Section {
                    NavigationLink { ChatSettings() } label: { Label("聊天", systemImage: "bubble.left") }.accessibilityIdentifier("聊天设置")
                    NavigationLink { AppearancePage() } label: { Label("外观", systemImage: "paintbrush") }.accessibilityIdentifier("外观设置")
                } header: { Text("个性化") }
                Section {
                    NavigationLink { UsagePage() } label: { UsageRow() }
                    NavigationLink { List { BackupSection().themedRow() }.modifier(Floor()).navigationTitle("备份").navigationBarTitleDisplayMode(.inline) } label: { Label("备份", systemImage: "externaldrive") }
                } header: { Text("数据") }
              }
              .themedRow()      // 行底跟着「表面」走
            }
            .decorated("settings")
            .decorEditing("settings")
            .navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
            .sheet(isPresented: Binding { home.choosing && home.switching } set: { if !$0 { home.choosing = false } }) { Choose().modifier(Follow()).modifier(Frosted()) }
        }
        .presentationDetents([.large])
    }
}

/// 设置最上面那张：现在聊天用的 AI，头像、名字、哪家的什么模型；还没连就是「添加 AI 连接」
private struct MindCard: View {
    @Environment(Home.self) private var home
    var body: some View {
        HStack(spacing: 14) {
            if let m = home.mind ?? home.minds.first {
                Avatar(mind: m, side: 58)
                VStack(alignment: .leading, spacing: 3) {
                    Text(m.name).font(.ui(.title3).weight(.semibold)).lineLimit(1)
                    Text((Provider.all.first { $0.id == m.keyID }?.name ?? m.keyID) + " · " + Home.short(m.model)).font(.ui(.subheadline)).foregroundStyle(.secondary).lineLimit(1)
                    if home.minds.count > 1 { Text("共 \(home.minds.count) 个 AI 连接").font(.ui(.footnote)).foregroundStyle(.secondary) }
                }
            } else {
                Image(systemName: "plus").font(.ui(.title2).weight(.semibold)).foregroundStyle(.white)
                    .frame(width: 58, height: 58).background(Color.accentColor.gradient, in: .circle)
                VStack(alignment: .leading, spacing: 3) {
                    Text("添加 AI 连接").font(.ui(.title3).weight(.semibold))
                    Text("连接后就可以开始对话").font(.ui(.subheadline)).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 6)
    }
}

/// 接着的 AI：点一个换模型、断开；最下面添加
struct MindsPage: View {
    @Environment(Home.self) private var home
    @State private var cutting: Mind?      // 要断开的：先问

    var body: some View {
        List {
          Group {
            ForEach(home.minds) { one in
                Section {
                    NavigationLink { MindPage(id: one.id) } label: {
                        HStack(spacing: 12) {
                            Avatar(mind: one, side: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(one.name)
                                Text((Provider.all.first { $0.id == one.keyID }?.name ?? one.keyID) + " · " + one.model).font(.ui(.footnote)).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                    Button("断开连接", role: .destructive) { cutting = one }
                }
            }
            Section { Button { home.choosing = true } label: { Label("添加 AI 连接", systemImage: "plus") } }
          }
          .themedRow()      // 行底跟着「表面」走
        }
        .modifier(Floor())
        .navigationTitle("AI 连接").navigationBarTitleDisplayMode(.inline)
        .askDelete($cutting, title: { "断开「\($0.name)」？" }, message: { _ in "和它的单独对话将无法继续发送消息，它的授权会撤销。对话记录和记忆会保留；之后重新连接可以继续使用。" }, button: "断开连接") { home.cut($0) }
        .onAppear { home.freshenModels(force: true) }      // 点进来就去问一次有没有新模型
    }
}

/// 上下文：默认拉满到这个模型的上限，能往小调（省 token，早的话会更早压成前情提要）
struct ContextRow: View {
    @Environment(Home.self) private var home
    let one: Mind
    @State private var n = 0.0

    var body: some View {
        let top = Double(one.window), low = min(32_000, top)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("上下文")
                Spacer()
                Text(Int(n) >= one.window ? "最大 " + Usage.count(one.window) : Usage.count(Int(n))).foregroundStyle(.secondary).monospacedDigit()
            }
            Slider(value: $n, in: low...max(top, low + 1), step: max(1000, (top - low) / 40))
                .onChange(of: n) { _, v in home.limit(one, Int(v) >= one.window - 1000 ? one.window : Int(v)) }
        }
        .padding(.vertical, 4)
        .onAppear { n = Double(one.context) }
    }
}

/// 设置 → 聊天：回车、用量显示、自己调样子
struct ChatSettings: View {
    @Environment(Home.self) private var home
    @AppStorage("returnSends") private var returnSends = true
    @AppStorage("showUsage") private var showUsage = false
    @AppStorage("myName") private var myName = ""
    @AppStorage("split.mode") private var split = Home.splitMode
    @AppStorage("reply.show") private var show = "live"
    @AppStorage("reply.speed") private var speed = "mid"

    var body: some View {
        List {
          Group {
            Section {
                TextField("你的昵称", text: $myName)
                Toggle("回车键发送", isOn: $returnSends)
                Toggle("显示 Token 用量", isOn: $showUsage)
                Toggle("显示思考过程", isOn: Binding { !home.off.contains(.thought) } set: { home.flip(.thought, $0) })
                Toggle("播放动态背景", isOn: Binding { !home.off.contains(.motion) } set: { home.flip(.motion, $0) })
                Toggle("触感反馈", isOn: Binding { home.look.haptics ?? true } set: { v in home.restyle { $0.haptics = v ? nil : false } })
            } footer: { Text("回车键发送关闭后，回车键用于换行。动态背景关闭后显示静止的画面。") }
            Section {
                Picker("回复显示", selection: $show) {
                    Text("实时").tag("live")
                    Text("匀速").tag("steady")
                    Text("淡入").tag("fade")
                }
                if show == "steady" {
                    Picker("速度", selection: $speed) {
                        Text("慢").tag("slow")
                        Text("中").tag("mid")
                        Text("快").tag("fast")
                    }
                }
                Picker("分条回复", selection: $split) {
                    Text("自动").tag("auto")
                    Text("多分条").tag("more")
                    Text("合并为一条").tag("one")
                }
            }
            NotifySection()
          }
          .themedRow()      // 行底跟着「表面」走
        }
        .modifier(Floor())
        .navigationTitle("聊天").navigationBarTitleDisplayMode(.inline)
    }
}

/// AI 的头像：点开换（照片会自动抠出主体、emoji、纯色）
struct Avatar: View {
    @Environment(Home.self) private var home
    let mind: Mind
    var side: CGFloat = 40

    /// 按编号挑一个颜色：同一个 AI 每次都是同一个，几种都不刺眼
    static func shade(_ id: String) -> Color {
        let all: [RGB] = [RGB(r: 0.42, g: 0.37, b: 0.88), RGB(r: 0.20, g: 0.46, b: 0.58), RGB(r: 0.78, g: 0.42, b: 0.58),
                          RGB(r: 0.82, g: 0.54, b: 0.30), RGB(r: 0.30, g: 0.58, b: 0.45), RGB(r: 0.46, g: 0.48, b: 0.60)]
        let n = id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 1_000_003 }
        return all[n % all.count].color
    }

    var body: some View {
        let a = mind.avatar ?? ""
        ZStack {
            if a.hasPrefix("pic:"), let d = home.picture(String(a.dropFirst(4))), let img = UIImage(data: d) {
                Circle().fill(.quaternary)
                Image(uiImage: img).resizable().scaledToFit().padding(side * 0.08)
            } else if a.hasPrefix("#"), let c = RGB(a) {
                Circle().fill(c.color)
            } else if !a.isEmpty, !a.hasPrefix("pic:") {
                Circle().fill(.quaternary)
                Text(a).font(.system(size: side * 0.55))
            } else {
                Circle().fill(Avatar.shade(mind.id))      // 没设头像的：每个 AI 一个固定的颜色，排在一起分得开
                Text(String(mind.name.prefix(1))).font(.system(size: side * 0.45, weight: .semibold)).foregroundStyle(.white)
            }
        }
        .frame(width: side, height: side)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }
}

struct AvatarPicker: View {
    @Environment(Home.self) private var home
    let one: Mind
    @State private var photo: PhotosPickerItem?
    @State private var choosing = false
    @State private var typing = false
    @State private var mark = ""

    var body: some View {
        Menu {
            Button("选择照片", systemImage: "photo") { choosing = true }
            Button("使用 Emoji", systemImage: "face.smiling") { typing = true }
            Menu("纯色", systemImage: "circle.fill") {
                ForEach(["#5B8CFF", "#FF7AA8", "#34C759", "#FF9F0A", "#AF52DE", "#1C1C1E"], id: \.self) { c in
                    Button(["#5B8CFF": "蓝", "#FF7AA8": "粉", "#34C759": "绿", "#FF9F0A": "橙", "#AF52DE": "紫", "#1C1C1E": "黑"][c] ?? c) { home.setAvatar(one, c) }
                }
            }
            if one.avatar != nil { Button("恢复默认头像", systemImage: "arrow.uturn.backward") { home.setAvatar(one, nil) } }
        } label: { Avatar(mind: one) }
        .accessibilityLabel("换头像")
        .photosPicker(isPresented: $choosing, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self), let small = await Task.detached(operation: { Home.slim(d, side: 800) }).value,
                   let name = await home.cutout(small) ?? home.keepPicture(small) {
                    home.setAvatar(one, "pic:" + name)
                }
                photo = nil
            }
        }
        .alert("设置表情头像", isPresented: $typing) {
            TextField("例如 🌙", text: $mark)
            Button("保存") { let m = String(mark.trimmingCharacters(in: .whitespaces).prefix(2)); if !m.isEmpty { home.setAvatar(one, m) }; mark = "" }
            Button("取消", role: .cancel) { mark = "" }
        }
    }
}

/// 对话列表的搜索框。没有对话的时候不摆：没东西可搜，空页面上它反倒成了最显眼的东西
private struct SearchIf: ViewModifier {
    let on: Bool
    @Binding var text: String
    func body(content: Content) -> some View {
        if on { content.searchable(text: $text, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "搜索对话和消息") } else { content }
    }
}
