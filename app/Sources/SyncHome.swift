import SwiftUI

extension Sync {
    private static var kept: UserDefaults { .standard }
    /// 对方打开了没有。默认关；不进备份（换了手机、换回备份都要自己再开）
    static var on: Bool { kept.bool(forKey: "sync.on") }
    static func turn(_ v: Bool) { kept.set(v ? true : nil, forKey: "sync.on") }
    /// 点了删除、还没记进账的那几段。先记下再删文件：中间被关掉，也知道是对方删的，不是文件丢了
    static var dropped: [String] { get { kept.stringArray(forKey: "sync.dropped") ?? [] } set { kept.set(newValue.isEmpty ? nil : newValue, forKey: "sync.dropped") } }
    static var why: Snag? { get { kept.string(forKey: "sync.why").flatMap(Snag.init) } set { kept.set(newValue?.rawValue, forKey: "sync.why") } }

    static let folder = URL.applicationSupportDirectory.appending(path: "sync")
    /// 关掉并清账：本机的对话、iCloud 上的都不动。再打开就是从头合一遍
    static func reset(_ why: Snag? = nil) {
        turn(false)
        dropped = []
        self.why = why
        try? FileManager.default.removeItem(at: folder)
    }
}

/// 一趟里碰文件、碰 iCloud 的那些活。不认识聊天页：测试直接拿它跑几台假设备
nonisolated struct SyncDesk: Sendable {
    let book: SyncBook, shelf: Shelf, wire: any SyncWire

    /// 列表上的一段：跟谁聊、置顶没有
    struct Chat: Sendable, Equatable {
        var id: UUID, who: String?, pinned = false
        init(_ e: Entry) { (id, who, pinned) = (e.id, e.who, e.pinned == true) }
    }

    /// 这段现在的样子：文件没动过、没忘掉过什么、置顶没变，就不用再读
    func sig(_ c: Chat, _ forgets: Int) -> String? {
        let u = shelf.units(c.id)
        return u.isEmpty ? nil : u.map { $0.name + $0.sig }.joined(separator: "|") + "|\(c.who ?? "")|\(c.pinned)|\(forgets)"
    }
    private func talk(_ p: Page, _ c: Chat) -> Sync.Talk { Sync.Talk(name: p.name, who: p.owner ?? c.who, pinned: c.pinned ? true : nil) }
    /// 群聊、以前拉过别的 AI 进来的：不传
    private func crowd(_ p: Page) -> Bool { (p.members ?? []).count > 1 || p.lines.contains { ($0.ears ?? []).count > 1 } }

    // MARK: 扫

    /// 记进账。回：账跟文件对上了没有（读不出来、正在变、少得可疑的都不算）
    @discardableResult func scan(_ c: Chat, had: String?, forgets: Int, masks: [String: [Range<Int>]]) async throws -> Bool {
        guard let s = sig(c, forgets) else { return false }
        if s == had { return true }
        guard let p = shelf.whole(c.id), sig(c, forgets) == s, !crowd(p) else { return false }
        let rows = Sync.rows(p.lines, masks), here = Set(rows.map(\.id))
        let files = Dictionary(p.lines.filter { here.contains($0.id) }.map { ($0.id, Sync.files(Sync.face($0, masks[$0.id.uuidString] ?? []) ?? $0)) }, uniquingKeysWith: { a, _ in a })
        return try await book.scan(c.id, rows: rows, files: files, talk: Sync.write(talk(p, c)), sig: s) != .doubtful
    }

    // MARK: 收

    func pull() async throws {
        var again = false
        while true {
            do {
                let r = try await wire.changes(since: try await book.token())
                try await book.take(r.ops, token: r.token)
                if !r.more { return }
            } catch Sync.Snag.stale where !again {      // 记号过期了：从头收一遍，账上已经有的不变
                again = true
                try await book.forgetToken()
            }
        }
    }

    // MARK: 放

    struct Plan: Sendable {
        var chat: UUID
        var sig: String?            // 照着哪个样子算的；nil 是本机还没有这段
        var page: Page              // 最后一截（早的几截在 parts 里）
        var fresh: [Page.Slice] = []
        var whole: [Page.Line]      // 整段
        var same = false            // 文件不用动
        var lost = false            // 有删掉的、改了字的：以前贴过的记忆都不再贴
        var pinned = false
        var nodes: [UUID: Sync.Node] = [:], talk: Sync.Node?, done: Set<UUID> = []
        var want: [String] = []     // 本机还没有的图、录音
        var toss: [String] = []     // 没人用了的
        /// 列表上该怎么写
        func entry(_ was: Entry?, _ shelf: Shelf) -> Entry? {
            var p = page
            (p.lines, p.parts) = (whole, nil)
            guard var e = shelf.entry(p) else { return was }
            if e.who == nil { e.who = was?.who }
            e.pinned = pinned ? true : nil
            return e
        }
    }

    /// 算好这一段该是什么样（慢，放在后面算）。账跟文件没对上的回 nil，下一趟再来
    func plan(_ chat: UUID, _ c: Chat?, forgets: Int, masks: [String: [Range<Int>]]) async throws -> Plan? {
        let nodes = try await book.nodes(chat), t = try await book.talk(chat), said = t.flatMap { Sync.talk($0.op.body) }
        guard t?.op.dead != true else { return nil }
        var base: Page, tail: Page?, s: String?
        if let c {
            guard let now = sig(c, forgets), try await book.sigs()[chat] == now, let p = shelf.whole(chat), let last = shelf.tail(chat), sig(c, forgets) == now, !crowd(p) else { return nil }
            (base, tail, s) = (p, last, now)
        } else {
            guard shelf.gone(chat) else { return nil }      // 文件在、目录里没有：正在删、正在存
            base = Page(id: chat, lines: [], owner: said?.who, name: said?.name)
        }
        let (out, done) = Sync.lay(nodes, over: base.lines, masks: masks)
        guard out.contains(where: \.mine) else { return nil }      // 只到了一半：等它说的那句
        let same = zip(base.lines, out).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(base.lines.count, out.count)
        let cut = Page.cut(out, parts: tail?.parts ?? [], skip: 0, from: same)
        var page = tail ?? base
        (page.lines, page.parts) = (cut.tail, cut.parts.isEmpty ? nil : cut.parts)
        if let r = page.recap, out.firstIndex(where: { $0.id == r.upTo }).map({ same <= $0 }) ?? true { (page.recap, page.prompt, page.promptModel) = (nil, nil, nil) }      // 压过的那一段里有变的：提要作废重压
        var plan = Plan(chat: chat, sig: s, page: page, fresh: cut.fresh, whole: out, pinned: c?.pinned ?? false, nodes: nodes, talk: t, done: done)
        if let said, t?.applied == false {
            plan.page.name = said.name
            if let w = said.who { plan.page.owner = w }
            plan.pinned = said.pinned == true
        }
        plan.same = c != nil && same == out.count && out.count == base.lines.count && plan.page == tail
        let now = Dictionary(out.map { ($0.id, $0.text) }, uniquingKeysWith: { a, _ in a })
        plan.lost = base.lines.contains { now[$0.id] != $0.text }
        let used = Set(out.flatMap(Sync.files))
        plan.want = used.filter { n in Sync.spot(n, shelf.home).map { !Backup.exists($0) } ?? false }
        plan.toss = Set(base.lines.flatMap(Sync.files)).subtracting(used).filter { !MemeBox.ok($0) }
        return plan
    }

    /// 写进文件。跟别的存盘排在同一条队上、一口气做完：样子跟算的时候不一样了就不写，下一趟再来
    func commit(_ p: Plan, _ c: Chat?, forgets: Int, entries: [Entry]) -> Bool {
        if let s = p.sig { guard let c, sig(c, forgets) == s else { return false } } else { guard shelf.gone(p.chat) else { return false } }
        if p.same { shelf.keep(entries); return true }
        guard (try? shelf.save(p.page, entries, fresh: p.fresh)) != nil else { return false }
        for f in p.toss { if let u = Sync.spot(f, shelf.home) { try? FileManager.default.removeItem(at: u) } }
        return true
    }

    /// 写稳了，记一笔
    func settle(_ p: Plan, _ e: Entry, forgets: Int, masks: [String: [Range<Int>]]) async throws {
        let c = Chat(e)
        var whole = p.page
        (whole.lines, whole.parts) = (p.whole, nil)
        let faces = Dictionary(Sync.rows(p.whole, masks).map { ($0.id, $0.body) }, uniquingKeysWith: { a, _ in a })
        try await book.laid(p.chat, p.nodes, done: p.done, faces: faces, talk: p.talk, talkFace: Sync.write(talk(whole, c)), sig: sig(c, forgets) ?? "", want: p.want)
    }

    /// 整段在别的设备上删了，可本机在那以后（或者那台还不知道的时候）又说了话：那几句另开一段。编号是算出来的，做到一半重来也还是同一段
    func rescue(_ chat: UUID, _ masks: [String: [Range<Int>]]) async throws -> Page? {
        let left = try await book.castaways(chat)
        guard !left.isEmpty, let p = shelf.whole(chat) else { return nil }
        let some = p.lines.filter { left.contains($0.id) }
        guard some.contains(where: \.mine) else { return nil }
        var out = Page(id: Sync.derive(chat, "rescue"), lines: some, owner: p.owner, name: p.name)
        for i in out.lines.indices {
            if let m = masks[out.lines[i].id.uuidString], !m.isEmpty, let f = Sync.face(out.lines[i], m) { out.lines[i] = f }      // 盖住的字是按编号记的：换了编号就得真换掉
            if let q = out.lines[i].quoteOf { out.lines[i].quoteOf = left.contains(q) ? Sync.derive(q, "rescue") : nil }
            out.lines[i].kin = out.lines[i].kin?.map { Sync.derive($0, "rescue") }
            out.lines[i].id = Sync.derive(out.lines[i].id, "rescue")
        }
        return out
    }

    // MARK: 发

    /// ok：每发一批以前问一声（关掉了、刚又忘掉了什么：手上这批作废）
    func push(_ ok: @Sendable () async -> Bool) async throws {
        while true {      // 先传图和录音，再传说它们的那句
            let some = try await book.rising(8)
            if some.isEmpty { break }
            for n in some {
                guard await ok() else { return }
                if let u = Sync.spot(n, shelf.home), Backup.exists(u) { try await wire.rise(n, u) }
                try await book.risen(n)
            }
        }
        while true {
            let ops = try await book.outbox(200, bytes: 900_000)
            if ops.isEmpty { break }
            guard await ok() else { return }
            let kept = try await wire.put(ops)
            try await book.sent(ops.filter { kept.contains($0.name) })
            guard kept.count == ops.count else { throw Sync.Snag.offline }      // 有几条没成：不急着重来
        }
        while true {
            let old = try await book.stale(200)
            if old.isEmpty { break }
            guard await ok() else { return }
            let gone = try await wire.drop(old)
            try await book.swept(Array(gone))
            guard gone.count == old.count else { throw Sync.Snag.offline }
        }
    }

    /// 把缺的图和录音取回来。回：取到了几个
    func fetch() async throws -> Int {
        var n = 0
        for name in try await book.wanted(12) {
            guard let to = Sync.spot(name, shelf.home) else { continue }
            if !Backup.exists(to) {
                guard let from = try await wire.fetch(name) else { try await book.fetched(name, ok: false); continue }      // 那台还没传上来
                let fm = FileManager.default, half = to.appendingPathExtension("part")
                try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.removeItem(at: half)
                try fm.copyItem(at: from, to: half)      // 那边给的是临时文件，随时会被清掉
                try fm.moveItem(at: half, to: to)
                try? fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: to.path(percentEncoded: false))
            }
            try await book.fetched(name, ok: true)
            n += 1
        }
        return n
    }
}

