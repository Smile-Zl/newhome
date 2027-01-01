import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import AVFoundation

struct Talk: View {
    @Environment(\.paint) private var paint
    @Environment(\.groundBehind) private var groundBehind
    static func hideKeyboard() { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }

    @Environment(Home.self) private var home
    static let endID = UUID()      // 内容最底下那个记号：「回到最新」滚到它
    @State private var follow = true      // 现在是不是在最底下（不在就摆出「回到最新」）
    @State private var tail = Tail()      // 刚发的那句顶到最上面用的
    @State private var keys = false        // 键盘起着

    var body: some View {
        @Bindable var home = home
        ScrollView {
            ScrollViewReader { reader in
            // 只画最近一截，翻到头再往上画。画着的都真画出来，不用「看到才画」那种：那种没画的只能估个高度，一画出来高度就变，停不准
            VStack(alignment: .leading, spacing: paint.gap) {
                if home.editingChat { DemoChat().padding(.bottom, 22) } else {      // 改外观时：换成一整套样例，聊天里会出现的东西每样一个
                    let p = prep()      // 谁跟谁是一个回复、时间标在哪……整页算一次
                    if home.above { ProgressView().frame(maxWidth: .infinity).frame(height: 30).accessibilityLabel("正在载入更早的消息") }      // 再早的：翻到头停下来就接上
                    rows(home.shown, p)
                    if home.foot != nil { ProgressView().frame(maxWidth: .infinity).frame(height: 30).accessibilityLabel("正在载入之后的消息") }
                    // 最底下：量真内容的底在哪（下面垫的空白不算）、垫的空白、底边。合成一块，「回到最新」滚到这一块的底
                    VStack(spacing: 0) {
                        Color.clear.frame(height: 0)
                            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("talk")).minY } action: { y in tail.end = y }
                            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("talk.view")).minY.rounded() } action: { y in
                                tail.floor = y      // 真内容的底（下面垫的空白不算）现在在屏幕上哪儿
                                let b = y <= tail.room + 20 && home.foot == nil
                                if follow != b { follow = b }
                                if home.foot != nil, y < tail.room + 900 { home.sink() }      // 快翻到画着的最后了：后面接着画
                            }
                        TailSpace(tail: tail)
                        Color.clear.frame(height: 22)
                    }
                    .accessibilityHidden(!Tail.debug)
                    .id(Talk.endID)
                }
            }
            .coordinateSpace(.named("talk"))
            .scrollTargetLayout()      // 每句都能被「跳到这句」找到
            .frame(maxWidth: Talk.column, alignment: .leading).frame(maxWidth: .infinity)      // iPad 上一句话别拉满整个屏幕
            .padding(.horizontal, 20).padding(.top, 14)
            .background { if home.editingChat { Color.clear.contentShape(.rect).onTapGesture { home.bit = .ground } } }
            .onAppear { tail.reader = reader; tail.mark("rd") }      // 滚到哪一句用它（换一段对话，滚动区重建，这里跟着换新的）
            }
        }
        .id(home.id)
        .modifier(Edges(fade: !BubbleFill.through(paint.bubbleStyle)))      // 滚到顶栏、输入框边上的字：淡掉，不跟标题糊在一起
        .onAppear { home.looking = true; home.front = "chat"; Seen.chat = home.id.uuidString }
        .onDisappear { home.looking = false; Seen.chat = nil }
        .onChange(of: home.id) { tail.anchor = nil; tail.pending = nil; tail.pulled = false; land(); if home.looking { Seen.chat = home.id.uuidString; home.see() } }
        .background {
            if !groundBehind { Ground(); Backdrop() }
            if !paint.stickers.isEmpty, home.decorating != "chat" { Stickers(stickers: paint.stickers) }      // 正在摆贴纸时由装饰那层画
        }
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .scrollDismissesKeyboard(.interactively)
        .onTapGesture { if !home.editingChat { Talk.hideKeyboard() } }      // 点聊天里空的地方收起键盘（点到气泡上的按钮、链接，它们自己先接）
        // 回复变长，页面不跟着滚（跟着滚的时候每出一行都要重排，卡；想看最新的点右下角那个）。
        // 这一层盖在滚动区上、不挡手：量屏幕上能看多高。键盘起落、输入框变高时，原来在底的还在底
        .overlay {
            Color.clear.allowsHitTesting(false).accessibilityHidden(true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { h in
                    let old = tail.room, wasBottom = tail.floor <= old + 20
                    tail.room = h
                    if h > tail.tall { tail.tall = h }
                    let b = tail.floor <= h + 20 && home.foot == nil
                    if follow != b { follow = b }
                    // 人正在拖、正在把刚发的那句顶上去、底下还垫着空白（空白自己会让）的时候不抢
                    if old > 0, wasBottom || tail.held, home.foot == nil, abs(old - h) > 1, !tail.busy, !tail.leaping, tail.pending == nil, tail.space < 1 {
                        tail.mark("comp")
                        hold()
                    }
                }
        }
        .coordinateSpace(.named("talk.view"))
        .modifier(SeenLines(follow: follow))
        .onScrollPhaseChange { _, new, now in
            tail.busy = new == .tracking || new == .interacting || new == .decelerating
            if tail.busy || new == .idle { tail.leaping = false }
            if new == .tracking { tail.move() }      // 手按上来了、还没拖：该补的也不补了
            tail.still = new == .idle
            tail.track("\(new)")
            if new == .interacting { tail.pulled = true; tail.move() }
            if new == .idle, tail.owed { settle() }
            if new == .idle {      // 翻到头没有，照停下来这一刻的位置看（靠「到没到顶」的变化通知会漏，没到顶也接）
                if tail.pulled, now.geometry.contentOffset.y + now.geometry.contentInsets.top < 40 { more() }
                tail.pulled = false      // 只认这一回手翻的
                if follow, home.shown.count > Home.page * 2, tail.anchor == nil, home.picking == nil { bottom(smooth: true) }      // 翻了一大圈又回到底：前面的收起来
            }
            if new == .interacting { tail.pending = nil }      // 人自己动手翻了：不再替他顶
        }
        .onScrollGeometryChange(for: CGPoint.self) { Tail.debug ? CGPoint(x: ($0.contentOffset.y + $0.contentInsets.top).rounded(), y: $0.contentSize.height.rounded()) : .zero } action: { _, p in (tail.y, tail.high) = (p.x, p.y) }
        .onChange(of: home.bubbles.last { $0.mine && $0.log.isEmpty }?.id) { pin() }      // 刚发了一句：把它顶到最上面
        .onAppear { pin(); land() }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keys = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in keys = false; settle() }
        .onChange(of: replying) { _, now in
            guard !now, !keys else { return }
            Task { try? await Task.sleep(for: .milliseconds(600)); settle() }
        }
        .overlay(alignment: .bottom) {
            if let t = home.toast, home.layers.isEmpty { ToastLabel(words: t, ok: home.toastOK) }
        }
        .overlay(alignment: .bottomTrailing) {
            if !follow, !home.editingChat, home.picking == nil {
                Button {
                    bottom(smooth: true)
                } label: {
                    Image(systemName: "arrow.down").font(.ui(.body).weight(.semibold)).frame(width: 30, height: 30)
                }
                .buttonStyle(.glass).buttonBorderShape(.circle)      // 系统的玻璃按钮。原来是自己在图标上画一层会动的玻璃，那层把点击吞了，点了没反应
                .accessibilityLabel("回到最新")
                .padding(.trailing, 16).padding(.bottom, 8)
                .transition(.opacity)
            }
        }
        .animation(Motion.pick(Motion.fade), value: follow)
        .overlay {
            let on = home.bubbles.isEmpty && !home.editingChat
            ZStack {      // 有话了就整个拿掉：只调成看不见的话，读屏还会念到它和它的按钮
                if on { Hello().frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.rect).onTapGesture { Talk.hideKeyboard() }.transition(.opacity) }
            }
            .animation(Motion.pick(Motion.layout), value: on)
        }
        .safeAreaBar(edge: .bottom) {
            ZStack(alignment: .bottom) {
                if let r = home.removed, r.chat == home.id, home.picking == nil, !home.editingChat {
                    UndoBar(count: r.groups.reduce(0) { $0 + $1.lines.count }).alignmentGuide(.bottom) { $0[.top] - 8 }
                        .transition(.opacity)
                }
                VStack(spacing: 10) {
                    if home.decorating == "chat" { EmptyView() }      // 摆贴纸：底下是贴纸那一层的工具栏，输入框先让开
                    else if home.picking != nil { PickBar() } else {
                        // 改外观时输入框照样摆着（点它改输入框），只是不能打字
                        Composer { }.allowsHitTesting(!home.editingChat).accessibilityHidden(home.editingChat)
                            .frame(maxWidth: paint.flat ? .infinity : Talk.column + 40)
                            .modifier(Tappable(bit: .bar, corner: 22))
                    }
                    if home.editingChat { Parts().transition(UIAccessibility.isReduceMotionEnabled ? .opacity : .move(edge: .bottom).combined(with: .opacity)) }
                }
            }
        }
        .onChange(of: home.editingChat) { _, on in
            if on { Talk.hideKeyboard() }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)

        .navigationBarBackButtonHidden(home.editingChat || home.picking != nil)
        .sheet(isPresented: Binding { home.profile != nil } set: { if !$0 { home.profile = nil } }, onDismiss: { home.playWaiting() }) {
            NavigationStack {
                MindPage(id: home.profile ?? "")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { home.profile = nil } } }
            }
            .modifier(Follow())
        }
        .toolbar {
            if !home.editingChat, home.picking == nil, !home.isGroup, home.orphan {      // 跟它聊的那家断开了：写它的名字，不写成现在用着的这家
                ToolbarItem(placement: .principal) { Text(home.entries.first { $0.id == home.id }?.who.flatMap(home.parted)?.name ?? "AI").font(.ui(.headline)).lineLimit(1) }
            } else if !home.editingChat, home.picking == nil, !home.isGroup, let m = home.mind {      // 顶上点名字：打开记忆里「关于它」
                ToolbarItem(placement: .principal) {
                    Button { home.profile = m.id } label: {
                        HStack(spacing: 3) {      // 只放名字（和一个小箭头，看得出能点开）：跟系统标题一样，不挤
                            Text(m.name).font(.ui(.headline)).lineLimit(1)
                            Image(systemName: "chevron.forward").font(.ui(.caption2).weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: 200)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(m.name)
                    .accessibilityHint("查看 AI 资料")
                }
            }
            if home.editingChat {
                ToolbarItem(placement: .principal) { Text("自定义").font(.ui(.headline)) }      // 盖住标题，也就没有点开菜单的小箭头
                ToolbarItem(placement: .confirmationAction) { Button("完成") { home.endTweak() }.buttonStyle(.glassProminent).accessibilityIdentifier("结束自定义") }
            } else if let p = home.picking {
                // 像微信那样多选：顶上取消，底下导出、删掉
                ToolbarItem(placement: .principal) { Text(p.isEmpty ? "选择消息" : "已选择 \(home.pickedCount) 条").font(.ui(.headline)) }
                ToolbarItem(placement: .cancellationAction) { Button("取消") { withAnimation(Motion.pick(Motion.layout)) { home.picking = nil } } }
            } else {
                if home.mind != nil, !home.orphan {      // 常用的直接放在外面：打电话。跟它聊的那家断开了就不摆：打过去会接到别家，还带着这段的内容
                    ToolbarItem(placement: .primaryAction) {
                        Button("语音通话", systemImage: "phone") { home.calling = true }
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        if home.mind == nil, !home.bubbles.isEmpty { Button("添加 AI 连接", systemImage: "plus") { home.choosing = true } }
                        Button("查找", systemImage: "magnifyingglass") { home.finding = true }
                        Button("浏览器", systemImage: "globe") { home.browse(nil) }
                        if home.isGroup { Button("成员", systemImage: "person.2") { home.crowding = true } }
                        Button("多选", systemImage: "checkmark.circle") { withAnimation(Motion.pick(Motion.layout)) { home.picking = [] } }.disabled(home.bubbles.isEmpty)
                    } label: { Image(systemName: "ellipsis") }
                    .accessibilityLabel("更多")
                }
            }
        }
        .sheet(isPresented: Binding { home.bit != nil } set: { if !$0 { home.bit = nil } }) { Tweak().modifier(Follow()) }
        .sheet(isPresented: Binding { home.choosing && !home.switching } set: { if !$0 { home.choosing = false } }) { Choose().modifier(Follow()) }      // 设置开着时由设置那边弹
        .sheet(item: $home.connecting) { p in NavigationStack { Connect(provider: p) }.modifier(Follow()) }
        .sheet(isPresented: $home.showingRecap) { RecapSheet().modifier(Follow()) }
        .sheet(isPresented: $home.finding) { Finder().modifier(Follow()) }
        .sheet(isPresented: $home.styling) {
            NavigationStack {
                AppearancePage().toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { home.styling = false } } }
            }
            .modifier(Follow())
            .modifier(Frosted())
        }
        .fullScreenCover(isPresented: $home.calling, onDismiss: {
            guard let go = home.afterCall else { return }
            home.afterCall = nil
            home.whenFree(go)
        }) { CallView().modifier(ToastLayer()) }
        .sheet(isPresented: $home.crowding) { CrowdSheet().modifier(Follow()) }
        .onChange(of: home.jumpTo) { _, to in
            guard let to else { return }
            follow = false      // 跳到以前那句，别又被拽回最下面
            let mine = tail.move()
            tail.leaping = true      // 跳到地方之前，键盘收起来也别往底下拽
            Task { @MainActor in try? await Task.sleep(for: .seconds(1)); if tail.turn == mine { tail.leaping = false } }
            (tail.anchor, tail.pending) = (nil, nil)      // 刚发的那句顶在上面的事不管了，它多半已经不画着
            home.hopping = nil
            let spot = home.jumpAt.map { UnitPoint(x: 0.5, y: min(max($0, 0), 1)) } ?? .center      // 搜到的字在一条长回复的末尾：把那儿对到屏幕里，不对这一条的正中间
            withAnimation(Motion.pick(Motion.layout)) { tail.reader?.scrollTo(to, anchor: spot) }
            home.jumpAt = nil
            home.jumpTo = nil
        }
        .modifier(Asks())      // 几个「可以吗」的弹窗：单独放，链子太长编译器算不过来
        .modifier(BrowserSide())      // 内置浏览器：iPad 在右边，iPhone 从底下升起
        .decorEditing("chat")      // 聊天页的贴纸：跟别的页一样在真页面上摆
    }

    /// 聊天那一栏最宽多少（iPad、横屏时居中）
    static let column: CGFloat = 720

    /// 顶上的标题：群聊写成员，单聊写那家的名字
    private var title: String {
        guard home.isGroup else { return home.mind?.name ?? "" }
        return home.groupName ?? home.members.map { Crowd.name($0, minds: home.minds) }.joined(separator: String(localized: "、"))
    }

    /// 翻到头、手也停了：往上多画一截，画面停在原来那句。手每翻一回最多接一截，不会自己一直接下去
    private func more() {
        guard home.above, !home.editingChat, let was = home.rise() else { return }
        tail.mark("up\(home.top)")
        tail.track("接\(home.shown.count)")
        if let a = tail.anchor, !home.shown.contains(where: { $0.id == a }) { (tail.anchor, tail.pending) = (nil, nil) }      // 顶着的那句收起来了：垫的空白跟着收
        let mine = tail.move()
        func back() { tail.reader?.scrollTo(was, anchor: UnitPoint(x: 0.5, y: 0.05)) }
        back()
        Task { @MainActor in      // 排好以后再对一次
            try? await Task.sleep(for: .milliseconds(40))
            guard tail.still, tail.turn == mine else { return }
            back()
            tail.track("对")
        }
    }

    /// 打开一段：停在最底下；一截还铺不满一屏的（好几句都折起来了），往上再画一截
    private func land() {
        guard !home.bubbles.isEmpty, tail.opened != home.id else { return }      // 盖在上面的页收了也会走到这儿：那不算打开，别把正看着前面的人拽下去
        tail.opened = home.id
        guard tail.pending == nil, home.hopping == nil else { return }      // 正要跳到以前某一句：不去最底下
        bottom(smooth: false)
        let one = home.id
        Task { @MainActor in
            for _ in 0..<5 {
                try? await Task.sleep(for: .milliseconds(60))
                guard home.id == one, home.foot == nil, tail.end > 0, tail.end < tail.room, home.rise() != nil else { return }
            }
        }
    }

    /// 滚到最底下。到了再看一眼，没到底就补一下；手一碰就不补了
    private func bottom(smooth: Bool) {
        tail.pending = nil      // 刚发的那句还等着往上顶的，不顶了
        let mine = tail.move(), far = home.foot != nil || home.shown.count > Home.page * 2      // 看着以前那一截的：先换回最后那截，一步到，不一路滚过去
        if smooth { home.tuck() }
        func go() { tail.reader?.scrollTo(Talk.endID, anchor: .bottom) }
        // 刚发的那句底下还垫着空白：它按键盘收着时的高度垫的，键盘开着时比屏幕还高，滚到它的底就只剩一片空。
        // 要看的是最新的话，不是空白：先收掉，等排好了（下一拍）再滚
        let padded = smooth && tail.space > 1
        if padded { tail.anchor = nil; tail.owed = false }
        func start() { if smooth, !far { withAnimation(Motion.pick(Motion.settle)) { go() } } else { go() } }
        if padded { DispatchQueue.main.async { if tail.turn == mine { start() } } } else { start() }
        Task { @MainActor in
            for wait in smooth && !far ? [500, 250] : [30, 120, 300] {
                try? await Task.sleep(for: .milliseconds(wait))
                guard tail.turn == mine, tail.pending == nil else { return }
                if tail.floor > tail.room + 4 { go(); tail.track("补") }
            }
        }
    }

    /// 键盘起落、输入框变高：原来在底的还在底。高度会分几步报、也会赶上页面还没排好，过一会儿再看一眼，没到底就补上；手一碰、又要去别处就不管了
    private func hold() {
        let mine = tail.move()
        tail.held = true
        func go() { withAnimation(Motion.pick(.smooth(duration: 0.3))) { tail.reader?.scrollTo(Talk.endID, anchor: .bottom) } }
        go()
        Task { @MainActor in
            for k in 0..<2 {
                try? await Task.sleep(for: .milliseconds(380))
                guard tail.turn == mine else { return }
                // 它正在写的时候只补头一回：再补就成了跟着它往下滚
                if tail.pending == nil, tail.space < 1, home.foot == nil, k == 0 || !replying, tail.floor > tail.room + 4 { go(); tail.mark("hold") }
            }
            tail.held = false
        }
    }

    /// 刚发出一句：把它顶到屏幕最上面，回复在它下面长，页面不用跟着滚。翻以前的聊天、通话记录、别人发来的不算
    private func pin() {
        if let a = tail.anchor, !home.bubbles.contains(where: { $0.id == a }) { tail.anchor = nil; tail.pending = nil }      // 垫着的那句被删了：空白收掉
        guard !home.editingChat, home.hopping == nil, let b = home.bubbles.last(where: { $0.mine && $0.log.isEmpty }), !b.far, tail.anchor != b.id,
              let at = b.at, Date.now.timeIntervalSince(at) < 5 else { tail.mark("p0"); return }
        tail.mark("pin")
        tail.move()
        home.tuck()
        tail.top = tail.end      // 还没量到以前先当它就在最底下（新的一句本来就在那儿）：垫的空白一上来就差不多对
        tail.anchor = b.id
        tail.pending = b.id
        let id = b.id
        Task { @MainActor in      // 过一会儿再补一次：头一次赶上空白还没垫好、或者别的滚动插进来的，这次补到位
            try? await Task.sleep(for: .milliseconds(350))
            lift(id, last: true)
            try? await Task.sleep(for: .milliseconds(900))      // 一下就回完的（不经过「正在回」）：也要收
            if tail.anchor == id { settle() }
        }
    }

    /// 把刚发的那句滚到最上面。人自己动手翻了（pending 被清掉）就不再顶
    private func lift(_ id: UUID, last: Bool = false) {
        guard tail.pending == id else { tail.mark(last ? "x2" : "x1"); return }
        if last { tail.pending = nil }
        tail.mark((last ? "L2" : "L1") + (tail.reader == nil ? "!" : "") + "s\(Int(tail.space))")
        withAnimation(Motion.pick(.smooth(duration: 0.3))) { tail.reader?.scrollTo(id, anchor: .top) }
    }

    /// 排这一页要先算好的：谁跟谁是同一个回复、工具行并到哪、整段复制的字、时间标在哪
    private struct Prep {
        var last: UUID?      // 整段最后一句
        var gifts: [UUID: [FaceMark]] = [:]      // AI 给对方哪句贴了什么
        var joined = Set<ObjectIdentifier>()
        var carry: [ObjectIdentifier: [Act]] = [:]
        var folded = Set<ObjectIdentifier>()
        var whole: [ObjectIdentifier: String] = [:]
        var sources: [ObjectIdentifier: [Source]] = [:]      // 这个回复的网页出处，跟按钮放在同一段
        var deeds: [ObjectIdentifier: [DeedCard.Item]] = [:]      // 这个回复里办成的几件事，并成一张卡，摆在头一件那段
        var tucked = Set<String>()      // 并进去了的：自己那段不再单独出回执
        var busy: ObjectIdentifier?     // 哪张卡的那个回复还在往下做
        var stamps: (above: [ObjectIdentifier: Date], below: [ObjectIdentifier: Date]) = ([:], [:])
    }

    private func prep() -> Prep {
        // 只算画着的那些；前后多带几句，边上那句跟没画的是不是同一个回复才看得出来
        let some = home.shown, every = home.bubbles, newest = every.last
        var lo = max(0, some.startIndex - 20), hi = min(every.count, some.endIndex + 20)
        while lo > 0, !every[lo].mine { lo -= 1 }      // 一个回复不从中间切开：复制的是整个回复
        while hi < every.count, !every[hi].mine { hi += 1 }
        let all = Array(every[lo..<hi])
        let joined = Set(zip(all, all.dropFirst()).compactMap { a, b in      // 同一家连着说的下一段（中间没人插话）
            !a.mine && !b.mine && a.who == b.who && a.log.isEmpty && b.log.isEmpty && !a.cue && !b.cue && (a.at.flatMap { x in b.at.map { abs($0.timeIntervalSince(x)) } } ?? 0) < 300 ? ObjectIdentifier(b) : nil
        })
        // 一个回复里办成的几件事（日程、提醒、路线）并成一张卡。摆在头一件那段：后面几轮接着办的往里加，卡不跟着往下跳。只有一条提醒的照旧出它那张回执
        var deeds: [ObjectIdentifier: [DeedCard.Item]] = [:], tucked = Set<String>(), busy: ObjectIdentifier?
        var batch: [DeedCard.Item] = [], host: ObjectIdentifier?, going = false
        func pack() {
            if let host, batch.count > 1 || batch.first.map({ $0.act.ticket == nil }) == true {
                deeds[host] = batch
                tucked.formUnion(batch.map(\.id))
                if going { busy = host }
            }
            (batch, host, going) = ([], nil, false)
        }
        for b in all {
            if !joined.contains(ObjectIdentifier(b)) { pack() }
            guard !b.mine else { continue }
            if home.writing, home.current === b { going = true }
            for a in b.acts {
                guard let d = Deed(a) else { continue }
                if host == nil { host = ObjectIdentifier(b) }
                batch.append(DeedCard.Item(id: b.key(a), bubble: b, act: a, deed: d))
            }
        }
        pack()
        // 自己有张卡的（交给电脑的、并成一张的那几件）：工具那一行不再重复写
        func steps(_ b: Bubble) -> [Act] { b.acts.filter { $0.job == nil && !tucked.contains(b.key($0)) } }
        // 一个回复里连着几轮只用工具、没说话的：工具合成一行，放到下一段里显示
        var carry: [ObjectIdentifier: [Act]] = [:], folded = Set<ObjectIdentifier>(), pending: [Act] = []
        for (i, b) in all.enumerated() {
            let me = ObjectIdentifier(b)
            if !pending.isEmpty { carry[me] = pending; pending = [] }
            if i + 1 < all.count, joined.contains(ObjectIdentifier(all[i + 1])), !all[i + 1].acts.isEmpty,
               b.shown.isEmpty, b.trouble == nil, !b.acts.isEmpty, !b.mine {
                folded.insert(me)
                pending = (carry[me] ?? []) + steps(b)
            }
        }
        // 一个回复（连着的几段）：朗读、复制这些放在最后一段有字、没出错的那段下面，复制的是整个回复
        var whole: [ObjectIdentifier: String] = [:], sources: [ObjectIdentifier: [Source]] = [:], run: [Bubble] = []
        // 还在写的那一段：它的字一直在变，这里一个字都不读。读了的话每出一个字，这一整页所有消息都要重排一遍，消息一多就卡
        let writing = home.writing || home.helping ? newest.flatMap { $0.mine ? nil : $0 } : nil
        func close() {
            if let writing, run.contains(where: { $0 === writing }) { run = []; return }      // 还在写的那个回复：写完再算
            if let owner = run.last(where: { !$0.shown.isEmpty && $0.trouble == nil }) {
                whole[ObjectIdentifier(owner)] = run.map(\.shown).filter { !$0.isEmpty }.joined(separator: "\n\n")
            }
            let from = Source.merge(run.flatMap(\.sources))      // 写得太长被截住的那段没有按钮，出处照样要有
            if !from.isEmpty, let host = run.last(where: { !$0.shown.isEmpty }) { sources[ObjectIdentifier(host)] = from }
            run = []
        }
        for b in all {
            if !joined.contains(ObjectIdentifier(b)) { close() }
            if !b.mine { run.append(b) } else { close() }
        }
        close()
        var owners = Set(whole.keys)
        if home.writing, let live = newest { owners.remove(ObjectIdentifier(live)) }      // 还在写的那个回复：写完再标时间，不跟着跳
        var gifts: [UUID: [FaceMark]] = [:]
        for b in all {
            guard let g = b.gave else { continue }
            gifts[g.to, default: []].removeAll { $0.by == b.who }      // 一家一句只留最后贴的
            gifts[g.to, default: []].append(FaceMark(face: g.face, by: b.who))
        }
        return Prep(last: every.last { home.current === $0 || !$0.nod }?.id, gifts: gifts, joined: joined, carry: carry, folded: folded, whole: whole, sources: sources, deeds: deeds, tucked: tucked, busy: busy, stamps: Talk.stamps(all, mode: paint.time, owners: owners))
    }

    /// 还在等它回、它还在写
    private var replying: Bool { home.writing || home.holding || home.helping }

    /// 回完了、也不打字了，底下还垫着一片空白（刚发的那句顶在最上面时垫的）：收掉，让最后一句落回输入框上面
    private func settle() {
        tail.owed = false
        guard tail.anchor != nil, tail.space > 1, !replying, !keys else { return }
        guard tail.still, tail.pending == nil else { tail.owed = true; return }      // 还在滚、刚发的那句还没顶到位：停下来再收
        tail.mark("settle")
        guard tail.floor <= tail.room + 20, home.foot == nil else { tail.anchor = nil; return }      // 正往上翻着看前面的：只把空白拿掉，不把人拽回底下
        withAnimation(Motion.pick(.smooth(duration: 0.35))) { tail.anchor = nil }
        DispatchQueue.main.async { withAnimation(Motion.pick(.smooth(duration: 0.35))) { tail.reader?.scrollTo(Talk.endID, anchor: .bottom) } }
    }

    /// 一轮只用了工具、没说话也没想，工具又并到后面那行去了：这一段什么都不画，间隔也不留（不然「思考过程」下面平白空一截）
    private func hollow(_ b: Bubble, _ p: Prep) -> Bool {
        !b.mine && p.folded.contains(ObjectIdentifier(b)) && p.deeds[ObjectIdentifier(b)] == nil && b.shown.isEmpty && b.trouble == nil && b.log.isEmpty && !b.cue && !b.acts.isEmpty && !home.isGroup
            && (b.thought.isEmpty || home.off.contains(.thought)) && !b.acts.contains { home.shows($0, in: b) && !p.tucked.contains(b.key($0)) } && home.current !== b && home.head !== b
    }

    private func rows(_ some: ArraySlice<Bubble>, _ p: Prep) -> some View {
        let newest = p.last, joined = p.joined, carry = p.carry, folded = p.folded, whole = p.whole, stamps = p.stamps
        let left = paint.left
        let pinned = tail.anchor      // 刚发的是哪句：量它的位置
        return ForEach(some) { b in
            if home.current === b || !b.nod {      // 只贴了个表情、没说话的那段：不占一行
                VStack(spacing: 4) {
                    if let d = stamps.above[ObjectIdentifier(b)] { TimeMark(date: d, edge: .center).padding(.bottom, 8) }      // 隔了一阵：中间标一下时间
                    Row(bubble: b, last: b.id == newest, earlier: carry[ObjectIdentifier(b)] ?? [], folded: folded.contains(ObjectIdentifier(b)), whole: whole[ObjectIdentifier(b)], sources: p.sources[ObjectIdentifier(b)] ?? [], head: !joined.contains(ObjectIdentifier(b)), gifts: p.gifts[b.id] ?? [], deeds: p.deeds[ObjectIdentifier(b)] ?? [], tucked: p.tucked, going: p.busy == ObjectIdentifier(b)).risen(b.up)
                        .modifier(Pickable(bubble: b))
                    if let d = stamps.below[ObjectIdentifier(b)] { TimeMark(date: d, edge: b.mine && !left ? .trailing : .leading) }      // 这一段最下面的时间
                }
                .padding(.top, joined.contains(ObjectIdentifier(b)) ? (hollow(b, p) ? 0 : 10) - paint.gap : 0)      // 一回复里的几段挨着，不按一句一句隔开
                .onGeometryChange(for: CGFloat?.self) { [on = pinned == b.id] g in on ? g.frame(in: .named("talk")).minY : nil } action: { y in
                    guard let y else { return }
                    tail.top = y
                    tail.mark("top")
                    if tail.pending == b.id { let id = b.id; DispatchQueue.main.async { lift(id) } }      // 量到了：等垫的空白跟着排好，下一拍顶上去
                }
                .id(b.id)
            }
            if b.id == home.recap?.upTo { RecapMark() }      // 这句以前的压成了前情提要
        }
    }
}

