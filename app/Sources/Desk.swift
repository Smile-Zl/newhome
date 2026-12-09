import SwiftUI
import UniformTypeIdentifiers

/// 家：打开 App 先看到的地方，像 iPhone 桌面——今天的日期、小组件、小程序、最近的对话，底下一条输入框说一句就进聊天。
/// 长按进入编辑：拿掉不想摆的、去加小组件。东西都是系统样式，跟着她的外观走
struct Desk: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    let chat: () -> Void
    let past: () -> Void
    var tabbed = false      // 标签版：对话有自己的标签，右上角不放「对话」
    var addApp: (() -> Void)?      // 标签版：「添加」去「作品」标签
    @State private var editing = false
    @State private var adding = false
    @State private var works = false
    @State private var text = ""
    @State private var cards = Desk.shown
    @State private var hiddenApps = Set(UserDefaults.standard.array(forKey: "board.hidden.apps") as? [Int] ?? [])
    @State private var undo: (words: String, id: UUID, back: () -> Void)?      // 刚移除的：几秒内能撤销这一个
    @FocusState private var typing: Bool
    @State private var dragging: String?      // 正在拖的：a:应用编号 / c:卡片编号
    @State private var fresh = 0              // 刚给了日历权限：卡片重新取一次
    @State private var appOrder = UserDefaults.standard.array(forKey: "board.order.apps") as? [Int] ?? []
    @State private var glance = Board.glance      // AI 最近说的话
    @State private var agenda: Outside.Line?      // 今天接下来的头一件事
    @State private var sky: Sky.Brief?            // 天气（摆了天气卡才有）
    @ScaledMetric(relativeTo: .largeTitle) private var big: CGFloat = 40
    @State private var tall: CGFloat = 0          // 第一屏的高度（打字时键盘顶上来，不跟着缩）
    @State private var visible = true             // 首页露着没有（被聊天盖住、切到别的标签时，流动的底停下）

    /// 底是流动的颜色（没有单独给首页换照片、纯色）
    private var flowing: Bool { paint.homeFlow && !(paint.decor["home"]?.ground ?? false) }
    /// 摆出来的天气卡写的地方
    private var place: String { cards.flatMap(\.bricks).first { $0.kind == .weather }?.text?.trimmingCharacters(in: .whitespaces) ?? "" }

    /// 摆在家里的卡：她拼过的；还没拼过就先放两张现成的。按她拖好的顺序
    static var shown: [Card] {
        let hidden = Set(UserDefaults.standard.stringArray(forKey: "board.hidden.cards") ?? [])
        let all = Board.cards.isEmpty
            ? [Card(id: "home.reply", name: "最近回复", bricks: [Brick(kind: .reply)]), Card(id: "home.agenda", name: "今日日程", bricks: [Brick(kind: .agenda)])].filter { !hidden.contains($0.id) }
            : Desk.onBoard
        let order = UserDefaults.standard.stringArray(forKey: "board.order.cards") ?? []
        return Desk.arrange(all, order, \.id)
    }

    /// 按存好的顺序排：排过的在前，新来的按原来的先后跟在后面
    static func arrange<T, K: Hashable>(_ list: [T], _ order: [K], _ key: (T) -> K) -> [T] {
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return list.enumerated().sorted { a, b in
            let ra = rank[key(a.element)] ?? Int.max, rb = rank[key(b.element)] ?? Int.max
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }

    /// 长按一下就能拖（同时进入编辑）：拖到哪个上面，就跟它换位置
    private func begin(_ id: String) -> NSItemProvider {
        dragging = id
        if !editing { withAnimation(Motion.pick(Motion.layout)) { editing = true } }
        return NSItemProvider(object: id as NSString)
    }

    private func moveApp(_ from: String, before to: String) {
        guard from.hasPrefix("a:"), to.hasPrefix("a:"), let a = Int(from.dropFirst(2)), let b = Int(to.dropFirst(2)) else { return }
        var ids = shownApps.map(\.root)
        guard let i = ids.firstIndex(of: a), let j = ids.firstIndex(of: b), i != j else { return }
        ids.remove(at: i)
        ids.insert(a, at: j)
        appOrder = ids
        UserDefaults.standard.set(ids, forKey: "board.order.apps")
    }

    private func moveCard(_ from: String, before to: String) {
        guard from.hasPrefix("c:"), to.hasPrefix("c:") else { return }
        let a = String(from.dropFirst(2)), b = String(to.dropFirst(2))
        guard let i = cards.firstIndex(where: { $0.id == a }), let j = cards.firstIndex(where: { $0.id == b }), i != j else { return }
        let c = cards.remove(at: i)
        cards.insert(c, at: j)
        UserDefaults.standard.set(cards.map(\.id), forKey: "board.order.cards")
    }

    /// 点一张卡：空着的回复卡去聊天；日程卡还没权限就去要
    private func tap(_ c: Card) {
        guard c.bricks.count == 1, let b = c.bricks.first else { return }
        switch b.kind {
        case .reply where Board.glance.reply(b.ai) == nil: chat()
        case .agenda: Task { _ = await Phone.allow(.event); fresh += 1 }
        default: break
        }
    }

    private var shownApps: [Thing] { Desk.arrange(home.apps.filter { !hiddenApps.contains($0.root) }, appOrder, \.root) }

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    hero(typing && tall > 0 ? tall : geo.size.height)      // 第一屏：只有问候、AI 的一句话；小组件、应用往上划才出来（编辑时收起来，直接看得到下面）
                    widgets
                    apps
                    recent
                }
                .modifier(FlowInk(on: flowing))
                .frame(maxWidth: Talk.column).frame(maxWidth: .infinity)      // iPad：居中一栏
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
            .onChange(of: geo.size.height, initial: true) { _, h in if !typing { tall = h } }
        }
        .scrollDismissesKeyboard(.interactively)
        .onDrop(of: [.text], isTargeted: nil) { _ in dragging = nil; return true }      // 松在空处：拖完了
        .onChange(of: editing) { _, on in if !on { dragging = nil } }      // 长按了没拖就松手：系统不告诉，点「完成」时清掉
        .overlay(alignment: .bottom) {
            if let u = undo {
                HStack(spacing: 16) {
                    Text(u.words).font(.subheadline).lineLimit(1)
                    Button("撤销") { withAnimation(Motion.pick(Motion.layout)) { u.back(); undo = nil } }.font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, 18).frame(minHeight: 44)
                .glassEffect(.regular, in: .capsule)
                .padding(.bottom, 12)
                .transition(.opacity)
            }
        }
        .background {
            ZStack {
                if let d = paint.decor["home"], d.ground { PageGround(look: d) } else if paint.homeFlow { Flow(paused: !visible) } else { Ground().ignoresSafeArea() }
                if let s = paint.decor["home"]?.stickers, !s.isEmpty, home.decorating != "home" { Stickers(stickers: s) }
            }
        }
        .decorEditing("home")
        .safeAreaInset(edge: .bottom) { if !editing { bar } }
        .toolbar {
            if editing {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { withAnimation(Motion.pick(Motion.layout)) { editing = false } } }
                ToolbarItem(placement: .topBarLeading) {
                    Menu("添加", systemImage: "plus") {
                        Button("添加小组件", systemImage: "square.grid.2x2") { adding = true }
                        Menu("第一屏显示", systemImage: "rectangle.portrait") {
                            Toggle("问候语", isOn: showing("hello"))
                            Toggle("AI 最近说的话", isOn: showing("reply"))
                            Toggle("日程和天气", isOn: showing("chips"))
                        }
                        Picker("背景", selection: Binding<String> { home.look.home_ground ?? "flow" } set: { v in home.restyle { $0.home_ground = v == "flow" ? nil : v } }) {
                            Text("流动的颜色").tag("flow")
                            Text("跟随整体外观").tag("theme")
                        }
                        .pickerStyle(.menu)
                        if !hiddenApps.isEmpty || !(UserDefaults.standard.stringArray(forKey: "board.hidden.cards") ?? []).isEmpty {
                            Button("恢复已移除的项目", systemImage: "arrow.uturn.backward") { restore() }
                        }
                    }
                }
            } else {
                ToolbarItem(placement: .topBarLeading) { Button("编辑") { withAnimation(Motion.pick(Motion.layout)) { editing = true } } }
                if !tabbed { ToolbarItem(placement: .topBarTrailing) { Button("对话", systemImage: "bubble.left.and.bubble.right") { past() } } }
                ToolbarItem(placement: .topBarTrailing) { Button("设置", systemImage: "gearshape") { home.switching = true } }
            }
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .sheet(isPresented: $adding, onDismiss: { cards = Desk.shown }) { NavigationStack { CardsPage() }.modifier(Follow()) }
        .sheet(isPresented: $works) { NavigationStack { Works() }.modifier(Follow()) }
        .onAppear { cards = Desk.shown; home.publishGlance(); glance = Board.glance; visible = true }
        .onDisappear { visible = false }
        .task(id: "\(fresh)|\(place)") {
            agenda = Outside.today().0.first
            let p = place
            guard !p.isEmpty else { sky = nil; return }      // 天气卡拿掉了：胶囊也不留
            let w = await Sky.brief(p)
            if !Task.isCancelled { sky = w }
        }
    }

    // MARK: 第一屏

    private func showing(_ part: String) -> Binding<Bool> {
        Binding { !paint.homeHide.contains(part) } set: { on in
            home.restyle { l in
                var h = Set(l.home_hide ?? [])
                if on { h.remove(part) } else { h.insert(part) }
                l.home_hide = h.isEmpty ? nil : h.sorted()
            }
        }
    }

    /// 第一屏：日期、一句大的问候、AI 最近说的那句话；最下面是今天要紧的事。占满一屏，往上划才是小组件和应用
    private func hero(_ screen: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(Date.now.formatted(.dateTime.locale(Locale(identifier: "zh_CN")).weekday(.wide).month().day()))
                .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                .padding(.top, 8)
            if !editing { Spacer().frame(height: max(screen * 0.17, 28)) }
            if !paint.homeHide.contains("hello") {
                Text(Desk.hello).font(.system(size: big, weight: .bold)).padding(.top, editing ? 4 : 0)
            }
            if !editing, !paint.homeHide.contains("reply") { words.padding(.top, 18) }
            if !editing {
                Spacer(minLength: 24)
                if !paint.homeHide.contains("chips") { chips }
                Image(systemName: "chevron.compact.up").font(.title3).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity).padding(.top, 14).padding(.bottom, 2)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: editing ? nil : max(screen - 24, 0), alignment: .topLeading)
    }

    /// AI 最近说的那句话：点一下回到对话。还没聊过就写一句怎么开始
    @ViewBuilder private var words: some View {
        if let r = glance.reply(nil), !r.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Button {
                // 这句话可能是别的对话里说的：先回到跟它最近的那段
                if home.mind?.id != r.ai || home.isGroup, let e = home.entries.first(where: { $0.group == nil && $0.who == r.ai }) { home.open(e.id) }
                chat()
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    if let m = home.minds.first(where: { $0.id == r.ai }) ?? home.mind { Avatar(mind: m, side: 26).accessibilityHidden(true) }
                    Text(Home.plain(r.text)).font(.title3).lineSpacing(5).lineLimit(4).multilineTextAlignment(.leading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(r.name + "最近说：" + Home.plain(r.text))
            .accessibilityHint("回到对话")
        } else {
            Text(home.mind == nil ? "连接一个 AI 服务，就可以开始对话。" : "想聊什么、想做什么，在下面说一句。")
                .font(.title3).lineSpacing(5).foregroundStyle(.secondary)
        }
    }

    /// 今天要紧的：接下来的头一件事、天气
    @ViewBuilder private var chips: some View {
        if agenda != nil || sky != nil {
            HStack(spacing: 8) {
                if let a = agenda { chip("calendar", a.time.isEmpty ? a.title : a.time + " " + a.title) }
                if let s = sky { chip("cloud", "\(s.place) \(s.temp)°") }
            }
        }
    }

    private func chip(_ icon: String, _ words: String) -> some View {
        Label(words, systemImage: icon).font(.footnote).lineLimit(1)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(.ultraThinMaterial, in: .capsule)
    }

    static var hello: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<11: "早上好"
        case 11..<14: "中午好"
        case 14..<18: "下午好"
        case 18..<23: "晚上好"
        default: "晚上好"
        }
    }

    // MARK: 小组件

    private var widgets: some View {
        let cols = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
        return LazyVGrid(columns: cols, spacing: 14) {
            ForEach(cards) { c in
                BoardCard(card: c, glance: Board.glance)
                    .id("\(c.id)-\(fresh)")
                    .frame(height: 158)
                    .contentShape(.rect(cornerRadius: 22))
                    .onTapGesture { if !editing { tap(c) } }
                    .overlay(alignment: .topLeading) { if editing { remove { hideCard(c) } } }
                    .wiggle(editing && dragging != "c:" + c.id)
                    .contentShape(.dragPreview, .rect(cornerRadius: 22, style: .continuous))
                    .onDrag { begin("c:" + c.id) }
                    .onDrop(of: [.text], delegate: Swap(target: "c:" + c.id, dragging: $dragging, move: moveCard))
            }
        }
    }

    // MARK: 小程序

    @ViewBuilder private var apps: some View {
        let list = shownApps
        VStack(alignment: .leading, spacing: 12) {
            Text("应用").font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 18) {
                ForEach(list) { t in
                    Button { if !editing { home.zoomFrom = "desk.\(t.root)"; home.playing = t } } label: { AppIcon(thing: t) }
                        .buttonStyle(Press(on: !editing))
                        .zoomSource("desk.\(t.root)")
                        .overlay(alignment: .topLeading) { if editing { remove { hide(t) } } }
                        .wiggle(editing && dragging != "a:\(t.root)")
                        .contentShape(.dragPreview, .rect(cornerRadius: 14, style: .continuous))
                        .onDrag { begin("a:\(t.root)") }
                        .onDrop(of: [.text], delegate: Swap(target: "a:\(t.root)", dragging: $dragging, move: moveApp))
                }
                Button { if let addApp { addApp() } else { works = true } } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "plus").font(.title2.weight(.medium)).foregroundStyle(.secondary)
                            .frame(width: 60, height: 60).background(.fill.tertiary, in: .rect(cornerRadius: 14, style: .continuous))
                        Text("添加").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("添加应用")
            }
        }
    }

    // MARK: 最近的对话

    @ViewBuilder private var recent: some View {
        let last = Array(home.entries.prefix(3))
        if !last.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("最近对话").font(.headline)
                    Spacer()
                    Button("查看全部") { past() }.font(.subheadline)
                }
                VStack(spacing: 0) {
                    ForEach(last) { e in
                        Button { home.open(e.id); chat() } label: {
                            HStack {
                                Text(e.title).lineLimit(1)
                                Spacer()
                                Text(e.date, format: .relative(presentation: .named)).font(.footnote).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 13).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        if e.id != last.last?.id { Divider().padding(.leading, 16) }
                    }
                }
                .background(.fill.tertiary, in: .rect(cornerRadius: 22, style: .continuous))      // 内容区用系统填充色，玻璃只留给浮在上面的输入框
            }
        }
    }

    // MARK: 底下的输入框

    private var bar: some View {
        HStack(spacing: 10) {
            TextField(home.mind.map { "给 \($0.name) 发消息" } ?? "输入消息", text: $text)
                .focused($typing)
                .submitLabel(.send)
                .onSubmit(send)
                .padding(.leading, 18)
            if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.body.weight(.semibold)).foregroundStyle(.white)
                        .frame(width: 34, height: 34).background(paint.accent.color, in: .circle)
                }
                .accessibilityLabel("发送")
            } else {
                Button { chat() } label: { Image(systemName: "bubble.left").font(.body).foregroundStyle(.secondary).frame(width: 34, height: 34) }
                    .accessibilityLabel("打开对话")
            }
        }
        .padding(.trailing, 8)
        .frame(height: 50)
        .glassEffect(in: .capsule)
        .frame(maxWidth: Talk.column + 40)
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }

    private func send() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if !home.bubbles.isEmpty { home.fresh() }      // 从家里说的：开一段新的
        if home.say(t) { text = "" }
        typing = false
        chat()
    }

    // MARK: 编辑

    private func remove(_ act: @escaping () -> Void) -> some View {
        Button { withAnimation(Motion.pick(Motion.layout)) { act() } } label: {
            Image(systemName: "minus").font(.caption.weight(.bold)).foregroundStyle(.primary)
                .frame(width: 24, height: 24).glassEffect(in: .circle)
        }
        .buttonStyle(.plain)
        .offset(x: -8, y: -8)
        .accessibilityLabel("从首页移除")
    }

    private func hide(_ t: Thing) {
        hiddenApps.insert(t.root)
        UserDefaults.standard.set(Array(hiddenApps), forKey: "board.hidden.apps")
        offerUndo("已移除「\(t.name)」") {
            hiddenApps.remove(t.root)
            UserDefaults.standard.set(Array(hiddenApps), forKey: "board.hidden.apps")
        }
    }

    /// 底下给几秒「撤销」，只撤刚才这一个
    private func offerUndo(_ words: String, _ back: @escaping () -> Void) {
        let id = UUID()
        withAnimation(Motion.pick(Motion.fade)) { undo = (words, id, back) }
        Task {
            try? await Task.sleep(for: .seconds(5))
            if undo?.id == id { withAnimation(Motion.pick(Motion.fade)) { undo = nil } }
        }
    }

    private func restore() {
        withAnimation(Motion.pick(Motion.layout)) {
            hiddenApps = []
            UserDefaults.standard.removeObject(forKey: "board.hidden.apps")
            UserDefaults.standard.removeObject(forKey: "board.hidden.cards")
            cards = Desk.shown
        }
    }

    private func hideCard(_ c: Card) {
        var h = Set(UserDefaults.standard.stringArray(forKey: "board.hidden.cards") ?? [])
        h.insert(c.id)
        UserDefaults.standard.set(Array(h), forKey: "board.hidden.cards")
        cards.removeAll { $0.id == c.id }
        offerUndo("已移除「\(c.name)」") {
            var h = Set(UserDefaults.standard.stringArray(forKey: "board.hidden.cards") ?? [])
            h.remove(c.id)
            UserDefaults.standard.set(Array(h), forKey: "board.hidden.cards")
            cards = Desk.shown
        }
    }
}