/// 设置里看的、几趟之间记着的
@Observable final class SyncDeck {
    static let shared = SyncDeck()
    private(set) var busy = false
    var why: Sync.Snag? = Sync.why
    var at: Date? = UserDefaults.standard.object(forKey: "sync.at") as? Date
    @ObservationIgnored var turn = 0          // 开关一次就变：正在路上的那一趟回来时对不上，就不接着做
    @ObservationIgnored var loop: Task<Void, Never>?
    @ObservationIgnored var nudge: Task<Void, Never>?
    @ObservationIgnored private var kept: SyncDesk?
    @ObservationIgnored var fresh = true      // 刚打开：以前没取到的图再试一遍
    @ObservationIgnored var wire: (any SyncWire)?      // 测试换成假的

    func desk(_ shelf: Shelf) throws -> SyncDesk {
        if let kept { return kept }
        let d = SyncDesk(book: try SyncBook(Sync.folder.appending(path: "book.sqlite")), shelf: shelf, wire: wire ?? SyncCloud())
        kept = d
        return d
    }

    func open() {
        turn += 1
        kept = nil
        Sync.reset()
        Sync.turn(true)
        (why, at) = (nil, nil)
    }
    func close(_ reason: Sync.Snag? = nil) {
        turn += 1
        loop?.cancel()
        nudge?.cancel()
        (loop, nudge, kept) = (nil, nil, nil)
        Sync.reset(reason)
        why = reason
    }

