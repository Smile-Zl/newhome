import CloudKit
import SwiftUI

nonisolated extension Sync {
    private static var kept: UserDefaults { .standard }
    /// 对方打开了没有。默认关；不进备份（换了手机、换回备份都要自己再开）
    static var on: Bool { kept.bool(forKey: "sync.on") }
    static func turn(_ v: Bool) { kept.set(v ? true : nil, forKey: "sync.on") }
    /// 点了删除、还没记进账的那几段：一段一个小文件，写着删的时候里面有哪几句。先写它再删对话：中间被关掉，也知道是对方删的，不是文件丢了
    private static var graves: URL { folder.appending(path: "gone") }
    static func note(dropped chat: UUID, seen: @autoclosure () -> [UUID]) {
        guard on else { return }
        try? FileManager.default.createDirectory(at: graves, withIntermediateDirectories: true)
        try? JSONEncoder().encode(seen()).write(to: graves.appending(path: chat.uuidString), options: .atomic)
    }
    static var dropped: Set<UUID> { Set(((try? FileManager.default.contentsOfDirectory(atPath: graves.path(percentEncoded: false))) ?? []).compactMap(UUID.init(uuidString:))) }
    static func dropping(_ chat: UUID) -> Bool { on && Backup.exists(graves.appending(path: chat.uuidString)) }
    static func seen(dropped chat: UUID) -> [UUID] { (try? JSONDecoder().decode([UUID].self, from: Data(contentsOf: graves.appending(path: chat.uuidString)))) ?? [] }
    static func recorded(_ chat: UUID) { try? FileManager.default.removeItem(at: graves.appending(path: chat.uuidString)) }
    static var why: Snag? { get { kept.string(forKey: "sync.why").flatMap(Snag.init) } set { kept.set(newValue?.rawValue, forKey: "sync.why") } }

    /// 每段里改过几次字：改字时盖住的字要搬到新编号上，搬完以前抄下来的样子都不算
    static var stirs: [String: Int] { kept.dictionary(forKey: "sync.stirs") as? [String: Int] ?? [:] }
    static func stir(_ chat: UUID) {
        guard on else { return }
        var all = stirs
        all[chat.uuidString, default: 0] += 1
        kept.set(all, forKey: "sync.stirs")
    }

    /// 每段上回改名、拉人请人、换跟谁聊、置顶是什么时候
    static var turns: [String: Double] { kept.dictionary(forKey: "sync.turns") as? [String: Double] ?? [:] }
    static func turned(_ chat: UUID) { if on { kept.set(turns.merging([chat.uuidString: Date.now.timeIntervalSince1970]) { $1 }, forKey: "sync.turns") } }

    static let folder = URL.applicationSupportDirectory.appending(path: "sync")
    /// 关掉并清账：本机的对话、iCloud 上的都不动。再打开就是从头合一遍
    static func reset(_ why: Snag? = nil) {
        turn(false)
        kept.removeObject(forKey: "sync.stirs")
        kept.removeObject(forKey: "sync.tossed")
        kept.removeObject(forKey: "sync.turns")
        self.why = why
        try? FileManager.default.removeItem(at: folder)
    }
}

