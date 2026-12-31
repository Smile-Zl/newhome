import SwiftUI
import PhotosUI
import UserNotifications

@main struct NewhomeApp: App {
    @UIApplicationDelegateAdaptor(Spin.self) private var spin
    @State private var home: Home
    @State private var nav = Nav()
    @Environment(\.scenePhase) private var phase
    /// 导航方式：底部三个标签（首页、对话、作品，默认）或主屏幕。设置 → 外观 里换
    @AppStorage("layout.tabs") private var tabs = true
    /// 标签版：聊天正开着（它是推进当前标签里的一页，系统的返回按钮、左滑返回都有）
    private var chatting: Bool { useTabs && nav.chatting }
    @State private var then: (() -> Void)?   // 等开着的页收下去再做的（系统说收好了才做，不靠固定等多久）
    @State private var waitChat = false       // 要等的是聊天那一页退回去（它退完没有回话，靠下面的计时）
    @State private var went = 0               // 听到第几次「回到聊天页」了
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

    /// 回到聊天页
    private func arrive() {
        guard went != home.goChat else { return }      // 冷启动时两头都听到了：只走一回
        went = home.goChat
        if home.unsaved > 0 { home.jump = { [weak home] in home?.goChat += 1 }; return }      // 手记、文档改了一半没存：先不收，存好或放弃了再去
        home.jump = nil
        guard useTabs else { home.stopPlaying(); home.uncover(); if nav.path.last != .chat { nav.path = (nav.path.first == .past ? nav.path.filter { $0 != .chat } : []) + [.chat] }; return }      // 从对话列表搜到点进来的：返回还回到列表
        guard !chatting else { home.stopPlaying(); home.uncover(); return }      // 聊天已经开着：把上面盖着的收起就行
        // 先把开着的设置、记忆、作品收起来，等它们退下去再盖上聊天
        let busy = home.switching || home.recalling || home.playing != nil
        home.uncover(); home.stopPlaying()
        afterClose(chat: false, busy: busy) { nav.chatting = true }
    }

    /// 扫来的配对邀请：开着的设置、记忆、作品先收下去，再打开「连接电脑」
    private func invite() {
        guard let text = home.inviteWaiting else { return }
        home.inviteWaiting = nil
        let busy = home.covered || home.playing != nil
        home.uncover(); home.stopPlaying()
        afterClose(chat: false, busy: busy) { home.inviting = text }
    }

    private func fire() {
        guard let t = then else { return }
        then = nil
        waitChat = false
        t()
    }