    func begin() -> Bool { if busy { return false }; busy = true; return true }
    func end() { busy = false }
    func done() {
        (why, at) = (nil, .now)
        Sync.why = nil
        UserDefaults.standard.set(at, forKey: "sync.at")
    }
}

extension Home {
    /// 开着的时候隔一会儿对一遍；离开时再对最后一遍
    func syncing(_ active: Bool) {
        let deck = SyncDeck.shared
        deck.loop?.cancel()
        deck.loop = nil
        guard Sync.on else { return }
        func run() async {
            for _ in 0..<300 where deck.busy { try? await Task.sleep(for: .milliseconds(100)) }      // 上一趟还在收尾
            if !Task.isCancelled { await syncOnce() }
        }
        if active {
            deck.fresh = true
            deck.loop = Task {
                while !Task.isCancelled {
                    await run()
                    try? await Task.sleep(for: .seconds(deck.why == nil ? 20 : 60))      // 出了事的隔久一点
                }
            }
        } else {
            let lease = Lease("sync"), work = Task { await run() }
            Task { try? await Task.sleep(for: .seconds(20)); work.cancel() }
            Task { await work.value; lease.end() }
        }
    }

    /// 刚存了东西：过两三秒对一遍，不等下一回
    func syncSoon() {
        let deck = SyncDeck.shared
        guard Sync.on, deck.loop != nil else { return }
        deck.nudge?.cancel()
        deck.nudge = Task { try? await Task.sleep(for: .seconds(3)); if !Task.isCancelled { await syncOnce() } }
    }