extension Desk {
    /// 拼好的卡里哪些摆在家里（拿掉的不摆）
    static var onBoard: [Card] {
        let hidden = Set(UserDefaults.standard.stringArray(forKey: "board.hidden.cards") ?? [])
        return Board.cards.filter { !hidden.contains($0.id) }
    }
}

/// 拖到别的图标、卡片上面：跟它换位置（同一类才换）
private struct Swap: DropDelegate {
    let target: String
    @Binding var dragging: String?
    let move: (String, String) -> Void

    func dropEntered(info: DropInfo) {
        guard let d = dragging, d != target, d.prefix(2) == target.prefix(2) else { return }
        withAnimation(Motion.pick(Motion.layout)) { move(d, target) }
        UISelectionFeedbackGenerator().selectionChanged()
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool { dragging = nil; return true }
}

/// 家里的一张卡：跟桌面小组件画法一样，玻璃底
private struct BoardCard: View {
    let card: Card
    let glance: Glance
    @State private var outside = Outside()
    var body: some View {
        CardFace(card: card, glance: glance, size: card.bricks.count > 2 ? .medium : .small, outside: outside)
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.fill.tertiary, in: .rect(cornerRadius: 22, style: .continuous))      // 内容区用系统填充色，玻璃只留给浮在上面的输入框
            .task(id: card) { outside = await Outside.fetch(for: card) }
    }
}

/// 小程序的图标：它自己的图标（Emoji 或照片放在色块上）加名字
/// 流动的底色上：字按流动的那几个颜色配，保证看得清
private struct FlowInk: ViewModifier {
    @Environment(\.paint) private var paint
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.foregroundStyle(paint.ink.clear(on: Flow.colors(paint, hour: Calendar.current.component(.hour, from: .now))).color) }
        else { content }
    }
}

private struct AppIcon: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    let thing: Thing
    var body: some View {
        VStack(spacing: 6) {
            AppGlyph(thing: thing, side: 60)
            Text(thing.name).font(.caption).lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(thing.name)
        .accessibilityAddTraits(.isButton)
    }
}

private struct Wiggle: ViewModifier {
    let on: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var tilt = false
    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(on && !still ? (tilt ? 1.2 : -1.2) : 0))
            .animation(on && !still ? .easeInOut(duration: 0.13).repeatForever(autoreverses: true) : .default, value: tilt)
            .onChange(of: on) { _, v in tilt = v }
    }
}

extension View {
    func wiggle(_ on: Bool) -> some View { modifier(Wiggle(on: on)) }
}