/// 一趟里碰文件、碰 iCloud 的那些活。不认识聊天页：测试直接拿它跑几台假设备
nonisolated struct SyncDesk: Sendable {
    let book: SyncBook, shelf: Shelf, wire: any SyncWire

    /// 列表上的一段：跟谁聊、置顶没有。stir：改字的时候盖住的字要搬家，搬过几次（见 Sync.stirs）
    struct Chat: Sendable, Equatable {
        var id: UUID, who: String?, pinned = false, stir = 0
        init(_ e: Entry, stir: Int = 0) { (id, who, pinned, self.stir) = (e.id, e.who, e.pinned == true, stir) }
    }

    /// 这段现在的样子：文件没动过、没忘掉过什么、置顶没变，就不用再读
    func sig(_ c: Chat, _ forgets: Int) -> String? {
        shelf.trace(c.id).map { $0 + "|\(c.who ?? "")|\(c.pinned)|\(forgets)|\(c.stir)" }
    }
    private func talk(_ p: Page, _ c: Chat) -> Sync.Talk {
        let group = (p.members ?? []).count > 1
        return Sync.Talk(name: p.name, who: group ? nil : p.owner ?? c.who, pinned: c.pinned ? true : nil, members: group ? p.members : nil)
    }

    // MARK: 扫

    /// 从文件里抄下来的样子。抄和记分开：抄的这会儿对方可能刚删了一句又撤销，记以前要再核一遍
    /// turned：上回改名、拉人、置顶是什么时候。算那一刻的，不算扫到的这一刻：没联网的那台晚连上，不能把别处后来改的盖掉
    struct Shot: Sendable { var chat: UUID, rows: [Sync.Row], files: [UUID: [String]], talk: String, sig: String, turned: Date? = nil }
    enum Look: Sendable { case same, shot(Shot), no }      // 没变过；变了；这会儿读不了、不归同步管

    @concurrent func look(_ c: Chat, had: String?, forgets: Int, masks: [String: [Range<Int>]]) async throws -> Look {
        guard let s = sig(c, forgets) else { return .no }
        if s == had { return .same }
        guard let p = shelf.whole(c.id), sig(c, forgets) == s, had != nil || !p.lines.isEmpty else { return .no }      // 刚建好、还没人说话的群：先不传
        let rows = Sync.rows(p.lines, masks, veiled: Sync.veiled(try await book.nodes(c.id), masks))
        let files = Dictionary(rows.map { ($0.id, Sync.read($0.body).map(Sync.files) ?? []) }, uniquingKeysWith: { a, _ in a })
        return .shot(Shot(chat: c.id, rows: rows, files: files, talk: Sync.write(talk(p, c)), sig: s, turned: Sync.turns[c.id.uuidString].map { Date(timeIntervalSince1970: $0) }))
    }

    // MARK: 收

    @concurrent func pull() async throws {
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
        var back = false            // 有换了编号留下的句子：下一趟还得扫
        var nodes: [UUID: Sync.Node] = [:], talk: Sync.Node?, done: Set<UUID> = []
        var want: [String] = []     // 本机还没有的图、录音
        var toss: [String] = []     // 没人用了的
        /// 列表上该怎么写
        func entry(_ was: Entry?, _ shelf: Shelf) -> Entry? {
            var p = page
            (p.lines, p.parts) = (whole, nil)
            guard var e = shelf.entry(p) else { return was }
            if e.who == nil, e.group == nil { e.who = was?.who }
            e.pinned = pinned ? true : nil
            return e
        }
    }

    /// 算好这一段该是什么样（慢，放在后面算）。账跟文件没对上的回 nil，下一趟再来
    @concurrent func plan(_ chat: UUID, _ c: Chat?, forgets: Int, masks: [String: [Range<Int>]]) async throws -> Plan? {
        let nodes = try await book.nodes(chat), t = try await book.talk(chat), said = t.flatMap { Sync.talk($0.op.body) }
        guard t?.op.dead != true else { return nil }
        var base: Page, tail: Page?, s: String?
        let there = c != nil && !shelf.gone(chat)      // 目录里有、文件却没了：照账上的重新放一份
        if there, let c {
            guard let now = sig(c, forgets), try await book.sigs()[chat] == now, let p = shelf.whole(chat), let last = shelf.tail(chat), sig(c, forgets) == now else { return nil }
            (base, tail, s) = (p, last, now)
        } else {
            guard shelf.gone(chat), t != nil else { return nil }      // 文件在、目录里没有：正在删、正在存。整段那条（跟谁聊、叫什么）还没到：等它，不然下一趟会把空的当成新的传出去，盖掉真的那条
            base = Page(id: chat, lines: [], members: said?.members, owner: said?.who, name: said?.name)
        }
        let (out, done, back) = Sync.lay(nodes, over: base.lines, masks: masks)
        guard out.contains(where: \.mine) else { return nil }      // 只到了一半：等它说的那句
        let same = zip(base.lines, out).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(base.lines.count, out.count)
        let cut = Page.cut(out, parts: tail?.parts ?? [], skip: 0, from: same)
        var page = tail ?? base
        (page.lines, page.parts) = (cut.tail, cut.parts.isEmpty ? nil : cut.parts)
        if let r = page.recap, out.firstIndex(where: { $0.id == r.upTo }).map({ same <= $0 }) ?? true { (page.recap, page.prompt, page.promptModel) = (nil, nil, nil) }      // 压过的那一段里有变的：提要作废重压
        var plan = Plan(chat: chat, sig: s, page: page, fresh: cut.fresh, whole: out, pinned: c?.pinned ?? false, back: back, nodes: nodes, talk: t, done: done)
        if let said, t?.applied == false {
            plan.page.name = said.name
            if let g = said.members, g.count > 1 { (plan.page.members, plan.page.owner) = (g, nil) } else {
                plan.page.members = nil
                if let w = said.who { plan.page.owner = w }
            }
            plan.pinned = said.pinned == true
        }
        plan.same = there && same == out.count && out.count == base.lines.count && plan.page == tail
        let now = Dictionary(out.map { ($0.id, $0.text) }, uniquingKeysWith: { a, _ in a })
        plan.lost = base.lines.contains { now[$0.id] != $0.text }
        let used = Set(out.flatMap(Sync.files))
        plan.want = Array(used.filter { n in Sync.spot(n, shelf.home).map { !Backup.exists($0) } ?? false })
        plan.toss = Array(Set(base.lines.flatMap(Sync.files)).subtracting(used).filter { !MemeBox.ok($0) })
        var put: [UUID: Sync.Laid] = [:]
        if there || c == nil {      // 文件丢了、屏幕上还开着的那段不记：开着的那份随时会自己存回来，见到旧的那几句说明不了什么
            let here = Set(base.lines.map(\.id))
            for r in Sync.rows(out, masks, veiled: Sync.veiled(nodes, masks)) where done.contains(r.id) {
                guard let n = nodes[r.id], !n.applied else { continue }
                put[r.id] = Sync.Laid(face: Sync.print(r.body), mask: r.mask, hush: n.op.veil + (r.body != n.op.body && r.mask != n.mask && !r.mask.isEmpty ? 1 : 0), fresh: !here.contains(r.id))
            }
        }
        try await book.lay(put, chat)
        return plan
    }

    /// 写进文件。跟别的存盘排在同一条队上、一口气做完：样子跟算的时候不一样了就不写，下一趟再来
    /// after：写完以后列表上那段是什么样。回：写完那一刻的样子（拿它记账：之后又说了话，样子就对不上，下一趟自然会扫）
    func commit(_ p: Plan, _ c: Chat?, after: Chat, forgets: Int, entries: [Entry]) -> String? {
        if let s = p.sig { guard let c, sig(c, forgets) == s else { return nil } } else { guard shelf.gone(p.chat) else { return nil } }
        if p.same { shelf.keep(entries); return sig(after, forgets) }
        guard (try? shelf.save(p.page, entries, fresh: p.fresh)) != nil else { return nil }
        for f in p.toss { if let u = Sync.spot(f, shelf.home) { try? FileManager.default.removeItem(at: u) } }
        return sig(after, forgets)
    }

    /// 写稳了，记一笔
    @concurrent func settle(_ p: Plan, _ c: Chat, sig: String, masks: [String: [Range<Int>]]) async throws {
        var whole = p.page
        (whole.lines, whole.parts) = (p.whole, nil)
        try await book.laid(p.chat, p.nodes, done: p.done, rows: Sync.rows(p.whole, masks, veiled: Sync.veiled(p.nodes, masks)), talk: p.talk, talkFace: Sync.write(talk(whole, c)), sig: p.back ? nil : sig, want: p.want)
    }

    /// 整段在别的设备上删了，可本机在那以后（或者那台还不知道的时候）又说了话：那几句另开一段。
    /// 编号、图的名字都是算出来的，做到一半重来也还是同一段；上回救到一半的，缺哪句补哪句
    enum Saved: Sendable { case none(sig: String?), page(Page, [Page.Slice], whole: Page, sig: String, into: String), unreadable }
    @concurrent func rescue(_ c: Chat, forgets: Int, masks: [String: [Range<Int>]]) async throws -> Saved {
        if shelf.gone(c.id) { return .none(sig: nil) }
        guard let s = sig(c, forgets), let p = shelf.whole(c.id), sig(c, forgets) == s else { return .unreadable }
        let known = try await book.nodes(c.id), left = try await book.castaways(c.id, among: p.lines.filter { Sync.face($0, []) != nil }.map(\.id))
        let some = p.lines.filter { left.contains($0.id) }
        guard some.contains(where: \.mine) else { return .none(sig: s) }
        func moved(_ id: UUID) -> UUID { Sync.derive(id, "rescue") }
        var torn = false
        func moved(_ f: String) -> String {      // 图和录音抄一份、换个名字：原来那份跟着原来那段一起删
            guard !MemeBox.ok(f), let from = Sync.spot(f, shelf.home), Backup.exists(from) else { return f }
            let name = Sync.derive(c.id, "rescue" + f).uuidString + "." + from.pathExtension
            if let to = Sync.spot(name, shelf.home), !Backup.exists(to) {
                do { try FileManager.default.copyItem(at: from, to: to) } catch { torn = true }      // 没抄成（多半是手机满了）：这回不救也不删，下一趟再来
            }
            return name
        }
        let into = moved(c.id)
        let stood = shelf.trace(into) ?? "", hid = Sync.veiled(known, masks)
        var page = Page(id: into, lines: [], members: p.members, owner: p.members == nil ? p.owner ?? c.who : nil, name: p.name)
        if !shelf.gone(into) {
            guard let had = shelf.whole(into) else { return .unreadable }
            page = had
        }
        let have = Set(page.lines.map(\.id)), here = Set(some.map(\.id))
        for var l in some where !have.contains(moved(l.id)) {
            var m = Sync.mask(l, masks)
            if let n = known[l.id], n.op.veil > 0, let b = Sync.read(n.op.body) { l = Sync.wear(b, over: l, m); m = Sync.mask(l, masks) }      // 别处忘掉的、还没放进来的
            l = Sync.covered(l, m)      // 盖住的字是按编号记的：换了编号就得真换掉
            if let q = l.quoteOf { l.quoteOf = here.contains(q) && !hid.contains(q) && (masks[q.uuidString] ?? []).isEmpty ? moved(q) : nil; if l.quoteOf == nil { l.quote = nil } }
            l.hid = nil
            l.kin = l.kin?.map { moved($0) }
            l.id = moved(l.id)
            l.pictures = l.pictures?.map { moved($0) }
            l.voice = l.voice.map { moved($0) }
            l.acts = l.acts?.map { a in var a = a; a.shot = a.shot.map { moved($0) }; return a }
            page.lines.append(l)
        }
        guard !torn else { return .unreadable }
        let whole = page, cut = Page.cut(page.lines, parts: [], skip: 0, from: 0)
        (page.lines, page.parts) = (cut.tail, cut.parts.isEmpty ? nil : cut.parts)
        return .page(page, cut.fresh, whole: whole, sig: s, into: stood)
    }
    /// 救出来的写进文件：写以前再核一遍，原来那段、救到的那段都还是算的时候那样
    func keep(_ page: Page, _ fresh: [Page.Slice], from c: Chat, sig s: String, into: String, forgets: Int, entries: [Entry]) -> Bool {
        sig(c, forgets) == s && (shelf.trace(page.id) ?? "") == into && (try? shelf.save(page, entries, fresh: fresh)) != nil
    }

    // MARK: 发

    /// ok：每发一批以前问一声（关掉了、刚又忘掉了什么：手上这批作废）。先说话、再传图：几千张图不挡着字
    @concurrent func push(_ ok: @Sendable () async -> Bool) async throws {
        var short = false      // 有几条没成：不急着重来，做完能做的再说
        guard try await sweep(ok, &short) else { return }      // 忘掉了的先拿掉：后面传不上去也不留着
        while true {
            let ops = try await book.outbox(200, bytes: 900_000)
            if ops.isEmpty { break }
            guard await ok() else { return }
            let kept = try await wire.put(ops)
            try await book.sent(ops.filter { kept.contains($0.name) })
            if kept.count < ops.count { short = true; break }
        }
        guard try await sweep(ok, &short) else { return }
        if short { throw Sync.Snag.offline }
    }

    /// 清掉 iCloud 上的旧记录。回 false：手上这批不作数了
    private func sweep(_ ok: @Sendable () async -> Bool, _ short: inout Bool) async throws -> Bool {
        while true {
            let old = try await book.stale(200)
            if old.isEmpty { return true }
            guard await ok() else { return false }
            let gone = try await wire.drop(old)
            try await book.swept(Array(gone))
            if gone.count < old.count { short = true; return true }
        }
    }

    /// 传图和录音、把缺的取回来。一趟最多各四批，剩下的紧接着下一趟（中间让新说的话先走）。回：取到了几个
    @concurrent func ferryFiles(by batch: Int = 10, _ ok: @Sendable () async -> Bool) async throws -> Int {
        for _ in 0..<4 {
            let some = try await book.rising(batch)
            if some.isEmpty { break }
            guard await ok() else { return 0 }
            let there = Dictionary(some.compactMap { n in Sync.spot(n, shelf.home).flatMap { Backup.exists($0) ? (n, $0) : nil } }, uniquingKeysWith: { a, _ in a })
            let kept = there.isEmpty ? [] : try await wire.rise(there)
            try await book.risen(kept.union(some.filter { there[$0] == nil }))      // 本机已经没有这个文件了：不用传
            try await book.later(there.keys.filter { !kept.contains($0) })
        }
        var n = 0
        for _ in 0..<4 {
            let names = try await book.wanted(batch)
            if names.isEmpty { break }
            guard await ok() else { return n }
            let need = names.filter { Sync.spot($0, shelf.home).map { !Backup.exists($0) } ?? false }, got = need.isEmpty ? [:] : try await wire.fetch(need)
            var kept = Set(names).subtracting(need)
            for (name, from) in got {
                guard let to = Sync.spot(name, shelf.home) else { continue }
                let fm = FileManager.default, half = to.appendingPathExtension("part")
                try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.removeItem(at: half)
                try fm.copyItem(at: from, to: half)      // 那边给的是临时文件，随时会被清掉
                try fm.moveItem(at: half, to: to)
                try? fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: to.path(percentEncoded: false))
                kept.insert(name)
                n += 1
            }
            try await book.fetched(kept)
            try await book.later(names.filter { !kept.contains($0) })      // 那台还没传上来
        }
        return n
    }
}