    /// 对一趟：先看本机改了什么，再收、放、发
    func syncOnce() async {
        let deck = SyncDeck.shared
        guard Sync.on, !staged, deck.begin() else { return }
        defer { deck.end() }
        let turn = deck.turn
        func off() -> Bool { turn != deck.turn || Task.isCancelled }
        do {
            let desk = try deck.desk(shelf), book = desk.book
            let was = try await book.meta("me"), me = try await desk.wire.ready(fresh: was == nil)
            guard !off() else { return }
            if let was, was != me { throw Sync.Snag.account }
            if was == nil { try await book.set("me", me) }

            if deck.fresh { try await book.retry(); deck.fresh = false }
            for one in Sync.dropped {
                if let c = UUID(uuidString: one) { try await book.kill(c) }
                Sync.dropped.removeAll { $0 == one }
            }

            // 盖住了哪些字：不知道就这一趟都不做，宁可晚一点，不能把忘掉的传出去
            let moving = maskMoving
            await moving?.value
            guard maskMoving == moving else { return }
            if vault == nil { wakeVault() }
            guard vault != nil || UserDefaults.standard.object(forKey: "vault.masked") as? Bool == false else { return }
            let forgot = forgets, masks = try await vault?.chatMasks() ?? [:]
            guard forgot == forgets else { return }

            save()
            await withCheckedContinuation { c in afterSave { c.resume() } }
            let had = try await book.sigs()
            for e in entries where (e.group ?? []).count < 2 && settled(e.id) {
                guard !off(), forgot == forgets else { return }
                let c = SyncDesk.Chat(e)
                _ = try await Task.detached(priority: .utility) { try await desk.scan(c, had: had[c.id], forgets: forgot, masks: masks) }.value
            }

            guard maskMoving == moving else { try await book.reread(id); return }      // 这会儿又改了一句：盖住的字还没搬过去，刚扫的不算

            try await desk.pull()
            for chat in try await book.loose() {
                guard !off(), forgot == forgets else { return }
                try await place(chat, desk, forgot, masks)
            }

            try await desk.push { [weak self] in await MainActor.run { self.map { turn == deck.turn && !Task.isCancelled && $0.forgets == forgot && $0.maskMoving == moving } ?? false } }
            guard !off() else { return }
            if try await desk.fetch() > 0 { filesVersion += 1 }
            if !off() { deck.done() }
        } catch {
            guard !off() else { return }
            let why = SyncCloud.why(error)
            if why == .account || why == .gone { deck.close(why) } else { (deck.why, Sync.why) = (why, why) }      // 换了账户、iCloud 上的被删了：停下来，本机的不动，等对方自己再开
        }
    }

