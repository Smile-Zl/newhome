import Foundation
import Testing
import UIKit
@testable import Newhome

/// 几台设备同步（Sync、SyncBook、SyncHome）：规矩本身，和几台假设备连着一个假 iCloud 随机折腾
struct SyncTests {
    private static func tmp() -> URL { .temporaryDirectory.appending(path: "sync-" + UUID().uuidString) }
    private static func l(_ text: String, mine: Bool = true, _ at: Double = 1) -> Page.Line { var l = Page.Line(id: UUID(), mine: mine, text: text); l.at = Date(timeIntervalSince1970: at); return l }

    @Test func clockOnlyGoesUp() {
        var a = Sync.Clock(device: "aaaaaaaa"), last = ""
        for t in [100.0, 100, 50, 0, 101, 101] { let s = a.tick(Date(timeIntervalSince1970: t)); #expect(s > last); last = s }
        var b = Sync.Clock(device: "bbbbbbbb")
        b.see(last)
        #expect(b.tick(Date(timeIntervalSince1970: 3)) > last, "收到更大的，自己的跟着往前走")
        a.n = 99_999
        let s = a.tick(Date(timeIntervalSince1970: 0))
        #expect(s > last && a.tick(Date(timeIntervalSince1970: 0)) > s && Sync.author(s) == "aaaaaaaa")
        var c = a
        c.see("乱写"); c.see("1-2")
        #expect(c == a)
    }

    /// 两台没联网时都接着同一句往下说：两串各自连着，不穿插；插在中间的留在中间
    @Test func runsStayTogether() {
        let chat = UUID(), base = [Self.l("问"), Self.l("答", mine: false)]
        var a: [UUID: Sync.Node] = [:], b = a, ca = Sync.Clock(device: "aaaaaaaa"), cb = Sync.Clock(device: "bbbbbbbb")
        func rows(_ x: [Page.Line]) -> [Sync.Row] { Sync.rows(x, [:]) }
        #expect(Sync.scan(rows(base), &a, chat: chat, &ca) == .changed && Sync.scan(rows(base), &a, chat: chat, &ca) == .same)
        for n in a.values { Sync.take(n.op, &b, &cb) }
        let one = [Self.l("甲1"), Self.l("甲2", mine: false)], two = [Self.l("乙1"), Self.l("乙2", mine: false)], wedge = Self.l("插")
        _ = Sync.scan(rows(base + one), &a, chat: chat, &ca)
        b = b.mapValues { var n = $0; (n.placed, n.applied, n.face) = (true, true, Sync.print(n.op.body)); return n }
        _ = Sync.scan(rows([base[0], wedge, base[1]] + two), &b, chat: chat, &cb)
        let from = b
        for n in a.values { Sync.take(n.op, &b, &cb) }
        for n in from.values { Sync.take(n.op, &a, &ca) }
        let said = Dictionary((base + one + two + [wedge]).map { ($0.id, $0.text) }, uniquingKeysWith: { x, _ in x })
        #expect(Sync.order(a).compactMap { said[$0] } == Sync.order(b).compactMap { said[$0] })
        #expect(Sync.order(a).compactMap { said[$0] } == ["问", "插", "答", "甲1", "甲2", "乙1", "乙2"])
    }

    /// 收了、还没放就被关掉：文件里还是旧样子，不能当成本机又改回去了
    @Test func oldFileIsNotAnEdit() {
        let chat = UUID(), was = Self.l("旧")
        var now = was
        now.marks = [FaceMark(face: "👍")]
        var a: [UUID: Sync.Node] = [:], c = Sync.Clock(device: "aaaaaaaa"), far = Sync.Clock(device: "bbbbbbbb")
        _ = Sync.scan(Sync.rows([was], [:]), &a, chat: chat, &c)
        far.see(a[was.id]!.op.stamp)
        var op = a[was.id]!.op
        let t = far.tick()
        (op.tag, op.stamp, op.body) = (t, t, Sync.row(now, [:], here: [])!.body)
        Sync.take(op, &a, &c)
        #expect(a[was.id]?.applied == false && Sync.scan(Sync.rows([was], [:]), &a, chat: chat, &c) == .same && a[was.id]?.op == op)
        #expect(Sync.lay(a, over: [was]).lines.first?.marks == now.marks)
    }

    /// 忘掉压过一切：另一台不知道，又给那句贴了表情，时间还更晚，原话也回不来
    @Test func forgettingWins() throws {
        let chat = UUID(), x = Self.l("我的密码是 1234 别说"), from = "我的密码是 ".utf8.count, masks = [x.id.uuidString: [from..<(from + 4)]]
        var a: [UUID: Sync.Node] = [:], ca = Sync.Clock(device: "aaaaaaaa"), b: [UUID: Sync.Node] = [:], cb = Sync.Clock(device: "bbbbbbbb")
        _ = Sync.scan(Sync.rows([x], [:]), &a, chat: chat, &ca)
        Sync.take(a[x.id]!.op, &b, &cb)
        b[x.id]!.placed = true; b[x.id]!.applied = true; b[x.id]!.face = Sync.print(a[x.id]!.op.body)
        _ = Sync.scan(Sync.rows([x], masks), &a, chat: chat, &ca)
        #expect(a[x.id]!.op.veil == 1 && !a[x.id]!.op.body.contains("1234"))
        var y = x
        y.marks = [FaceMark(face: "👍")]
        _ = Sync.scan(Sync.rows([y], [:]), &b, chat: chat, &cb, sure: true)
        #expect(b[x.id]!.op.stamp > a[x.id]!.op.stamp && b[x.id]!.op.body.contains("1234"))
        let late = b[x.id]!.op
        Sync.take(a[x.id]!.op, &b, &cb)
        Sync.take(late, &a, &ca)
        #expect(!a[x.id]!.op.body.contains("1234") && !b[x.id]!.op.body.contains("1234") && a[x.id]!.was.contains(late.tag), "原话那条要从 iCloud 上删掉")
        #expect(!Sync.lay(b, over: [y]).lines[0].text.contains("1234"))
        // 还没放进文件，又动了一下：不拿原话去盖
        y.marks = nil
        _ = Sync.scan(Sync.rows([y], [:]), &b, chat: chat, &cb)
        #expect(!b[x.id]!.op.body.contains("1234"))
        // 本机自己那份：原文还留着，盖住的照样盖住
        #expect(Sync.lay(a, over: [x], masks: masks).lines == [x])
    }

    /// 传出去的样子：贴过的记忆、原样的思考、本机排的提醒都不带；忘掉过字的那句，别处可能写着它的也不带
    @Test func faceLeavesPrivateThingsHome() throws {
        var x = Self.l("明天三点看牙", mine: false)
        (x.raw, x.memo, x.thought, x.usage, x.ears, x.versions, x.pick, x.sight) = ("原样", "记忆", "想了想", Usage(), ["a"], ["明天三点看牙", "明天看牙"], 0, "看牙")
        x.acts = [Act(id: "1", name: "remind_at", input: "{\"text\":\"看牙\"}", result: "定好了", ticket: "t", at: 5), Act(id: "2", name: "remember", input: "{\"text\":\"怕牙医\"}", result: "记好了：怕牙医")]
        let f = try #require(Sync.face(x, []))
        #expect(f.raw == nil && f.memo == nil && f.thought == nil && f.usage == nil && f.ears == nil && f.versions?.count == 2 && f.acts?[0].ticket == nil && f.acts?[0].input.contains("看牙") == true)
        #expect(!Sync.write(f).contains("怕牙医"), "记忆工具写了什么不带")
        let from = "明天三点".utf8.count, hid = try #require(Sync.face(x, [from..<(from + "看牙".utf8.count)]))
        #expect(!Sync.write(hid).contains("看牙"))
        // 收回来：本机才有的还在，投影还是那一份（不然会来回传个没完）
        var b = f
        b.marks = [FaceMark(face: "❤️")]
        let w = Sync.wear(b, over: x, [])
        #expect(w.raw == "原样" && w.memo == "记忆" && w.acts?[0].ticket == "t" && w.marks == b.marks && Sync.face(w, []) == b)
        let new = Sync.wear(f, over: nil, [])
        #expect(new.far == true && Sync.face(new, []) == f)
        // 引用的那句盖住了、找不到了：引用也不带
        var q = Self.l("就这个")
        (q.quote, q.quoteOf) = ("看牙", x.id)
        #expect(Sync.row(q, [:], here: [x.id])?.body.contains("看牙") == true)
        #expect(Sync.row(q, [x.id.uuidString: [0..<1]], here: [x.id])?.body.contains("看牙") == false && Sync.row(q, [UUID().uuidString: [0..<1]], here: [])?.body.contains("看牙") == false)
        #expect(Sync.row(q, [:], here: [x.id], veiled: [x.id])?.body.contains("看牙") == false && Sync.row(q, [:], here: [x.id], veiled: [x.id])?.mask == "q", "别的设备上忘掉的，这台上引用它的也不带")
        #expect(Sync.face(Page.Line(id: UUID(), mine: false, text: ""), []) == nil, "没有内容的不传")
    }

    /// 一下子少了一大半：先不信，再读一遍还是这样才算
    @Test func suspiciousLossWaits() async throws {
        let dir = Self.tmp(), book = try SyncBook(dir.appending(path: "b.sqlite")), chat = UUID(), all = (0..<60).map { Self.l("\($0)") }
        defer { try? FileManager.default.removeItem(at: dir) }
        func shot(_ n: Int, _ sig: String) -> SyncDesk.Shot { SyncDesk.Shot(chat: chat, rows: Sync.rows(Array(all.prefix(n)), [:]), files: [:], talk: "{}", sig: sig) }
        #expect(try await book.scan(shot(60, "1")) == .changed)
        #expect(try await book.scan(shot(5, "2")) == .doubtful)
        #expect(try await book.nodes(chat).values.filter { !$0.op.dead }.count == 60)
        #expect(try await book.sigs()[chat] == "1")
        #expect(try await book.scan(shot(5, "2")) == .changed)
        #expect(try await book.nodes(chat).values.filter { !$0.op.dead }.count == 5)
    }

    // MARK: 几台假设备

    /// 一台设备：真的文件、真的账本，连着假的 iCloud。跟 Home 里那一趟一样走，只是没有界面
    private final class Rig {
        let name: String, dir = SyncTests.tmp(), shelf: Shelf, desk: SyncDesk, wire: SyncFake
        var entries: [Entry] = [], masks: [String: [Range<Int>]] = [:], forgets = 0, dropped: [(UUID, [UUID])] = []
        init(_ name: String, _ wire: SyncFake) throws {
            (self.name, self.wire) = (name, wire)
            shelf = Shelf(dir.appending(path: "chats"))
            desk = SyncDesk(book: try SyncBook(dir.appending(path: "sync/book.sqlite")), shelf: shelf, wire: wire)
        }
        deinit { try? FileManager.default.removeItem(at: dir) }
        func lines(_ c: UUID) -> [Page.Line] { shelf.whole(c)?.lines ?? [] }
        func said(_ c: UUID) -> [String] { lines(c).map { Vault.cover($0.text, Sync.mask($0, masks)) + (($0.marks ?? []).isEmpty ? "" : "*") } }
        /// 每句是谁说的：没记的算头一个成员
        func by(_ c: UUID) -> [String] { let p = shelf.whole(c), base = p?.members?.first ?? p?.owner; return (p?.lines ?? []).map { $0.mine ? ($0.ears ?? []).joined(separator: "+") : $0.who ?? base ?? "?" } }
        func crew(_ c: UUID) -> [String] { let p = shelf.tail(c); return p?.members ?? [p?.owner ?? "?"] }
        /// 拉人、请人。剩一家就变回单聊
        func gather(_ c: UUID, _ who: [String], name: String? = nil) throws {
            guard var p = shelf.tail(c), let i = entries.firstIndex(where: { $0.id == c }) else { return }
            (p.members, p.owner, p.name) = who.count > 1 ? (who, nil, name) : (nil, who[0], name)
            (entries[i].group, entries[i].who) = (p.members, p.owner)
            try shelf.save(p, entries)
        }
        func save(_ c: UUID, _ all: [Page.Line]) throws {
            var p = shelf.tail(c) ?? Page(id: c, lines: [], owner: "claude")
            let old = shelf.whole(c)?.lines ?? [], same = zip(old, all).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(old.count, all.count)
            let cut = Page.cut(all, parts: p.parts ?? [], skip: 0, from: same)
            (p.lines, p.parts) = (cut.tail, cut.parts.isEmpty ? nil : cut.parts)
            if !entries.contains(where: { $0.id == c }) { entries.insert(Entry(id: c, title: "", date: .now, who: "claude"), at: 0) }
            try shelf.save(p, entries, fresh: cut.fresh)
        }
        func drop(_ c: UUID, told: Bool = false) throws {
            if !told { dropped.append((c, lines(c).map(\.id))) }
            entries.removeAll { $0.id == c }
            try shelf.drop(c, entries)
        }
        /// stop：做到第几步被关掉
        func pass(stop: Int = .max) async throws {
            var step = 0
            func at() throws { step += 1; if step == stop { throw Sync.Snag.broken } }
            if try await desk.book.meta("primed") == nil { try await desk.pull(); try await desk.book.set("primed", "1") }
            for (c, ids) in dropped { try await desk.book.kill(c, seen: ids) }
            dropped = []
            let had = try await desk.book.sigs()
            var clear = Set<UUID>()
            for e in entries {
                switch try await desk.look(SyncDesk.Chat(e), had: had[e.id], forgets: forgets, masks: masks) {
                case .same: clear.insert(e.id)
                case .shot(let s): if try await desk.book.scan(s) != .doubtful { clear.insert(e.id) }
                case .no: if had[e.id] != nil, shelf.gone(e.id) { try await desk.book.lose(e.id) }
                }
                try at()
            }
            try await desk.pull()
            try at()
            for chat in try await desk.book.loose() {
                let was = entries.first { $0.id == chat }
                if try await desk.book.talk(chat)?.op.dead == true {
                    if let was {
                        switch try await desk.rescue(SyncDesk.Chat(was), forgets: forgets, masks: masks) {
                        case .unreadable: continue
                        case .none: break
                        case .page(let p, let fresh, whole: let whole, sig: let s, into: let into):
                            guard let e = shelf.entry(whole) else { continue }
                            var all = entries.filter { $0.id != p.id }
                            all.insert(e, at: 0)
                            guard desk.keep(p, fresh, from: SyncDesk.Chat(was), sig: s, into: into, forgets: forgets, entries: all) else { continue }
                            entries = all
                        }
                        try at()
                        try drop(chat, told: true)
                    }
                    try await desk.book.buried(chat)
                    continue
                }
                let c = was.map { SyncDesk.Chat($0) }
                guard let plan = try await desk.plan(chat, c, forgets: forgets, masks: masks), let e = plan.entry(was, shelf) else { continue }
                var all = entries.filter { $0.id != chat }
                all.insert(e, at: 0)
                guard let sig = desk.commit(plan, c, after: SyncDesk.Chat(e), forgets: forgets, entries: all) else { continue }
                entries = all
                try at()
                try await desk.settle(plan, SyncDesk.Chat(e), sig: sig, masks: masks)
                try at()
            }
            try await desk.book.hold(Set(entries.map(\.id)).subtracting(clear).union(try await desk.book.loose()))
            try await desk.push { true }
            try at()
            try await desk.book.retry()
            _ = try await desk.ferryFiles { true }
        }
        func settle() async throws { for _ in 0..<80 { do { try await pass(); return } catch let s as Sync.Snag where s == .offline {} }; Issue.record("一直没连上") }
    }

    /// 随机折腾：说、插、删、改字、贴表情、忘掉、删整段、断网、做到一半被关、记号过期。最后都连上：几台一样，没删的一句不少，删了的、忘掉的不回来
    @Test(arguments: 0..<24) func shaken(_ seed: Int) async throws {
        var g = Dice(UInt64(seed) + 7)
        let wire = SyncFake(seed: UInt64(seed) + 3), rigs = try (0..<(2 + seed % 2)).map { try Rig("甲乙丙".map(String.init)[$0], wire) }
        var said: [String: UUID] = [:], gone = Set<String>(), hidden = Set<String>(), chats: [UUID] = [], dead = Set<UUID>(), n = 0, spoke: [String: String] = [:]
        func word(_ r: Rig, _ c: UUID, mine: Bool) -> Page.Line {
            n += 1
            let w = "〔\(r.name)\(n)〕", crew = r.crew(c)
            said[w] = c
            var l = Self.l(w, mine: mine, Double(n))
            if mine { l.ears = crew.count > 1 ? crew : nil } else { l.who = crew[0] == "?" ? "claude" : crew[g.below(crew.count)]; spoke[w] = l.who }
            return l
        }
        for _ in 0..<(26 + seed) {
            let r = rigs[g.below(rigs.count)], mine = r.entries.map(\.id).filter { chats.contains($0) }
            let c = mine.isEmpty || g.below(12) == 0 ? UUID() : mine[g.below(mine.count)]
            var all = r.lines(c)
            if !chats.contains(c) { chats.append(c) }
            switch all.isEmpty ? 0 : g.below(20) {
            case 0...6: for _ in 0...g.below(2) { all += [word(r, c, mine: true), word(r, c, mine: false)] }; try r.save(c, all)
            case 7: let i = g.below(all.count + 1); all.insert(contentsOf: [word(r, c, mine: true), word(r, c, mine: false)], at: i); try r.save(c, all)
            case 8 where all.count > 4, 9 where all.count > 4: let i = 1 + g.below(all.count - 2); if all[i].text != "…" { gone.insert(all[i].text) }; all.remove(at: i); try r.save(c, all)
            case 10 where all.count > 1:      // 改字：旧的删掉，新编号插在原处
                let i = 1 + g.below(all.count - 1), was = all[i]
                if was.text != "…" { gone.insert(was.text) }
                all[i] = word(r, c, mine: was.mine)
                try r.save(c, all)
            case 11, 12: let i = g.below(all.count); all[i].marks = [FaceMark(face: "👍")]; try r.save(c, all)
            case 13:      // 忘掉：聊天文件一点没动，只是记忆库里盖住了
                let x = all[g.below(all.count)]
                guard x.text != "…" else { continue }
                r.masks[x.id.uuidString] = [0..<x.text.utf8.count]
                r.forgets += 1
                hidden.insert(x.text)
            case 14 where g.below(3) == 0: try r.drop(c); dead.insert(c)
            case 15: await wire.set(flaky: [0, 0.1, 0.4][g.below(3)], chunk: [3, 7, 400][g.below(3)])
            case 16 where g.below(3) == 0: await wire.expire()
            case 17 where g.below(2) == 0: try r.gather(c, [["claude", "gpt"], ["gpt", "kimi", "claude"], ["claude"], ["kimi"]][g.below(4)], name: g.below(2) == 0 ? "群\(n)" : nil)
            default: do { try await r.pass(stop: g.below(3) == 0 ? 1 + g.below(6) : .max) } catch is Sync.Snag {}
            }
        }
        await wire.set(flaky: 0.05, chunk: 5)
        for _ in 0..<5 { for r in rigs { try await r.settle() } }
        await wire.set(flaky: 0)
        for _ in 0..<2 { for r in rigs { try await r.settle() } }

        let first = rigs[0], ids = Set(first.entries.map(\.id))
        for r in rigs.dropFirst() {
            #expect(Set(r.entries.map(\.id)) == ids, "\(seed)：几台的对话不一样多")
            for c in ids { #expect(r.said(c) == first.said(c), "\(seed)：同一段两台不一样"); #expect(r.crew(c) == first.crew(c) && r.by(c) == first.by(c), "\(seed)：成员、谁说的不一样 \(r.crew(c)) \(first.crew(c))") }
        }
        let left = ids.flatMap { first.lines($0) }, words = Set(left.map(\.text))
        let back = words.intersection(gone).subtracting(hidden)      // 一台删了一句、另一台没见过那句就把整段删了：说那句的那台还没听说，会连它一起救出来（方案里写了）
        #expect(back.allSatisfy { dead.contains(said[$0]!) }, "\(seed)：删掉的回来了 \(back.filter { !dead.contains(said[$0]!) })")
        #expect(ids.isDisjoint(with: dead), "\(seed)：删掉的整段回来了")
        let lost = said.filter { w, c in !dead.contains(c) && !gone.contains(w) && !hidden.contains(w) && !words.contains(w) }.map(\.key)
        #expect(lost.isEmpty, "\(seed)：丢了 \(lost)")
        #expect(Set(left.map(\.id)).count == left.count, "\(seed)：重复")
        for c in ids { for (l, w) in zip(first.lines(c), first.by(c)) where !l.mine { if let s = spoke[l.text] { #expect(w == s, "\(seed)：\(l.text) 是 \(s) 说的，写成了 \(w)") } } }
        // iCloud 上：每样只剩最新的一条，忘掉的字一个也没有
        let ops = await wire.ops
        #expect(Set(ops.values.map { $0.kind.rawValue + $0.chat.uuidString + $0.id.uuidString }).count == ops.count, "\(seed)：旧的没清干净")
        for w in hidden { #expect(!ops.values.contains { $0.body.contains(w) }, "\(seed)：忘掉的还在 iCloud 上 \(w)") }
        // 新来的一台从头收，也一样
        let late = try Rig("丁", wire)
        try await late.settle()
        #expect(Set(late.entries.map(\.id)) == ids && ids.allSatisfy { late.said($0) == first.said($0) && late.by($0) == first.by($0) && late.crew($0) == first.crew($0) }, "\(seed)：新设备不一样")
    }

    /// 两台各忘掉了同一句里不一样的字：哪台的都不能露着另一半
    @Test func twoVeilsHideBoth() {
        #expect(Sync.tucks("甲…丙", "甲乙丙") && Sync.tucks("甲…丙…", "甲…丙丁") && !Sync.tucks("…甲", "甲…") && !Sync.tucks("甲乙", "甲") && Sync.tucks("甲", "甲") && !Sync.tucks("甲…丙丁", "甲乙丙…") && Sync.tucks("…", "什么都行"))
        let chat = UUID(), x = Self.l("甲乙丙丁戊"), w = "甲".utf8.count, key = x.id.uuidString
        var a: [UUID: Sync.Node] = [:], b = a, ca = Sync.Clock(device: "aaaaaaaa"), cb = Sync.Clock(device: "bbbbbbbb")
        _ = Sync.scan(Sync.rows([x], [:]), &a, chat: chat, &ca)
        _ = Sync.scan(Sync.rows([x], [:]), &b, chat: chat, &cb)
        _ = Sync.scan(Sync.rows([x], [key: [w..<(2 * w)]]), &a, chat: chat, &ca)
        _ = Sync.scan(Sync.rows([x], [key: [w..<(2 * w), (2 * w)..<(3 * w)]]), &a, chat: chat, &ca)      // 甲忘掉了两回
        _ = Sync.scan(Sync.rows([x], [key: [(3 * w)..<(4 * w)]]), &b, chat: chat, &cb)
        let one = a[x.id]!.op, two = b[x.id]!.op
        Sync.take(two, &a, &ca)
        Sync.take(one, &b, &cb)
        for n in [a[x.id]!, b[x.id]!] { for c in ["乙", "丙", "丁"] { #expect(!n.op.body.contains(c)) } }
        // 收到了还没放，本机又忘掉别的
        var c: [UUID: Sync.Node] = [:], cc = Sync.Clock(device: "cccccccc")
        _ = Sync.scan(Sync.rows([x], [:]), &c, chat: chat, &cc)
        Sync.take(one, &c, &cc)
        _ = Sync.scan(Sync.rows([x], [key: [(3 * w)..<(4 * w)]]), &c, chat: chat, &cc)
        for w in ["乙", "丙", "丁"] { #expect(!c[x.id]!.op.body.contains(w)) }
    }

    /// 群聊：成员、谁说的、在场的有谁都带过去；单聊拉人变成群，以前的不重传；头一个成员请出去，以前那几句还是它说的；旧版本看得懂的照旧标 1
    @Test func groupsTravel() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire), c = UUID()
        func said(_ t: String, _ who: String, _ at: Double) -> Page.Line { var l = Self.l(t, mine: false, at); l.who = who; return l }
        func asked(_ t: String, _ ears: [String]?, _ at: Double) -> Page.Line { var l = Self.l(t, at); l.ears = ears; return l }
        try a.save(c, [asked("一", nil, 1), said("二", "claude", 2)])
        for r in [a, b] { try await r.pass() }
        #expect(b.crew(c) == ["claude"] && b.by(c) == ["", "claude"])
        let old = await wire.ops
        try a.gather(c, ["claude", "gpt"], name: "两个人")
        try a.save(c, a.lines(c) + [asked("三", ["claude", "gpt"], 3), said("四", "gpt", 4), said("五", "claude", 5)])
        for r in [a, b] { try await r.pass() }
        #expect(b.crew(c) == ["claude", "gpt"] && b.by(c) == ["", "claude", "claude+gpt", "gpt", "claude"] && b.shelf.tail(c)?.name == "两个人" && b.entries.first?.group == ["claude", "gpt"] && b.entries.first?.who == nil)
        let now = await wire.ops
        #expect(old.keys.filter { $0.hasPrefix("L") }.allSatisfy { now[$0] != nil }, "以前说的不重传")
        // 那台接着说，把头一个请出去
        try b.save(c, b.lines(c) + [asked("六", ["claude", "gpt"], 6), said("七", "gpt", 7)])
        try b.gather(c, ["gpt", "kimi"])
        for r in [b, a, b, a] { try await r.pass() }
        for r in [a, b] { #expect(r.crew(c) == ["gpt", "kimi"] && r.by(c) == ["", "claude", "claude+gpt", "gpt", "claude", "claude+gpt", "gpt"], "\(r.name)：\(r.by(c))") }
        let mid = await wire.ops
        #expect(old.keys.filter { $0.hasPrefix("L") }.allSatisfy { mid[$0] != nil }, "换了头一个成员，以前说的也不重传")
        // 只传上去一半：句子先到、整段那条后到。先等着，不拿空的去盖；到齐了谁说的照样对
        let half = SyncFake(), d = try Rig("丁", half)
        _ = try await half.put(mid.values.filter { $0.kind == .line })
        for _ in 0..<2 { try await d.pass() }
        #expect(d.entries.isEmpty)
        _ = try await half.put(mid.values.filter { $0.kind == .talk })
        for _ in 0..<2 { try await d.pass() }
        #expect(d.crew(c) == ["gpt", "kimi"] && d.by(c) == a.by(c), "\(d.by(c))")
        let got = await half.ops
        #expect(got == mid, "收的那台不用改什么")
        // 剩一家：变回单聊，记在它名下
        try a.gather(c, ["kimi"])
        for r in [a, b, a, b] { try await r.pass() }
        for r in [a, b] { #expect(r.crew(c) == ["kimi"] && r.entries.first?.who == "kimi" && r.entries.first?.group == nil && r.by(c)[1] == "claude" && r.by(c)[6] == "gpt", "\(r.name)：\(r.by(c))") }
        let last = await wire.ops
        for r in [a, b, a] { try await r.pass() }
        #expect(await wire.ops == last, "没有新东西就不再传")
        // 刚建好、还没人说话的群不传
        let g = UUID()
        a.entries.insert(Entry(id: g, title: "", date: .now, group: ["gpt", "kimi"]), at: 0)
        try a.shelf.save(Page(id: g, lines: [], members: ["gpt", "kimi"]), a.entries)
        for r in [a, b] { try await r.pass() }
        #expect(await wire.ops == last)
        // 说了话就过去；在那台上整段删掉、这台又说了一句：另开的那段还是群
        try a.save(g, [asked("在吗", ["gpt", "kimi"], 10), said("在", "kimi", 11)])
        for r in [a, b] { try await r.pass() }
        #expect(b.crew(g) == ["gpt", "kimi"] && b.by(g) == ["gpt+kimi", "kimi"])
        try b.drop(g)
        try a.save(g, a.lines(g) + [asked("还有", ["gpt", "kimi"], 12), said("嗯", "kimi", 13)])
        for r in [b, a, a, b] { try await r.pass() }
        for r in [a, b] { let x = try #require(r.entries.first { $0.id != c }); #expect(x.id != g && r.crew(x.id) == ["gpt", "kimi"] && r.by(x.id) == ["gpt+kimi", "kimi"], "\(r.name)") }
    }

    /// 只是位置合到一起，不把旧内容抬成最新的
    @Test func placeDoesNotMakeItNewer() {
        let chat = UUID(), x = Self.l("一句")
        func op(_ text: String, _ stamp: String, _ born: String, _ d: String) -> Sync.Op { var l = x; l.text = text; return Sync.Op(kind: .line, chat: chat, id: x.id, tag: stamp + d, stamp: stamp + d, born: born + d, body: Sync.write(l)) }
        let b = op("乙", "0000000000020-00000-", "0000000000015-00000-", "bbbbbbbb"), a = op("甲", "0000000000010-00000-", "0000000000010-00000-", "aaaaaaaa"), c = op("丙", "0000000000030-00000-", "0000000000016-00000-", "cccccccc")
        for all in [[a, b, c], [c, b, a], [b, a, c], [b, c, a]] {
            var n: [UUID: Sync.Node] = [:], k = Sync.Clock(device: "dddddddd")
            for o in all { Sync.take(o, &n, &k) }
            #expect(n[x.id]!.op.body == c.body && n[x.id]!.op.born == a.born)
        }
    }

    /// 文件没了、又没点过删除：照账上的写回来。别的设备删了一段，这台的账上还没有：也得删
    @Test func ledgerMendsAndBuries() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire), c = UUID(), all = [Self.l("问"), Self.l("答", mine: false)]
        try a.save(c, all)
        try await a.pass()
        try FileManager.default.removeItem(at: a.shelf.home.appending(path: c.uuidString + ".json"))
        #expect(a.lines(c).isEmpty)
        try await a.pass()
        #expect(a.said(c) == ["问", "答"])
        try a.drop(c)
        try await a.pass()
        // 从同一份旧备份来的另一台，头一次开同步：早删掉的那段在这儿也没了，不会换个编号又传回来
        try b.save(c, all)
        for _ in 0..<2 { try await b.pass() }
        #expect(b.shelf.gone(c) && b.entries.isEmpty)
        // 恢复以后又在里面说过话的：只留那几句
        let d = try Rig("丙", wire)
        try d.save(c, all + [Self.l("后来说的"), Self.l("后来答的", mine: false)])
        for _ in 0..<2 { try await d.pass() }
        #expect(d.shelf.gone(c) && d.entries.count == 1 && d.said(d.entries[0].id) == ["后来说的", "后来答的"])
    }

    /// 收来的写进了文件、没来得及记账就被关掉，对方接着删了一句、改了一句：不会又补回来（tools/chatmodel.py 跑出来的）
    @Test func deletedBeforeTheLedgerKnew() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire), c = UUID(), all = [Self.l("一", 1), Self.l("二", mine: false, 2), Self.l("三", 3), Self.l("四", mine: false, 4), Self.l("五", 5)]
        try a.save(c, all)
        try await a.pass()
        do { try await b.pass(stop: 2) } catch is Sync.Snag {}      // 收完是第一步，写好文件是第二步
        #expect(b.said(c) == ["一", "二", "三", "四", "五"])
        var now = b.lines(c)
        now[1].text = "二改过"
        now.remove(at: 3)
        try b.save(c, now)
        for r in [b, a, b] { try await r.pass() }
        for r in [a, b] { #expect(r.said(c) == ["一", "二改过", "三", "五"], "\(r.name)：\(r.said(c))") }
    }

    /// 同样是写完没记账就被关掉，接着一下删了一大半（要等下一趟才认），等的这会儿另一台改了一句：不拿本机旧的那句盖回去
    @Test func editedWhileInDoubt() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire), c = UUID(), all = (1...40).map { Self.l("第\($0)句", mine: $0 % 2 == 1, Double($0)) }
        try a.save(c, all)
        try await a.pass()
        do { try await b.pass(stop: 2) } catch is Sync.Snag {}
        #expect(b.said(c).count == 40)
        try b.save(c, Array(b.lines(c).prefix(10)))
        var now = a.lines(c)
        now[1].text = "第2句改过"
        try a.save(c, now)
        for r in [a, b, b, a, b] { try await r.pass() }
        for r in [a, b] { #expect(r.said(c) == ["第1句", "第2句改过"] + (3...10).map { "第\($0)句" }, "\(r.name)：\(r.said(c))") }
    }

    /// 同一个时候，写进去的还有改过的旧话；等的这会儿那台又改了一回、还删了一句没扫到的：都听那台的
    @Test func changedWhileInDoubt() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire), c = UUID()
        try a.save(c, [Self.l("一", 1), Self.l("二", mine: false, 2)])
        for r in [a, b] { try await r.pass() }
        var now = a.lines(c)
        now[1].text = "改一回"
        try a.save(c, now + (1...40).map { Self.l("第\($0)句", mine: $0 % 2 == 1, Double($0 + 2)) })
        try await a.pass()
        do { try await b.pass(stop: 3) } catch is Sync.Snag {}
        #expect(b.said(c).count == 42 && b.said(c)[1] == "改一回")
        try b.save(c, Array(b.lines(c).prefix(12)))
        now = a.lines(c)
        now[1].text = "改两回"
        now.remove(at: 6)
        try a.save(c, now)
        for r in [a, b, b, a, b] { try await r.pass() }
        for r in [a, b] { #expect(r.said(c) == ["一", "改两回"] + [1, 2, 3, 4, 6, 7, 8, 9, 10].map { "第\($0)句" }, "\(r.name)：\(r.said(c))") }
    }

    /// 文件丢了，正要照账上的重写，屏幕上开着的那份先自己存了回来：还没放进去过的不当成删了
    @Test func reopenedFromScreen() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire), c = UUID()
        try a.save(c, [Self.l("一", 1), Self.l("二", mine: false, 2)])
        for r in [a, b] { try await r.pass() }
        try a.save(c, a.lines(c) + [Self.l("三", 3)])
        try await a.pass()
        let screen = b.lines(c)
        try FileManager.default.removeItem(at: b.shelf.home.appending(path: c.uuidString + ".json"))
        try await b.desk.book.lose(c)
        try await b.desk.pull()
        #expect(try await b.desk.plan(c, SyncDesk.Chat(b.entries[0]), forgets: 0, masks: [:])?.whole.count == 3)
        try b.save(c, screen)
        for r in [b, a, b] { try await r.pass() }
        for r in [a, b] { #expect(r.said(c) == ["一", "二", "三"], "\(r.name)：\(r.said(c))") }
    }

    /// 引用了一句，那句在别处忘掉了：这台待发的、存着的都不能再带着
    @Test func quotesForgetToo() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire), c = UUID(), x = Self.l("〔秘密〕")
        try a.save(c, [x, Self.l("好", mine: false)])
        try await a.pass()
        try await b.pass()
        a.masks[x.id.uuidString] = [0..<x.text.utf8.count]
        a.forgets += 1
        try await a.pass()
        var q = Self.l("这个")
        (q.quote, q.quoteOf) = ("〔秘密〕", x.id)
        try b.save(c, b.lines(c) + [q, Self.l("嗯", mine: false)])      // 乙还没听说
        for _ in 0..<2 { try await b.pass(); try await a.pass() }
        let ops = await wire.ops
        #expect(!ops.values.contains { $0.body.contains("秘密") } && b.lines(c).allSatisfy { $0.quote == nil } && a.said(c) == b.said(c) && b.said(c).count == 4)
    }

    /// 从同一份备份来的两台，一台早删了一句：头一次开同步，另一台上那句也没了，不会换个编号回来
    @Test func oldBackupDoesNotRevive() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire), c = UUID(), all = (0..<4).map { Self.l("第\($0)句", mine: $0 % 2 == 0) }
        try a.save(c, all)
        try await a.pass()
        try a.save(c, [all[0], all[1]])
        try await a.pass()
        try b.save(c, all)
        for _ in 0..<2 { try await b.pass(); try await a.pass() }
        #expect(b.said(c) == ["第0句", "第1句"] && a.said(c) == b.said(c))
    }