/// 设置里看的、几趟之间记着的
@Observable final class SyncDeck {
    static let shared = SyncDeck()
    /// 换了 Apple 账户：手上这一趟马上作废，下一趟重新认人
    private init() { NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { _ in MainActor.assumeIsolated { SyncDeck.shared.turn += 1 } } }
    private(set) var busy = false
    var why: Sync.Snag? = Sync.why
    var left = 0      // 还有几样没对完
    var at: Date? = UserDefaults.standard.object(forKey: "sync.at") as? Date
    @ObservationIgnored var was = 0           // 等着的那几样里，这会儿动不了的（那台还没传上来、要隔一会儿再试的）
    @ObservationIgnored var turn = 0          // 开关一次就变：正在路上的那一趟回来时对不上，就不接着做
    @ObservationIgnored var loop: Task<Void, Never>?
    @ObservationIgnored var nudge: Task<Void, Never>?
    @ObservationIgnored private var kept: SyncDesk?
    @ObservationIgnored var fresh = true      // 刚打开：以前没取到的图再试一遍
    @ObservationIgnored var wire: (any SyncWire)?      // 测试换成假的
    @ObservationIgnored var memoryWire: (any SyncWire)?
    @ObservationIgnored var appsWire: (any SyncWire)?
    @ObservationIgnored private var memoryKept: SyncDesk?
    @ObservationIgnored private var appsKept: SyncDesk?
    @ObservationIgnored var works: [UUID: String] = [:]      // 上一趟看过的自己做的应用
    @ObservationIgnored var pulse: Int?       // 上一趟看过以后，记忆库、手记、知识库动过没有
    @ObservationIgnored var jots: [Jot]?
    @ObservationIgnored var lore: String?
    @ObservationIgnored var papers: [Carried]?
    @ObservationIgnored var films: [String]?
    @ObservationIgnored var covered = false      // 这回打开以后，缺封面的补过了
    @ObservationIgnored var apps: [String: String] = [:]
    @ObservationIgnored var faces: [String]?             // 上一趟看过的名字、头像、Prompt
    @ObservationIgnored var marks: [String: String] = [:]      // 头像那张图传出去的样子：不用每趟读一遍
    @ObservationIgnored var sampled = false      // 这一趟看过应用里的数据了：一趟只看一回，「少了一大半」才真是隔了一趟