    init() {
        Backup.applyAtLaunch()      // 有等着换上的备份，先换，再读
        Crumbs.sweep()
        if UserDefaults.standard.object(forKey: "brief.on") != nil { Brief.retire() }
        let h = Home()
        Realtime.settle(h.minds)
        Home.shared = h
        UNUserNotificationCenter.current().delegate = Bell.shared      // 点通知回到那段对话
        Notify.registerActions()      // 提醒上的「晚点再提醒」「完成」
        Scout.register()      // 跟进的事到点前在后台先查好
        Wrist.shared.start()      // 手表上的新家：说的话、要的东西从这里接
        Comeback.watch()
        Diagnostics.begin()      // 意外退出的记录，只存在本机
        _home = State(initialValue: h)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if useTabs { TabsRoot() } else { DeskRoot() }
            }
            .modifier(Comeback())
            .sheet(isPresented: Binding { home.switching } set: { home.switching = $0 }, onDismiss: { if !waitChat { fire() }; home.playWaiting() }) { Switches().modifier(Follow()).modifier(Frosted()) }
            .sheet(isPresented: Binding { home.recalling } set: { home.recalling = $0 }, onDismiss: { if !waitChat { fire() }; home.playWaiting() }) { Notes().modifier(Follow()) }
            .sheet(isPresented: Binding { home.inviting != nil } set: { if !$0 { home.inviting = nil } }) { NavigationStack { BackstagePair(invite: home.inviting ?? "") }.modifier(Follow()).modifier(Frosted()) }      // 用相机扫了电脑上的配对码
            .fullScreenCover(item: Binding { home.playing } set: { home.playing = $0 }, onDismiss: { home.playUp = home.playing != nil; if !waitChat { fire() }; home.playWaiting() }) { Play(thing: $0, zoom: home.zoomFrom).modifier(ToastLayer()) }
            .modifier(LineEditing())
            .modifier(ToastFloor())
            .modifier(Skin())
            .modifier(ZoomSpace())
            .modifier(CloudOffer())
            .modifier(LiveWatch())
            .environment(home)
            .environment(nav)
            .task {      // 测试截图用：这一次打开里换成霓虹、开流动（不存，下次打开还是原来的）
                guard CommandLine.arguments.contains("-neonDemo") else { return }
                var l = home.look
                l.surface = "neon"
                l.neon_flow = true
                var pushed = false
                home.setLook(l, pushed: &pushed)
            }
            .task {
                guard Backup.stuck else { return }
                Backup.stuck = false
                try? await Task.sleep(for: .seconds(1))
                home.flash(String(localized: "备份尚未恢复，请检查存储空间，然后完全退出并重新打开 App"))
            }
            .task {      // 自动测试用：摆一段很长的对话
                if CommandLine.arguments.contains("-longDemo") { home.seatLong() }
                if CommandLine.arguments.contains("-richDemo") { home.seatRich() }
                if CommandLine.arguments.contains("-jobDemo") { home.seatJobs() }
                if CommandLine.arguments.contains("-docDemo") { home.seatDocs() }
                if CommandLine.arguments.contains("-jobLive") { home.playJobs() }
                if CommandLine.arguments.contains("-bigDemo") { home.seatBig() }
#if DEBUG
                if let p = Shop.page {      // 商店截图（见 Shop.swift）
                    await home.seatShop(p)
                    if ["act", "group", "computer", "look"].contains(p) { nav.tab = 1; nav.chatting = true }
                }
#endif
            }
            .task {      // 测试截图用：对话列表摆几家 AI、几段对话，放一张现画的照片（不存）
                guard CommandLine.arguments.contains("-posterDemo") else { return }
                home.seatList()
                guard let n = home.posterPicture() else { return }
                var l = home.look
                l.photo = n
                var pushed = false
                home.setLook(l, pushed: &pushed)
            }
            .task {      // 测试截图用：一打开就在哪个标签、打开设置
                if let i = CommandLine.arguments.firstIndex(of: "-startTab"), let n = CommandLine.arguments.dropFirst(i + 1).first.flatMap(Int.init), (0...2).contains(n) { nav.tab = n }
                if CommandLine.arguments.contains("-startSettings") { home.switching = true }
            }
            .onChange(of: home.inviteWaiting) { invite() }
            .task { try? await Task.sleep(for: .milliseconds(600)); invite() }      // 扫码把 App 叫起来的：等这一页搭好、上回的位置摆好
            .onChange(of: home.goChat) { arrive() }
            .task { if home.goChat != went { arrive() } }      // 点通知把 App 叫起来的：这一页还没搭好它就先来了，上面那句听不到
            .onChange(of: home.pageAsk) {
                let page = home.pageWanted, tweak = home.tweakWanted      // 这一刻就记下是去改外观还是去摆贴纸：等的时候来了下一个请求也不会串
                home.tweakWanted = false
                let toChat = page == "chat"      // 去聊天页：开着的聊天不用先收
                let wasChat = chatting && !toChat
                let open = home.switching || home.recalling || home.playing != nil || wasChat
                home.switching = false; home.recalling = false; home.playing = nil
                if wasChat { nav.chatting = false }
                afterClose(chat: wasChat, busy: open) { Task {      // 等收起来再去那一页
                    switch page {
                    case "chat": if useTabs { nav.chatting = true } else if nav.path.last != .chat { nav.path = [.chat] }
                    case "home": if useTabs { nav.tab = 0; nav.stacks[0] = [] } else { nav.path = [] }
                    case "past": if useTabs { nav.tab = 1; nav.stacks[1] = [] } else { nav.path = [.past] }      // 停在文件夹里的：退回列表
                    case "works": if useTabs { nav.tab = 2; nav.stacks[2] = [] } else { nav.path = [.works] }
                    case "notes": home.recalling = true
                    case "settings": home.switching = true
                    default: break
                    }
                    try? await Task.sleep(for: .milliseconds(450))
                    if useTabs, let want = ["home": 0, "past": 1, "works": 2][page], nav.tab != want || chatting && !nav.beside { return }      // 等的这一会儿自己切去了别处：不追着进装饰
                    if tweak { home.startTweak(on: page) } else { home.startDecor(page) }
                } }
            }
            .onOpenURL { home.open($0) }      // 点桌面小组件
            .onReceive(NotificationCenter.default.publisher(for: ControlInbox.note)) { _ in home.takeControl() }      // 点控制中心的按钮
            .task { home.takeControl() }      // App 是被控制中心叫起来的：一醒就照着走
            .onChange(of: phase) {
                if phase == .background { Clip.leave() }      // 只拉一下控制中心不算离开
                if phase == .background { home.flush(); home.keepOwed(); home.siftAway(); home.helperUnload(); home.cloudAuto(); home.publishGlance(force: true); home.ferrying(false); home.syncing(false) }
                if phase == .active { home.ferrying(true); home.syncing(true); home.see(back: true); home.takeOwed(); home.watchFilms(); Task { await home.takeShared() }; Task { await home.requeue() }; home.wakeVault(); home.freshenModels(); home.siftMissed(); _ = Ringer.live; Task(priority: .utility) { try? await Task.sleep(for: .seconds(6)); await home.freshenEchoes() }; Task(priority: .utility) { try? await Task.sleep(for: .seconds(20)); home.cloudLate() }; Task { await home.missedCalls() } }
                home.keepScouting(phase == .active)      // 开着的时候每分钟看一眼快到点的跟进
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in home.helperUnload() }
        }
    }
}

