import SwiftUI
import WidgetKit

/// 桌面小组件在 App 这边：几款现成的、编辑页、把近况交给小组件、点小组件打开到哪、AI 帮着拼
extension Card {
    /// 现成的几款：用户拿来就能用，想改再改
    @MainActor static func presets(_ home: Home) -> [Card] {
        let apps = home.apps.prefix(4).map { Brick(kind: .app, app: $0.root) }
        let all: [Card?] = [
            // 一样的只留一个：对话入口有几个 AI 就摆几个（一个都没有就一个大按钮）；天气、日程、回复想放一起，加好以后在里面加积木
            Card(name: String(localized: "一键对话"), bricks: home.minds.count > 1 ? home.minds.prefix(4).map { Brick(kind: .chat, ai: $0.id) } : [Brick(kind: .chat)]),
            Card(name: String(localized: "最近回复"), bricks: [Brick(kind: .reply)]),
            Card(name: String(localized: "今日用量"), bricks: [Brick(kind: .usage)]),
            Card(name: String(localized: "今日安排"), bricks: [Brick(kind: .weather, text: ""), Brick(kind: .agenda)]),
            apps.isEmpty ? nil : Card(name: String(localized: "小程序入口"), bricks: Array(apps)),      // 一个都没有：不给，加了也点不开
            Card(name: String(localized: "倒数日"), bricks: [Brick(kind: .countdown, text: String(localized: "纪念日"), date: Calendar.current.date(byAdding: .day, value: 30, to: .now))]),
            Card(name: String(localized: "锁屏 · 语音提问"), bricks: [Brick(kind: .ask)]),
        ]
        return all.compactMap { $0 }
    }
}

extension Home {
    /// 存的时候已经并成一行了的：开头那几个动作去掉
    nonisolated static func unact(_ s: String) -> String {
        var t = Substring(s)
        while let a = t.first, "（(".contains(a), let z = t.firstIndex(where: { "）)".contains($0) }), Piece.isAct(t[...z]), t[t.index(after: z)...].first?.isWhitespace != false { t = t[t.index(after: z)...].drop(while: \.isWhitespace) }
        return t.isEmpty ? String(localized: "新消息") : String(t)
    }