    func desk(_ shelf: Shelf) throws -> SyncDesk {
        if let kept { return kept }
#if DEBUG
        if wire == nil, CommandLine.arguments.contains("-syncFake") { (wire, memoryWire) = (SyncFake.demo, SyncFake.mind) }
#endif
#if targetEnvironment(simulator)
        guard wire != nil else { throw Sync.Snag.signedOut }      // 模拟器里没有 iCloud 的权限，一碰就闪退
#endif
        let d = SyncDesk(book: try SyncBook(Sync.folder.appending(path: "book.sqlite")), shelf: shelf, wire: wire ?? SyncCloud())
        kept = d
        return d
    }
    /// 记忆那一份：iCloud 里另一个区，本机另一本账
    func memoryDesk(_ shelf: Shelf) throws -> SyncDesk {
        if let memoryKept { return memoryKept }
#if targetEnvironment(simulator)
        guard memoryWire != nil else { throw Sync.Snag.signedOut }
#endif
        let d = SyncDesk(book: try SyncBook(Sync.folder.appending(path: "memory.sqlite"), protect: true), shelf: shelf, wire: memoryWire ?? SyncCloud("Memory"))
        memoryKept = d
        return d
    }
    /// 自己做的应用：再一个区、一本账
    func appsDesk(_ shelf: Shelf) throws -> SyncDesk {
        if let appsKept { return appsKept }
        var line = appsWire
#if DEBUG
        if line == nil, wire != nil { line = SyncFake() }      // 测试里没给的：给一个空的
#endif
#if targetEnvironment(simulator)
        guard line != nil else { throw Sync.Snag.signedOut }
#endif
        let d = SyncDesk(book: try SyncBook(Sync.folder.appending(path: "apps.sqlite")), shelf: shelf, wire: line ?? SyncCloud("Apps"))
        appsKept = d
        return d
    }
    private func drop() { (kept, memoryKept, appsKept, pulse, jots, lore, papers, films, apps, faces, marks, works) = (nil, nil, nil, nil, nil, nil, nil, nil, [:], nil, [:], [:]) }