nonisolated enum Route: Hashable { case chat, past, works, apps, folder(Past.Folder) }      // apps：作品里的「全部应用」

/// 现在在哪一页。单独放一个对象，谁要看谁自己看：存在 App 那一层的状态变了，标签页里头不一定马上跟着动
/// （点了一段对话，要等别处也动一下才推过去）
@Observable final class Nav {
    /// 主屏幕版：打开就是「家」；聊天、对话列表从家里进去（UI 测试照老样子从聊天开始）
    var path: [Route] = ProcessInfo.processInfo.arguments.contains("-chatFirst") ? [.past, .chat] : []
    var tab = 0                                     // 标签版：现在是哪个标签
    var stacks: [[Route]] = [[], [], []]            // 标签版：三个标签各自的页面栈
    var scrub: Int?                                 // 手按在底下那一排上，停在哪个标签
    var pull: CGFloat = 0                           // 手在底下那一排上滑出去多远

    /// 标签版、屏幕够宽（iPad 横着、大的 iPad）：「对话」那一页左边列表、右边聊天，聊天不往里推
    var beside = false

    /// 标签版：当前标签里推着聊天（左右分栏时：正看着「对话」那一页，聊天就在右边）
    var chatting: Bool {
        get { beside ? tab == 1 : stacks.indices.contains(tab) && stacks[tab].last == .chat }
        set {
            if newValue {
                if beside { tab = 1 } else if stacks.indices.contains(tab), stacks[tab].last != .chat { stacks[tab].append(.chat) }
            } else {
                for i in stacks.indices where stacks[i].contains(.chat) { stacks[i].removeAll { $0 == .chat } }
            }
        }
    }
}

/// 主屏幕版
private struct DeskRoot: View {
    @Environment(Nav.self) private var nav
    var body: some View {
        @Bindable var nav = nav
        NavigationStack(path: $nav.path) {
            Desk(chat: { nav.path = [.chat] }, past: { nav.path = [.past] }, addApp: { nav.path = [.works] })
                .navigationDestination(for: Route.self) { r in
                    switch r {
                    case .chat: Talk()
                    case .past: Past { nav.path = [.past, .chat] }
                    case .folder(let f): Past(folder: f) { nav.path.append(.chat) }      // 从文件夹点进去的：返回还回到这个文件夹
                    case .works: Works()
                    case .apps: Works(only: .home)
                    }
                }
        }
    }
}