    /// 把近况交给小组件：各家最近一句、用量、小程序、外观颜色。没变不写
    func publishGlance(force: Bool = false) {
        guard force || UIApplication.shared.applicationState == .background || Date.now.timeIntervalSince(Home.glancedAt) > 5 else {
            if glancing == nil {      // 五秒里来了好几回：攒着，最后补交一次，不丢掉末尾那句
                glancing = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(5))
                    guard !Task.isCancelled, let self else { return }
                    glancing = nil
                    if !writing { publishGlance(force: true) }      // 正回着的，回完自己会交
                }
            }
            return
        }
        glancing?.cancel()
        glancing = nil
        Home.glancedAt = .now
        var g = Board.glance
        g.minds = minds.map { m in Glance.Mind(id: m.id, name: m.name, mark: m.avatar.flatMap { $0.hasPrefix("pic:") || $0.hasPrefix("#") ? nil : $0 }) }
        let here = isGroup ? groupName ?? Crowd.title(members, minds: minds) : mind?.name
        g.chat = here.map { Glance.Chat(id: id.uuidString, name: $0) }
        // 这一段里每家最近说的一句，跟以前记着的合起来
        var latest: [String: Glance.Reply] = [:]
        for b in bubbles.reversed() where !b.mine && b.by != "guide" {      // 从新往旧，每家只要最近那句
            let who = b.who.isEmpty ? (mind?.id ?? "") : b.who
            guard !who.isEmpty, latest[who] == nil, !b.shown.isEmpty else { continue }
            latest[who] = Glance.Reply(ai: who, name: Crowd.name(who, minds: minds), text: String(oneLine(String(b.shown.prefix(600))).prefix(300)), at: b.at ?? entries.first { $0.id == id }?.date ?? .now, chat: id.uuidString)
        }
        for r in g.replies where r.chat != nil && r.chat != id.uuidString && entries.contains(where: { $0.id.uuidString == r.chat }) {      // 只是打开了一段旧的：桌面上那句更新，不换回旧的
            if let mine = latest[r.ai], mine.at < r.at { latest[r.ai] = nil }
        }
        var all = g.replies.filter { r in latest[r.ai] == nil && minds.contains { $0.id == r.ai } && (r.chat == nil || (r.chat != id.uuidString || skip > 0) && entries.contains { $0.id.uuidString == r.chat }) }      // 删了的对话、删了的那句：不留在桌面上
        if look.act == "hide" { all = all.map { var r = $0; r.text = Home.unact(r.text); return r } }      // 后来才设成不显示动作的：以前存的也去掉
        all += latest.values
        all = all.filter { r in minds.contains { $0.id == r.ai } }.map { var r = $0; r.name = Crowd.name(r.ai, minds: minds); return r }      // 断开了的不留，改了名字的跟着改
        g.replies = all.sorted { $0.at > $1.at }
        let day = Ledger.day()
        g.day = day
        g.today = ledger.total(day).reduce(Usage()) { $0 + $1.usage }.total
        g.month = ledger.total(String(day.prefix(7))).reduce(Usage()) { $0 + $1.usage }.total
        g.apps = apps.map { Glance.App(root: $0.root, name: $0.name) }
        g.notes = g.notes.filter { k, _ in apps.contains { String($0.root) == k } }
        func colors(_ dark: Bool) -> Glance.Colors {
            let p = Paint(look, dark: dark)
            return Glance.Colors(ground: p.ground[1].hex, ink: p.ink.hex, accent: p.accent.hex, soft: p.soft.hex)
        }
        (g.light, g.dark) = (colors(false), colors(true))
        Board.publish(g)
    }
    static var glancedAt = Date.distantPast

    /// 小程序往小组件上放的一条：newhome.widget('标题', '值', [[毫秒时间戳, '到那时换成的值', '换成的标题（可不写）'], …])
    func note(_ root: Int, title: String, value: String, later: [Glance.Note.Later] = []) {
        var g = Board.glance
        if title.isEmpty, value.isEmpty {      // 应用里没东西了：摘掉，不留着旧的那一条
            guard g.notes.removeValue(forKey: String(root)) != nil else { return }
        } else {
            var n = Glance.Note(title: String(title.prefix(30)), value: String(value.prefix(60)), at: .now, later: later.isEmpty ? nil : later)
            if let old = g.notes[String(root)] {      // 跟放着的一样：不写、不叫小组件重画（系统一天只让重画那么多回）
                n.at = old.at
                if n == old { return }
                n.at = .now
            }
            g.notes[String(root)] = n
        }
        Board.publish(g)
    }

    /// 点小组件打开的地址
    /// 控制中心点的按钮：记着要去哪（chat 新建对话、ask 语音提问），拿出来照着走
    func takeControl() {
        guard let to = ControlInbox.pending.last else { return }      // 连点了几下：照最后那一下
        ControlInbox.pending = []
        guard let url = URL(string: "newhome://" + to) else { return }
        guard to == "chat" else { open(url); return }
        whenFree { [weak self] in      // 新建：空的群聊也换成新的单聊
            self?.begin()
            self?.open(url)
        }
    }

    func open(_ url: URL) {
        if url.isFileURL { openFile(url); return }      // 别的 App 里点开一个主题文件
        guard url.scheme == "newhome" else { return }
        let to = url.host() ?? ""
        if calling, to == "ask" || to == "camera" { return }      // 正打着电话：麦克风、相机都让给它
        if calling ? ["chat", "app", "host"].contains(to) : unsaved > 0 && to != "share" { whenFree { [weak self] in self?.open(url) }; return }      // 换了对话电话就断了、改的字就没了：完了再去
        switch to {
        case "chat":
            let ai = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "ai" }?.value
            // 灵动岛、锁屏上点的：回到正在回复的那段
            if let c = url.lastPathComponent.isEmpty ? nil : UUID(uuidString: url.lastPathComponent), c != id, entries.contains(where: { $0.id == c }) { open(c) }
            if let ai, !minds.contains(where: { $0.id == ai }) { flash(String(localized: "「\(Home.partings[ai]?.name ?? "AI")」已断开连接")) }      // 小组件上选的那家断开了：到了聊天页说一声
            if let ai, let m = minds.first(where: { $0.id == ai }), m.id != mind?.id || isGroup { fresh(); use(m, m.model) }
            goChat += 1      // 开着的作品由 App 收起，收好了再开聊天
        case "host":      // 电脑上的配对码：填好邀请，点不点「连接」由对方定
            guard Backstage.invite(url.absoluteString) != nil else { return }
            let busy = covered || playing != nil
            stopPlaying()
            uncover()
            Task { try? await Task.sleep(for: .milliseconds(busy ? 800 : 50)); inviting = url.absoluteString }      // 盖着的先收下去，不然弹不出来
        case "share": Task { await takeShared() }      // 从别的 App 分享进来
        case "ask":
            goChat += 1
            dictateWaiting = true
            dictateNow += 1      // 聊天页接到就开始听
        case "camera":
            goChat += 1
            cameraWaiting = true
            cameraNow += 1      // 聊天页接到就打开相机
        case "app":
            guard let root = Int(url.lastPathComponent), let t = apps.first(where: { $0.root == root }) else { flash(String(localized: "此应用已删除")); break }
            if covered { playLater(t); uncover() }      // 设置、记忆、浏览器这些开着：先收起来，不然全屏那页盖不上去
            else if playing != nil, playUp { zoomFrom = nil; playing = t } else { play(t) }
        default: break
        }
    }

    /// AI 拼小组件
    func makeCard(_ d: [String: Any]) -> String {
        let name = (d["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return "没写名字" }
        guard let raw = d["bricks"] as? [[String: Any]], !raw.isEmpty else { return "没写放什么积木" }
        var bricks: [Brick] = []
        for r in raw.prefix(6) {
            guard let k = (r["kind"] as? String).flatMap(Brick.Kind.init(rawValue:)) else { return "积木 kind 只能是：" + Brick.Kind.allCases.map(\.rawValue).joined(separator: "、") }
            var b = Brick(kind: k, text: (r["text"] as? String).map { String($0.prefix(80)) })
            if let s = r["date"] as? String {
                let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.calendar = Calendar(identifier: .gregorian)
                guard let day = f.date(from: s) else { return "日期写成 2026-12-25 这样" }
                b.aim(day)
            }
            if let a = r["ai"] as? String, !a.isEmpty {
                guard let m = minds.first(where: { $0.id == a || $0.name == a }) else { return "没有叫「\(a)」的 AI。现在接着的：" + minds.map(\.name).joined(separator: "、") }
                b.ai = m.id
            }
            if let a = r["app"] as? String, !a.isEmpty {
                guard let t = apps.first(where: { $0.name == a }) else { return "没有叫「\(a)」的应用" }
                b.app = t.root
            }
            if k == .countdown, b.date == nil { return "倒数日要写 date" }
            if [.app, .note].contains(k), b.app == nil { return "app、note 要写 app（应用名）" }
            bricks.append(b)
        }
        func hex(_ k: String) -> String? { (d[k] as? String).flatMap { RGB($0) }?.hex }
        var cards = Board.cards
        let card = Card(id: cards.first { $0.name == name }?.id ?? UUID().uuidString, name: name, bricks: bricks, tint: hex("tint"), ground: hex("ground"))
        if let i = cards.firstIndex(where: { $0.id == card.id }) { cards[i] = card } else { cards.append(card) }
        guard Board.save(cards) else { return "手机没地方存了，没拼成" }
        publishGlance(force: true)
        return "拼好了「\(name)」。告诉对方：长按桌面空白处 → 左上角「编辑」→ 添加小组件 → Yowo，放上以后长按它 → 编辑小组件，选「\(name)」。"
            + (Board.shared ? "" : "（这台设备上小组件暂时还读不到，等 App 开通共享后就能显示）")
    }
}

/// 设置 → 外观 → 桌面小组件
struct CardsPage: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    @State private var cards = Board.cards
    @State private var editing: Card?
    @State private var binning: Card?
    @AppStorage("live") private var live = true
    @AppStorage("live.preview") private var preview = false

    var body: some View {
        List {
          Group {
            if cards.isEmpty {
                Section { Text("暂无小组件。可从下方选择现成样式，或让 AI 为你制作。").foregroundStyle(.secondary) }
            } else {
                Section {
                    ForEach(cards) { c in
                        Button { editing = c } label: { Row(card: c) }.buttonStyle(.plain)
                            .swipeActions(allowsFullSwipe: false) { Button("删除", role: .destructive) { binning = c } }
                    }
                    .onMove { cards.move(fromOffsets: $0, toOffset: $1); Board.save(cards) }
                } header: { Text("我的小组件").head() } footer: { Text("添加到首页：在首页长按，选择「编辑首页」→「添加」。\n添加到主屏幕：长按主屏幕空白处，选择「编辑」→「添加小组件」→「Yowo」，添加后长按小组件选择要显示的内容。").foot() }
            }
            Section {
                ForEach(Card.presets(home)) { p in
                    Button { var c = p; c.id = UUID().uuidString; editing = c } label: { Row(card: p) }.buttonStyle(.plain)      // 先看、先改，点「添加小组件」才加上
                }
            } header: { Text("添加").head() } footer: { Text("也可以在对话中说「帮我做一个显示天气和日程的小组件」。").foot() }
            Section {
                Toggle("在灵动岛和锁屏显示回复进度", isOn: $live)
                if live { Toggle("同时显示回复内容", isOn: $preview) }
            } footer: { Text("AI 回复超过 3 秒时显示，回复完成一分钟后收起。显示内容时，他人也可在锁定屏幕上看到。").foot() }
          }
          .themedRow()      // 行底跟着「表面」走
        }
        .modifier(Floor())
        .navigationTitle("小组件").navigationBarTitleDisplayMode(.inline)
        .askDelete($binning, title: { String(localized: "删除「\($0.name)」？") }, message: { _ in String(localized: "此小组件将从首页移除，删除后无法恢复。已添加到 iOS 主屏幕的会显示“已删除”，长按即可移除。") }, button: String(localized: "删除小组件")) { c in
            let all = cards.filter { $0.id != c.id }
            guard Board.save(all) else { return home.flash(String(localized: "未能删除，请检查存储空间")) }
            cards = all
            home.boardDrop(card: c.id)
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } }
            if !cards.isEmpty { ToolbarItem(placement: .primaryAction) { EditButton() } }
        }
        .sheet(item: $editing) { c in
            NavigationStack {
                CardEdit(card: c, adding: !cards.contains { $0.id == c.id }) { new in
                    var all = cards
                    if let i = all.firstIndex(where: { $0.id == new.id }) { all[i] = new } else { all.append(new) }
                    guard Board.save(all) else { home.flash(String(localized: "未能保存，请检查存储空间")); return false }      // 编辑页留着，改的不丢
                    cards = all
                    return true
                }
            }
            .modifier(Follow())
        }
        .onAppear { cards = Board.cards; home.publishGlance(force: true) }
        .onReceive(NotificationCenter.default.publisher(for: Board.changed)) { _ in cards = Board.cards }      // 开着这页时 AI 拼了一张、改了一张
        .onChange(of: live) { if !live { Live.clear() } }      // 关了：还留在锁屏上的马上收掉
        .onChange(of: preview) { if !preview { Live.hush() } }
    }

    private struct Row: View {
        let card: Card
        var body: some View {
            HStack(spacing: 12) {
                Image(systemName: card.bricks.first?.kind.icon ?? "square.dashed").frame(width: 30, height: 30).background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.name)
                    // 下面一行只在拼了几样的时候写拼了什么（同一样摆了几个只写一次；只有一样的，名字已经说清楚了）
                    let kinds = card.bricks.map(\.kind.name).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
                    if kinds.count > 1 { Text(kinds.joined(separator: " · ")).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
            }
            .contentShape(.rect)
        }
    }
}