    func open() {
        turn += 1
        drop()
        Sync.reset()
        Sync.turn(true)
        (why, at) = (nil, nil)
    }
    func close(_ reason: Sync.Snag? = nil) {
        turn += 1
        loop?.cancel()
        nudge?.cancel()
        (loop, nudge) = (nil, nil)
        drop()
        Sync.reset(reason)
        why = reason
    }

    func begin() -> Bool { if busy { return false }; (busy, sampled) = (true, false); return true }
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
                    try? await Task.sleep(for: .seconds(deck.why != nil ? 60 : deck.left > deck.was ? 1 : 20))      // 还有一堆图在排队：紧接着来；出了事的隔久一点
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

            let fresh = deck.fresh
            if fresh { try await book.retry(); deck.fresh = false }
            for one in Sync.dropped {
                try await book.kill(one, seen: Sync.seen(dropped: one))
                Sync.recorded(one)
            }

            // 盖住了哪些字：不知道就这一趟都不做，宁可晚一点，不能把忘掉的传出去
            let moving = maskMoving
            await moving?.value
            guard maskMoving == moving else { return }
            if vault == nil { wakeVault() }
            guard vault != nil || UserDefaults.standard.object(forKey: "vault.masked") as? Bool == false else { return }
            let forgot = forgets, masks = try await vault?.chatMasks() ?? [:]
            guard forgot == forgets else { return }