/// 标签版：首页、对话、作品三页；点开一段对话，推进当前标签里（底下那一排收起）。
/// 底下那一排是自己画的（TabStrip）：系统的那条藏起来——它不让融进背景，也不能按住滑着换
private struct TabsRoot: View {
    @Environment(Nav.self) private var nav
    @Environment(Home.self) private var home
    @Environment(\.horizontalSizeClass) private var size
    @State private var wide: CGFloat = 0

    /// 分不分左右：宽度是常规的、又有 900 点宽（竖着的 11 寸 iPad 只有 834，左右各一半都太挤，照手机的样子来）
    static func split(_ w: CGFloat, _ s: UserInterfaceSizeClass?) -> Bool {
        s == .regular && (w >= 900 || CommandLine.arguments.contains("-beside"))
    }

    var body: some View {
        @Bindable var nav = nav
        let strip = StripBar.on(nav, home)
        TabView(selection: $nav.tab) {
            Tab("首页", systemImage: "house", value: 0) {
                TabRoom(i: 0) { Desk(chat: { nav.chatting = true }, past: { nav.tab = 1 }, tabbed: true, addApp: { nav.tab = 2 }) }
            }
            Tab("对话", systemImage: "bubble.left.and.bubble.right", value: 1) {
                if nav.beside {      // 左边列表、右边聊天：点哪段，右边就换成哪段。整屏铺聊天的底，列表浮在一块磨砂玻璃上
                    HStack(spacing: 0) {
                        TabRoom(i: 1) { Past(tabbed: true, beside: true) { nav.chatting = true } }
                            .environment(\.groundBehind, true)      // 底下那一排也在玻璃上
                            .frame(width: 372)
                            .clipShape(.rect(cornerRadius: 30, style: .continuous))
                            .background {
                                RoundedRectangle(cornerRadius: 30, style: .continuous).fill(.thinMaterial)
                                    .overlay { RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(.white.opacity(0.35), lineWidth: 1) }
                                    .shadow(color: .black.opacity(0.12), radius: 22, y: 8)
                            }
                            .padding(12)
                        NavigationStack { Talk().containerBackground(.clear, for: .navigation) }
                            .environment(\.groundBehind, true)
                    }
                    .background { Ground(); Backdrop() }
                } else {
                    TabRoom(i: 1) { Past(tabbed: true) { nav.chatting = true } }
                }
            }
            Tab("作品", systemImage: "square.grid.2x2", value: 2) {
                TabRoom(i: 2) { Works(tabbed: true) }
            }
        }
        .environment(\.tabPull, strip ? nav.pull : 0)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { wide = $0 }
        .onChange(of: TabsRoot.split(wide, size), initial: true) { _, on in
            guard on != nav.beside else { return }
            let had = nav.chatting || Recorder.busy && nav.tab == 1      // 正聊着的、在右边录着语音的：分开、合上以后都还在聊天
            if had { home.carryPlace() }
            if on { nav.chatting = false }      // 推着的聊天收回来，换到右边去
            nav.beside = on
            if had { nav.chatting = true }
        }
        .overlay { if let h = nav.scrub, strip { TabGhost(tab: nav.tab, hover: h, pull: nav.pull).passThrough().transition(.opacity) } }
        .onChange(of: strip) { _, on in if !on { nav.scrub = nil; nav.pull = 0 } }
        .task {      // 测试截图用：停在「按着从首页往右滑了一大半、到了对话上」的样子（手势进行中截不到图）
            guard CommandLine.arguments.contains("-scrubDemo") else { return }
            try? await Task.sleep(for: .seconds(1))
            nav.scrub = 1; nav.pull = 0.7
        }
    }
}

/// 标签版的一个标签：自己的导航，自己看着自己的那一摞页面
private struct TabRoom<Root: View>: View {
    @Environment(Nav.self) private var nav
    let i: Int
    @ViewBuilder let root: () -> Root