    /// 两台各忘掉同一句里不一样的字：整句盖住就停，不来回传个没完
    @Test func twoVeilsSettle() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire), c = UUID(), x = Self.l("abcdefghij")
        try a.save(c, [x, Self.l("好", mine: false)])
        try await a.pass()
        try await b.pass()
        a.masks[x.id.uuidString] = [4..<5]; a.forgets += 1
        b.masks[x.id.uuidString] = [7..<8]; b.forgets += 1
        for _ in 0..<4 { try await a.pass(); try await b.pass() }
        let was = await wire.names
        for _ in 0..<3 { try await a.pass(); try await b.pass() }
        let now = await wire.names, ops = await wire.ops
        #expect(was == now && a.said(c) == b.said(c) && !ops.values.contains { $0.body.contains("e") && $0.body.contains("abcd") || $0.body.contains("hij") })
        #expect(Vault.cover("一二三", [1..<2]) == "…二三", "落在一个字中间：整个字盖住")
    }

    /// 图和语音跟着走；删了那句，别处的也清掉
    @Test func picturesTravel() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire), c = UUID(), pic = UUID().uuidString + ".jpg"
        var x = Self.l("看这个")
        x.pictures = [pic]
        let there = try #require(Sync.spot(pic, a.shelf.home)), here = try #require(Sync.spot(pic, b.shelf.home))
        try FileManager.default.createDirectory(at: there.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("图".utf8).write(to: there)
        try a.save(c, [x, Self.l("好看", mine: false)])
        try await a.pass()
        try await b.pass()
        #expect(b.said(c) == ["看这个", "好看"] && (try? Data(contentsOf: here)) == Data("图".utf8))
        #expect(b.entries.first?.who == "claude" && b.entries.first?.title == "看这个" && b.lines(c).allSatisfy { $0.far == true })
        try b.drop(c)
        try await b.pass()
        try await a.pass()
        #expect(a.entries.isEmpty && a.shelf.gone(c))
        let files = await wire.fileNames, ops = await wire.ops
        #expect(files.isEmpty && ops.count == 1, "只剩一条「删了」")
        #expect(Sync.spot("../../a.jpg", a.shelf.home) == nil && Sync.spot("/etc/passwd", a.shelf.home) == nil && Sync.spot("a.txt", a.shelf.home) == nil)
    }

    /// 删整段的时候，另一台没联网又说了两句（哪怕已经抢先传上去了）：那两句另开一段留着
    @Test(arguments: [true, false]) func lateWordsSurvive(_ early: Bool) async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire), c = UUID()
        try a.save(c, [Self.l("问"), Self.l("答", mine: false)])
        try await a.pass()
        try await b.pass()
        try a.drop(c)
        var late = Self.l("后来问")
        late.pictures = [UUID().uuidString + ".jpg"]
        let pic = try #require(Sync.spot(late.pictures![0], b.shelf.home))
        try FileManager.default.createDirectory(at: pic.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("图".utf8).write(to: pic)
        try b.save(c, b.lines(c) + [late, Self.l("后来答", mine: false)])
        if early { try await b.pass() }
        try await a.pass()
        for _ in 0..<2 { try await b.pass(); try await a.pass() }
        #expect(a.entries.count == 1 && b.entries.count == 1 && a.entries[0].id != c)
        let kept = try #require(a.entries.first?.id)
        #expect(a.said(kept) == ["后来问", "后来答"] && b.said(kept) == ["后来问", "后来答"])
        for r in [a, b] { let n = try #require(r.lines(kept).first?.pictures?.first); #expect(n != late.pictures![0] && (try? Data(contentsOf: Sync.spot(n, r.shelf.home)!)) == Data("图".utf8), "图跟着走") }
    }

    /// 长的那段：只重写变了的那一截；名字、置顶跟着走
    @Test func longTalksKeepTheirParts() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire), c = UUID()
        try a.save(c, (0..<700).map { Self.l("第 \($0) 句", mine: $0 % 2 == 0, Double($0)) })
        try await a.pass()
        try await b.pass()
        #expect(b.said(c) == a.said(c) && b.shelf.tail(c)?.parts?.isEmpty == false)
        let parts = b.shelf.tail(c)?.parts
        try a.save(c, a.lines(c) + [Self.l("新的", 9000)])
        var p = try #require(a.shelf.tail(c))
        p.name = "周末"
        a.entries[0].pinned = true
        try a.shelf.save(p, a.entries)
        try await a.pass()
        try await b.pass()
        #expect(b.shelf.tail(c)?.parts == parts && b.said(c).last == "新的" && b.entries[0].title == "周末" && b.entries[0].pinned == true && b.shelf.tail(c)?.name == "周末")
    }

    /// 这两条用的是整个 App 共用的那个同步开关：挨个跑
    @Suite(.serialized) struct Live {
        /// 头一回打开：别的设备上的旧对话照时间插进来，不顶到上面；置顶的还在最上面。有新消息的才往上挪
        @MainActor @Test func oldTalksKeepTheirPlace() async throws {
            let wire = SyncFake(), a = try Rig("甲", wire), dir = SyncTests.tmp(), shelf = Shelf(dir), deck = SyncDeck.shared
            defer { deck.close(); (deck.wire, deck.memoryWire) = (nil, nil); try? FileManager.default.removeItem(at: dir) }
            let mine = [(UUID(), 100.0), (UUID(), 50.0)], theirs = [(UUID(), 70.0), (UUID(), 30.0), (UUID(), 120.0), (UUID(), 10.0)]
            let list = mine.map { Entry(id: $0.0, title: "本机\(Int($0.1))", date: Date(timeIntervalSince1970: $0.1), who: "claude") }
            for (c, t) in mine { try shelf.save(Page(id: c, lines: [SyncTests.l("本机\(Int(t))", t)], owner: "claude"), list) }
            for (c, t) in theirs { try a.save(c, [SyncTests.l("那台\(Int(t))", t)]) }
            let i = try #require(a.entries.firstIndex { $0.id == theirs[3].0 })
            a.entries[i].pinned = true
            try await a.pass()
            let home = Home(shelf: shelf)
            (deck.wire, deck.memoryWire) = (wire, SyncFake())
            deck.open()
            for _ in 0..<30 where home.entries.count < 6 { await home.syncOnce() }
            let want = [theirs[3].0, theirs[2].0, mine[0].0, theirs[0].0, mine[1].0, theirs[1].0]
            #expect(home.entries.map(\.id) == want && home.entries[0].pinned == true, "\(home.entries.map(\.title))")
            try a.save(theirs[1].0, a.lines(theirs[1].0) + [SyncTests.l("又说了一句", 80)])      // 比最近那段早：到该在的地方，不到头上
            for _ in 0..<30 where home.entries.first(where: { $0.id == theirs[1].0 })?.date.timeIntervalSince1970 != 80 { try await a.pass(); await home.syncOnce() }
            #expect(home.entries.map(\.id) == [theirs[3].0, theirs[2].0, mine[0].0, theirs[1].0, theirs[0].0, mine[1].0], "\(home.entries.map(\.title))")
            #expect(home.shelf.entries().map(\.id) == home.entries.map(\.id), "盘上的目录跟着")
        }

        /// 真的走 Home 那一趟：开着的那段，别的设备上说的自己出来；没变的气泡还是原来那个
        @MainActor @Test func openTalkGrows() async throws {
            let wire = SyncFake(), a = try Rig("甲", wire), dir = SyncTests.tmp(), home = Home(shelf: Shelf(dir)), deck = SyncDeck.shared
            defer { deck.close(); (deck.wire, deck.memoryWire) = (nil, nil); try? FileManager.default.removeItem(at: dir) }
            (deck.wire, deck.memoryWire) = (wire, SyncFake())
            deck.open()
            let c = UUID()
            try a.save(c, [SyncTests.l("问", 10), SyncTests.l("答", mine: false, 11)])
            try await a.pass()
            for _ in 0..<30 where home.entries.isEmpty { await home.syncOnce() }
            #expect(home.entries.first?.id == c && deck.why == nil)
            home.open(c)
            #expect(home.bubbles.map(\.text) == ["问", "答"] && home.bubbles.allSatisfy(\.far))
            let was = home.bubbles[0]
            try a.save(c, a.lines(c) + [SyncTests.l("又问", 20), SyncTests.l("又答", mine: false, 21)])
            try await a.pass()
            for _ in 0..<30 where home.bubbles.count < 4 { await home.syncOnce() }
            #expect(home.bubbles.map(\.text) == ["问", "答", "又问", "又答"] && home.bubbles[0] === was)
            home.bubbles[1].marks = [FaceMark(face: "👍")]
            home.save()
            for _ in 0..<30 where a.lines(c)[1].marks == nil { await home.syncOnce(); try await a.pass() }
            #expect(a.lines(c)[1].marks?.first?.face == "👍" && a.lines(c).count == 4)
            // 换了 Apple 账户：自己停下来，本机的一句不动
            await wire.set(me: "别人")
            await home.syncOnce()
            #expect(!Sync.on && deck.why == .account && home.bubbles.count == 4 && home.entries.count == 1)
        }

        /// 群聊走 Home 那一趟：开着的那段在别处拉了人进来，成员、标题当场换；这台再存一遍也不会改回去；没接的那家写得出名字
        @MainActor @Test func openGroupGrows() async throws {
            let wire = SyncFake(), a = try Rig("甲", wire), dir = SyncTests.tmp(), home = Home(shelf: Shelf(dir)), deck = SyncDeck.shared, c = UUID()
            defer { deck.close(); (deck.wire, deck.memoryWire) = (nil, nil); try? FileManager.default.removeItem(at: dir) }
            (deck.wire, deck.memoryWire) = (wire, SyncFake())
            func mind(_ id: String, _ name: String) -> Mind { Mind(id: id, name: name, base: "https://x.test", style: .openai, models: ["m"], model: "m") }
            home.seat([mind("claude", "Claude"), mind("gpt", "GPT")], using: "claude")
            deck.open()
            try a.save(c, [SyncTests.l("问", 10), SyncTests.l("答", mine: false, 11)])
            try await a.pass()
            for _ in 0..<10 where home.entries.isEmpty { await home.syncOnce() }
            home.open(c)
            #expect(home.members.isEmpty && home.bubbles.count == 2)
            try a.gather(c, ["claude", "gpt", "glm"])
            var q = SyncTests.l("你们看呢", 20), x = SyncTests.l("我看行", mine: false, 21)
            (q.ears, x.who) = (["claude", "gpt", "glm"], "glm")
            try a.save(c, a.lines(c) + [q, x])
            try await a.pass()
            for _ in 0..<10 where home.bubbles.count < 4 { await home.syncOnce() }
            try #require(home.bubbles.count == 4)
            #expect(home.members == ["claude", "gpt", "glm"] && home.isGroup && !home.orphan && home.bubbles.map(\.who) == ["", "", "", "glm"] && home.bubbles[2].ears == ["claude", "gpt", "glm"])
            #expect(home.entries.first?.group == ["claude", "gpt", "glm"] && home.entries.first?.title.contains("GLM") == true, "\(home.entries.first?.title ?? "")")
            home.bubbles[3].marks = [FaceMark(face: "👍")]
            home.save()
            for _ in 0..<10 where a.lines(c).last?.marks == nil { await home.syncOnce(); try await a.pass() }
            #expect(a.lines(c).last?.marks?.first?.face == "👍" && a.crew(c) == ["claude", "gpt", "glm"] && a.by(c).last == "glm")
            // 只剩一家：当场变回单聊，跟那一家聊
            try a.gather(c, ["gpt"])
            try await a.pass()
            for _ in 0..<10 where home.isGroup { await home.syncOnce() }
            #expect(home.members.isEmpty && home.mind?.id == "gpt" && !home.orphan && home.entries.first?.who == "gpt" && home.entries.first?.group == nil)
            #expect(home.bubbles.last?.who == "glm", "以前是谁说的不变")
            // 单聊在别处换了跟谁聊：当场跟着换，再存一遍也不会改回去
            try a.gather(c, ["claude"])
            try await a.pass()
            for _ in 0..<10 where home.mind?.id != "claude" { await home.syncOnce() }
            home.bubbles[3].marks = [FaceMark(face: "🌙")]
            home.save()
            for _ in 0..<3 { await home.syncOnce(); try await a.pass() }
            #expect(home.mind?.id == "claude" && a.crew(c) == ["claude"] && a.lines(c).last?.marks?.first?.face == "🌙")
        }

        /// 记忆也走 Home 那一趟：别的设备上记的、写的、删的都过来，这台上改的、删的也过去
        @MainActor @Test func memoriesTravel() async throws {
            let wire = SyncFake(), a = try SyncMemoryTests.Rig("甲", wire), dir = SyncTests.tmp(), home = Home(shelf: Shelf(dir)), deck = SyncDeck.shared
            defer { deck.close(); (deck.wire, deck.memoryWire) = (nil, nil); try? FileManager.default.removeItem(at: dir) }
            (deck.wire, deck.memoryWire) = (SyncFake(), wire)
            deck.open()
            let m = try await a.vault.add(.init(text: "对方怕黑", subject: .user, proof: .selfSaid), ai: "claude", project: nil, by: "ai")
            a.jots = [Jot(ai: "claude", title: "约定", text: "周五看电影")]
            a.lore = [Lore(title: "菜单", keys: ["吃饭"], text: "周一鱼")]
            try await a.pass()
            let vault = try #require(home.vault), was = home.memoryVersion
            for _ in 0..<30 where home.jots.isEmpty { await home.syncOnce() }
            #expect(deck.why == nil && home.memoryVersion > was && home.lore == a.lore && home.jots == a.jots)
            let got = try #require(try await vault.memo(m.id))
            #expect(got.text == "对方怕黑" && got.ai == "claude")
            // 在这台上改、写、删
            #expect(await home.touch(got) { $0.text = "对方怕黑，睡觉留灯" } == nil)
            #expect(home.keepJots(home.jots + [Jot(ai: "claude", title: "在读", text: "三体")]))
            home.lore.removeAll()
            #expect(Sync.tossed.contains("K" + a.lore[0].id.uuidString))
            for _ in 0..<30 where a.jots.count < 2 { await home.syncOnce(); try await a.pass() }
            #expect(!Sync.tossed.contains { $0.hasPrefix("K") } && a.lore.isEmpty && a.jots.count == 2)
            #expect(try await a.vault.memo(m.id)?.text == "对方怕黑，睡觉留灯")
            // 那台忘掉：这台上没了，写着它的提要作废
            let hid = home.forgets
            try await a.vault.forget(m.id, expect: 2, purge: true, by: "user")
            for _ in 0..<30 { if try await vault.count() == 0 { break }; try await a.pass(); await home.syncOnce() }
            #expect(try await vault.count() == 0)
            #expect(home.forgets >= hid + 2)
            // 这台忘掉：那台上也没了
            #expect(await home.write("喜欢下雨天") == nil)
            for _ in 0..<30 { if try await a.vault.count() == 1 { break }; await home.syncOnce(); try await a.pass() }
            let mine = try #require(try await vault.all(nil).first)
            #expect(await home.forget(mine) == nil)
            for _ in 0..<30 { if try await a.vault.count() == 0 { break }; await home.syncOnce(); try await a.pass() }
            #expect(try await a.vault.count() == 0)
            let ops = await wire.ops
            #expect(!ops.values.contains { $0.body.contains("怕黑") || $0.body.contains("下雨") }, "忘掉的不留在 iCloud 上")
        }

        /// 名字、头像、Prompt 走 Home 那一趟：别处写的过来，这台没接过的先记着；这台改的过去；资料页开着的等关了再放，两边各写的都不丢
        @MainActor @Test func profilesTravel() async throws {
            let wire = SyncFake(), a = try SyncMemoryTests.Rig("甲", wire), dir = SyncTests.tmp(), home = Home(shelf: Shelf(dir)), deck = SyncDeck.shared, d = UserDefaults.standard, nick = d.string(forKey: "myName")
            func clean() { for x in ["kimi", "glm"] { Companion.forget(x); Companion.unchoose(x); Home.partings[x] = nil }; Companion.unchoose("") }
            clean()
            d.removeObject(forKey: "myName")
            defer { deck.close(); clean(); d.set(nick, forKey: "myName"); (deck.wire, deck.memoryWire) = (nil, nil); try? FileManager.default.removeItem(at: dir) }
            (deck.wire, deck.memoryWire) = (SyncFake(), wire)
            home.seat([Mind(id: "kimi", name: "Kimi", base: "https://api.moonshot.cn/v1", style: .openai, models: ["m"], model: "m")], using: "kimi")
            deck.open()
            let photo = try #require(UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { UIColor.red.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 40, height: 40)) }.jpegData(compressionQuality: 0.8)), red = "pic:" + photo.base64EncodedString()
            for (k, v) in ["kimi|name": "小满", "kimi|mark": red, "kimi|prompt": "说话短一点", "glm|name": "阿智", "glm|prompt": "只说要点", "|name": "小树"] { a.set(k, v) }
            try await a.pass()
            for _ in 0..<10 where home.minds[0].name != "小满" { await home.syncOnce() }
            #expect(deck.why == nil && home.minds[0].name == "小满" && Companion.of("kimi").prompt == "说话短一点" && d.string(forKey: "myName") == "小树")
            let mark = try #require(home.minds[0].avatar)
            #expect(home.picture(String(mark.dropFirst(4))) == photo, "头像那张图也过来了")
            #expect(home.parted("glm")?.name == "阿智" && Home.partings["glm"]?.me.prompt == "只说要点", "没接过的先记着")
            for _ in 0..<2 { await home.syncOnce(); try await a.pass() }
            #expect(a.faces["kimi|name"] == "小满" && a.faces["kimi|mark"] == red, "刚接上的默认样子不传回去")
            // 这台上改
            home.rename(home.minds[0], "满满")
            home.setAvatar(home.minds[0], "🌙")
            var c = Companion.of("kimi")
            c.prompt = "说话短一点，叫我小树"
            Companion.save("kimi", c)
            for _ in 0..<10 where a.faces["kimi|prompt"] != c.prompt { await home.syncOnce(); try await a.pass() }
            #expect(a.faces["kimi|name"] == "满满" && a.faces["kimi|mark"] == "🌙" && a.faces["kimi|prompt"] == c.prompt && a.lore.isEmpty)
            // 资料页开着的时候别处也改了：先不放；这台接着写完，两份都在
            home.tending = "kimi"
            a.set("kimi|prompt", "那台写的")
            try await a.pass()
            for _ in 0..<2 { await home.syncOnce() }
            #expect(Companion.of("kimi").prompt == c.prompt)
            c.prompt = "这台写的"
            Companion.save("kimi", c)
            home.tending = nil
            for _ in 0..<10 where a.faces["kimi|prompt"] != "这台写的" { await home.syncOnce(); try await a.pass() }
            await home.syncOnce()
            #expect(Companion.of("kimi").prompt == "这台写的" && a.faces["kimi|prompt"] == "这台写的")
            #expect(home.lore.map(\.text) == ["那台写的"] && home.lore[0].on == false && home.lore[0].title.hasPrefix("满满") && a.lore == home.lore)
            // 断开、换个地址新接上的，是默认样子：不当成对方改回了默认
            home.seat([], using: "")
            Companion.forget("kimi")
            await home.syncOnce()
            Companion.unchoose("kimi")
            home.seat([Mind(id: "kimi", name: "Kimi", base: "https://api.moonshot.cn/v1", style: .openai, models: ["m"], model: "m")], using: "kimi")
            for _ in 0..<10 where home.minds[0].name != "满满" { await home.syncOnce(); try await a.pass() }
            #expect(home.minds[0].name == "满满" && Companion.of("kimi").prompt == "这台写的" && a.faces["kimi|name"] == "满满")
        }

        /// 自己做的应用走 Home 那一趟：别处做的自己装上、数据也在；这台记一笔、改代码，那台跟着；AI 的编号、历史版本照旧；删了几台都没了
        @MainActor @Test func ownAppsTravel() async throws {
            let wire = SyncFake(), a = try SyncWorksTests.Rig("甲", wire), dir = SyncTests.tmp(), home = Home(shelf: Shelf(dir)), deck = SyncDeck.shared
            defer { deck.close(); (deck.wire, deck.memoryWire, deck.appsWire) = (nil, nil, nil); try? FileManager.default.removeItem(at: dir) }
            (deck.wire, deck.memoryWire, deck.appsWire) = (SyncFake(), SyncFake(), wire)
            deck.open()
            func page(_ s: String) -> String { "<!doctype html><html><head><meta name=viewport content='width=device-width'></head><body><p style='padding:60px;font-size:40px'>\(s)</p></body></html>" }
            let id = UUID()
            a.apps[id] = Sync.Work(name: "喝水", icon: "drop", tint: "#5B8CFF", made: 1_798_000_000, date: 1_798_000_000, html: page("一"), files: ["app.js": "var a = 1"], data: ["items": #"["早上"]"#])
            try await a.pass()
            for _ in 0..<10 where home.apps.isEmpty { await home.syncOnce() }
            let t = try #require(home.apps.first)
            #expect(deck.why == nil && t.name == "喝水" && t.uid == id.uuidString && t.icon == "drop" && t.tint == "#5B8CFF" && home.stash.state(t.root) == ["items": #"["早上"]"#])
            #expect(home.box.read(t.id) == ["app.js": "var a = 1"] && (try? String(contentsOf: home.box.page(t.id), encoding: .utf8)) == page("一"))
            let ops = await wire.ops
            for _ in 0..<2 { await home.syncOnce() }
            let same = await wire.ops
            #expect(same == ops, "收下的不再传回去")
            // 这台记一笔、改代码（跟 AI 改一样，接成新的一版）
            #expect(home.stash.change(t.root, set: ["items": #"["早上","中午"]"#], remove: [], clear: false).hasPrefix("改好了"))
            for _ in 0..<10 where a.apps[id]?.data["items"] != #"["早上","中午"]"# { await home.syncOnce(); try await a.pass() }
            #expect(await home.make(["name": "喝水", "html": page("二")]).hasPrefix("做好了"))
            for _ in 0..<10 where a.apps[id]?.html != page("二") { await home.syncOnce(); try await a.pass() }
            #expect(a.apps.count == 1 && a.apps[id]?.html == page("二") && a.apps[id]?.data["items"] == #"["早上","中午"]"# && a.apps[id]?.files == ["app.js": "var a = 1"])
            // 那台又改了一版：这台接成第三版，以前的都在；正开着的先不换
            home.playing = home.apps.first
            a.apps[id]?.html = page("三")      // 不用 change：闭包写在主线程的测试里，编译器会说 a 两头都在用
            a.apps[id]?.date = Date.now.timeIntervalSince1970
            a.apps[id]?.data["items"] = #"["早上","中午","晚上"]"#
            a.at[id] = .now
            try await a.pass()
            for _ in 0..<2 { await home.syncOnce() }
            #expect(home.things.count == 2 && home.stash.state(t.root)["items"] == #"["早上","中午"]"#)
            home.playing = nil
            for _ in 0..<10 where home.things.count < 3 { await home.syncOnce() }
            #expect(home.apps.count == 1 && home.things.map(\.root) == [t.root, t.root, t.root] && home.stash.state(t.root)["items"]?.contains("晚上") == true)
            // 名字跟这台上别的重了：叫「喝水 2」，不传回去
            let two = UUID()
            a.apps[two] = Sync.Work(name: "喝水", made: 1_798_000_100, date: 1_798_000_100, html: page("另一个"))
            try await a.pass()
            for _ in 0..<10 where home.apps.count < 2 { await home.syncOnce() }
            for _ in 0..<2 { await home.syncOnce(); try await a.pass() }
            #expect(Set(home.apps.map(\.name)) == ["喝水", "喝水 2"] && a.apps[two]?.name == "喝水" && a.apps.count == 2)
            // 删：这台删的，那台没了；那台删的，这台也没了
            home.bin(try #require(home.apps.first { $0.uid == two.uuidString }))
            for _ in 0..<10 where a.apps.count > 1 { await home.syncOnce(); try await a.pass() }
            a.apps[id] = nil
            a.bin = [id]
            try await a.pass()
            for _ in 0..<10 where !home.apps.isEmpty { await home.syncOnce() }
            #expect(a.apps.isEmpty && home.things.isEmpty)
        }

        /// 文档走 Home 那一趟：别处写的过来、卡片点得开；这台上刚好同名的不顶替；改了的留上一份；两台都改了字的另存；删了几台都没了
        @MainActor @Test func docsTravel() async throws {
            let wire = SyncFake(), a = try SyncWorksTests.Rig("甲", wire), dir = SyncTests.tmp(), home = Home(shelf: Shelf(dir)), deck = SyncDeck.shared, gone = Home.goneFiles
            defer { deck.close(); Home.goneFiles = gone; (deck.wire, deck.memoryWire, deck.appsWire) = (nil, nil, nil); try? FileManager.default.removeItem(at: dir) }
            (deck.wire, deck.memoryWire, deck.appsWire) = (SyncFake(), SyncFake(), wire)
            Home.goneFiles = []
            deck.open()
            func text(_ n: String) -> String? { home.fileURL(n).flatMap { try? Data(contentsOf: $0) }.map(Home.unpack) }
            func names() -> [String] { home.files().map(\.lastPathComponent).sorted() }
            #expect(home.makeFile(["name": "周报.md", "content": "这台自己写的"]).hasPrefix("存好了「周报.md」"))
            let id = UUID(), mine = home.docID("周报.md")
            a.apps[id] = Sync.Work(name: "周报.md", made: 1_798_000_000, date: 1_798_000_000, html: "那台写的", doc: true)
            try await a.pass()
            for _ in 0..<10 where names().count < 2 { await home.syncOnce() }
            #expect(deck.why == nil && names() == ["周报 (2).md", "周报.md"] && text("周报 (2).md") == "那台写的" && text("周报.md") == "这台自己写的")
            #expect(home.docURL("周报.md", uid: id.uuidString, far: true)?.lastPathComponent == "周报 (2).md" && home.docURL("周报.md", uid: mine.uuidString, far: false)?.lastPathComponent == "周报.md")
            #expect(home.docURL("周报.md", uid: UUID().uuidString, far: true) == nil && home.docURL("别的.md", uid: nil, far: true) == nil, "没过来的不拿同名的顶")
            for _ in 0..<2 { await home.syncOnce(); try await a.pass() }
            #expect(a.apps[id]?.name == "周报.md" && a.apps[mine]?.html == "这台自己写的" && a.apps.count == 2, "改过的名字不传回去")
            // 那台改了：这台跟着换，原来那份留作上一份
            a.apps[id]?.html = "那台改过"
            a.at[id] = .now
            try await a.pass()
            for _ in 0..<10 where text("周报 (2).md") != "那台改过" { await home.syncOnce() }
            #expect(home.makeFile(["name": "周报 (2).md", "back": true]).contains("换回了上一份") && text("周报 (2).md") == "那台写的")
            for _ in 0..<10 where a.apps[id]?.html != "那台写的" { await home.syncOnce(); try await a.pass() }
            // 两台都改了字：另存一份，两份都在
            #expect(home.makeFile(["name": "周报 (2).md", "content": "这台又改", "replace": true]).hasPrefix("存好了"))
            a.apps[id]?.html = "那台又改"
            a.at[id] = .now
            try await a.pass()
            for _ in 0..<4 { await home.syncOnce(); try await a.pass() }
            let all = Set(names().compactMap(text))
            #expect(names().count == 3 && all == ["这台自己写的", "这台又改", "那台又改"] && Set(a.apps.values.map(\.html)) == all, "\(names()) \(all)")
            // 删
            let u = try #require(home.fileURL("周报.md"))
            #expect(home.tossDoc(u))
            for _ in 0..<10 where a.apps[mine] != nil { await home.syncOnce(); try await a.pass() }
            #expect(a.apps[mine] == nil && a.apps.count == 2)
            a.bin = Set(a.apps.keys)
            a.apps = [:]
            try await a.pass()
            for _ in 0..<10 where !names().isEmpty { await home.syncOnce() }
            #expect(names().isEmpty && a.apps.isEmpty)
        }

        /// 发的文件走 Home 那一趟：那台发的这台打得开、告诉 AI 在这台上叫什么；用着它的应用也过来；这台删了那台也没了
        @MainActor @Test func sentFilesTravel() async throws {
            let wire = SyncFake(), apps = SyncFake(), a = try SyncMemoryTests.Rig("甲", wire), w = try SyncWorksTests.Rig("甲", apps), dir = SyncTests.tmp(), home = Home(shelf: Shelf(dir)), deck = SyncDeck.shared
            defer { deck.close(); (deck.wire, deck.memoryWire, deck.appsWire) = (nil, nil, nil); try? FileManager.default.removeItem(at: dir) }
            (deck.wire, deck.memoryWire, deck.appsWire) = (SyncFake(), wire, apps)
            deck.open()
            let own = dir.appending(path: "账单.csv")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data("这台的".utf8).write(to: own)
            _ = try home.hold.take(own, from: "自己放的")
            let bill = try a.file("账单.csv", "日期,金额\n1月2日,12"), id = UUID()
            w.apps[id] = Sync.Work(name: "看账单", made: 1_798_000_000, date: 1_798_000_000, html: "<p>账单</p>", carry: bill.id)
            try await a.pass()
            try await w.pass()
            for _ in 0..<10 where home.hold.all().count < 2 || home.things.isEmpty { await home.syncOnce() }
            #expect(deck.why == nil && home.hold.all().map(\.name).sorted() == ["账单 2.csv", "账单.csv"])
            let t = try #require(home.things.last { $0.uid == id.uuidString })
            #expect(t.carry == bill.id && home.syncs(t) && home.hold.all().first { $0.id == bill.id }?.used == ["看账单"])
            let b = Bubble(mine: true, text: "看看这个")
            (b.files, b.fileIDs, b.far) = (["账单.csv", "没到.pdf"], [bill.id, UUID().uuidString.lowercased()], true)
            let said = home.attached(b)
            #expect(said.here == ["账单 2.csv"] && said.lost == ["没到.pdf"])
            #expect(home.line(b).fileIDs == b.fileIDs && Bubble(home.line(b)).fileIDs == b.fileIDs)
            for _ in 0..<2 { await home.syncOnce(); try await a.pass(); try await w.pass() }
            #expect(a.files().count == 2 && w.apps[id]?.carry == bill.id && w.apps.count == 1)
            try home.hold.drop(try #require(home.hold.find(bill.id)))
            for _ in 0..<10 where a.hold.all().count > 1 { await home.syncOnce(); try await a.pass() }
            #expect(a.files() == ["账单 2.csv": "这台的"] && home.hold.all().count == 1)
            let left = await wire.fileNames
            #expect(left.count == 1)
        }

        /// 动态背景走 Home 那一趟：别处做的自己放上、拍好封面；铺着的时候也照样传、照样收；它自己存的东西不带；改成应用、删掉都跟着
        @MainActor @Test func backgroundsTravel() async throws {
            let wire = SyncFake(), a = try SyncWorksTests.Rig("甲", wire), dir = SyncTests.tmp(), home = Home(shelf: Shelf(dir)), deck = SyncDeck.shared
            defer { deck.close(); (deck.wire, deck.memoryWire, deck.appsWire) = (nil, nil, nil); try? FileManager.default.removeItem(at: dir) }
            (deck.wire, deck.memoryWire, deck.appsWire) = (SyncFake(), SyncFake(), wire)
            deck.open()
            func page(_ s: String) -> String { "<!doctype html><html><head><meta name=viewport content='width=device-width'></head><body><p style='padding:60px;font-size:40px'>\(s)</p></body></html>" }
            let id = UUID()
            a.apps[id] = Sync.Work(name: "星空", made: 1_798_000_000, date: 1_798_000_000, html: page("星"), scene: true)
            try await a.pass()
            for _ in 0..<10 where home.things.isEmpty { await home.syncOnce() }
            let t = try #require(home.things.first)
            #expect(deck.why == nil && t.scene && t.name == "星空" && home.apps.isEmpty && home.newest == [t] && home.syncs(t))
            await home.shooting[t.root]?.value
            #expect(Backup.exists(home.box.shot(t.id)), "封面自己拍好")
            // 铺着，它自己也存了东西：照样传出去，存的不带
            #expect(home.stash.change(t.root, set: ["x": "1"], remove: [], clear: false).hasPrefix("改好了"))
            let plug = Plug(t, Paint(home.look, dark: false), home.stash), view = plug.make()
            #expect(!home.stash.open(t.root), "铺着的背景不算正开着")
            #expect(await home.make(["name": "星空", "html": page("雨")]).hasPrefix("做好了"))
            for _ in 0..<10 where a.apps[id]?.html != page("雨") { await home.syncOnce(); try await a.pass() }
            #expect(a.apps.count == 1 && a.apps[id]?.html == page("雨") && a.apps[id]?.scene == true && a.apps[id]?.data == [:])
            a.apps[id]?.html = page("雪")
            a.apps[id]?.date = Date.now.timeIntervalSince1970
            a.at[id] = .now
            try await a.pass()
            for _ in 0..<10 where home.things.count < 3 { await home.syncOnce() }
            #expect(home.things.count == 3 && home.things.allSatisfy { $0.scene && $0.root == t.root } && home.stash.state(t.root) == ["x": "1"])
            let ops = await wire.ops
            for _ in 0..<2 { await home.syncOnce() }
            let same = await wire.ops
            #expect(same == ops, "收下的不再传回去")
            plug.close()
            withExtendedLifetime(view) {}
            // 改成应用：它存的东西这才跟着走
            #expect(await home.make(["name": "星空", "kind": "page", "html": page("星星")]).hasPrefix("做好了"))
            for _ in 0..<10 where a.apps[id]?.scene == true { await home.syncOnce(); try await a.pass() }
            #expect(a.apps[id]?.scene == nil && a.apps[id]?.html == page("星星") && a.apps[id]?.data == ["x": "1"] && home.apps.count == 1)
            // 这台改成背景、那台同时又记了一样：改回应用，两边记的都在；背景自己后来存的不掺进去
            #expect(await home.make(["name": "星空", "kind": "background", "html": page("夜")]).hasPrefix("做好了"))
            #expect(home.stash.change(t.root, set: ["live": "9"], remove: [], clear: false).hasPrefix("改好了"))
            a.apps[id]?.data["y"] = "2"
            a.at[id] = .now
            try await a.pass()
            for _ in 0..<10 where a.apps[id]?.scene != true { await home.syncOnce(); try await a.pass() }
            await home.syncOnce()
            #expect(a.apps.count == 1 && a.apps[id]?.data == ["x": "1", "y": "2"] && home.stash.state(t.root) == ["x": "1", "y": "2", "live": "9"])
            #expect(await home.make(["name": "星空", "kind": "page", "html": page("昼")]).hasPrefix("做好了"))
            for _ in 0..<10 where a.apps[id]?.scene == true { await home.syncOnce(); try await a.pass() }
            #expect(a.apps[id]?.data == ["x": "1", "y": "2", "live": "9"])
            // 这台改成背景、那台同时拿掉一样：改回应用不会又冒出来
            #expect(await home.make(["name": "星空", "kind": "background", "html": page("夜二")]).hasPrefix("做好了"))
            a.apps[id]?.data["live"] = nil
            a.at[id] = .now
            try await a.pass()
            for _ in 0..<10 where a.apps[id]?.scene != true { await home.syncOnce(); try await a.pass() }
            await home.syncOnce()
            #expect(a.apps[id]?.data == ["x": "1", "y": "2"] && home.stash.state(t.root) == ["x": "1", "y": "2"] && home.stash.frozen(t.root) == ["x": "1", "y": "2"])
            // 换到一半被关掉：下次打开换回原来的；已经换好、只是没来得及扔那份底的，不动
            #expect(home.stash.brace(t.root, "甲") && home.stash.restore(t.root, ["z": "3"]) && home.stash.freeze(t.root, ["z": "3"]))
            home.stash.mend { _, _ in false }
            #expect(home.stash.state(t.root) == ["x": "1", "y": "2"] && home.stash.frozen(t.root) == ["x": "1", "y": "2"])
            #expect(home.stash.brace(t.root, "乙") && home.stash.restore(t.root, ["x": "1", "y": "2", "z": "3"]))
            home.stash.mend { root, tag in root == t.root && tag == "乙" }
            home.stash.mend { _, _ in false }
            #expect(home.stash.state(t.root)["z"] == "3")
            // 再改回背景、在那台删掉：这台也没了
            a.apps[id]?.scene = true
            a.at[id] = .now
            try await a.pass()
            for _ in 0..<10 where !home.apps.isEmpty { await home.syncOnce() }
            #expect(home.newest.first?.scene == true)
            a.apps[id] = nil
            a.bin = [id]
            try await a.pass()
            for _ in 0..<10 where !home.things.isEmpty { await home.syncOnce() }
            #expect(home.things.isEmpty)
            // 这台删的，那台也没了
            #expect(await home.make(["name": "海浪", "kind": "background", "html": page("海")]).hasPrefix("做好了"))
            for _ in 0..<10 where a.apps.isEmpty { await home.syncOnce(); try await a.pass() }
            #expect(a.apps.values.map(\.name) == ["海浪"])
            home.bin(try #require(home.things.first))
            for _ in 0..<10 where !a.apps.isEmpty { await home.syncOnce(); try await a.pass() }
            #expect(a.apps.isEmpty)
        }

        /// AI 做的视频走 Home 那一趟：那台有的取过来，跟这台的重名就排个号、卡片认编号；丢了的取回来；删了几台都没了，iCloud 上也不留。两个 Home 轮着连同一个假 iCloud
        @MainActor @Test func filmsTravel() async throws {
            let wire = SyncFake(), one = SyncTests.tmp(), two = SyncTests.tmp(), a = Home(shelf: Shelf(one)), b = Home(shelf: Shelf(two)), deck = SyncDeck.shared, gone = Home.goneFiles, used = Reel.used
            defer { deck.close(); (Home.goneFiles, Reel.used) = (gone, used); (deck.wire, deck.memoryWire, deck.appsWire) = (nil, nil, nil); for d in [one, two] { try? FileManager.default.removeItem(at: d) } }
            (Home.goneFiles, Reel.used) = ([], [])
            func turn() { deck.close(); (deck.wire, deck.memoryWire, deck.appsWire) = (SyncFake(), wire, SyncFake()); deck.open() }      // 换一台：账从头记起，iCloud 上的还在
            func put(_ h: Home, _ n: String, _ s: String) throws { try FileManager.default.createDirectory(at: h.fileDir, withIntermediateDirectories: true); try Data(s.utf8).write(to: h.fileDir.appending(path: n)) }
            func all(_ h: Home) -> [String: String] { Dictionary(h.files().map { ($0.lastPathComponent, (try? String(contentsOf: $0, encoding: .utf8)) ?? "") }, uniquingKeysWith: { x, _ in x }) }
            try put(a, "海边.mp4", "甲的海边")
            try put(b, "海边.mp4", "乙拍的那片海边")
            turn()
            for _ in 0..<3 { await a.syncOnce() }
            let first = await wire.fileNames, id = a.filmID(try #require(a.fileURL("海边.mp4")))
            #expect(deck.why == nil && first == [Sync.blob(.film, id)])
            turn()
            for _ in 0..<10 where all(b).count < 2 { await b.syncOnce() }
            #expect(deck.why == nil && all(b) == ["海边.mp4": "乙拍的那片海边", "海边 (2).mp4": "甲的海边"], "\(all(b))")
            #expect(b.filmURL("海边.mp4", uid: id.uuidString, far: true)?.lastPathComponent == "海边 (2).mp4" && b.filmURL("海边.mp4", uid: nil, far: true)?.lastPathComponent == "海边 (2).mp4")
            #expect(b.filmURL("海边.mp4", uid: nil, far: false)?.lastPathComponent == "海边.mp4" && b.filmURL("海边.mp4", uid: UUID().uuidString, far: true) == nil, "没过来的不拿同名的顶")
            for _ in 0..<2 { await b.syncOnce() }
            let names = await wire.names
            for _ in 0..<2 { await b.syncOnce() }
            let same = await wire.names
            #expect(same == names && names.filter { $0.hasPrefix("V") }.count == 2, "没变就不再传")
            // 文件丢了、对方没点过删除：取回来，还叫原来的名字
            try FileManager.default.removeItem(at: b.fileDir.appending(path: "海边 (2).mp4"))
            for _ in 0..<10 where all(b).count < 2 { await b.syncOnce() }
            #expect(all(b)["海边 (2).mp4"] == "甲的海边")
            // 缺了一截的也重取
            try put(b, "海边 (2).mp4", "甲")
            for _ in 0..<10 where all(b)["海边 (2).mp4"] != "甲的海边" { await b.syncOnce() }
            #expect(all(b)["海边 (2).mp4"] == "甲的海边")
            // 这台删：iCloud 上没了，那台再连上也没了；这台自己的那段过去
            #expect(b.tossDoc(try #require(b.fileURL("海边 (2).mp4"))))
            for _ in 0..<4 { await b.syncOnce() }
            let left = await wire.fileNames
            #expect(left.count == 1 && !left.contains(Sync.blob(.film, id)))
            turn()
            for _ in 0..<10 where Set(all(a).values) != ["乙拍的那片海边"] { await a.syncOnce() }
            #expect(Array(all(a).values) == ["乙拍的那片海边"], "\(all(a))")
        }

        /// 旧版本不认识的才让它停下来；名字是别处来的，出不了那个文件夹
        @Test func onlyNewKindsNeedAnUpdate() {
            func op(_ k: Sync.Kind, _ body: String) -> Int { Sync.Op(kind: k, chat: UUID(), id: UUID(), tag: "1", stamp: "1", born: "1", body: body).since }
            let w = Sync.Work(name: "甲", made: 1, date: 1, html: #"<script>var a = {"scene":true}</script>"#)
            var s = w
            s.scene = true
            #expect(op(.film, "{}") == 3 && op(.work, Sync.write(s)) == 3 && op(.work, Sync.write(w)) == 2 && op(.line, "{}") == 2 && s.mark != w.mark)
            func film(_ n: String) -> Sync.Film? { Sync.film(Sync.write(Sync.Film(id: UUID(), name: n, size: 1, at: .now))) }
            #expect(film("海边 (2).mp4") != nil && film("../海边.mp4") == nil && film(".藏.mp4") == nil && film("页.html") == nil)
        }

        /// 自带应用走 Home 那一趟：别处记过账的，这台自己装上、放进去；这台记的过去；这台删了不再自己装，装回来数据就回来；AI 清空的不会又补回来
        @MainActor @Test func builtInAppsTravel() async throws {
            let wire = SyncFake(), a = try SyncMemoryTests.Rig("甲", wire), dir = SyncTests.tmp(), home = Home(shelf: Shelf(dir)), deck = SyncDeck.shared
            defer { deck.close(); Sync.shunned = []; (deck.wire, deck.memoryWire) = (nil, nil); try? FileManager.default.removeItem(at: dir) }
            (deck.wire, deck.memoryWire) = (SyncFake(), wire)
            Sync.shunned = []
            deck.open()
            let book = try #require(Preset.all.first { $0.name == "记账" })
            func one(_ t: Int, _ n: String) -> String { #"{"t":\#(t),"d":"2026-12-30","k":"out","c":"餐饮","f":\#(t * 100),"n":"\#(n)"}"# }
            func here() -> [String: String] { home.apps.first.flatMap { Sync.split("记账", home.stash.state($0.root))?.units } ?? [:] }
            a.write("记账", "[" + one(1, "早饭") + "]")
            a.write("番茄钟", #"{"f":30,"s":5,"l":15}"#)
            try await a.pass()
            for _ in 0..<10 where here().isEmpty { await home.syncOnce() }
            #expect(deck.why == nil && home.apps.map(\.root).count == 1 && here() == a.units("记账"), "只装记账；光有番茄钟的时长不装")
            // 这台上记一笔
            let t = try #require(home.apps.first)
            let more = try #require(Stash.append(home.stash.state(t.root)["items"], one(2, "午饭")))
            #expect(home.stash.change(t.root, set: ["items": more], remove: [], clear: false).hasPrefix("改好了"))
            for _ in 0..<10 where a.units("记账").count < 2 { await home.syncOnce(); try await a.pass() }
            #expect(a.units("记账").count == 2 && here() == a.units("记账"))
            // 在这台上删掉：那台的还在，这台不自己装回来
            home.bin(t)
            a.write("记账", "[" + [one(1, "早饭"), one(2, "午饭"), one(3, "晚饭")].joined(separator: ",") + "]")
            for _ in 0..<3 { try await a.pass(); await home.syncOnce() }
            #expect(home.apps.isEmpty && a.units("记账").count == 3)
            // 装回来：数据也回来
            #expect(await home.install(book).hasPrefix("做好了"))
            for _ in 0..<10 where here().count < 3 { await home.syncOnce() }
            #expect(here() == a.units("记账") && here().count == 3)
            // AI 看过以后又记了一笔：照旧的整份写回去要拦下；重新看过再清空，清得掉，那台也清掉
            let now = try #require(home.apps.first), b = Bubble(mine: false)
            home.grant("data", "\(now.root)", name: now.name, to: home.whoAsks)
            func call(_ name: String, _ d: [String: Any]) async -> String { await home.act(Act(id: UUID().uuidString, name: name, input: JSON.write(d.merging(["name": now.name]) { x, _ in x })), in: b) }
            #expect(await call("read_data", [:]).contains("晚饭"))
            let four = try #require(Stash.append(home.stash.state(now.root)["items"], one(4, "夜宵")))
            #expect(home.stash.change(now.root, set: ["items": four], remove: [], clear: false).hasPrefix("改好了"))
            #expect(await call("change_data", ["set": ["items": "[]"]]).hasPrefix("没改："))
            #expect(await call("change_data", ["clear": true]).hasPrefix("没改："))
            #expect(here().count == 4)
            #expect(await call("read_data", [:]).contains("夜宵"))
            #expect(await call("change_data", ["clear": true]).hasPrefix("改好了"))
            for _ in 0..<10 where !a.units("记账").isEmpty { await home.syncOnce(); try await a.pass() }
            for _ in 0..<2 { try await a.pass(); await home.syncOnce() }
            #expect(a.units("记账").isEmpty && here().isEmpty && home.stash.state(now.root)["items"] == "[]")
        }
    }

    private struct Dice {
        var s: UInt64
        init(_ seed: UInt64) { s = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
        mutating func below(_ n: Int) -> Int { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Int(s % UInt64(max(n, 1))) }
    }
}