            if try await book.meta("primed") == nil {      // 头一回：先收下别的设备上有的、删了的，再登记本机的。从旧备份来的这台，早就删掉的才不会当成新说的又传回去
                try await desk.pull()
                try await book.set("primed", "1")
            }
            func live() -> Bool { !off() && forgot == forgets && maskMoving == moving }      // 关掉了、又忘掉了什么、又改了一句：手上的不作数
            save()
            await withCheckedContinuation { c in afterSave { c.resume() } }
            let had = try await book.sigs()
            var clear = Set<UUID>()      // 这一趟账跟文件对得上的
            for e in entries where settled(e.id) {
                guard live() else { return }
                switch try await desk.look(slip(e), had: had[e.id], forgets: forgot, masks: masks) {
                case .same: clear.insert(e.id)
                case .shot(let s):      // 抄的这会儿又删了、撤销了、说了新的：下一趟再来
                    guard live(), settled(e.id), let now = entries.first(where: { $0.id == e.id }).map(slip), onDisk({ desk.sig(now, forgot) == s.sig }) else { continue }
                    if try await book.scan(s) != .doubtful { clear.insert(e.id) }
                case .no: if had[e.id] != nil, !Sync.dropping(e.id), shelf.gone(e.id) { try await book.lose(e.id) }      // 文件没了，又不是对方删的
                }
            }
            guard live() else { return }

            try await desk.pull()
            let loose = try await book.loose()
            let landed = Set((try await book.meta("landed") ?? "").split(separator: ",").map(String.init)).union((fresh ? loose + entries.map(\.id) : loose).map(\.uuidString))      // 记忆那一趟还没照着找过原话的几段；刚打开时全部再找一回
            if !loose.isEmpty || fresh { try await book.set("landed", landed.joined(separator: ",")) }
            for chat in loose {
                guard live() else { return }
                try await place(chat, desk, forgot, masks, live)
                await Task.yield()      // 头一次几百段：中间让一让，界面不卡
            }