/// 改一张卡：名字、颜色、积木
struct CardEdit: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    @State var card: Card
    var adding = false      // 从现成的里挑的：还没加上
    let done: (Card) -> Bool      // 存进去了没有
    @State private var size: CardSize = .small
    @State private var outside = Outside()
    @State private var was: Card?      // 打开时的样子
    @State private var leaving = false
    private var dirty: Bool { was.map { $0 != card } ?? false }

    var body: some View {
        Form {
          Group {
            Section { Picker("预览大小", selection: $size) { ForEach(CardSize.allCases) { Text($0.name).tag($0) } } }
            Section { preview.frame(maxWidth: .infinity).listRowBackground(Color.clear) }      // 预览不垫底，单独一组（跟上面放一组，霓虹那圈灯底边会不封口）
            Section { TextField("名称", text: $card.name) } header: { Text("名称").head() }
            Section {
                ForEach($card.bricks) { $b in BrickEdit(brick: $b) }
                    .onDelete { card.bricks.remove(atOffsets: $0) }
                    .onMove { card.bricks.move(fromOffsets: $0, toOffset: $1) }
                if card.bricks.count < 6 {
                    Menu {
                        ForEach(Brick.Kind.allCases) { k in Button(k.name, systemImage: k.icon) { card.bricks.append(Brick(kind: k, date: k == .countdown ? .now : nil)) } }
                    } label: { Label("添加积木", systemImage: "plus") }
                }
            } header: { Text("积木").head() } footer: { Text("小号显示前 2 块，中号前 3 块，大号最多 6 块，锁屏显示第 1 块。拖动可调整顺序。").foot() }
            Section {
                Toggle("跟随 App 外观", isOn: Binding { card.tint == nil && card.ground == nil } set: { on in
                    if on { (card.tint, card.ground) = (nil, nil) } else { (card.tint, card.ground) = (home.paintHex(\.accent), home.paintHex { $0.ground[1] }) }
                })
                if card.tint != nil || card.ground != nil {
                    ColorPicker("强调色", selection: color(\.tint), supportsOpacity: false)
                    ColorPicker("底色", selection: color(\.ground), supportsOpacity: false)
                }
            } header: { Text("颜色").head() }
          }
          .themedRow()      // 行底跟着「表面」走
        }
        .modifier(Floor())
        .navigationTitle(card.name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消", role: .cancel) { if dirty { leaving = true } else { dismiss() } } }
            ToolbarItem(placement: .confirmationAction) { Button(adding ? "添加小组件" : "保存") { if done(card) { dismiss() } }.disabled(card.name.trimmingCharacters(in: .whitespaces).isEmpty || card.bricks.isEmpty) }
        }
        .onAppear { if was == nil { was = card } }
        .modifier(KeepEdits(dirty: dirty, leaving: $leaving))      // 改到一半往下拉：先问，不悄悄丢掉
        .task(id: card) {
            let got = await Outside.fetch(for: card)
            if !Task.isCancelled { outside = got }
        }
    }

    private var preview: some View {
        let (w, h): (CGFloat, CGFloat) = switch size {
        case .small: (158, 158)
        case .medium: (338, 158)
        case .large: (338, 354)
        case .circle: (72, 72)
        case .rect: (170, 72)
        }
        let g = Board.glance
        return CardFace(card: card, glance: g, size: size, outside: outside)
            .padding(size.lock ? 8 : 16)
            .frame(width: w, height: h)
            .foregroundStyle(size.lock ? Color.white : Color.primary)
            .background(size.lock ? AnyShapeStyle(Color.black.opacity(0.8)) : AnyShapeStyle(Color(hex: card.ground ?? (g.light.ground))), in: .rect(cornerRadius: size.lock ? (size == .circle ? 36 : 16) : 22))
            .environment(\.colorScheme, .light)
    }

    private func color(_ k: WritableKeyPath<Card, String?>) -> Binding<Color> {
        Binding { Color(hex: card[keyPath: k] ?? "#888888") } set: { c in
            let u = UIColor(c).resolvedColor(with: .current)
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            u.getRed(&r, green: &g, blue: &b, alpha: &a)
            card[keyPath: k] = RGB(r: Double(r), g: Double(g), b: Double(b)).hex
        }
    }
}