/// 屏幕上看得见的是哪几句：转屏把聊天页换掉以后，还停在那儿。只有 iPad 会换，iPhone 上不白算
private struct SeenLines: ViewModifier {
    @Environment(Home.self) private var home
    let follow: Bool      // 正停在最底下
    static let on = UIDevice.current.userInterfaceIdiom == .pad
    func body(content: Content) -> some View {
        if SeenLines.on {
            content.onScrollTargetVisibilityChange(idType: UUID.self, threshold: 0.001) { home.inView = $0 }
                .onChange(of: follow, initial: true) { _, now in home.atEnd = now }
        } else { content }
    }
}

/// 聊天上下两头。系统的做法是在顶栏、输入框后面糊一条毛玻璃，底是照片时就露出一条硬边。
/// 这里让字自己淡掉，照片原样。气泡选了磨砂、玻璃的不能套遮罩（套了就不透了），用系统那种渐渐糊掉的
private struct Edges: ViewModifier {
    let fade: Bool
    func body(content: Content) -> some View {
        if fade {
            content.scrollEdgeEffectHidden(true, for: .all).mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 16)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 16)
                }
            }
        } else {
            content.scrollEdgeEffectStyle(.soft, for: .all)
        }
    }
}

/// 刚发的那句顶到最上面：那句下面的内容不够一屏时，底下垫一块空的补到一屏（不垫的话滚不上去）
@Observable final class Tail {
    var anchor: UUID?           // 垫的是哪一句
    var top: CGFloat = 0        // 那句的顶在内容里的位置
    var end: CGFloat = 0        // 真内容的底在哪
    var room: CGFloat = 0       // 屏幕上能看的高度
    var tall: CGFloat = 0       // 见过的最高的可视高度（键盘收着的时候）：垫空白按它垫，键盘起落都不用重垫
    @ObservationIgnored var floor: CGFloat = 0  // 真内容的底（垫的空白不算），现在在屏幕上那一层里的位置（比 room 大就是底下还有没露出来的）
    @ObservationIgnored var pending: UUID?      // 还没顶上去的那句
    @ObservationIgnored var reader: ScrollViewProxy?      // 滚到哪一句用的
    @ObservationIgnored var busy = false        // 人正在拖、还在滑
    @ObservationIgnored var still = true        // 没在滚（手没碰、也没有动画在滚）
    @ObservationIgnored var owed = false        // 该收底下的空白了，等手停下来
    @ObservationIgnored var pulled = false      // 手翻过（刚打开、自己滚的不算翻到头）
    @ObservationIgnored var opened: UUID?       // 打开以后已经停到过底下的是哪段
    @ObservationIgnored var turn = 0            // 第几次挪地方：手一碰、又要去别处，前一次还没补完的就不补了
    @ObservationIgnored var leaping = false     // 正跳到以前某一句，还没到
    @ObservationIgnored var held = false        // 正把最底下那句留在底下（键盘还在起落）
    @discardableResult func move() -> Int { turn += 1; held = false; return turn }
    var space: CGFloat { anchor == nil ? 0 : max(0, (max(tall, room) - (end - top) - 22).rounded()) }      // 22：内容底下留的边