            guard live() else { return }
            let drops = Sync.dropped      // 这一趟里又删了的：账上还是活的，先不传
            try await book.hold(Set(entries.map(\.id)).subtracting(clear).union(drops).union(try await book.loose()))      // 收来了还没放好的也先不传：手上那条可能还带着别处刚忘掉的字
            let ok: @Sendable () async -> Bool = { [weak self] in
                guard let self else { return false }
                return await MainActor.run { turn == deck.turn && !Task.isCancelled && self.forgets == forgot && self.maskMoving == moving && Sync.dropped == drops }
            }
            var bad: Error?      // 图太大、iCloud 满了传不上去：不挡着记忆那边忘掉的
            do {
                try await desk.push(ok)
                guard !off() else { return }
                if try await desk.ferryFiles(ok) > 0 { filesVersion += 1 }
            } catch { bad = error }
            guard !off() else { return }
            do {      // 对话放好了再对记忆：原话才找得到
                if try await syncMemory(me, landed: landed, off), !landed.isEmpty { try await book.set("landed", nil) }
            } catch {
                if bad == nil || [.account, .gone].contains(SyncCloud.why(error)) { bad = error }
            }
            guard !off() else { return }
            do { try await syncWorks(me, off) } catch {      // 应用那边出了事，不挡着对话和记忆
                if bad == nil || [.account, .gone].contains(SyncCloud.why(error)) { bad = error }
            }
            guard !off() else { return }
            var papers = (left: 0, ready: 0)
            do { papers = try await ferryPapers(me, fresh: fresh, off) } catch {
                if bad == nil || [.account, .gone].contains(SyncCloud.why(error)) { bad = error }
            }
            if let bad { throw bad }
            let left = try await book.left() + papers.left, ready = try await book.rising(1).count + book.wanted(1).count + papers.ready
            guard !off() else { return }
            (deck.left, deck.was) = (left, ready > 0 ? 0 : left)
            deck.done()
        } catch {
            guard !off() else { return }
            if error is DbError, !UIApplication.shared.isProtectedDataAvailable { return }      // 做到一半锁了屏，记忆库读不了：不算出错，回来接着做
            let why = SyncCloud.why(error)
            if why == .offline { await noteAppsOffline() }
            guard !off() else { return }
            if why == .account || why == .gone { deck.close(why) } else { (deck.why, Sync.why) = (why, why) }      // 换了账户、iCloud 上的被删了：停下来，本机的不动，等对方自己再开
        }
    }

    /// 没起名字的群：列表上写成员的名字
    private func titled(_ e: Entry?, _ p: Page) -> Entry? {
        guard var e, let g = e.group, p.name == nil else { return e }
        e.title = Crowd.title(g, minds: minds)
        return e
    }
    private func slip(_ e: Entry) -> SyncDesk.Chat { SyncDesk.Chat(e, stir: Sync.stirs[e.id.uuidString] ?? 0) }

    /// 收来的放进一段里。每等一回都再看一眼还作不作数（live）、这段动不动得了（settled）
    private func place(_ chat: UUID, _ desk: SyncDesk, _ forgot: Int, _ masks: [String: [Range<Int>]], _ live: () -> Bool) async throws {
        guard settled(chat) else { return }
        let was = entries.first { $0.id == chat }
        if was == nil, !Sync.dropping(chat), !shelf.gone(chat) {      // 文件在、列表上没有：上回刚写好文件就被关掉了。列回来，下一趟照平常的走
            if let p = shelf.whole(chat), let e = titled(shelf.entry(p), p) { var all = entries; all.insert(e, at: Home.slot(e, was: nil, all)); catalog(all, keep: true) }
            return
        }
        if try await desk.book.talk(chat)?.op.dead == true {      // 别的设备上把整段删了
            if let was {
                guard !drafting(chat) else { return }      // 正写着没发的：等发出去（那句会另开一段留着），或者自己清掉
                let c = slip(was), sig: String?
                switch try await desk.rescue(c, forgets: forgot, masks: masks) {
                case .unreadable: return
                case .none(sig: let s): sig = s
                case .page(let page, let fresh, whole: let whole, sig: let s, into: let into):
                    guard live(), settled(chat), let e = titled(shelf.entry(whole), whole) else { return }
                    var all = entries.filter { $0.id != page.id }
                    all.insert(e, at: Home.slot(e, was: nil, all))
                    guard onDisk({ desk.keep(page, fresh, from: c, sig: s, into: into, forgets: forgot, entries: all) }) else { return }
                    catalog(all)
                    sig = s
                }
                guard live(), settled(chat), !drafting(chat), let now = entries.first(where: { $0.id == chat }).map(slip), onDisk({ desk.sig(now, forgot) == sig }) else { return }      // 这会儿又说了话：下一趟连它一起救
                drop(chat, told: true)
                guard shelf.gone(chat) else { return }      // 盘上没删成：下回再删，账先留着
            }
            try await desk.book.buried(chat)
            return
        }
        let c = was.map(slip)
        guard let plan = try await desk.plan(chat, c, forgets: forgot, masks: masks), live(), settled(chat) else { return }
        if chat == id { save() }      // 刚说的先落盘：落了盘样子就变了，下一趟再放
        guard let e = titled(plan.entry(was, shelf), plan.page), entries.first(where: { $0.id == chat }).map(slip) == c else { return }
        func listed() -> [Entry] {
            var all = entries
            let at = all.firstIndex { $0.id == chat }
            if let at { all.remove(at: at) }
            let stays = at != nil && (was?.pinned == true) == (e.pinned == true) && (e.pinned == true || e.date <= (was?.date ?? .distantPast))      // 没有新消息的、一直置顶的不挪
            all.insert(e, at: stays ? at! : Home.slot(e, was: at == nil ? nil : was, all))
            return all
        }
        let all = listed(), then = slip(e)
        let sig: String
        if c == nil {      // 列表上还没有的，这会儿没人开着它：在后面写，不占着界面
            guard let s = await offDisk({ desk.commit(plan, c, after: then, forgets: forgot, entries: all) }) else { return }
            sig = s
            catalog(listed(), keep: true)      // 写进去了就得列出来，哪怕这会儿关了同步：不然文件在、列表上却没有
        } else {
            guard let s = onDisk({ desk.commit(plan, c, after: then, forgets: forgot, entries: all) }) else { return }
            sig = s
            catalog(all)
            if chat == id, !plan.same { refold(plan.page, whole: plan.whole) }
        }
        if plan.lost { typedQuotes[chat] = nil; memoEdits += 1 }      // 挂着的引用可能就是那句
        if let was, (was.group ?? []) != (e.group ?? []) || was.who != e.who {      // 在别的设备上拉了谁、请了谁、换了跟谁聊：跟在这台上改成员一样（crowdChanged），以前贴的记忆不再贴
            memoEdits += 1
            let new = (e.group ?? []).filter { !(was.group ?? []).contains($0) }
            if let vault, was.group != nil, !new.isEmpty { try? await vault.welcome(chat.uuidString, new) }
        }
        lineTurn += 1
        try await desk.settle(plan, then, sig: sig, masks: masks)
    }
}