    var body: some View {
        @Bindable var nav = nav
        let _ = nav.stacks[i]      // 在这儿读一下：这一摞变了，这一层自己就重画，马上推过去
        NavigationStack(path: $nav.stacks[i]) {
            root()
                .navigationDestination(for: Route.self) { r in
                    switch r {
                    case .chat: Talk().toolbarVisibility(.hidden, for: .tabBar)
                    case .folder(let f): Past(tabbed: true, beside: nav.beside, folder: f) { nav.chatting = true }.toolbarVisibility(.hidden, for: .tabBar)
                    case .past, .works: EmptyView()      // 标签版里这两页是标签，不推
                    case .apps: Works(only: .home).toolbarVisibility(.hidden, for: .tabBar)
                    }
                }
                .toolbarVisibility(.hidden, for: .tabBar)
                // 底下那一排挂在三个标签的第一页本身上（挂在 TabView 或导航外面，里面的页面不知道底下多了一排，首页的输入框会跟它叠在一起）
                .safeAreaInset(edge: .bottom, spacing: 0) { StripBar(tint: i == 1) }
        }
    }
}

/// 底下那一排：聊天推出来、摆贴纸、点着改外观的时候收起（键盘开着的时候也收，见 StripSeat）
private struct StripBar: View {
    @Environment(Nav.self) private var nav
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    var tint = false      // 对话那一页：跟着照片的颜色

    static func on(_ nav: Nav, _ home: Home) -> Bool { !(nav.chatting && !nav.beside) && home.decorating == nil && !(home.tweaking && home.tweakOn != nil) }

    var body: some View {
        @Bindable var nav = nav
        StripSeat(on: StripBar.on(nav, home), drop: { nav.scrub = nil; nav.pull = 0 }) { TabStrip(tab: $nav.tab, hover: $nav.scrub, pull: $nav.pull) }
            .environment(\.paint, tint ? Poster.paint(paint, in: home) : paint)
    }
}

/// 新手机第一次打开：iCloud 里有备份就问一声要不要换上（说过「暂不」的那份不再问）
private struct CloudOffer: ViewModifier {
    @Environment(Home.self) private var home
    @State private var found: URL?
    @State private var others: [URL] = []      // 别的设备备份的、或者最新那份缺了东西时最近一份完整的
    @State private var first: URL?      // 查到的最新那份：没下载成，说完了再摆出来重选
    @State private var said: String?
    @State private var busy = false

    func body(content: Content) -> some View {
        content
            .task {
                // 新手机上 iCloud 的目录可能晚一会儿才同步下来：前半分钟每 5 秒看一次
                for _ in 0..<6 {
                    let all = await home.cloudFound()
                    if let f = all.first {
                        // 只在新装、还什么都没有的时候问；用着的时候不弹（设置 → 备份 里看得到、能恢复）
                        if bare, UserDefaults.standard.string(forKey: "cloudOffered") != f.lastPathComponent { found = f; first = f; others = Array(all.dropFirst()) }
                        return
                    }
                    guard home.entries.isEmpty else { return }
                    try? await Task.sleep(for: .seconds(5))
                    if Task.isCancelled { return }
                }
            }
            .overlay { if busy { ProgressView("正在恢复备份…").padding(24).glassEffect(.regular, in: .rect(cornerRadius: 24)) } }      // 要从 iCloud 下，几分钟都有可能
            .alert("发现 iCloud 中的备份", isPresented: Binding { found != nil && !busy && said == nil } set: { if !$0 { found = nil } }) {
                if others.isEmpty { Button("恢复备份") { take(found ?? first) } }
                else { ForEach([found].compactMap { $0 } + others, id: \.self) { u in Button(Cloud.label(u)) { take(u) } } }
                Button("暂不恢复", role: .cancel) { UserDefaults.standard.set(found?.lastPathComponent, forKey: "cloudOffered"); found = nil }
            } message: {
                Text(!others.isEmpty ? String(localized: "请选择要恢复的备份。恢复后，聊天、记忆、作品和设置将替换为此备份中的内容。") : (found.flatMap(Cloud.kind).map { String(localized: "来自 \($0)。") } ?? "") + (found.map(Cloud.whole) == false ? String(localized: "此备份中有部分对话内容缺失。") : "") + (found.flatMap(Cloud.when).map { String(localized: "备份时间：\($0.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Locale.shown)))。") } ?? "") + String(localized: "恢复后，聊天、记忆、作品和设置将替换为此备份中的内容。"))
            }
            .alert("iCloud 备份", isPresented: Binding { said != nil } set: { if !$0 { said = nil } }) { Button("确定") {} } message: { Text(said ?? "") }
    }