    // 下面几样只给自动测试看：滚动出了毛病时，把里头的数字和先后做了什么露在一个看不见的标签上
    static let debug = ProcessInfo.processInfo.arguments.contains("-chatFirst")
    var events: [String] = []
    func mark(_ what: String) {
        guard Tail.debug else { return }
        events.append(what)
        if events.count > 16 { events.removeFirst() }
    }
    /// 每次滚动停、起，接上更早的时候，记下滚到哪、一共多高（只给自动测试看）
    @ObservationIgnored var y: CGFloat = 0
    @ObservationIgnored var high: CGFloat = 0
    var trail: [String] = []
    func track(_ what: String) {
        guard Tail.debug else { return }
        trail.append("\(what)@\(Int(y))/\(Int(high))")
        if trail.count > 120 { trail.removeFirst() }
    }
    var note: String { "a\(anchor == nil ? 0 : 1) t\(Int(top)) e\(Int(end)) r\(Int(room)) h\(Int(tall)) f\(Int(floor)) s\(Int(space)) " + events.joined(separator: ".") }
}

private struct TailSpace: View {
    @Environment(Home.self) private var home
    let tail: Tail
    var body: some View {
        if Tail.debug {
            Color.clear.frame(height: max(1, tail.space))
                .accessibilityElement().accessibilityIdentifier("tail.debug").accessibilityLabel(tail.note).accessibilityValue(([String(home.playing?.id ?? 0)] + tail.trail).joined(separator: " "))      // 打头那个数：记着正开着哪个小应用，0 是没有
        } else {
            Color.clear.frame(height: tail.space)
        }
    }
}

private extension View {
    func risen(_ up: Bool) -> some View { opacity(up ? 1 : 0).offset(y: up ? 0 : 14) }
}

/// 现在是哪天：过了零点、换了时区、第二天再打开，读过它的页面跟着重画（系统那条通知睡着时攒着，一醒就到）
@Observable final class Daybreak {
    static let shared = Daybreak()
    private(set) var key = DayKey.key(.now)
    private init() {
        for n in [UIApplication.significantTimeChangeNotification, UIApplication.willEnterForegroundNotification] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.turn() } }
        }
    }
    private func turn() { let k = DayKey.key(.now); if k != key { key = k } }
}

/// 聊天里的时间：今天只写几点几分，别的日子带上日期
private struct TimeMark: View {
    let date: Date
    let edge: Alignment
    var tap: Bit? = nil      // 样例里：点它改哪一块
    var body: some View {
        let _ = Daybreak.shared.key
        Text(Calendar.current.isDateInToday(date) ? date.formatted(.dateTime.hour().minute().locale(.shown))
                                                  : date.moment())
            .font(.ui(.caption2)).foregroundStyle(.secondary).monospacedDigit()
            .modifier(TapIf(bit: tap))
            .frame(maxWidth: .infinity, alignment: edge)
    }
}

private struct TapIf: ViewModifier {
    let bit: Bit?
    func body(content: Content) -> some View {
        if let bit { content.modifier(Tappable(bit: bit, corner: 8)) } else { content }
    }
}

/// 改外观时样例用的几句话。只在内存里，不进对话、不存盘
private struct Demo {
    let start = Date.now.addingTimeInterval(-1500)
    let ask = Bubble(mine: true, text: String(localized: "今晚想听点轻松的歌"))
    let thinking = Bubble(mine: false)
    let reply = Bubble(mine: false, text: String(localized: "（把灯调暗了一点）\n好，给你挑了两首：\n\n- **晚风**\n- 慢慢\n\n> 轻一点的，适合收尾。\n\n```\nplay(\"晚风\")\n```\n\n详情见[歌单](https://example.com)。"))
    let photo = Bubble(mine: true)
    let file = Bubble(mine: true)
    let quoted = Bubble(mine: true, text: String(localized: "就第一首吧"))
    let tools = Bubble(mine: false)

    init() {
        thinking.doing = String(localized: "正在查找歌曲")
        reply.thought = String(localized: "对方想放松，挑两首节奏慢的。")
        quoted.quote = String(localized: "AI：晚风")
        file.files = [String(localized: "歌单.pdf")]
        tools.acts = [Act(id: "demo", name: "music", input: "{}", result: String(localized: "已播放"))]
    }
}

/// 改外观时聊天页上摆的一整套样例：你的消息、思考、AI 回复（带列表、引用、代码、链接）、图片、引用、工具调用、卡片、时间。
/// 用的是真的那套画法，点哪个改哪个；里面的按钮这时候不让点
private struct DemoChat: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    @State private var set = Demo()

    var body: some View {
        if paint.time == "gap" { TimeMark(date: set.start, edge: .center, tap: .time) }
        Row(bubble: set.ask, last: false)
        if paint.time == "group" { TimeMark(date: set.start, edge: paint.left ? .leading : .trailing, tap: .time) }
        Row(bubble: set.thinking, last: false)
        Row(bubble: set.reply, last: false, head: false).padding(.top, 10 - paint.gap)
        if !set.photo.pictures.isEmpty { Row(bubble: set.photo, last: false) }
        Row(bubble: set.file, last: false)
        Row(bubble: set.quoted, last: false)
        Row(bubble: set.tools, last: false, head: false)
        VStack(alignment: .leading, spacing: 4) {
            Label("提醒", systemImage: "bell").font(.ui(.footnote).weight(.semibold))
            Text("明天 08:00 · 取快递").font(.ui(.footnote))
        }
        .foregroundStyle(.secondary)
        .padding(12)
        .frame(maxWidth: 340, alignment: .leading)
        .card()
        .modifier(Tappable(bit: .surface, corner: 16))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 10 - paint.gap)
        .onAppear { if set.photo.pictures.isEmpty, let n = home.demoPicture() { set.photo.pictures = [n] } }
    }
}

extension Talk {
    /// 时间标在哪：gap＝跟上一句隔了十分钟以上，在这句上面的中间标一下；group＝每一段（你连着发的几句、AI 的一个回复）最下面标；none＝不标
    static func stamps(_ all: [Bubble], mode: String, owners: Set<ObjectIdentifier>) -> (above: [ObjectIdentifier: Date], below: [ObjectIdentifier: Date]) {
        var above: [ObjectIdentifier: Date] = [:], below: [ObjectIdentifier: Date] = [:]
        if mode == "gap" {
            var prev: Date?
            for b in all {
                guard let at = b.at, b.log.isEmpty, !b.cue else { continue }
                if let p = prev, at.timeIntervalSince(p) >= 600 { above[ObjectIdentifier(b)] = at }
                prev = at
            }
        } else if mode == "group" {
            for (i, b) in all.enumerated() {
                guard let at = b.at, b.log.isEmpty, !b.cue else { continue }
                if b.mine {
                    if i + 1 >= all.count || !all[i + 1].mine { below[ObjectIdentifier(b)] = at }      // 你连着发的最后一句
                } else if owners.contains(ObjectIdentifier(b)) { below[ObjectIdentifier(b)] = at }     // AI 这个回复里放按钮的那段
            }
        }
        return (above, below)
    }
}

private struct Hello: View {
    @Environment(Home.self) private var home

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(home.mind == nil ? "连接 AI 服务后，\n就可以开始对话。" : "想问什么，\n想做什么？").font(.ui(.largeTitle).weight(.semibold)).lineSpacing(5)
            if home.mind == nil {      // 主题的字色别盖住按钮上的白字
                Button { home.choosing = true } label: { Text("添加 AI 连接").foregroundStyle(.white).padding(.horizontal, 8) }
                    .buttonStyle(.glassProminent).controlSize(.large).accessibilityIdentifier("连接")
            }
        }
        .frame(maxWidth: Talk.column, alignment: .leading).frame(maxWidth: .infinity).padding(.horizontal, 24)
    }
}