/// 设置里的「同步」
struct SyncSection: View {
    @Environment(Home.self) private var home
    @State private var on = Sync.on
    private var deck: SyncDeck { .shared }

    var body: some View {
        Section {
            Toggle("在设备间同步", isOn: $on)
                .onChange(of: on) { _, v in
                    guard v != Sync.on else { return }
                    if v { deck.open(); home.syncing(true) } else { deck.close() }
                }
                .onChange(of: deck.why) { on = Sync.on }      // 换了账户、恢复了备份：它自己关掉的
            if on {
                if let at = deck.at, deck.why == nil, deck.left <= deck.was { LabeledContent("上次同步") { TimelineView(.everyMinute) { c in Text(Past.day(at, now: c.date)) } } }
                else { LabeledContent("状态") { Text(state) } }
            }
        } footer: { Group { Text(note) }.foot() }
    }

    private var state: String {
        switch deck.why {
        case .signedOut: String(localized: "未登录 iCloud")
        case .full: String(localized: "iCloud 储存空间不足")
        case .offline: String(localized: "等待网络连接")
        case .update: String(localized: "请将 Yowo 更新到最新版本")
        case .broken, .stale: String(localized: "同步出错，将自动重试")
        case .account, .gone, .restored: String(localized: "已停止")
        case nil: deck.left > 0 ? String(localized: "正在同步，剩余 \(deck.left) 项") : String(localized: "正在同步")
        }
    }
    private var note: String {
        let what = String(localized: "通过 iCloud 同步对话、记忆、AI 资料、应用和文件，首次开启时会合并。外观和密钥不同步。")
        guard !on else { return what }
        return switch deck.why {
        case .account: String(localized: "Apple 账户已更改，同步已关闭。") + what
        case .gone: String(localized: "iCloud 中的同步数据已被删除，同步已关闭。") + what
        case .restored: String(localized: "恢复备份后，同步已关闭。") + what
        default: what
        }
    }
}