    /// 收来的放进一段里
    private func place(_ chat: UUID, _ desk: SyncDesk, _ forgot: Int, _ masks: [String: [Range<Int>]]) async throws {
        guard settled(chat) else { return }
        let was = entries.first { $0.id == chat }
        guard was.map({ ($0.group ?? []).count < 2 }) ?? true else { return }      // 已经在这台上拉了别的 AI 进来：不动
        if try await desk.book.talk(chat)?.op.dead == true {      // 别的设备上把整段删了
            if was != nil {
                var keep = Set<String>()
                if let page = try await desk.rescue(chat, masks) {
                    keep = Set(page.lines.flatMap(Sync.files))
                    guard settled(chat) else { return }
                    if !entries.contains(where: { $0.id == page.id }), let e = shelf.entry(page) {
                        var all = entries
                        all.insert(e, at: Home.top(all))
                        guard onDisk({ [shelf] in (try? shelf.save(page, all)) != nil }) else { return }
                        entries = all
                    }
                }
                guard settled(chat) else { return }
                drop(chat, told: true, keep: keep)
            }
            try await desk.book.buried(chat)
            return
        }
        let c = was.map(SyncDesk.Chat.init)
        guard let plan = try await Task.detached(priority: .utility, operation: { try await desk.plan(chat, c, forgets: forgot, masks: masks) }).value, settled(chat), forgot == forgets else { return }
        if chat == id { save() }      // 刚说的先落盘：落了盘样子就变了，下一趟再放
        guard let e = plan.entry(was, shelf), entries.first(where: { $0.id == chat }).map(SyncDesk.Chat.init) == c else { return }
        var all = entries
        let at = all.firstIndex { $0.id == chat }
        if let at { all.remove(at: at) }
        let stays = at != nil && was?.pinned == e.pinned && e.date <= (was?.date ?? .distantPast)      // 没有新消息的不挪
        all.insert(e, at: stays ? at! : e.pinned == true ? (was?.pinned == true ? at! : 0) : Home.top(all))
        guard onDisk({ desk.commit(plan, c, forgets: forgot, entries: all) }) else { return }
        entries = all
        if chat == id, !plan.same { refold(plan.page, whole: plan.whole) }
        if plan.lost { memoEdits += 1 }
        lineTurn += 1
        try await desk.settle(plan, e, forgets: forgot, masks: masks)
    }
}

/// 设置 → 备份 里的「同步」
struct SyncSection: View {
    @Environment(Home.self) private var home
    @State private var on = Sync.on
    private var deck: SyncDeck { .shared }

    var body: some View {
        Section {
            Toggle("在设备间同步对话", isOn: $on)
                .onChange(of: on) { _, v in
                    guard v != Sync.on else { return }
                    if v { deck.open(); home.syncing(true) } else { deck.close() }
                }
                .onChange(of: deck.why) { on = Sync.on }      // 换了账户、恢复了备份：它自己关掉的
            if on { LabeledContent("状态") { Text(state).foregroundStyle(.secondary) } }
        } header: { Group { Text("同步") }.head() } footer: { Group { Text(note) }.foot() }
    }

    private var state: String {
        switch deck.why {
        case .signedOut: String(localized: "未登录 iCloud")
        case .full: String(localized: "iCloud 储存空间不足")
        case .offline: String(localized: "等待网络连接")
        case .update: String(localized: "请将 Yowo 更新到最新版本")
        case .broken, .stale: String(localized: "同步出错，将自动重试")
        case .account, .gone, .restored: String(localized: "已停止")
        case nil: deck.busy && deck.at == nil ? String(localized: "正在同步") : deck.at.map { String(localized: "上次同步：\($0.moment())") } ?? String(localized: "正在同步")
        }
    }
    private var note: String {
        let what = String(localized: "通过你的 iCloud 同步单聊。首次开启时，各设备的对话会合并。群聊、记忆、应用和密钥不同步。")
        guard !on else { return what }
        return switch deck.why {
        case .account: String(localized: "Apple 账户已更改，同步已关闭。") + what
        case .gone: String(localized: "iCloud 中的对话已被删除，同步已关闭。") + what
        case .restored: String(localized: "恢复备份后，同步已关闭。") + what
        default: what
        }
    }
}