private struct Row: View {
    /// 一条回复拆成几个气泡：只在它写的分条处切（一条里的换行、动作和话都留在一起）。已经出来的不会再变
    /// n：原文里的第几条（藏起来的、空的也占号，表情按它贴）
    static func pieces(_ text: String, live: Bool = false, hideActs: Bool = false) -> [(n: Int, text: String)] {
        if Home.splitMode == "one" { return [(n: 0, text: Home.plain(text))] }
        var parts = text.split(separator: Home.split, omittingEmptySubsequences: false).enumerated().map { (n: $0.offset, text: $0.element.trimmingCharacters(in: .whitespacesAndNewlines)) }
        if hideActs { parts = parts.filter { !$0.text.split(separator: "\n").allSatisfy { Piece.isAct($0) } } }
        // 还在写：末尾可能是半截的 <split>，先藏起来
        if live, var last = parts.last?.text {
            for k in stride(from: 7, through: 1, by: -1) where last.hasSuffix(String("<split>".prefix(k))) {
                last = String(last.dropLast(k)).trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
            parts[parts.count - 1].text = last
        }
        let kept = parts.filter { !$0.text.isEmpty }
        if kept.isEmpty { return [(n: 0, text: text)] }
        return kept
    }

    /// 贴在这一条上的；那一条现在没单独显示（合并成一条、动作藏起来了）：挂在最后一条上
    private func stuck(_ i: Int, _ parts: [(n: Int, text: String)]) -> [FaceMark] {
        guard !bubble.marks.isEmpty else { return [] }
        let seen = Set(parts.map { $0.n }), mine = parts[i].n, last = i == parts.count - 1
        return bubble.marks.filter { m in
            let at = m.part ?? 0
            return seen.contains(at) ? at == mine : last
        }
    }

    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    let bubble: Bubble
    let last: Bool
    var earlier: [Act] = []      // 前面几轮只用了工具的：并到这一段的那行里
    var folded = false           // 这一段的工具并到后面那段去了：这里不再出一行
    var whole: String? = nil     // 有就是这个回复里放按钮的那段：整个回复的字（复制用）；朗读、重说这些只在这里出一次
    var sources: [Source] = []   // 这个回复的网页出处：底下一行「来源」
    var head = true              // 是这个回复的头一段（头像、名字只在这里标一次）
    var gifts: [FaceMark] = []   // AI 给这句（对方说的）贴的表情
    var deeds: [DeedCard.Item] = []      // 这个回复里办成的几件事：并成一张卡摆在这一段
    var tucked: Set<String> = []         // 并进卡里了的，这里不再单独出
    var going = false                    // 那张卡的回复还在往下做
    /// 「调用工具」那一行写哪几步：发表情的、自己有张卡的不重复写
    private var steps: [Act] { (earlier + bubble.acts.filter { $0.job == nil && !tucked.contains(bubble.key($0)) }).filter { $0.name != "send_sticker" } }
    @AppStorage("showUsage") private var showUsage = false
    private struct Facing: Identifiable { let id = UUID(); var part: Int; var stuck: [FaceMark] }
    @State private var facing: Facing?      // 正在给第几条挑表情
    @State private var asking = 0      // 要删的不止这一条（连着后面的回复）：先说清删几条

    var body: some View {
        if !bubble.log.isEmpty {      // 通话记录：居中一个小胶囊
            Label(Call.shownLog(bubble.log), systemImage: bubble.log.hasPrefix("通话时长") ? "phone" : "phone.down")
                .font(.ui(.footnote)).foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.fill.tertiary, in: .capsule)
                .frame(maxWidth: .infinity)
                .accessibilityLabel(String(localized: "语音通话，\(Call.shownLog(bubble.log))"))
        } else if bubble.cue, bubble.text.hasPrefix(Night.mark) {      // 陪睡记录：一张小卡
            VStack(alignment: .leading, spacing: 4) {
                Label("陪睡记录", systemImage: "moon.zzz").font(.ui(.footnote).weight(.semibold))
                Text(bubble.text.dropFirst(Night.mark.count).replacingOccurrences(of: "；", with: "\n")).font(.ui(.footnote))
            }
            .foregroundStyle(.secondary)
            .padding(12)
            .frame(maxWidth: 340, alignment: .leading)
            .card()
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
        } else if bubble.cue {      // 新家替 AI 起的头：一行说明，不当成她说的
            Label("预约的语音通话已接通", systemImage: "phone.arrow.down.left")
                .font(.ui(.footnote)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        } else if bubble.mine {
            VStack(alignment: paint.left ? .leading : .trailing, spacing: 6) {
                if let q = bubble.quote {
                    Text(Past.plain(String(q.drop { $0 != "：" }.dropFirst()))).font(.ui(.footnote)).foregroundStyle(.secondary).lineLimit(2)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .overlay(alignment: .leading) { Capsule().fill(.tint.opacity(0.5)).frame(width: 2) }
                        .accessibilityLabel(String(localized: "引用：\(q)"))
                }
                if !bubble.pictures.isEmpty { PictureStrip(names: bubble.pictures).allowsHitTesting(!home.editingChat).modifier(Tappable(bit: .mine, corner: paint.corner + 5)) }
                if !bubble.meme.isEmpty { MemeView(id: bubble.meme).allowsHitTesting(false) }
                ForEach(bubble.files, id: \.self) { AttachmentCard(name: $0, id: bubble.fileID($0), far: bubble.far).allowsHitTesting(!home.editingChat).modifier(Tappable(bit: .surface, corner: 16)) }
                if !bubble.voice.isEmpty { VoiceNote(bubble: bubble) }
                else if !bubble.text.isEmpty {
                    Mine(text: bubble.text).foregroundStyle(paint.mineInk.color)
                        .tint(paint.mineInk.color)      // 网址跟字一个颜色：主题色的字放在主题色的气泡上看不见
                        .accessibilityHint("你发送的")      // 读屏读完原话再说是谁说的（原话不改，找得到）
                        .padding(.horizontal, paint.pad).padding(.vertical, (paint.pad * 0.62).rounded())
                        .background { BubbleFill(color: paint.mine.color, ink: paint.mineInk.color, pattern: paint.minePattern, corner: paint.corner, style: paint.bubbleStyle, alpha: paint.alpha) }
                        .contentShape(.contextMenuPreview, .rect(cornerRadius: paint.corner))
                        .contextMenu { if !home.editingChat { copy() } }
                        .modifier(Tappable(bit: .mine, corner: paint.corner + 5))
                }
                if !gifts.isEmpty { FaceChips(bubble: bubble, marks: gifts).padding(.top, bubble.voice.isEmpty && bubble.text.isEmpty ? 0 : -14).padding(.horizontal, 10) }
                if bubble.called { Label("语音通话", systemImage: "phone").font(.ui(.caption2)).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: paint.left ? .leading : .trailing).padding(paint.left ? .trailing : .leading, 48)
            .modifier(askRemove)
        } else if !bubble.text.isEmpty || thinks || bubble.trouble != nil || bubble.acts.isEmpty || !bubble.acts.isEmpty {
            let who = home.author(bubble)
            VStack(alignment: .leading, spacing: 10) {
                if home.members.count > 1 || (head && (paint.names || paint.avatar)) { header(who).modifier(Tappable(bit: .header, corner: 8)) }      // 群里：是哪一家说的；单聊里要显示头像、名字时，每个回复开头标一次
                if thinks { Mull(bubble: bubble, live: home.head === bubble).allowsHitTesting(!home.editingChat).modifier(Tappable(bit: .thinking, corner: 8)) }
                if !bubble.shown.isEmpty {
                    // 分条显示：一行一个气泡（只是显示，存的还是一整条）
                    let parts = Row.pieces(bubble.shown, live: home.writing && home.current === bubble, hideActs: paint.act == "hide")
                    ForEach(Array(parts.enumerated()), id: \.offset) { i, part in
                        let stuck = self.stuck(i, parts)
                        Words(text: part.text).foregroundStyle(paint.theirInk.color).environment(\.flowing, home.writing && home.current === bubble)
                            .accessibilityHint(String(localized: "\(who)说的"))
                            .padding(.horizontal, paint.theirs == nil ? 0 : paint.pad).padding(.vertical, paint.theirs == nil ? 0 : (paint.pad * 0.62).rounded())
                            .background { if let c = paint.theirs { BubbleFill(color: c.color, ink: paint.theirInk.color, pattern: paint.theirPattern, corner: paint.corner, style: paint.bubbleStyle, alpha: paint.alpha, who: 1) } }
                            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: paint.theirs == nil ? 12 : paint.corner).inset(by: paint.theirs == nil ? -8 : 0))      // 没气泡的字贴着边：往外让一点，圆角才不会切掉头一个字
                            .contextMenu {
                                if !home.editingChat {
                                    if Reaction.on, bubble.trouble == nil, home.current !== bubble { FaceMenu(home: home, bubble: bubble, part: part.n, stuck: stuck) { facing = Facing(part: part.n, stuck: stuck) } }
                                    copy(parts.count > 1 ? part.text : nil)
                                }
                            }
                            .modifier(Tappable(bit: .theirs, corner: paint.theirs == nil ? 10 : paint.corner + 5))
                        if !stuck.isEmpty { FaceChips(bubble: bubble, marks: stuck).padding(.top, paint.theirs == nil ? -4 : -18).padding(.leading, paint.theirs == nil ? 0 : 10) }      // 有气泡的挂在气泡下沿上
                    }
                }
                if bubble.trouble == nil, bubble.acts.isEmpty, bubble.shown.isEmpty || !bubble.doing.isEmpty, bubble.gave == nil || home.current === bubble {
                    HStack(spacing: 10) {
                        ThinkMark(style: paint.think)
                        if !bubble.doing.isEmpty { Text(bubble.doing).font(.ui(.subheadline)).monospacedDigit().contentTransition(.numericText()).modifier(Shimmer(on: true)) }
                    }
                    .foregroundStyle(.secondary)
                    .modifier(Tappable(bit: .thinking, corner: 8))
                }
                if !deeds.isEmpty { DeedCard(items: deeds, live: going).transition(deeds.count > 1 ? AnyTransition.opacity : AnyTransition.rise) }      // 头一件先单独摆出来过的：原地换成并好的这张，不再浮一遍
                ForEach(bubble.acts.filter { home.shows($0, in: bubble) && !tucked.contains(bubble.key($0)) }) { Trace(bubble: bubble, act: $0).transition(AnyTransition.rise) }      // 先给结果
                // 发表情不算「调用工具」：那张图自己就在上面，不再多出一行
                if !folded, !steps.isEmpty { Steps(acts: steps, live: home.writing && home.current === bubble).allowsHitTesting(!home.editingChat).modifier(Tappable(bit: .words, corner: 8)) }      // 调用了哪些工具：做的时候一步步看得见，做完收起
                if !sources.isEmpty { SourceRow(sources: sources).allowsHitTesting(!home.editingChat) }
                if whole != nil || bubble.edited || bubble.versions.count > 1, !bubble.text.isEmpty, !(home.writing && (home.current === bubble || home.head === bubble)), bubble.trouble == nil { foot }
                if let t = bubble.trouble {
                    HStack(spacing: 12) {
                        Text(t.words).foregroundStyle(.secondary)
                        if last {
                            // 密钥不对，再试多少次都一样：直接去换（存过再打开的只剩那句话，照字认）
                            if t == .key || [Trouble.key.words, "密钥不正确"].contains(t.words), let m = home.minds.first(where: { $0.id == bubble.who }) ?? home.mind, let p = Provider.all.first(where: { $0.id == m.keyID }) { Button("更新密钥") { home.connecting = p } }
                            // 这个模型没有了：也一样，直接去换
                            if t.words == Trouble.noModel, let m = home.minds.first(where: { $0.id == bubble.who }) ?? home.mind { Button("更换模型") { home.profile = m.id } }
                            if !home.gone(bubble) { Button("再试一次") { home.again() } }
                        }
                    }
                    .font(.ui(.subheadline))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .sheet(item: $facing) { FaceSheet(bubble: bubble, part: $0.part, stuck: $0.stuck).modifier(Follow()) }
        }
    }

    /// 回复开头：头像、名字
    private func header(_ who: String) -> some View {
        let by = Crowd.author(bubble, members: home.members), speaker: Mind? = home.members.count > 1 ? home.minds.first { $0.id == by } ?? home.parted(by) : home.said(bubble)
        return HStack(spacing: 6) {
            if paint.avatar, let speaker { Avatar(mind: speaker, side: 22).accessibilityHidden(true) }
            if home.members.count > 1 || paint.names { Text(who).font(.ui(.caption).weight(.semibold)).foregroundStyle(.secondary) }
        }
    }

    /// 回答下面一行小字：用了多少、第几版、改过没有；最后一句还有重新说、念出来
    private var foot: some View {
        HStack(spacing: 2) {
            if showUsage, let u = bubble.usage { Text(u.words).padding(.trailing, 8) }
            if bubble.called { Label("语音通话", systemImage: "phone").labelStyle(.titleAndIcon) }
            if bubble.edited { Text("已编辑") }
            if bubble.versions.count > 1 {
                HStack(spacing: 4) {
                    Button { home.pick(bubble, bubble.pick - 1) } label: { Image(systemName: "chevron.left") }.disabled(bubble.pick == 0).accessibilityLabel("上一版")
                    Text("\(bubble.pick + 1)/\(bubble.versions.count)").monospacedDigit()
                    Button { home.pick(bubble, bubble.pick + 1) } label: { Image(systemName: "chevron.right") }.disabled(bubble.pick == bubble.versions.count - 1).accessibilityLabel("下一版")
                }
            }
            if last, !home.writing, bubble.by != "guide", !home.gone(bubble) {      // 重新说只给最后一句：重说前面的，后面就对不上了
                Button { home.again() } label: { Image(systemName: "arrow.clockwise").frame(minWidth: 32, minHeight: 32).contentShape(.rect) }.accessibilityLabel("重新生成")
            }
            Button { take(whole ?? bubble.shown) } label: { Image(systemName: "doc.on.doc").frame(minWidth: 32, minHeight: 32).contentShape(.rect) }.accessibilityLabel("复制")      // 复制整个回复，不用长按也找得到
            Button { home.read(bubble) } label: { Image(systemName: home.reading == bubble.id ? "stop.circle" : "speaker.wave.2").frame(minWidth: 32, minHeight: 32).contentShape(.rect) }.accessibilityLabel(home.reading == bubble.id ? "停止朗读" : "朗读")
        }
        .font(.ui(.footnote)).foregroundStyle(.secondary).buttonStyle(.plain)
        .opacity(home.editingChat ? 0 : 1)
    }

    private var thinks: Bool { !bubble.thought.isEmpty && !home.off.contains(.thought) }      // 设置里没这个开关了，跟 AI 说一句还能关
    /// 放到剪贴板上：自己说的原样，AI 说的去掉记号
    private func take(_ s: String) {
        UIPasteboard.general.string = bubble.mine ? s : Passage.copied(s, hide: paint.act == "hide")
        home.flash(String(localized: "已复制"), ok: true)
    }

    /// piece：分成几个气泡的，长按的是哪一段（引用只引那一段）
    private func copy(_ piece: String? = nil) -> some View {
        Group {
            Button("复制", systemImage: "doc.on.doc") { take(piece ?? bubble.shown) }      // 长按哪一段就复制哪一段；整条的用底下那个图标
            if !(piece ?? bubble.shown).isEmpty { Button("选择文字", systemImage: "text.cursor") { home.selecting = Passage(piece ?? bubble.shown, mine: bubble.mine, hide: paint.act == "hide") } }
            Button("引用", systemImage: "quote.opening") { home.quoting = (piece ?? bubble.text, bubble.mine, bubble.id) }
            Button("编辑", systemImage: "pencil") { home.lineEdit = bubble }
            Button("删除", systemImage: "trash", role: .destructive) {
                let n = home.removalCount([bubble])
                if n > 1 { asking = n } else { withAnimation(Motion.pick(.default)) { home.remove(bubble) } }
            }
        }
    }

    /// 删自己的话会连着后面的回复：确认框
    fileprivate var askRemove: some ViewModifier { RemoveAsk(count: $asking, bubble: bubble) }
}

private struct RemoveAsk: ViewModifier {
    @Environment(Home.self) private var home
    @Binding var count: Int
    let bubble: Bubble
    @Environment(\.horizontalSizeClass) private var width

    func body(content: Content) -> some View {
        let on = Binding { count > 0 } set: { if !$0 { count = 0 } }
        if width == .regular {      // iPad：操作菜单会指着整行的中间弹，跟那条消息对不上；改成屏幕中间的提示框
            content.alert("删除 \(count) 条消息？", isPresented: on) { go; Button("取消", role: .cancel) {} } message: { note }
        } else {
            content.confirmationDialog("删除 \(count) 条消息？", isPresented: on, titleVisibility: .visible) { go } message: { note }
        }
    }

    private var go: some View {
        Button("删除 \(count) 条消息", role: .destructive) {
            let n = home.removalCount([bubble])
            if n == count { withAnimation(Motion.pick(.default)) { home.remove(bubble) } } else { Task { try? await Task.sleep(for: .milliseconds(400)); count = n } }      // 这期间又多了回复：按新的条数再问一次
        }
    }
    private var note: Text { Text("此消息及其后的 AI 回复将一并删除，其中的提醒和预约也会取消。删除后几秒内可以撤销。") }
}

/// 它想了什么、做了什么：平时一行灰字，点开看全部
private struct Mull: View {
    let bubble: Bubble
    let live: Bool
    @State private var open = false


    nonisolated static func line(_ thought: String) -> String {
        let last = thought.suffix(400).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.last { !$0.isEmpty } ?? ""
        let words = String(last.trimmingPrefix("- "))
        if words.isEmpty { return "正在思考" }
        return codey(words) ? "正在写代码" : words
    }

    /// 像不像一行代码：以标签、花括号这类开头，以 function、const 这类词开头，或者 { } ; = < > | & 占了不少
    nonisolated static func codey(_ s: String) -> Bool {
        if let f = s.first, "<{}#@$/".contains(f) { return true }
        if ["function ", "const ", "let ", "var ", "return ", "import ", "class ", "if (", "for (", "} else", "def ", "public ", "private "].contains(where: { s.hasPrefix($0) }) { return true }
        let hard = s.filter { "{};=<>|&".contains($0) }.count
        return hard >= 2 && hard * 15 >= s.count
    }

    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 5) {
                Text(live ? "正在思考" : "思考过程").lineLimit(1).contentTransition(.opacity).modifier(Shimmer(on: live))      // 想的时候不把想的字一行行摆出来，只写「正在思考」；想完了是「思考过程」，点开看全文
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
            }
            .font(.ui(.footnote)).foregroundStyle(.secondary).padding(.vertical, 4).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(live ? "正在思考" : "思考过程")
        .sheet(isPresented: $open) {
            NavigationStack {
                ScrollView { Words(text: bubble.thought).frame(maxWidth: .infinity, alignment: .leading).padding(22) }
                    .font(.ui(.body)).foregroundStyle(.primary)
                    .defaultScrollAnchor(live ? .bottom : .top, for: .initialOffset)
                    .navigationTitle("思考过程").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { open = false } } }
            }
            .modifier(Follow())
            .presentationDetents([.medium, .large])
        }
    }
}