    /// 新装的、还什么都没有
    private var bare: Bool { home.entries.isEmpty && home.minds.isEmpty && home.things.isEmpty && home.hold.all().isEmpty && home.files().isEmpty }

    private func take(_ f: URL?) {
        guard let f else { return }
        busy = true
        Task {
            said = await home.cloudRestore(f)
            let ready = Backup.pending(root: .applicationSupportDirectory)
            if ready { UserDefaults.standard.set(first?.lastPathComponent, forKey: "cloudOffered") }      // 换上的那份里没有对话的，重开以后不再问一遍
            found = ready || !bare ? nil : first      // 没成（弱网没下完）：点了确定，再问一次
            busy = false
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
        if look, home.off.contains(.look) { shut.append(String(localized: "调整外观")) }
        let total = gs.count + (look ? 1 : 0)
        guard !shut.isEmpty, shut.count < total else { return nil }
        let list = shut.joined(separator: String(localized: "、"))
        return String(localized: "部分开启：已关闭\(list)")
    }

    var body: some View {
        List {
          Group {
            Section {
                Toggle("允许 AI 使用工具", isOn: Binding { !home.off.contains(Part.make) } set: { home.flip(Part.make, $0) })
            } footer: { Text("关闭后，AI 不联网，也不使用记忆以外的工具。").foot() }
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
            } footer: { Text("读取指查看应用、资料、日历和设备；写入指创建、修改和控制它们。").foot() }
            .disabled(home.off.contains(Part.make))
            Section {
                Toggle("游戏开发", isOn: $engines)
            } header: { Text("开发").head() } footer: { Text("开启后 AI 可以制作 2D 和 3D 游戏。不制作时关闭，可减少发送给 AI 的内容。").foot() }
            .disabled(home.off.contains(Part.make))
            if !home.grants.filter({ $0.kind != "no" }).isEmpty || !home.aids.isEmpty {
                Section {
                    ForEach(home.grants.filter { $0.kind != "no" }, id: \.self) { g in
                        Text(String(localized: "\(g.name) · 授权给 \(home.aiName(g.ai))")).swipeActions { Button("撤销授权") { home.revoke(g) }.tint(.red) }
                    }
                    ForEach(home.aids) { h in
                        Text(String(localized: "\(h.what) · 授权给 \(h.who)")).swipeActions { Button("撤销授权") { home.revoke(h) }.tint(.red) }
                    }
                } header: { Text("已授权的内容").head() } footer: { Text("向左轻扫可撤销授权，AI 下次使用时会重新询问。").foot() }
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
            } header: { Text("智能家居").head() }
            Section {
                NavigationLink { McpPage() } label: {
                    LabeledContent { Text(Mcp.servers.isEmpty ? "未添加" : "\(Mcp.servers.filter(\.on).count) 个") } label: { Label("MCP 服务", systemImage: "puzzlepiece.extension") }
                }
            } header: { Text("工具服务").head() }
            Section {
                NavigationLink { BackstagePage() } label: {
                    LabeledContent { Text(Backstage.paired ? "已连接" : "未连接") } label: { Label("Yowo 后台", systemImage: "desktopcomputer") }
                }
            } header: { Text("电脑").head() } footer: { Text("让 AI 在你的电脑或服务器上执行耗时的任务。").foot() }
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
    @State private var open: String?      // 点了哪个 AI
    @State private var opening = false    // 「反馈」第一次打开：正在装
    @State private var clash = false      // 作品里已经有一个叫「反馈」的、不是原样的那个
    @State private var left = false       // 设置这一页已经收掉了

    var body: some View {
        NavigationStack {
            List {
              Group {
                Section { MindRow(open: $open) } header: { Text("AI 连接").head() }
                Section {
                    NavigationLink { AbilityPage() } label: { Label("服务配置", systemImage: "slider.horizontal.3") }
                    NavigationLink { Links() } label: { Label("外部连接", systemImage: "point.3.connected.trianglepath.dotted") }
                } header: { Text("AI 与服务").head() }
                Section {
                    NavigationLink { Grips(part: .make) } label: {
                        LabeledContent {
                            Text(home.off.contains(.make) ? "关闭" : Part.make.grips.contains(where: home.gripsOff.contains) || home.off.contains(.look) ? "部分允许" : "允许")
                        } label: { Label("工具权限", systemImage: "hand.raised") }
                    }
                } header: { Text("权限与隐私").head() }
                Section {
                    NavigationLink { ChatSettings() } label: { Label("聊天", systemImage: "bubble.left") }.accessibilityIdentifier("聊天设置")
                    NavigationLink { AppearancePage() } label: { Label("外观", systemImage: "paintbrush") }.accessibilityIdentifier("外观设置")
                } header: { Text("个性化").head() }
                Section {
                    NavigationLink { UsagePage() } label: { UsageRow() }
                    NavigationLink { List { SyncSection().themedRow() }.modifier(Floor()).navigationTitle("同步").navigationBarTitleDisplayMode(.inline) } label: { Label("同步", systemImage: "arrow.triangle.2.circlepath") }.accessibilityIdentifier("同步设置")
                    NavigationLink { List { BackupSection().themedRow() }.modifier(Floor()).navigationTitle("备份").navigationBarTitleDisplayMode(.inline) } label: { Label("备份", systemImage: "externaldrive") }
                } header: { Text("数据").head() }
                Section {
                    Button(action: board) {
                        LabeledContent {
                            if opening { ProgressView() }
                        } label: { Label { Text("反馈").foregroundStyle(Color.primary) } icon: { Image(systemName: "bubble.left.and.text.bubble.right") } }
                    }
                    .disabled(opening)
                    .accessibilityIdentifier("设置.反馈")
                    NavigationLink { FeedbackPage() } label: { Label("报告问题", systemImage: "exclamationmark.bubble") }
                    NavigationLink { PolicyPage() } label: { Label("隐私政策", systemImage: "lock.doc") }.accessibilityIdentifier("设置.隐私政策")
                    LabeledContent { Text(Report.version) } label: { Label("版本", systemImage: "info.circle") }
                } header: { Text("关于").head() }
              }
              .themedRow()      // 行底跟着「表面」走
            }
            .decorated("settings")
            .decorEditing("settings")
            .navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $open) { MindPage(id: $0) }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
            .sheet(isPresented: Binding { home.choosing && home.switching } set: { if !$0 { home.choosing = false } }) { Choose().modifier(Follow()).modifier(Frosted()) }
        }
        .presentationDetents([.large])
        .onDisappear { left = true }
        .alert("已有同名作品「反馈」", isPresented: $clash) { Button("好", role: .cancel) {} } message: { Text("请先在「作品」中重命名或删除它，再打开反馈区。") }
    }

    /// 反馈：打开自带的小应用「反馈」（没装过先装上）。设置收下去再打开，不然盖不上去
    private func board() {
        if let t = home.made(Forum.app) {
            if Forum.genuine(home.box.page(t.id)) { return show(t) }
            clash = true      // 自己做的、改过的同名作品：打开它也连不上反馈区，先说清楚
            return
        }
        guard let p = Preset.all.first(where: { $0.name == Forum.app }) else { return }
        opening = true
        Task {
            _ = await home.install(p)
            opening = false
            if let t = home.made(Forum.app) { show(t) } else { home.flash(String(localized: "未能打开反馈，请稍后重试")) }
        }
    }

    private func show(_ t: Thing) {
        guard home.switching, !left else { return }      // 装的这一会儿自己退出设置了：不再突然弹出来
        home.playLater(t)
        home.switching = false
    }
}

/// 设置最上面那一排：接着的每个 AI 一个圈，点进它自己那一页；最后一个虚线的加号接新的。跟对话列表上面那排一个样
private struct MindRow: View {
    @Environment(Home.self) private var home
    @Binding var open: String?
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(home.minds) { m in
                    AIDot(name: m.name, ink: .primary, icon: { Avatar(mind: m, side: Dot.side, quiet: .primary) }) { open = m.id }
                        .accessibilityIdentifier("AI." + m.name)
                }
                AIPlus(ink: .primary) { home.choosing = true }
            }
            .padding(.horizontal, 10).padding(.vertical, 12)
        }
        .listRowInsets(.init())
    }
}