/// 一块积木的设置
private struct BrickEdit: View {
    @Environment(Home.self) private var home
    @Binding var brick: Brick

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(brick.kind.name, systemImage: brick.kind.icon).font(.ui(.subheadline).weight(.medium))
            switch brick.kind {
            case .text: TextField("要显示的文字", text: text)
            case .weather: TextField("地点，例如 杭州", text: text)
            case .countdown:
                TextField("名称，例如 生日", text: text)
                DatePicker("日期", selection: Binding { brick.when ?? .now } set: { brick.aim($0) }, displayedComponents: .date)
            case .reply, .chat:
                Picker("AI", selection: $brick.ai) {
                    Text("正在使用的").tag(String?.none)
                    ForEach(home.minds) { Text($0.name).tag(Optional($0.id)) }
                }
            case .app, .note:
                Picker("小程序", selection: $brick.app) {
                    Text("未选择").tag(Int?.none)
                    ForEach(home.apps) { Text($0.name).tag(Optional($0.root)) }
                }
            case .ask, .agenda, .usage: EmptyView()
            }
        }
        .padding(.vertical, 2)
    }

    private var text: Binding<String> { Binding { brick.text ?? "" } set: { brick.text = $0 } }
}

extension Home {
    /// 现在外观里的一个颜色（浅色模式下）
    func paintHex(_ k: (Paint) -> RGB) -> String { k(Paint(look, dark: false)).hex }
}