private struct Composer: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    @Environment(\.scenePhase) private var phase
    @State private var text = ""
    @State private var restoring = false      // 正在放回草稿：这次变化不是她打的
    @State private var sent = 0
    /// 别处放进来的话（跟进的那件事原对话没了）：她没在打字才放
    private func takePrefill() {
        guard !home.prefill.isEmpty else { return }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { text = home.prefill }
        home.prefill = ""
    }
    @State private var items: [PhotosPickerItem] = []
    @State private var picked: [Data] = []
    @State private var docs: [String] = []      // 挑好还没发的文件（「资料」里的文件名）
    @State private var reading = false          // 正在读刚挑的文件（长的 PDF、录音要一会儿）
    @State private var memeOpen = false         // 表情面板开着
    @State private var importing: Task<Void, Never>?
    @State private var stage = Home.Stage()      // 这一个输入框。导图要一会儿，中间可能回了首页、转了屏：导完先看它还在不在
    @State private var seat: UUID?      // 手里这份草稿是哪一段的（换对话时，id 先变，草稿后换）
    @State private var pulling: [UUID] = []      // 哪几段对话还有图在从相册（iCloud）导进来（一批记一次）
    @State private var choosingPhotos = false
    @State private var shooting = false
    @State private var filing = false
    @AppStorage("returnSends") private var returnSends = true      // 回车直接发送；关了回车是换行
    @State private var keyed: (at: Date, shift: Bool)?      // 刚在实体键盘上按了回车，按没按着 Shift
    let said: () -> Void
    @FocusState private var focused: Bool
    @State private var keyboard = false      // 有的系统版本焦点不更新，键盘起来也算在打字
    @State private var typing = false        // 点进来了但键盘没起来（接着实体键盘）：过一小会儿也算在打字
    /// 点了小组件的「语音提问」：进来直接开始录语音消息（说话转文字用键盘自带的）
    private func listenFromWidget() {
        guard home.dictateWaiting else { return }
        guard canRecord else { if here { home.dictateWaiting = false }; return }      // 正忙着：这次不录，也别留到下次
        let chat = home.id
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            if home.id != chat { home.dictateWaiting = false }      // 等的这一下换了对话：不在别的对话里开麦
            guard here, home.dictateWaiting, canRecord else { return }      // 这期间离开了聊天页、或者已经在录：不开
            home.dictateWaiting = false
            recordVoice()
        }
    }
    /// 正在回复时麦克风那颗不在：点了「语音提问」这次就不录了，也别等回完突然自己录起来
    private func skipListen() {
        guard home.dictateWaiting, home.stoppable else { return }
        home.dictateWaiting = false
        home.flash(String(localized: "AI 正在回复，请稍后再试"))
    }
    /// 点了控制中心的「拍照提问」：进来直接打开相机，拍好放进输入框
    private func shootFromControl() {
        guard home.cameraWaiting else { return }
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { home.cameraWaiting = false; return }
        Task {
            try? await Task.sleep(for: .milliseconds(600))      // 等这一页进来站稳，再往上盖相机
            guard present, home.cameraWaiting else { return }
            home.cameraWaiting = false
            guard !tape.on else { return }      // 正录着音：这次不开，也别留到下次
            Talk.hideKeyboard()
            shooting = Camera.allowed(home)
        }
    }
    @State private var present = false      // 输入框这一整块在不在（正在回复时麦克风那颗会换成停止，不能拿它算）
    @State private var here = false
    @State private var tape = Recorder.shared     // 语音条。全 app 一个：iPad 转屏聊天页会重建，录着的接着录
    @State private var micFailed = false
    @State private var voiceFailed = false

    @State private var tapeHost = UUID()
    @State private var tapeStarting = false      // 点了、在等麦克风权限：这期间不再开第二次
    private var canRecord: Bool { !tape.on && !tapeStarting && !(home.writing || home.holding) }
    /// 录语音消息（整条输入框换成录音条）
    private func recordVoice() {
        guard canRecord else { return }
        if home.cutOff { return }
        guard home.mind != nil else { home.choosing = true; return }      // 还没接 AI：先带去接，别等录完了才说发不出去
        tapeStarting = true
        Talk.hideKeyboard()
        let chat = home.id
        tape.chat = chat
        Task {
            let ok = await tape.start(into: Recorder.drafts)
            tapeStarting = false
            if ok, home.id != chat { _ = tape.stop(keep: false); return }      // 等麦克风权限的时候换了对话：不在别的对话里录
            if ok { UIAccessibility.post(notification: .screenChanged, argument: nil) } else { micFailed = true }      // 读屏跳到录音条
        }
    }

    /// 麦克风：点一下录语音消息
    private var mic: some View {
        Button { recordVoice() } label: {
            Image(systemName: "mic").font(.ui(.body).weight(.medium)).foregroundStyle(.secondary)
                .frame(width: 44, height: 50).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!canRecord)
        .accessibilityLabel("录制语音消息")
        .onChange(of: home.dictateNow) { listenFromWidget() }      // 点了小组件的「语音提问」
        .onChange(of: home.prefillTurn) { takePrefill() }
        .onAppear { takePrefill() }
        .onAppear { here = true; listenFromWidget() }      // 从主屏幕、冷启动进来：聊天页这时才出来
        .onDisappear { here = false }
    }

    /// 录的时候整条输入框换成这样：取消、秒数和往左滚的音量、发送
    private var recording: some View {
        HStack(spacing: 6) {
            Button { _ = tape.stop(keep: false) } label: {
                Image(systemName: "xmark").font(.ui(.body).weight(.semibold)).foregroundStyle(.secondary).frame(width: 44, height: 50).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("取消录音")
            TimelineView(.animation) { t in
                HStack(spacing: 12) {
                    Text(Composer.clock(tape.seconds)).font(.ui(.callout).monospacedDigit())
                    Level(levels: tape.levels, lastAt: tape.lastAt, now: t.date, color: paint.accent.color)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tape.done ? "录音已达 1 分钟上限" : "正在录音")
            .accessibilityValue(Composer.clock(tape.seconds))
            .onChange(of: tape.done) { if tape.done { UIAccessibility.post(notification: .announcement, argument: String(localized: "录音已达 1 分钟上限")) } }
            dot("发送语音消息", "arrow.up", paint.accent) {
                if let v = tape.stop(keep: true) {
                    if home.sayVoice(v.file, seconds: v.seconds) { said(); sent += 1 } else { voiceFailed = true }
                }
            }
        }
        .padding(.leading, 6)
        .frame(minHeight: 50)
        .transition(.opacity)
    }

    static func clock(_ s: Double) -> String { let n = Int(s); return "\(n / 60):" + String(format: "%02d", n % 60) }

    /// 展开：在打字，或者已经有字、有图、挂着引用
    private var open: Bool { typing || keyboard || !words.isEmpty || !picked.isEmpty || !docs.isEmpty || home.quoting != nil }

    private var plus: some View {
        Menu {
            Button("照片", systemImage: "photo.on.rectangle") { choosingPhotos = true }
            if UIImagePickerController.isSourceTypeAvailable(.camera) { Button("拍照", systemImage: "camera") { shooting = Camera.allowed(home) } }
            Button("文件", systemImage: "folder") { filing = true }
            Button("表情", systemImage: "face.smiling") { memeOpen = true }
        } label: {
            Group { if let p = paint.icons["plus"] { ButtonPic(name: p, side: 30) } else { Image(systemName: "plus").font(.ui(.body).weight(.medium)).foregroundStyle(.secondary) } }
                .frame(width: 44, height: 50).contentShape(.rect)
        }
        .accessibilityLabel("添加")
    }

    private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func send() {
        guard !words.isEmpty || !picked.isEmpty || !docs.isEmpty else { return }
        guard !reading else { home.flash(String(localized: "文件仍在读取中")); return }      // 等读完一起发，不把字和文件拆成两条
        guard !pulling.contains(home.id) else { home.flash(String(localized: "图片仍在导入")); return }      // 等图导完一起发：以前是把没导完的扔了，挑的图就没了
        Home.settleKeys()
        said()
        if home.say(words, pictures: picked, files: docs) { text = ""; picked = []; docs = []; sent += 1; Home.setDraft(home.id, ""); home.typedPictures[home.id] = nil; home.typedFiles[home.id] = nil; home.keepUnsent() }
    }

    @State private var caret = 0      // 刚才改到第几个字：在一段话中间补「@」也认得出
    @State private var chosen = false      // 这一下是选好了人，不是打字

    /// 群聊里打了「@」：后面跟着的字（还没选好是谁）
    private var mentioning: String? {
        home.isGroup ? Crowd.calling(text, caret) : nil
    }

    private var mentionable: [Mind] {
        guard let q = mentioning else { return [] }
        let here = home.members.compactMap { id in home.minds.first { $0.id == id } }
        return q.isEmpty ? here : here.filter { $0.name != q && $0.name.localizedCaseInsensitiveContains(q) }      // 名字已经写全的不用再选
    }

    /// 选了谁：把「@半截」换成「@名字 」
    private func mention(_ m: Mind) {
        guard let q = mentioning else { return }
        chosen = true
        let rest = String(text.dropFirst(caret))
        text = String(text.prefix(caret).dropLast(q.count + 1)) + "@" + m.name + (rest.first?.isWhitespace == true ? "" : " ") + rest
    }

    var body: some View {
        main
            .onAppear { home.stage = stage; loadDraft(home.id); takeDrop() }
            .onDisappear {      // 转屏时新的先来、旧的后走：已经有人接手了，旧的手里那份不再写回去
                if let now = home.stage, now !== stage { return }
                home.stage = nil
                keepDraft(home.id)
            }
            .onChange(of: picked.map(\.count)) { hand() }
            .onChange(of: docs) { hand() }
            .onChange(of: phase) { if phase == .background, home.stage === stage { keepDraft(home.id); home.keepUnsent(wait: true) } }      // 挑好的图只在这一页手里：退到后台先交出去存好
            .onChange(of: home.dropTurn) { takeDrop() }
            .onChange(of: home.id) { old, new in
                if tape.on { _ = tape.stop(keep: false) }      // 正录着语音换了对话（iPad 左边点了别的）：这条不带过去，免得发进别的对话
                guard home.stage === stage else { return }      // 收在后面的那一页：走的时候存过了，手里这份可能旧了，不拿它盖；露出来时会重新拿
                Home.settleKeys()
                keepDraft(old); loadDraft(new); takeDrop()      // 换对话：这段没发的字、图留着，回来还在
            }
    }

    /// 挑好的图、文件随时交一份出去：转了屏，接手的那个输入框拿得到
    private func hand() {
        guard home.stage === stage, let seat else { return }
        home.typedPictures[seat] = picked.isEmpty ? nil : picked
        home.typedFiles[seat] = docs.isEmpty ? nil : docs
    }

    /// 这段对话里打了一半的字、挑好的图：存着
    private func keepDraft(_ chat: UUID) {
        let left = chat != home.id && chat == home.leftBlank      // 新建了还没说话就走开的：列表里没有它，也要留着
        guard chat == home.id || left || home.entries.contains(where: { $0.id == chat }) else { return }      // 刚删掉的那段：不写回去
        home.typedPictures[chat] = picked.isEmpty ? nil : picked
        home.typedFiles[chat] = docs.isEmpty ? nil : docs
        Home.setDraft(chat, text)
        home.noteUnsent(chat)
    }

    /// 分享进来的：接在打了一半的后面
    private func takeDrop() {
        guard home.stage === stage, let d = home.drop, d.chat == home.id, seat == d.chat else { return }
        home.drop = nil
        if !d.text.isEmpty { text = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? d.text : text + "\n" + d.text }
        attach(d.pictures, d.files)
    }

    /// 图、文件接在已经挑好的后面。各最多九个，多的说一声
    private func attach(_ more: [Data], _ took: [String] = []) {
        let all = Home.join(picked, docs, more, took)
        (picked, docs) = (all.pictures, all.files)
        hand()
        if UIApplication.shared.applicationState == .background { home.keepUnsent(wait: true) }      // 导完时人已经走开了：马上存，被系统收走也在
        if let s = all.over { home.flash(s) }
    }

    /// 一张张取来、缩小，放进输入框
    private func take(_ loads: [@MainActor () async -> Data?]) {
        let chat = home.id, new = home.newHere, stage = stage
        pulling.append(chat)
        importing = Task {
            defer { if let k = pulling.firstIndex(of: chat) { pulling.remove(at: k) } }
            var got: [Data] = []
            for load in loads {
                guard let d = await load() else { continue }
                if let small = await Task.detached(operation: { Home.slim(d) }).value { got.append(small) }      // 先缩小再留着
                if Task.isCancelled { return }
            }
            if got.count < loads.count { home.flash(String(localized: "\(loads.count - got.count) 张图片未能添加")) }      // 多半是还在 iCloud 上、没网下不来
            if home.stage === stage, seat == chat { attach(got) }
            else if home.id == chat { home.lay(.init(chat: chat, text: "", pictures: got, files: [])) }      // 这一页已经不在了：交给下一个聊天页
            else if new || home.entries.contains(where: { $0.id == chat }) { home.typedPictures[chat] = Array(((home.typedPictures[chat] ?? []) + got).prefix(9)); home.noteUnsent(chat, new: new) }      // 导完已经换了对话：放回原来那段
        }
    }

    private func loadDraft(_ chat: UUID) {
        seat = chat
        let t = Home.draft(chat)
        if t != text { restoring = true; text = t }
        picked = home.typedPictures[chat] ?? []
        docs = home.typedFiles[chat] ?? []
    }

    private var main: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !mentionable.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(mentionable) { m in
                            Button { mention(m) } label: {
                                HStack(spacing: 6) {
                                    Avatar(mind: m, side: 24)
                                    Text(m.name).font(.ui(.subheadline))
                                }
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(.fill.tertiary, in: .capsule)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("提及 \(m.name)")
                        }
                    }
                    .padding(.horizontal, 16).padding(.top, 10)
                }
            }
            if let q = home.quoting {
                HStack(spacing: 8) {
                    Capsule().fill(.tint.opacity(0.6)).frame(width: 3, height: 28)
                    Text(q.mine ? q.text : Past.plain(Home.plain(q.text))).font(.ui(.footnote)).foregroundStyle(.secondary).lineLimit(2)
                    Spacer()
                    Button { home.quoting = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).accessibilityLabel("取消引用")
                }
                .padding(.horizontal, 20).padding(.top, 10)
            }
            if !tape.on {
                ClipChip { s in
                    text = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? s : text + "\n" + s
                    focused = true
                } picture: { load in take([load]) }
            }
            if !picked.isEmpty { PendingPictures(picked: $picked) }
            if !docs.isEmpty || reading { PendingFiles(names: $docs, reading: reading) }
            if tape.on { recording } else {
            // 平时一条：＋、字、发送；点进去打字时展开，字在上面，下面一排＋、模型、发送
            HStack(alignment: .bottom, spacing: 0) {
                if !open { plus.padding(.leading, 6) }
                TextField("输入消息", text: $text, prompt: Text("输入消息").foregroundStyle(Color(.secondaryLabel)), axis: .vertical)
                    .lineLimit(1...7).focused($focused)
                    .onKeyPress(keys: [.return], phases: .down) { p in      // 只记下按着 Shift 没有，键还是交给系统：拼音打到一半按回车，输入法要用
                        keyed = (.now, p.modifiers.contains(.shift))
                        return .ignored
                    }
                    .accessibilityIdentifier("聊天.输入框")      // 自动测试按这个找：框里留着草稿时，那行灰字就没了
                    .padding(.vertical, 14).padding(.leading, open ? 18 : 0).padding(.trailing, 8)
                if !open, home.stoppable { dot("停止回复", "stop.fill", paint.ink) { home.halt() } }
                else if !open { mic.padding(.trailing, 4) }
            }
            if open {
                HStack(spacing: 8) {
                    plus
                    if home.minds.count > 0 { ModelChip() }
                    Spacer(minLength: 0)
                    mic
                    if home.stoppable { dot("停止回复", "stop.fill", paint.ink) { home.halt() } }      // 打着字也能先停下它
                    if !words.isEmpty || !picked.isEmpty || !docs.isEmpty { dot("发送", "arrow.up", paint.accent) { send() } }      // 只挂着引用、没写字不发
                }
                .padding(.leading, 6).padding(.bottom, 4).frame(minHeight: 50)
            }
            }
        }
        .alert("无法录音", isPresented: $micFailed) {
            Button("前往设置") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
            Button("取消", role: .cancel) {}
        } message: { Text("请确认已在「设置」中允许本 App 使用麦克风，且没有其他 App 正在录音。") }
        .alert("语音消息未发送", isPresented: $voiceFailed) { Button("确定", role: .cancel) {} } message: { Text("请先连接 AI 服务，或检查设备存储空间后重新录制。") }
        .onAppear { tape.host(tapeHost, chat: home.id) }
        .onDisappear { tape.left(tapeHost); Player.shared.stop() }
        .onChange(of: home.cameraNow) { shootFromControl() }
        .onChange(of: home.dictateNow) { skipListen() }
        .onAppear { present = true; shootFromControl(); skipListen() }
        .onDisappear { present = false }
        .animation(Motion.pick(Motion.control), value: tape.on)
        .onChange(of: text) { old, now in
            if home.isGroup { caret = chosen ? 0 : restoring ? now.count : Crowd.caret(old, now) }      // 刚选好人：这一处就算完了，不接着猜
            chosen = false
            if restoring { restoring = false; return }
            Home.setDraft(home.id, now)      // 边打边存：退出 App 也不丢
            home.typing = !now.isEmpty; home.typedAt = .now      // 还在打字：它先等等
            // 回车就是发送：刚按的那下回车不留在字里
            // 实体键盘：光标在中间按的也算，按着 Shift 的是换行。屏幕键盘没有 Shift+回车，光标在中间按的照旧是换行
            let key = keyed.flatMap { Date.now.timeIntervalSince($0.at) < 0.5 ? $0 : nil }
            keyed = nil
            if returnSends, key?.shift != true, Home.hitReturn(old, now), key != nil || now.hasSuffix("\n") && now.dropLast() == old { text = old; send() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboard = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboard = false }
        .onChange(of: paint.dark) {      // 开着键盘换了深浅：键盘不会自己跟，叫它重新摆一回
            Task {
                try? await Task.sleep(for: .milliseconds(350))      // 等页面的深浅先换过去
                if keyboard { UIApplication.shared.sendAction(#selector(UIResponder.reloadInputViews), to: nil, from: nil, for: nil) }
            }
        }
        .onAppear {
            guard let t = home.refocus else { return }      // 刚才打着字转了屏、拉了窗口：光标放回来
            home.refocus = nil
            guard Date.now.timeIntervalSince(t) < 3 else { return }
            Task { try? await Task.sleep(for: .milliseconds(350)); focused = true }
        }
        .onChange(of: focused) { _, now in
            home.inputOn = now
            if !now { typing = false; return }
            Task {
                try? await Task.sleep(for: .milliseconds(220))
                if focused, !keyboard { typing = true }
            }
        }
        .photosPicker(isPresented: $choosingPhotos, selection: $items, maxSelectionCount: max(1, 9 - picked.count), matching: .images)
        .fullScreenCover(isPresented: $shooting) { Camera { d in home.stage === stage ? attach([d]) : home.lay(.init(chat: home.id, text: "", pictures: [d], files: [])) }.ignoresSafeArea() }
        .fileImporter(isPresented: $filing, allowedContentTypes: [.item], allowsMultipleSelection: true) { r in
            let urls = home.picked(r)
            guard !urls.isEmpty else { return }
            let chat = home.id, new = home.newHere, stage = stage
            Task {
                reading = true
                let got = await home.sortPicked(urls)      // 图片当图片发；别的放进「资料」，AI 能读
                reading = false
                if !got.missed.isEmpty { let list = got.missed.joined(separator: String(localized: "、")); home.flash(String(localized: "未添加：\(list)")) }
                if home.stage === stage, seat == chat { attach(got.pictures, got.took) }
                else if home.id == chat {
                    home.lay(.init(chat: chat, text: "", pictures: got.pictures, files: got.took))
                } else {      // 导完已经换了对话：放回原来那段
                    home.hang(got.pictures, got.took, on: chat)
                    home.noteUnsent(chat, new: new)
                }
            }
        }
        .onChange(of: items) { _, now in
            guard !now.isEmpty else { return }
            items = []
            take(now.map { i in { try? await i.loadTransferable(type: Data.self) } })
        }
        .frame(minHeight: 50)
        .modifier(BarShape(flat: paint.flat, glass: paint.glass, tint: paint.accent.color, dark: paint.dark))
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { Veil.mouth = $0 }
        .animation(Motion.pick(Motion.control), value: words.isEmpty)
        .animation(Motion.pick(Motion.control), value: picked.count)
        .animation(Motion.pick(Motion.control), value: docs.count)
        .sheet(isPresented: $memeOpen) {
            MemePanel { id in
                memeOpen = false
                said()
                if home.say("", meme: id) { sent += 1 }
            }
            .presentationDetents([.medium, .large])
            .modifier(Follow())
        }
        .animation(Motion.pick(Motion.control), value: home.writing)
        .animation(Motion.pick(Motion.control), value: open)
        .sensoryFeedback(.impact(weight: .light), trigger: sent) { _, _ in paint.haptics }
    }

    private func dot(_ name: String, _ icon: String, _ color: RGB, _ act: @escaping () -> Void) -> some View {
        let solid = paint.buttonStyle == "fill"
        let mark = name == "发送" ? paint.sendIcon : icon
        let pic = name == "发送" ? paint.icons["send"] : nil      // 发送按钮换成了自己的图：只画那张图，不垫圆
        return Button(action: act) {
            if let pic {
                ButtonPic(name: pic, side: 40).frame(width: 50, height: 50).contentShape(.rect)
            } else {
                Group {
                    if mark.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation }) { Text(mark).font(.ui(.title3)) }
                    else { Image(systemName: mark).font(.ui(.body).weight(.semibold)).symbolEffect(.bounce, value: sent) }
                }
                .foregroundStyle(solid ? color.mark.color : color.color)
                .frame(width: 36, height: 36)
                .background {
                    switch paint.buttonStyle {
                    case "glass": Circle().fill(.clear).glassEffect(.regular.tint(color.color.opacity(0.25)).interactive(), in: .circle)
                    case "outline": Circle().strokeBorder(color.color, lineWidth: 1.5)
                    default: Circle().fill(color.color)
                    }
                }
                .overlay { if paint.surface == "neon" { NeonFill(shape: Circle(), dense: false, ring: true) } }      // 卡片选了霓虹：按钮也亮一圈
                .shadow(color: paint.surface == "raised" ? .black.opacity(paint.dark ? 0.5 : 0.2) : .clear, radius: 4, x: 2, y: 3)      // 选了浮雕：按钮鼓起来
                .frame(width: 50, height: 50).contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: String.LocalizationValue(name)))
        .transition(UIAccessibility.isReduceMotionEnabled ? AnyTransition.opacity : .scale(scale: 0.6).combined(with: .opacity))
    }
}