/// 上下文：默认 10 万，能往大调到这个模型的上限、往小调（省 token，早的话会更早压成前情提要）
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
                Text(Int(n) >= one.window ? String(localized: "最大 \(Usage.count(one.window))") : Usage.count(Int(n))).foregroundStyle(.secondary).monospacedDigit()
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
    @AppStorage("reactions") private var reactions = true

    var body: some View {
        List {
          Group {
            Section {
                TextField("你的昵称", text: $myName).onChange(of: myName) { Companion.choose("|name") }
                Toggle("回车键发送", isOn: $returnSends)
                Toggle("显示 Token 用量", isOn: $showUsage)
                Toggle("显示思考过程", isOn: Binding { !home.off.contains(.thought) } set: { home.flip(.thought, $0) })
                Toggle("播放动态背景", isOn: Binding { !home.off.contains(.motion) } set: { home.flip(.motion, $0) })
                Toggle("触感反馈", isOn: Binding { home.look.haptics ?? true } set: { v in home.restyle { $0.haptics = v ? nil : false } })
            } footer: { Text("关闭「回车键发送」后，按回车键换行。").foot() }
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
                    Text("多条显示").tag("more")
                    Text("合并为一条").tag("one")
                }
                Toggle("表情回应", isOn: $reactions)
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
    var quiet: Color? = nil      // 没设头像的不上颜色，用这个颜色的淡底加字母（对话列表、设置那一排：跟着页面走，不扎眼）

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
            } else if let quiet {
                Circle().fill(quiet.opacity(0.09))
                Text(String(mind.name.prefix(1))).font(.system(size: side * 0.4, weight: .semibold)).foregroundStyle(quiet.opacity(0.75))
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
                    Button(["#5B8CFF": String(localized: "蓝色"), "#FF7AA8": String(localized: "粉色"), "#34C759": String(localized: "绿色"), "#FF9F0A": String(localized: "橙色"), "#AF52DE": String(localized: "紫色"), "#1C1C1E": String(localized: "黑色")][c] ?? c) { home.setAvatar(one, c) }
                }
            }
            if one.avatar != nil { Button("恢复默认头像", systemImage: "arrow.uturn.backward") { home.setAvatar(one, nil) } }
        } label: { Avatar(mind: one) }
        .accessibilityLabel("更换头像")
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

extension FormatStyle where Self == Date.FormatStyle {
    /// 给 AI 看的日期：中文、公历。手机用佛历的，照系统的写会是 2569 年
    nonisolated static var ai: Date.FormatStyle { Date.FormatStyle(locale: Locale(identifier: "zh_CN"), calendar: Calendar(identifier: .gregorian)) }
}

extension Date {
    /// 界面上写「几月几号几点」：不是今年的把年份也写上，过了年才看得出是哪一年
    nonisolated func moment(_ now: Date = .now) -> String {
        let f: Date.FormatStyle = .dateTime.month().day().hour().minute().locale(.shown), cal = Calendar.current
        return formatted(cal.component(.year, from: self) == cal.component(.year, from: now) ? f : f.year())
    }
}

extension Locale {
    /// 界面是不是中文
    nonisolated static var chinese: Bool { Bundle.main.preferredLocalizations.first?.hasPrefix("zh") == true }

    /// 写日期、时间用的语言：界面是中文时照旧按 zh_CN 写（跟原来一样），英文界面跟着系统
    nonisolated static var shown: Locale {
        Bundle.main.preferredLocalizations.first?.hasPrefix("zh") == true ? Locale(identifier: "zh_CN") : .autoupdatingCurrent
    }
}