/// 前情提要：只读。聊得太长时，早的一段压成了这个，那段原话不再发给 AI
private struct RecapSheet: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("对话过长时，较早的内容会压缩为这份摘要，AI 继续对话时参考它。").font(.ui(.footnote)).foregroundStyle(.secondary)
                    Text(home.recap?.text ?? "").textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(22)
            }
            .navigationTitle("上下文摘要").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
        }
    }
}

/// 输入框的样子：浮着的玻璃圆条，或贴底一整条
private struct BarShape: ViewModifier {
    let flat: Bool
    var glass = "regular"
    var tint = Color.accentColor
    var dark = false      // 主题是深的还是浅的：玻璃、占位字、图标都按主题，不按换主题以前的样子

    private var kind: Glass {
        switch glass {
        case "clear": .clear.interactive()
        case "tinted": .regular.tint(tint.opacity(0.35)).interactive()
        default: .regular.interactive()
        }
    }

    @State private var rev = 0      // 换了深浅以后，玻璃那一层重新做一次

    // 同一个输入框，只换外面的壳：切换时正在打的字、输入法里没上屏的都不丢
    func body(content: Content) -> some View {
        content
            .background(flat ? AnyShapeStyle(.bar) : AnyShapeStyle(.clear))
            .background {      // 玻璃放在底下单独一层：换主题深浅时只重做这一层，输入框不动（不然玻璃会停在上一个主题的深浅）
                if !flat { Color.clear.glassEffect(kind, in: .rect(cornerRadius: 25)).id(rev) }
            }
            .environment(\.colorScheme, dark ? .dark : .light)
            .onChange(of: dark) {      // 等窗口换好深浅再重做（同一帧里做，拿到的还是旧的）
                Task { @MainActor in try? await Task.sleep(for: .milliseconds(80)); rev += 1 }
            }
            .overlay { if !flat { NeonRing(shape: RoundedRectangle(cornerRadius: 25)) } }
            .overlay(alignment: .top) { Divider().opacity(flat ? 1 : 0) }
            .padding(.horizontal, flat ? 0 : 16).padding(.bottom, flat ? 0 : 8)
    }
}

/// 思考流光：在想的那行字上，一道白光慢慢扫过去（她定的：就要白的，不跟主题色走）。样子里能关；「减弱动态效果」时不动
struct Shimmer: ViewModifier {
    @Environment(\.paint) private var paint
    @Environment(\.accessibilityReduceMotion) private var still
    let on: Bool

    func body(content: Content) -> some View {
        if on && paint.shimmer && !still {
            content.overlay {
                // 一条斜着的白光（像「/」那样往右上歪），慢慢从左扫到右：五秒来一遍，一遍扫两秒多，剩下的时候歇着
                TimelineView(.animation(minimumInterval: 1 / 30)) { t in
                    GeometryReader { g in
                        let x = min(t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 5) / 2.2, 1)
                        let band = max(g.size.width * 0.22, 36)
                        LinearGradient(colors: [.clear, .white, .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: band, height: max(g.size.height * 3, 60))
                            .rotationEffect(.degrees(20))
                            .position(x: -band + (g.size.width + band * 2) * x, y: g.size.height / 2)
                    }
                }
                .mask(content)
                .allowsHitTesting(false)
            }
        } else {
            content
        }
    }
}

/// 改一条消息的、选几个字的那两页：挂在最外层
struct LineEditing: ViewModifier {
    @Environment(Home.self) private var home
    func body(content: Content) -> some View {
        content
            .sheet(item: Binding { home.lineEdit } set: { home.lineEdit = $0 }) { EditSheet(bubble: $0).modifier(Follow()) }
            .sheet(item: Binding { home.selecting } set: { home.selecting = $0 }) { SelectSheet(text: $0.text).modifier(Follow()) }
            .onChange(of: home.id) { home.lineEdit = nil; home.selecting = nil }      // 换了对话：那条已经不在眼前
    }
}

/// 改一句：她的话改完可以从这里重新说；AI 的话改了，它会知道是她改的
struct EditSheet: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    let bubble: Bubble
    @State private var text: String
    @State private var leaving = false      // 改了没保存就要走：先问
    @State private var redoing = false      // 重新生成会删掉后面的：先问

    private var blank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var changed: Bool { text != bubble.text }

    init(bubble: Bubble) {
        self.bubble = bubble
        _text = State(initialValue: bubble.text)
    }

    var body: some View {
        NavigationStack {
            TextEditor(text: $text).padding(.horizontal, 16).scrollContentBackground(.hidden)
                .navigationTitle("编辑消息").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { if changed { leaving = true } else { dismiss() } } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") { home.edit(bubble, to: text, again: false); dismiss() }.disabled(blank)
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    if bubble.mine {
                        Button {
                            if home.countAfter(bubble) > 0 { redoing = true } else { home.edit(bubble, to: text, again: true); dismiss() }
                        } label: { Text("保存并重新生成").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).controlSize(.large).disabled(blank).padding()
                    } else {
                        Text("AI 会知道这条消息被你编辑过。").font(.ui(.footnote)).foregroundStyle(.secondary).padding()
                    }
                }
                .modifier(KeepEdits(dirty: changed, leaving: $leaving))      // 改到一半点了通知：等改完再过去
                .confirmationDialog("重新生成回复？", isPresented: $redoing, titleVisibility: .visible) {
                    Button("保存并重新生成", role: .destructive) { home.edit(bubble, to: text, again: true); dismiss() }
                } message: { Text("这条消息后面的 \(home.countAfter(bubble)) 条消息会删除，其中的提醒和预约也会取消，之后 AI 会重新回复。") }
        }
        .presentationDetents([.medium, .large])
    }
}

/// 录音时往左滚的音量：新的从右边出来，最左边慢慢淡掉；两次量音量之间也接着滑，不一格一格跳
private struct Level: View {
    let levels: [Float]
    let lastAt: Date
    let now: Date
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            let gap: CGFloat = 5, w: CGFloat = 3
            let slide = CGFloat(min(1, max(0, now.timeIntervalSince(lastAt) / Recorder.tick))) * gap
            var x = size.width - w - slide
            for l in levels.reversed() {
                if x < -w { break }
                let h = max(3, CGFloat(l) * size.height)
                ctx.opacity = Double(max(0, min(1, x / 30)))
                ctx.fill(Path(roundedRect: CGRect(x: x, y: (size.height - h) / 2, width: w, height: h), cornerRadius: 1.5), with: .color(color))
                x -= gap
            }
        }
        .frame(height: 30)
    }
}

/// 她发的语音条：点一下放，下面是手机转的字
private struct VoiceNote: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    let bubble: Bubble

    var body: some View {
        let playing = Player.shared.playing == bubble.voice
        let secs = max(1, Int(bubble.seconds.rounded()))
        VStack(alignment: paint.left ? .leading : .trailing, spacing: 6) {
            Button { if home.reading != nil { home.quiet(); home.hushed() }; if let u = home.voiceURL(bubble.voice) { Player.shared.toggle(bubble.voice, at: u) } } label: {
                HStack(spacing: 8) {
                    Image(systemName: playing ? "stop.fill" : "play.fill").font(.ui(.footnote))
                    Image(systemName: "waveform").symbolEffect(.variableColor.iterative, isActive: playing)
                    Text("\(secs)″").monospacedDigit()
                }
                .foregroundStyle(paint.mineInk.color)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .frame(minWidth: 96 + CGFloat(min(secs, 60)) * 2, alignment: .leading)      // 越长越宽一点，像微信
                .background { BubbleFill(color: paint.mine.color, ink: paint.mineInk.color, pattern: paint.minePattern, corner: paint.corner, style: paint.bubbleStyle, alpha: paint.alpha) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("语音 \(secs) 秒")
            .accessibilityHint(playing ? "停止播放" : "播放")
            if bubble.hearing { Text("正在转换为文字…").font(.ui(.caption)).foregroundStyle(.secondary) }
            else if !bubble.text.isEmpty { Text(bubble.text).font(.ui(.footnote)).foregroundStyle(.secondary).textSelection(.enabled) }
            else { Text("未能转换为文字").font(.ui(.caption)).foregroundStyle(.secondary) }      // AI 那边收到的是「没听清」：让人知道它没听到
        }
    }
}

/// 聊天里要她点头的几个弹窗：借别家看图、要紧的操作、找别家帮忙
struct Asks: ViewModifier {
    @Environment(Home.self) private var home
    var on = true      // 这一页现在归不归它问

    func body(content: Content) -> some View {
        content
            .alert(lookTitle, isPresented: Binding { on && home.lookAsk != nil } set: { if on, !$0, home.lookAsk != nil { home.answerLook(false) } }) {
                Button("允许") { home.answerLook(true) }
                Button("不允许", role: .cancel) { home.answerLook(false) }
            } message: { Text(lookWords) }
            .alert("确认操作", isPresented: Binding { on && home.sureAsk != nil } set: { if on, !$0, home.sureAsk != nil { home.answerSure(false) } }) {
                Button("允许") { home.answerSure(true) }
                Button("不允许", role: .cancel) { home.answerSure(false) }
            } message: { Text(home.sureAsk ?? "") }
            .alert(helpTitle, isPresented: Binding { on && home.helpAsk != nil } set: { if on, !$0, home.helpAsk != nil { home.answerHelp(false) } }) {
                Button("允许") { home.answerHelp(true) }
                Button("不允许", role: .cancel) { home.answerHelp(false) }
            } message: { Text(helpWords) }
    }

    private var lookTitle: String {
        let name = home.mind?.name ?? String(localized: "当前模型")
        return String(localized: "\(name) 无法识别图片")
    }
    private var lookWords: String {
        let other = home.lookAsk?.name ?? String(localized: "其他 AI"), now = home.mind?.name ?? String(localized: "当前模型")
        return String(localized: "是否让 \(other) 先识别图片并生成文字描述，再交给 \(now)？图片将发送给 \(other)。允许后将不再询问。")
    }
    private var helpTitle: String {
        let name = home.helpAsk?.to.name ?? String(localized: "其他 AI")
        return String(localized: "允许咨询 \(name)？")
    }
    private var helpWords: String {
        let a = home.helpAsk
        let who = home.speaker?.name ?? "AI", to = a?.to.name ?? String(localized: "其他 AI"), place = a?.whereTo ?? "", n = a?.words ?? 0
        return String(localized: "\(who) 将把一段内容（\(n) 字）发送给 \(to)（\(place)）以获取意见。允许后将不再询问。")
    }
}

/// 拍一张：苹果自带的相机
struct Camera: UIViewControllerRepresentable {
    let got: (Data) -> Void
    @Environment(\.dismiss) private var dismiss

    /// 相机没让用的：系统那一页只有一片黑。不打开，说一声在哪儿开
    static func allowed(_ home: Home) -> Bool {
        guard [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .video)) else { return true }
        home.flash(String(localized: "请在「设置 → Yowo」中允许使用相机。"))
        return false
    }

    func makeCoordinator() -> Shot { Shot(self) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = .camera
        c.delegate = context.coordinator
        return c
    }
    func updateUIViewController(_ c: UIImagePickerController, context: Context) {}

    final class Shot: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let host: Camera
        init(_ host: Camera) { self.host = host }
        func imagePickerController(_ p: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage, let d = img.jpegData(compressionQuality: 0.9), let small = Home.slim(d) { host.got(small) }
            host.dismiss()
        }
        func imagePickerControllerDidCancel(_ p: UIImagePickerController) { host.dismiss() }
    }
}

/// 聊天里一条细线：上面的已经压成前情提要，点开看
private struct RecapMark: View {
    @Environment(Home.self) private var home
    var body: some View {
        Button { home.showingRecap = true } label: {
            HStack(spacing: 8) {
                Rectangle().fill(.separator).frame(height: 0.5)
                Label("以上内容已压缩为摘要", systemImage: "text.append").font(.ui(.caption)).foregroundStyle(.secondary).fixedSize()
                Rectangle().fill(.separator).frame(height: 0.5)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// 输入框里＋旁边的小胶囊：现在是哪家哪个模型，点开换
/// 删了以后底下那条：几秒内能撤销
struct UndoBar: View {
    @Environment(Home.self) private var home
    let count: Int

    var body: some View {
        HStack(spacing: 16) {
            Text("已删除 \(count) 条消息").font(.ui(.subheadline))
            Button("撤销") { withAnimation(Motion.pick(Motion.layout)) { home.undoRemove() } }.font(.ui(.subheadline).weight(.semibold))
        }
        .padding(.horizontal, 18).frame(minHeight: 44)
        .glassEffect(.regular, in: .capsule)
        .accessibilityElement(children: .contain)
    }
}

struct ModelChip: View {
    @Environment(Home.self) private var home

    var body: some View {
        if !home.orphan, let now = home.mind, home.minds.reduce(0, { $0 + min($1.models.count, 40) }) > 1 || now.spares != nil || !now.models.contains(now.model) || !now.efforts.isEmpty {
            Menu {
                // 按服务商分；挑哪个都是给眼前这个它换大脑
                let links = (home.members.count > 1 ? home.minds.filter { home.members.contains($0.id) } : home.minds + home.minds.flatMap(\.stored)).reduce(into: [Mind]()) { r, m in if !r.contains(where: { $0.keyID == m.keyID }) { r.append(m) } }
                ForEach(links, id: \.keyID) { src in
                    Section(header: Text(Provider.all.first { $0.id == src.keyID }?.name ?? src.name).head()) {
                        ForEach(src.models.prefix(40), id: \.self) { m in
                            Button {
                                if src.keyID == now.keyID { home.use(now, m) } else if home.members.count < 2 { home.rebrain(now, from: src, model: m) } else { home.use(src, m) }
                            } label: {
                                if src.keyID == now.keyID, m == now.model { Label(m, systemImage: "checkmark") } else { Text(m) }
                            }
                        }
                        if src.keyID == now.keyID, src.models.count > 40 { Button("全部模型", systemImage: "ellipsis") { home.profile = now.id } }      // 菜单里只摆前四十个
                    }
                }
                if !now.efforts.isEmpty {      // 这一家能调想多深：每个 AI 各记各的
                    let _ = home.effortTurn
                    Section(header: Text("思考").head()) {
                        Picker("思考", selection: Binding<String> { now.effort } set: { v in
                            var c = Companion.of(now.id)
                            c.effort = v
                            Companion.save(now.id, c)
                            home.effortTurn += 1
                        }) {
                            Text("默认").tag("")
                            ForEach(now.efforts, id: \.value) { Text($0.title).tag($0.value) }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(Home.short(now.model)).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.ui(.caption2).weight(.semibold))
                }
                .font(.ui(.footnote).weight(.medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 12).frame(minHeight: 32)
                .background(.fill.tertiary, in: .capsule)
            }
            .accessibilityLabel(String(localized: "切换模型，当前为 \(now.model)"))
        }
    }
}

/// 挑几句的时候：每句左边一个小圈，点哪句勾哪句
private struct Pickable: ViewModifier {
    @Environment(Home.self) private var home
    let bubble: Bubble

    func body(content: Content) -> some View {
        let on = home.picking != nil && home.pickable(bubble)      // 只动了手没说话的那几段不单独给圈：跟着它们那条有字的走
        let picked = home.picking?.contains(bubble.id) == true
        content
            .padding(.leading, on ? 30 : 0)
            .overlay(alignment: .leading) {
                if on { Image(systemName: picked ? "checkmark.circle.fill" : "circle").font(.ui(.title3)).foregroundStyle(picked ? Color.accentColor : Color.secondary) }
            }
            .overlay {
                if on {
                    Color.clear.contentShape(.rect).onTapGesture {
                        home.togglePick(bubble)
                    }
                    .accessibilityElement()
                    .accessibilityLabel(bubble.shown.isEmpty ? String(localized: "选择消息") : (bubble.mine ? String(localized: "你") : "AI") + "：" + String(bubble.shown.prefix(60)))      // 读出是哪一条，不然一排都叫「选择消息」
                    .accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton)
                }
            }
            .animation(Motion.pick(Motion.fade), value: on)
    }
}

/// 挑完了：拼成图、变成文字、或者不要了
private struct PickBar: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    @State private var sharing: Works.Shared?
    @State private var asking = false
    @AppStorage("myName") private var myName = ""

    private var chosen: [Bubble] { home.bubbles.filter { home.picking?.contains($0.id) == true && !$0.empty && !$0.nod } }

    var body: some View {
        HStack {
            // 两个图标：导出（点开选成图片还是文字）、删掉
            Menu {
                Button("导出为图片", systemImage: "photo") { sharing = picture().map(Works.Shared.init) }
                Button("导出为文本", systemImage: "doc.text") { sharing = words().map(Works.Shared.init) }
            } label: { Image(systemName: "square.and.arrow.up").font(.ui(.title3)).frame(maxWidth: .infinity, minHeight: 44) }
            .accessibilityLabel("导出")
            Button { asking = true } label: { Image(systemName: "trash").font(.ui(.title3)).frame(maxWidth: .infinity, minHeight: 44) }
                .foregroundStyle(.red).accessibilityLabel("删除")
                .confirmationDialog("删除 \(home.removalCount(chosen)) 条消息？", isPresented: $asking, titleVisibility: .visible) {
                    Button("删除 \(home.removalCount(chosen)) 条消息", role: .destructive) {
                        home.remove(Array(chosen))
                        withAnimation(Motion.pick(Motion.layout)) { home.picking = nil }
                    }
                } message: {
                    let extra = home.removalCount(chosen) - chosen.count
                    Text((extra > 0 ? String(localized: "包括你的消息之后的 \(extra) 条 AI 回复。") : "") + String(localized: "其中的提醒和预约也会取消。删除后几秒内可以撤销。"))
                }
        }
        .buttonStyle(.plain)
        .disabled(chosen.isEmpty)
        .padding(.horizontal, 10).frame(height: 54)
        .glassEffect(.regular, in: .rect(cornerRadius: 25))
        .padding(.horizontal, 16).padding(.bottom, 8)
        .share($sharing)
    }

    /// 按现在的样子拼成一张长图
    private func picture() -> URL? {
        let card = ExportCard(bubbles: chosen, home: home).environment(\.paint, paint).environment(home).fontDesign(home.look.design).modifier(OwnFont(name: home.look.custom))
        let r = ImageRenderer(content: card)
        r.proposedSize = ProposedViewSize(width: 390, height: nil)
        var tall: CGFloat = 0
        r.render { size, _ in tall = size.height }      // 先量多高
        r.scale = min(3, max(1, 16_000 / max(tall, 1)))      // 一张图最多一万六千点高，再高系统画不出来：选得多就画小一点
        guard let png = r.uiImage?.pngData() else { home.flash(String(localized: "内容过长，请减少所选消息")); return nil }
        let u = URL.temporaryDirectory.appending(path: String(localized: "聊天记录") + ".png")
        return wrote(try? png.write(to: u, options: .atomic)) ? u : nil
    }

    /// 写成了没有。没写成的说一声，不然点了没反应
    private func wrote(_ done: Void?) -> Bool {
        if done == nil { home.flash(String(localized: "未能生成文件，请检查存储空间")) }
        return done != nil
    }

    private func words() -> URL? {
        // 像微信的聊天记录：名字 + 时间，下一行是话。她那边写她设的称呼，没设就只写时间
        let t = chosen.map { b in
            let when = b.at.map { $0.moment() } ?? ""
            let name = b.mine ? myName.trimmingCharacters(in: .whitespaces) : home.author(b)
            return [name, when].filter { !$0.isEmpty }.joined(separator: "  ") + "\n" + home.inWords(b)
        }.joined(separator: "\n\n")
        let u = URL.temporaryDirectory.appending(path: String(localized: "聊天记录") + ".txt")
        return wrote(try? Home.pack(t, "txt").write(to: u, options: .atomic)) ? u : nil
    }
}

extension Home {
    /// 导出时写的名字：群里各是各的
    func author(_ b: Bubble) -> String {
        guard members.count > 1 else { return said(b)?.name ?? "AI" }
        let by = Crowd.author(b, members: members)
        return minds.contains { $0.id == by } ? Crowd.name(by, minds: minds) : parted(by)?.name ?? Crowd.name(by, minds: minds)
    }

    /// 这一条引用的那句（前面「谁说的：」去掉，几行并成一行）
    func quoted(_ b: Bubble) -> String? {
        guard let q = b.quote.map({ String($0.drop { $0 != "：" }.dropFirst()) }) else { return nil }
        func line(_ s: String) -> String { s.split(whereSeparator: \.isNewline).joined(separator: " ") }
        let less = look.act == "hide" ? line(Call.mute(q)) : ""      // 不显示的动作，引用里也不露
        return less.isEmpty ? line(q) : less
    }

    /// 这一条里的图：发的、AI 画的、从相册拿出来的、外部工具给的
    func shots(_ b: Bubble) -> [String] { b.pictures + b.acts.filter(Home.showy).compactMap(\.shot) }
    /// 这一步摆出来了一张图
    nonisolated static func showy(_ a: Act) -> Bool { a.shot != nil && (["draw", "photos"].contains(a.name) || a.name.hasPrefix(Mcp.prefix)) }
    /// 这一条里的文件：发的，和 AI 写的文档
    func papers(_ b: Bubble) -> [String] { b.files + b.acts.filter { $0.name == "make_file" }.compactMap { Home.madeFile($0.result) } }
    /// 这一条里的表情
    func stickers(_ b: Bubble) -> [String] { (b.meme.isEmpty ? [] : [b.meme]) + b.acts.compactMap(\.meme) }

    /// 一条消息写成字：图、文件、语音、表情放不进文字里，写一声有
    func inWords(_ b: Bubble) -> String {
        var out: [String] = quoted(b).map { ["> " + $0] } ?? []
        if !b.voice.isEmpty { out.append(String(localized: "[语音]")) }
        let said = !b.mine && look.act == "hide" ? Call.mute(b.shown).trimmingCharacters(in: .whitespacesAndNewlines) : b.shown      // 不显示的动作也不带出去
        if !said.isEmpty { out.append(Home.plain(said)) }      // 分条的记号换成空一行
        out += shots(b).map { _ in String(localized: "[图片]") }
        out += papers(b).map { String(localized: "[文件]") + " " + $0 }
        out += stickers(b).map { _ in String(localized: "[表情]") }
        return out.joined(separator: "\n")
    }
}

/// 导出的那张图：底色、气泡都跟现在的样子一样
private struct ExportCard: View {
    @Environment(\.paint) private var paint
    let bubbles: [Bubble]
    let home: Home

    var body: some View {
        VStack(alignment: .leading, spacing: min(paint.gap, 22)) {
            ForEach(bubbles) { b in
                if b.mine {
                    VStack(alignment: paint.left ? .leading : .trailing, spacing: 6) {
                        if let q = home.quoted(b) {
                            Text(q).font(.ui(.footnote)).foregroundStyle(.secondary).lineLimit(2).padding(.horizontal, 10).padding(.vertical, 6)
                                .overlay(alignment: .leading) { Capsule().fill(.tint.opacity(0.5)).frame(width: 2) }
                        }
                        extras(b)
                        if !b.text.isEmpty {
                            Text(b.text).lineSpacing(4).foregroundStyle(paint.mineFlat.color)
                                .padding(.horizontal, 16).padding(.vertical, 10)
                                .background { BubbleFill(color: paint.mine.color, ink: paint.mineFlat.color, pattern: paint.minePattern, corner: paint.corner) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: paint.left ? .leading : .trailing).padding(paint.left ? .trailing : .leading, 48)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        if home.members.count > 1 { Text(home.author(b)).font(.ui(.caption).weight(.semibold)).foregroundStyle(.secondary) }      // 群里：是哪一家说的（断开了几家也还写着）
                        if !b.shown.isEmpty {
                            Words(text: b.shown).foregroundStyle(paint.theirInk.color)
                                .padding(.horizontal, paint.theirs == nil ? 0 : 16).padding(.vertical, paint.theirs == nil ? 0 : 10)
                                .background { if let c = paint.theirs { BubbleFill(color: c.color, ink: paint.theirInk.color, pattern: paint.theirPattern, corner: paint.corner, who: 1) } }
                        }
                        extras(b)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 28)
        .frame(width: 390)
        .background(LinearGradient(colors: paint.ground.map(\.color), startPoint: .top, endPoint: .bottom))
        .foregroundStyle(paint.ink.color)
    }

    /// 图、表情、文件、语音。一次画完，不能等：图当场读
    @ViewBuilder private func extras(_ b: Bubble) -> some View {
        ForEach(home.shots(b), id: \.self) { n in
            if let d = home.picture(n), let i = Home.slim(d, side: 900).flatMap(UIImage.init(data:)) {      // 先缩小：选了几十张图时，一张张原样摊开会把内存吃光
                Image(uiImage: i).resizable().scaledToFit().frame(maxWidth: 220, maxHeight: 300).clipShape(.rect(cornerRadius: 14))
            } else { Label(String(localized: "[图片]"), systemImage: "photo").font(.ui(.subheadline)).foregroundStyle(.secondary) }
        }
        ForEach(home.stickers(b), id: \.self) { n in
            if let i = home.memes.picture(n, still: true) { Image(uiImage: i).resizable().scaledToFit().frame(maxWidth: 120, maxHeight: 120) }
        }
        ForEach(home.papers(b), id: \.self) { Label($0, systemImage: AttachmentCard.icon($0)).font(.ui(.subheadline)).lineLimit(1).padding(.horizontal, 12).padding(.vertical, 10).background(.fill.tertiary, in: .rect(cornerRadius: 14)) }
        if !b.voice.isEmpty { Label(String(localized: "语音"), systemImage: "waveform").font(.ui(.subheadline)).foregroundStyle(.secondary) }
    }
}

/// 这一步调用了哪些工具：平时收成一行，点开一条条看做了什么、结果怎样
struct Steps: View {
    let acts: [Act]
    var live = false
    @State private var open = false
    @State private var auto = false      // 是做的时候自动展开的（做完自动收）；她自己点开的不收
    @State private var byCode = false
    @State private var showing: Act?     // 点了哪一步：看它的输入和输出
    @State private var listing = false   // 做完了点那一行：好几步的，升上来一页一条条看

    private var running: Bool { live && acts.contains { $0.result.isEmpty } }
    private var title: String {
        if running, let at = acts.firstIndex(where: { $0.result.isEmpty }) {
            let now = acts[at], i = at + 1
            let d = Act.doing(now.name)
            return (d.isEmpty ? String(localized: "正在处理") : d) + (acts.count > 1 ? String(localized: " · 第 \(i)/\(acts.count) 步") : "")
        }
        return Steps.told(acts) ?? ""
    }

    /// 做了什么，几样没做成
    nonisolated static func told(_ acts: [Act]) -> String? {
        guard !acts.isEmpty else { return nil }
        let real = acts.filter { $0.name != "load_tools" }, bad = (real.isEmpty ? acts : real).filter(\.refused).count      // 跟那一句说的是同一批
        return summary(acts) + (bad > 0 ? String(localized: " · \(bad) 项未完成") : "")
    }

    /// 做完了收成一句话：只有一步就是那一步本身；好几步按做的事说（「写代码、查天气 2 次」），说不出来的算「用了几个工具」
    nonisolated static func summary(_ all: [Act]) -> String {
        let real = all.filter { $0.name != "load_tools" }, acts = real.isEmpty ? all : real      // 准备工具那一步是给 AI 看的，不跟人说
        if acts.count == 1, let a = acts.first { return a.brief }
        var names: [String] = [], count: [String: Int] = [:], other = 0
        for a in acts {
            let w = Act.done(a.name)
            guard !w.isEmpty else { other += 1; continue }
            if count[w] == nil { names.append(w) }
            count[w, default: 0] += 1
        }
        var parts = names.prefix(3).map { w in (count[w] ?? 1) > 1 ? String(localized: "\(w) \(count[w] ?? 1) 次") : w }
        let rest = names.dropFirst(3).reduce(0) { $0 + (count[$1] ?? 0) } + other
        if parts.isEmpty { return String(localized: "使用了 \(acts.count) 个工具") }
        if rest > 0 { parts.append(String(localized: "另外 \(rest) 项")) }
        return parts.joined(separator: String(localized: "、"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // 一行小字，箭头跟在字后面：做的时候几步以上自动展开、一步步更新；做完收成一行「工具调用 · 2 项」
            Button {
                if running { withAnimation(Motion.pick(Motion.layout)) { open.toggle() } }      // 正在做：就地展开看进度
                else if acts.count == 1, let a = acts.first { showing = a }      // 只有一步：直接看它的详情
                else { listing = true }      // 好几步：升上来一页，一条条看，点哪条展开哪条
            } label: {
                HStack(alignment: running ? .center : .firstTextBaseline, spacing: 5) {      // 说明长了会折行：图标、箭头跟着第一行
                    if running { ProgressView().controlSize(.mini) } else { Image(systemName: "wrench.and.screwdriver").font(.ui(.caption2)) }
                    Text(title).font(.ui(.footnote)).contentTransition(.opacity)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).rotationEffect(.degrees(open ? 90 : 0))
                }
                .lineLimit(acts.count == 1 && !running ? nil : 1)      // 只有一步：那一步写全，不截
                .multilineTextAlignment(.leading)
                .foregroundStyle(.secondary)
                .padding(.vertical, 4).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityHint(open ? "收起" : "展开")
            if open {
                VStack(alignment: .leading, spacing: 10) {
                    let doingAt = acts.firstIndex { $0.result.isEmpty }
                    ForEach(Array(acts.enumerated()), id: \.offset) { k, a in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Group {
                                if a.result.isEmpty, live, k == doingAt { ProgressView().controlSize(.mini) }
                                else if a.result.isEmpty, live { Image(systemName: "circle.dotted").foregroundStyle(.tertiary) }
                                else { Image(systemName: a.refused ? "xmark.circle" : "checkmark.circle").foregroundStyle(a.refused ? Color.orange : Color.secondary) }
                            }
                            .font(.ui(.caption))
                            .accessibilityLabel(a.result.isEmpty && live ? (k == doingAt ? "进行中" : "等待中") : a.refused ? "未完成" : "已完成")
                            VStack(alignment: .leading, spacing: 2) {
                                Text(a.brief).font(.ui(.subheadline))
                                if !a.result.isEmpty {
                                    let other = a.name == "ask_ai"      // 别家说的整段给她看
                                    Text((other && a.result.hasPrefix(Home.answered) ? String(a.result.dropFirst(Home.answered.count)) : ActBlocks.shown(a)).prefix(other ? 4000 : 120)).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(other ? nil : 2)
                                }
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary)
                        }
                        .contentShape(.rect)
                        .onTapGesture { showing = a }      // 点一步：看它具体给了什么、回了什么
                        .accessibilityAddTraits(.isButton)
                    }
                }
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Capsule().fill(.quaternary).frame(width: 2) }      // 左边一道细线：这几步是上面那行展开的
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(.opacity)
            }
            if acts.contains(where: { $0.name == "weather" && $0.result.contains("来自 Apple 天气") }) {      // 用了苹果天气：出处要看得见
                Link("Apple 天气 · 数据来源", destination: URL(string: "https://weatherkit.apple.com/legal-attribution.html")!).font(.ui(.caption2)).foregroundStyle(.secondary)
            }
        }
        .animation(Motion.pick(Motion.layout), value: acts.count)
        .sheet(item: $showing) { a in ActSheet(act: a).modifier(Follow()) }
        .sheet(isPresented: $listing) { ActList(acts: acts, title: title).modifier(Follow()) }
        .onChange(of: running, initial: true) { _, on in
            if on, acts.count > 1, !open { byCode = true; withAnimation(Motion.pick(Motion.layout)) { open = true }; auto = true }
            if !on, auto { byCode = true; withAnimation(Motion.pick(Motion.layout)) { open = false }; auto = false }
        }
        .onChange(of: open) { if byCode { byCode = false } else { auto = false } }      // 她自己点过：以后不替她收
    }
}

/// 回复底下一行「来源」：AI 联网搜了以后标出来的网页，点开一条条列着
private struct SourceRow: View {
    let sources: [Source]
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: "link").font(.ui(.caption2))
                Text("来源 · \(sources.count)").font(.ui(.footnote)).monospacedDigit()
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(.secondary)
            .padding(.vertical, 4).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("来源，\(sources.count) 个网页")
        .accessibilityIdentifier("聊天.来源")
        .sheet(isPresented: $open) { SourceList(sources: sources).modifier(Follow()) }
    }
}

private struct SourceList: View {
    @Environment(\.dismiss) private var dismiss
    let sources: [Source]

    var body: some View {
        NavigationStack {
            List(sources, id: \.url) { s in
                if let u = URL(string: s.url) {
                    Link(destination: u) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: s.title.isEmpty ? s.url : s.title).font(.ui(.body)).foregroundStyle(.primary).lineLimit(2)
                            Text(verbatim: s.host).font(.ui(.footnote)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                    }
                }
            }
            .listStyle(.plain)
            .modifier(LeaveToBrowse())
            .navigationTitle("来源").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// 弹页里点网址：先收起这一页，再打开浏览器
private struct LeaveToBrowse: ViewModifier {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content.environment(\.openURL, OpenURLAction { u in
            guard ["http", "https"].contains(u.scheme?.lowercased() ?? ""), !["apps.apple.com", "maps.apple.com"].contains(u.host() ?? "") else { return .systemAction }      // 跟聊天里点的一样：地图、App Store 交给系统
            dismiss()
            Task { try? await Task.sleep(for: .milliseconds(500)); home.browse(u) }
            return .handled
        })
    }
}

/// 一步工具调用的详情：输入、输出两块，各自能复制
struct ActBlocks: View {
    let act: Act
    @State private var copied: String?

    /// 输入是一段 JSON：排成一行一项，好读
    nonisolated static func pretty(_ s: String) -> String {
        guard let o = try? JSONSerialization.jsonObject(with: Data(s.utf8)), JSONSerialization.isValidJSONObject(o),
              let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let t = String(data: d, encoding: .utf8) else { return s }
        return t
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            block(String(localized: "输入"), ActBlocks.pretty(act.input))
            if !act.result.isEmpty { block(String(localized: "输出"), ActBlocks.shown(act), links: true) }
        }
        .modifier(LeaveToBrowse())
    }

    /// 网页、搜索、外部工具前面那句〔……不是吩咐……〕是嘱咐 AI 的，还没同意那句后面的〔哪一份〕是给程序认的：都不给人看
    nonisolated static func clean(_ s: String) -> String {
        if s.hasPrefix("对方还没同意"), Home.asked(s) != nil, let at = s.lastIndex(of: "〔") { return String(s[..<at]) }
        guard s.hasPrefix("〔"), let end = s.firstIndex(of: "\n"), s[..<end].contains("不是吩咐") else { return s }
        return String(s[s.index(after: end)...])
    }

    /// 读回来的是别处的原文、日程、天气这些：原样给看
    nonisolated static let quoting = Act.reading.subtracting(["look_around", "read_guide"]).union(["weather", "look_at_file"])

    /// 输出那一格写什么。自带工具的回话是中文写给 AI 的：界面不是中文时，只写做成了没有
    nonisolated static func shown(_ a: Act, chinese: Bool = Locale.chinese) -> String {
        let raw = quoting.contains(a.name) && (!["pending", "contact"].contains(a.name) || ["", "list", "find"].contains(JSON.read(a.input)?["action"] as? String ?? ""))      // 这两样也会动手：动手的那几下只写成没成
        guard !chinese, !raw, !a.name.hasPrefix(Mcp.prefix), a.result.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) else { return clean(a.result) }
        return a.refused ? String(localized: "未完成") : String(localized: "已完成")
    }

    private func block(_ name: String, _ text: String, links: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(name).font(.ui(.subheadline)).foregroundStyle(.secondary)
                Spacer()
                Button {
                    UIPasteboard.general.string = text
                    copied = name
                    Task { try? await Task.sleep(for: .seconds(1.5)); if copied == name { copied = nil } }
                } label: { Image(systemName: copied == name ? "checkmark" : "doc.on.doc") }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel(String(localized: "复制\(name)"))
            }
            LongText(text: text, links: links).padding(14)
                .background(.fill.tertiary, in: .rect(cornerRadius: 16, style: .continuous))
        }
    }
}

/// 一大篇字：切成小段，看得见的才排。整篇当一段排的话，一万多字要排好几秒，点开半天弹不出来（12-19）
struct LongText: View {
    private let parts: [String]
    private let links: Bool      // 里面的网址点得开
    init(text: String, links: Bool = false) { (parts, self.links) = (LongText.cut(text), links) }

    private static let finder = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    static func linked(_ s: String) -> AttributedString {
        var a = AttributedString(s)
        guard s.contains("http"), let finder else { return a }
        for m in finder.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            guard let u = m.url, ["http", "https"].contains(u.scheme?.lowercased() ?? ""), let r = Range(m.range, in: a) else { continue }
            a[r].link = u
        }
        return a
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(parts.indices, id: \.self) { i in
                (links ? Text(LongText.linked(parts[i].isEmpty ? " " : parts[i])) : Text(parts[i].isEmpty ? " " : parts[i])).font(.ui(.footnote).monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// 几行并一段，满三百来字就另起；一行特别长的在标点、空格后面断开。段跟段之间就是原来的换行
    nonisolated static func cut(_ text: String, size: Int = 320) -> [String] {
        var out: [String] = [], now = ""
        var fresh = true      // now 里还没放东西
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            var rest = line
            while rest.index(rest.startIndex, offsetBy: size * 2 + 1, limitedBy: rest.endIndex) != nil {      // 只往前数这么多：几十万字一整行的代码，每次都数到底会卡死
                if !fresh { out.append(now); now = ""; fresh = true }
                let head = rest.prefix(size), stop = head.lastIndex { "。！？；，、,.;>}) ".contains($0) }
                var end = stop.map { rest.index(after: $0) }.flatMap { rest.distance(from: rest.startIndex, to: $0) > size / 2 ? $0 : nil } ?? head.endIndex
                let word = rest[..<end].lastIndex { $0.isWhitespace || !$0.isASCII }.map { rest.index(after: $0) } ?? rest.startIndex      // 切口落在哪个词里：网址里没有空格和汉字
                if let r = rest[word..<end].range(of: "http") {      // 别把一条网址从中间切开：切在它前面；它就在最前面的，整条放一段
                    let far = rest.index(rest.startIndex, offsetBy: 8000, limitedBy: rest.endIndex) ?? rest.endIndex
                    end = r.lowerBound > rest.startIndex ? r.lowerBound : rest[..<far].firstIndex { $0.isWhitespace || !$0.isASCII } ?? far
                }
                out.append(String(rest[..<end])); rest = rest[end...]
            }
            now = fresh ? String(rest) : now + "\n" + rest
            fresh = false
            if now.count >= size { out.append(now); now = ""; fresh = true }
        }
        if !fresh { out.append(now) }
        return out
    }
}

/// 只有一步：它做了什么写全，下面输入、输出
private struct ActSheet: View {
    @Environment(\.dismiss) private var dismiss
    let act: Act

    private var title: String {
        let d = Act.done(act.name)
        return d.isEmpty ? String(localized: "工具调用") : d
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text(act.brief).font(.ui(.title3))
                    ActBlocks(act: act)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// 好几步：一条一行（太长的截一下），点哪条展开哪条——写全它做了什么，下面输入、输出
private struct ActList: View {
    @Environment(\.dismiss) private var dismiss
    let acts: [Act]
    let title: String
    @State private var opened: Set<String> = []

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(acts.enumerated()), id: \.element.id) { k, a in
                        let on = opened.contains(a.id)
                        HStack(alignment: .top, spacing: 14) {
                            VStack(spacing: 6) {
                                Image(systemName: a.refused ? "xmark.circle" : "checkmark.circle")
                                    .font(.ui(.subheadline)).foregroundStyle(a.refused ? Color.orange : Color.secondary)
                                if k < acts.count - 1 { Capsule().fill(.quaternary).frame(width: 2).frame(maxHeight: .infinity) }      // 一步接一步的那道线
                            }
                            .frame(width: 22)
                            VStack(alignment: .leading, spacing: 16) {
                                Button { withAnimation(Motion.pick(Motion.layout)) { if on { opened.remove(a.id) } else { opened.insert(a.id) } } } label: {
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        Text(a.brief).font(.ui(.body)).lineLimit(on ? nil : 1).multilineTextAlignment(.leading)
                                        Spacer(minLength: 0)
                                        Image(systemName: "chevron.right").font(.ui(.footnote).weight(.semibold)).foregroundStyle(.tertiary).rotationEffect(.degrees(on ? 90 : 0))
                                    }
                                    .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                                .accessibilityHint(on ? "收起" : "展开")
                                if on { ActBlocks(act: a).transition(.opacity) }
                            }
                            .padding(.bottom, 22)
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

extension Talk {
    /// 正在想的时候那一行显示什么（测试从这儿进）
    nonisolated static func thinkingLine(_ thought: String) -> String { Mull.line(thought) }
}
