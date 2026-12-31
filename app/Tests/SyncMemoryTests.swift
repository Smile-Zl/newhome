import Foundation
import Testing
@testable import Newhome

/// 记忆在几台设备间对上（SyncUnits、SyncMemory）：规矩本身，和几台假设备连着一个假 iCloud 随机折腾。跟 App 接起来的那条在 SyncTests.Live 里
struct SyncMemoryTests {
    static func tmp() -> URL { .temporaryDirectory.appending(path: "syncmem-" + UUID().uuidString) }
    private static func f(_ t: String, _ k: Memo.Kind = .fact) -> Memo.Facts { .init(text: t, subject: .user, kind: k, mode: .real, proof: .selfSaid) }

    /// 一台设备：真的记忆库、真的账本、真的聊天文件，连着假的 iCloud。跟 Home 里那一趟一样走，只是没有界面
    final class Rig {
        let name: String, dir = SyncMemoryTests.tmp(), vault: Vault, desk: SyncDesk, wire: SyncFake
        var jots: [Jot] = [], lore: [Lore] = [], bin: [Sync.Kind: Set<UUID>] = [:], terms: [String: Companion.Memory] = [:], chosen: [String: Date] = [:]
        init(_ name: String, _ wire: SyncFake, from other: URL? = nil) throws {
            (self.name, self.wire) = (name, wire)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if let other { try FileManager.default.copyItem(at: other, to: dir.appending(path: "vault")) }
            vault = try Vault(at: dir.appending(path: "vault"), protect: false)
            desk = SyncDesk(book: try SyncBook(dir.appending(path: "sync/memory.sqlite")), shelf: Shelf(dir.appending(path: "chats")), wire: wire)
        }
        deinit { try? FileManager.default.removeItem(at: dir) }

        func talk(_ chat: UUID, _ lines: [Page.Line]) throws { try desk.shelf.save(Page(id: chat, lines: lines, owner: "claude"), [Entry(id: chat, title: "", date: .now, who: "claude")]) }

        /// stop：做到第几步被关掉
        func pass(stop: Int = .max) async throws {
            var step = 0
            func at() throws { step += 1; if step == stop { throw Sync.Snag.broken } }
            let book = desk.book
            if try await book.meta("primed") == nil { try await desk.pullUnits(); try await book.set("primed", "1") }
            try at()
            try await desk.noteMemos(vault)
            try at()
            let j = try await book.note(.jot, jots, gone: bin[.jot] ?? []) { $0.at }, l = try await book.note(.lore, lore, gone: bin[.lore] ?? []) { $0.at }
            bin = [:]
            for i in jots.indices { jots[i].id = j[jots[i].id] ?? jots[i].id }
            for i in lore.indices { lore[i].id = l[lore[i].id] ?? lore[i].id }
            var sights: [SyncBook.Sight] = []
            for (ai, m) in terms { let t = Sync.Terms(ai: ai, memory: m); sights.append(.init(kind: .terms, id: t.id, body: Sync.write(t), at: chosen[ai])) }
            try await book.note(sights)
            try at()
            try await desk.pullUnits()
            try at()
            let loose = try await book.looseUnits()
            for n in loose where n.op.kind == .memo {
                let id = n.op.id.uuidString.lowercased()
                if n.op.dead {
                    if let m = try await vault.memo(id), m.status != .forgotten { try await vault.forget(id, expect: m.rev, purge: true, by: "sync") }
                    try at()
                    try await book.laid(.memo, n.op.id, tag: n.op.tag, face: nil)
                    continue
                }
                guard let far = Sync.slip(n.op.body) else { Issue.record("读不懂"); continue }
                let seen = Sync.slip(n.face), look = await desk.spots(far.cites, .init())
                let r = try await vault.graft(id, far, held: seen?.place, spots: look.found)
                try at()
                if r.fate != .gone { try await book.laid(.memo, n.op.id, tag: n.op.tag, face: r.now.map { Sync.write($0) }, lack: max(0, far.cites.count - (r.now?.cites.count ?? 0))) }
            }
            for n in loose where n.op.kind == .terms {
                let t = try JSONDecoder().decode(Sync.Terms.self, from: Data(n.op.body.utf8))
                terms[t.ai] = t.memory
                try await book.laid(.terms, n.op.id, tag: n.op.tag, face: Sync.write(t))
            }
            for (n, face) in Sync.fold(.jot, loose, &jots) { try await book.laid(.jot, n.op.id, tag: n.op.tag, face: face) }
            try at()
            for (n, face) in Sync.fold(.lore, loose, &lore) { try await book.laid(.lore, n.op.id, tag: n.op.tag, face: face) }
            try at()
            try await desk.push { true }
        }
        func settle() async throws { for _ in 0..<80 { do { try await pass(); return } catch let s as Sync.Snag where s == .offline {} }; Issue.record("一直没连上") }

        /// 现在记着的，每条的每一版（归属改过的时刻、各台自己找到的原话不比）
        func all() async throws -> [String: Sync.Slip] {
            let ids = try await vault.sketch().keys.sorted()
            return try await vault.slips(ids).mapValues { var s = $0; (s.moved, s.cites) = ("", []); return s }
        }
        func said(_ id: String) async throws -> [String] { try await vault.history(id).map(\.facts.text) }
    }

    private struct Dice {
        var s: UInt64
        init(_ seed: UInt64) { s = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
        mutating func below(_ n: Int) -> Int { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Int(s % UInt64(max(n, 1))) }
    }

    /// 合两份：先后、重复都没关系
    @Test func joinIsOrderless() {
        func rev(_ t: String, _ at: Double, _ n: Int) -> Sync.Slip.Rev {
            var v = Sync.Slip.Rev(action: "edit", status: "active", by: "user", at: at, text: t, subject: "user", kind: "fact", mode: "real", lasting: "unknown", proof: "user_edit", review: "accepted", proactive: true, pinned: false)
            v.tick = Sync.tick("x", n, v, after: 0)
            return v
        }
        let one = rev("原来", 10, 1)
        let a = Sync.Slip(made: 10, place: .init(ai: "claude", heard: []), moved: "2", warm: 30, times: 1, revs: [one, rev("甲", 20, 2)], cites: [.init(tick: one.tick, chat: "c", line: "l", size: 3, mark: "m")])
        let b = Sync.Slip(made: 10, place: .init(ai: "gpt", heard: ["gpt"]), moved: "1", warm: nil, times: 4, revs: [one, rev("乙", 15, 2), rev("丙", 40, 3)], cites: [])
        let ab = Sync.Slip.join(a, b)
        #expect(ab == Sync.Slip.join(b, a) && Sync.Slip.join(ab, a) == ab && Sync.Slip.join(b, ab) == ab)
        #expect(ab.revs.map(\.text) == ["原来", "乙", "甲", "丙"] && ab.place.ai == "gpt" && ab.times == 4 && ab.warm == 30 && ab.cites.count == 1)
        #expect(Sync.slip(Sync.write(ab)) == ab)
        var c = a
        (c.moved, c.place.ai) = ("3", "kimi")
        #expect(Sync.Slip.join(a, c).place.ai == "kimi" && Sync.Slip.join(c, a) == Sync.Slip.join(a, c), "同一版的，后改的赢")
    }

    /// 这台只是又说起一次，时间还更晚：那台刚改对的字不能被盖回去
    @Test func mentioningDoesNotUndoAnEdit() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire)
        let m = try await a.vault.add(Self.f("对花生过敏", .boundary), ai: "claude", project: nil, by: "ai")
        for r in [a, b, a] { try await r.settle() }
        let far = try #require(try await b.vault.memo(m.id))
        try await b.vault.change(m.id, expect: far.rev, .edit, Self.f("对虾过敏，花生没事", .boundary), by: "user")
        try await a.vault.again(m.id, at: .now.addingTimeInterval(500))
        for r in [b, a, b, a] { try await r.settle() }
        for r in [a, b] {
            let now = try #require(try await r.vault.memo(m.id))
            #expect(now.text == "对虾过敏，花生没事" && now.times == 1 && now.head.facts.proof == .edited)
            #expect(try await r.said(m.id) == ["对花生过敏", "对虾过敏，花生没事"])
            #expect(try await r.vault.all(nil).count == 1)
        }
    }

    /// 没联网时两台各改各的：晚的是现在的样子，早的那版还在来历里；第几版重新编过，还能接着改
    @Test func bothEditsAreKept() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire), t = Date.now
        let m = try await a.vault.add(Self.f("住杭州"), ai: "claude", project: "搬家", by: "ai", at: t.addingTimeInterval(-900))
        for r in [a, b] { try await r.settle() }
        try await a.vault.renew(m.id, expect: 1, .update, Self.f("住上海"), by: "ai", me: "claude", room: nil, heard: [], at: t.addingTimeInterval(-300))
        try await b.vault.renew(m.id, expect: 1, .update, Self.f("住苏州"), by: "ai", me: "claude", room: nil, heard: [], at: t.addingTimeInterval(-600))
        try await b.vault.renew(m.id, expect: 2, .update, Self.f("住苏州园区"), by: "ai", me: "claude", room: nil, heard: [], at: t.addingTimeInterval(-500))
        for r in [a, b, a, b] { try await r.settle() }
        for r in [a, b] {
            let now = try #require(try await r.vault.memo(m.id))
            #expect(now.text == "住上海" && now.rev == 4 && now.project == "搬家")
            #expect(try await r.said(m.id) == ["住杭州", "住苏州", "住苏州园区", "住上海"])
        }
        try await b.vault.change(m.id, expect: 4, .edit, Self.f("住南京"), by: "user")
        for r in [b, a] { try await r.settle() }
        #expect(try await a.vault.memo(m.id)?.text == "住南京")
        #expect(try await a.vault.search("南京", scopes: a.vault.scopes()).map(\.id) == [m.id])
    }

    /// 两台从同一份备份来：合起来还是那么多，一版也不多；之后各改过的都在
    @Test func sameBackupIsNotDoubled() async throws {
        let wire = SyncFake(), first = SyncMemoryTests.tmp()
        defer { try? FileManager.default.removeItem(at: first) }
        do {
            let v = try Vault(at: first.appending(path: "vault"), protect: false)
            for i in 0..<20 {
                let m = try await v.add(Self.f("第\(i)件事"), ai: "claude", project: i % 3 == 0 ? "学日语" : nil, by: "ai", at: Date(timeIntervalSince1970: 1_000 + Double(i)))
                if i % 2 == 0 { try await v.change(m.id, expect: 1, .edit, Self.f("第\(i)件事，改过"), by: "user") }
                if i == 7 { try await v.forget(m.id, expect: 1, purge: false, by: "ai") }
            }
        }
        let a = try Rig("甲", wire, from: first.appending(path: "vault")), b = try Rig("乙", wire, from: first.appending(path: "vault"))
        let one = try #require(try await b.vault.all(nil).first { $0.text == "第1件事" })
        try await b.vault.change(one.id, expect: 1, .edit, Self.f("第1件事，在乙上改过"), by: "user")
        for r in [a, b, a, b] { try await r.settle() }
        let (x, y, ops) = (try await a.all(), try await b.all(), await wire.ops)
        #expect(x == y && x.count == 19 && x[one.id]?.revs.last?.text == "第1件事，在乙上改过")
        #expect(x.values.allSatisfy { $0.revs.count <= 2 } && ops.count == 20)
        #expect(!ops.values.contains { $0.body.contains("第7件事") }, "忘掉的字不上 iCloud")
    }

    /// 原话：那台上这句的前半截已经盖住了，位置对不上，也要盖对那几个字
    @Test func quotesFindTheirWords() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire), chat = UUID()
        let words = "我妈住院了，另外我怕黑，记一下", line = Page.Line(id: UUID(), mine: true, text: words)
        var far = line
        far.text = "…，另外我怕黑，记一下"
        try a.talk(chat, [line])
        try b.talk(chat, [far])
        let part = "我怕黑", from = Array(words[..<words.range(of: part)!.lowerBound].utf8).count
        let q = Quote(source: "chat", chat: chat.uuidString, message: line.id.uuidString, start: from, end: from + part.utf8.count)
        let m = try await a.vault.add(Self.f("怕黑"), ai: "claude", project: nil, quotes: [q], by: "ai")
        for r in [a, b, a] { try await r.settle() }
        var ops = await wire.ops
        #expect(ops.count == 1 && !ops.values.contains { $0.body.contains("我怕黑") }, "原话本身不传，只传长度和指纹")
        // 在乙上忘掉
        try await b.vault.forget(m.id, expect: 1, purge: true, by: "user")
        #expect(Vault.cover(far.text, try await b.vault.chatMasks()[line.id.uuidString] ?? []) == "…，另外…，记一下")
        for r in [b, a] { try await r.settle() }
        #expect(Vault.cover(words, try await a.vault.chatMasks()[line.id.uuidString] ?? []) == "我妈住院了，另外…，记一下")
        #expect(try await a.vault.count() == 0)
        ops = await wire.ops
        #expect(ops.count == 1 && ops.values.first?.body == "" && ops.values.first?.dead == true)
    }

    /// 「不算了」也跟过去：那台以前的原话一样盖住；后来又重新说定的那一版，原话不盖
    @Test func revokingTravels() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire), chat = UUID()
        let lines = ["我喜欢吃辣", "还是喜欢吃辣"].map { Page.Line(id: UUID(), mine: true, text: $0) }
        for r in [a, b] { try r.talk(chat, lines) }
        func q(_ i: Int) -> [Quote] { [Quote(source: "chat", chat: chat.uuidString, message: lines[i].id.uuidString, start: 0, end: lines[i].text.utf8.count)] }
        let m = try await a.vault.add(Self.f("爱吃辣"), ai: "claude", project: nil, quotes: q(0), by: "ai")
        for r in [a, b] { try await r.settle() }
        try await a.vault.change(m.id, expect: 1, .revoke, by: "ai")
        for r in [a, b] { try await r.settle() }
        #expect(try await b.vault.memo(m.id)?.status == .revoked)
        #expect(try await b.vault.chatMasks().keys.sorted() == [lines[0].id.uuidString])
        try await b.vault.change(m.id, expect: 2, .correct, Self.f("还是爱吃辣"), quotes: q(1), by: "ai")
        for r in [b, a, b] { try await r.settle() }
        for r in [a, b] {
            #expect(try await r.vault.memo(m.id)?.status == .active)
            #expect(try await r.vault.chatMasks().keys.sorted() == [lines[0].id.uuidString])
        }
    }

    /// 早就忘掉、删掉的，从旧备份里又冒出来的那台：头一回先收，不会又传回去
    @Test func oldBackupDoesNotRevive() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), old = SyncMemoryTests.tmp()
        defer { try? FileManager.default.removeItem(at: old) }
        let m = try await a.vault.add(Self.f("养了一只猫"), ai: "claude", project: nil, by: "ai")
        a.jots = [Jot(ai: "claude", title: "约定", text: "周五看电影"), Jot(ai: "claude", title: "在读", text: "三体")]
        a.lore = [Lore(title: "菜单", keys: ["吃饭"], text: "周一鱼")]
        try await a.settle()
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try await a.vault.backup(to: old.appending(path: "vault.sqlite"))
        let was = (a.jots, a.lore)
        try await a.vault.forget(m.id, expect: 1, purge: true, by: "user")
        a.bin = [.jot: [a.jots[0].id], .lore: [a.lore[0].id]]
        a.jots.removeFirst()
        a.lore = []
        try await a.settle()
        let b = try Rig("乙", wire, from: old)
        (b.jots, b.lore) = was
        for r in [b, a, b] { try await r.settle() }
        for r in [a, b] {
            #expect(try await r.vault.count() == 0)
            #expect(r.jots.map(\.title) == ["在读"] && r.lore.isEmpty)
        }
        let ops = await wire.ops
        #expect(ops.values.filter { !$0.dead }.count == 1)
    }

    /// 清单读空了、没人点过删除：不当成删了，从账上写回来。正改着的那页在别处删了：改好的换个编号留着
    @Test func pagesOnlyGoWhenDeleted() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire)
        a.jots = [Jot(ai: "claude", title: "约定", text: "一"), Jot(ai: "claude", title: "在读", text: "二")]
        a.lore = [Lore(title: "菜单", keys: ["吃饭"], text: "周一鱼")]
        for r in [a, b] { try await r.settle() }
        #expect(Set(b.jots.map(\.title)) == ["约定", "在读"] && b.lore == a.lore)
        (b.jots, b.lore) = ([], [])
        for r in [b, b, a] { try await r.settle() }
        #expect(Set(b.jots.map(\.title)) == ["约定", "在读"] && b.lore == a.lore && a.jots.count == 2)
        let id = a.jots[0].id
        a.bin = [.jot: [id]]
        a.jots.removeFirst()
        try await a.settle()
        let i = try #require(b.jots.firstIndex { $0.id == id })
        b.jots[i].text = "一，又补了半句"
        for r in [b, a, b, a] { try await r.settle() }
        for r in [a, b] { #expect(Set(r.jots.map(\.text)) == ["一，又补了半句", "二"] && !r.jots.contains { $0.id == id }) }
        // 改好的先传上去了，那台还没看见、把它删了：两台都留着改好的那份，只有一份
        let k = try #require(b.jots.firstIndex { $0.text == "二" }), two = b.jots[k].id
        (b.jots[k].text, b.jots[k].at) = ("二，改过", .now)
        try await b.settle()
        a.bin = [.jot: [two]]
        a.jots.removeAll { $0.id == two }
        for r in [a, b, a, b] { try await r.settle() }
        for r in [a, b] { #expect(r.jots.map(\.text).sorted() == ["一，又补了半句", "二，改过"].sorted() && !r.jots.contains { $0.id == two }) }
        // 删的时候已经看见改好的了：就是删了
        let late = try #require(a.jots.first { $0.text == "二，改过" }).id
        b.bin = [.jot: [late]]
        b.jots.removeAll { $0.id == late }
        for r in [b, a, b] { try await r.settle() }
        for r in [a, b] { #expect(r.jots.map(\.text) == ["一，又补了半句"]) }
        // 收到了改好的、还没放进清单就被关掉，这时删的是眼前的旧样子：改好的留着
        (a.jots[0].text, a.jots[0].at) = ("改了第三回", .now.addingTimeInterval(5))
        try await a.settle()
        do { try await b.pass(stop: 4) } catch is Sync.Snag {}      // 刚收进账里就停
        #expect(b.jots.map(\.text) == ["一，又补了半句"])
        b.bin = [.jot: [b.jots[0].id]]
        b.jots = []
        for r in [b, a, b, a] { try await r.settle() }
        for r in [a, b] { #expect(r.jots.map(\.text) == ["改了第三回"]) }
        // 三台里两台各留了一份、第三台把它删了：不会换个编号又回来
        let e = try Rig("戊", wire)
        try await e.settle()
        (a.jots[0].text, a.jots[0].at) = ("改了第四回", .now.addingTimeInterval(10))
        try await a.settle()
        e.bin = [.jot: [e.jots[0].id]]
        e.jots = []
        for r in [e, b, a, e] { try await r.settle() }
        #expect(e.jots.map(\.text) == ["改了第四回"])
        e.bin = [.jot: [try #require(e.jots.first).id]]
        e.jots = []
        for r in [e, a, b, e, a, b] { try await r.settle() }
        for r in [a, b, e] { #expect(r.jots.isEmpty) }
        // 知识库没记时间：两台从同一份来、各改过的，两份都留着
        let c = try Rig("丙", SyncFake()), d = try Rig("丁", c.wire)
        (c.lore, d.lore) = (a.lore, a.lore)
        c.lore[0].text = "周一虾"
        d.lore[0].text = "周一鸡"
        for r in [c, d, c, d] { try await r.settle() }
        for r in [c, d] { #expect(Set(r.lore.map(\.text)) == ["周一虾", "周一鸡"] && r.lore.filter(\.on).count == 1) }      // 多留的那份先停用着：可能是旧的
    }

    /// 这台私下改了说法，那台上原来的说法被群里都听见了：新说法不能配上那份名单给群里别家看
    @Test func privateEditsStayPrivate() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire)
        let m = try await a.vault.add(Self.f("在找工作"), ai: "claude", project: nil, by: "ai")
        for r in [a, b] { try await r.settle() }
        try await b.vault.hear(m.id, room: "群", ["claude", "gpt"])
        try await a.vault.change(m.id, expect: 1, .edit, Self.f("在找工作，因为被裁了"), by: "user")
        for r in [a, b, a, b] { try await r.settle() }
        for r in [a, b] {
            let now = try #require(try await r.vault.memo(m.id))
            #expect(now.text == "在找工作，因为被裁了" && now.room == nil && now.heard.isEmpty)
        }
        // 说法没变，只是在群里又说起：名单照样跟过去
        try await b.vault.hear(m.id, room: "群", ["claude", "gpt"])
        for r in [b, a] { try await r.settle() }
        #expect(try await a.vault.memo(m.id)?.heard.sorted() == ["claude", "gpt"])
    }

    /// 没联网时改的，连上才看见：照改的那一刻算，不照看见的那一刻。早改的那台晚上线，盖不掉后改的
    @Test func lateArrivalsKeepTheirTime() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire), t = Date.now
        a.jots = [Jot(ai: "claude", title: "在读", text: "三体", at: t.addingTimeInterval(-900))]
        (a.terms, a.chosen) = (["claude": .split], ["claude": t.addingTimeInterval(-900)])
        for r in [a, b] { try await r.settle() }
        (a.jots[0].text, a.jots[0].at) = ("三体二", t.addingTimeInterval(-600))
        (a.terms, a.chosen) = (["claude": .shared], ["claude": t.addingTimeInterval(-600)])
        (b.jots[0].text, b.jots[0].at) = ("三体三", t.addingTimeInterval(-300))
        (b.terms, b.chosen) = (["claude": .own], ["claude": t.addingTimeInterval(-300)])
        for r in [b, a, b] { try await r.settle() }
        for r in [a, b] { #expect(r.jots.map(\.text) == ["三体三"] && r.terms == ["claude": .own]) }
    }

    /// 对话比记忆晚到：到了以后把原话对上，在这台上忘掉才盖得住
    @Test func lateTalksGetTheirQuotes() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire), chat = UUID(), line = Page.Line(id: UUID(), mine: true, text: "我怕黑，怕黑")
        try a.talk(chat, [line])
        let m = try await a.vault.add(Self.f("怕黑"), ai: "claude", project: nil, quotes: [Quote(source: "chat", chat: chat.uuidString, message: line.id.uuidString, start: 3, end: 9)], by: "ai")
        for r in [a, b] { try await r.settle() }
        #expect(try await b.vault.cites(m.id).isEmpty)
        try b.talk(chat, [line])
        try await b.desk.book.relook([chat.uuidString])
        try await b.settle()
        #expect(try await b.vault.cites(m.id).count == 2, "一句里说了两遍的，两处都算")
        let ops = await wire.ops.keys.sorted()
        for r in [a, b] { try await r.settle() }
        let now = await wire.ops.keys.sorted()
        #expect(now == ops, "只是找到了原话，不用再传")
        try await b.vault.forget(m.id, expect: 1, purge: true, by: "user")
        #expect(Vault.cover(line.text, try await b.vault.chatMasks()[line.id.uuidString] ?? []) == "我…，…")
    }

    /// 记忆跟别家分不分：跟着一起走，后选的算；说不准哪台新的，挑严的
    @Test func sharingTermsTravel() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire)
        (a.terms, b.terms) = (["claude": .shared, "gpt": .split], ["claude": .own, "gpt": .shared])
        a.chosen = ["claude": Date(timeIntervalSince1970: 100)]
        b.chosen = ["claude": Date(timeIntervalSince1970: 200)]
        for r in [a, b, a] { try await r.settle() }
        for r in [a, b] { #expect(r.terms == ["claude": .own, "gpt": .split]) }
        a.terms["claude"] = .split
        for r in [a, b] { try await r.settle() }
        #expect(b.terms["claude"] == .split)
    }

    /// 收到的先后不一样，手记最后还是同一份：字一样、时间不一样的那两条，时间晚的算数
    @Test func pagesDoNotDependOnOrder() async throws {
        let id = UUID(), dir = SyncMemoryTests.tmp()
        defer { try? FileManager.default.removeItem(at: dir) }
        func op(_ body: String, _ stamp: String, _ tag: String) -> Sync.Op { Sync.Op(kind: .jot, chat: id, id: id, tag: tag, stamp: stamp, born: tag, body: body) }
        let all = [op("甲", "30", "30"), op("甲", "10", "40"), op("乙", "20", "20")]
        for (i, order) in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]].enumerated() {
            let book = try SyncBook(dir.appending(path: "\(i).sqlite"))
            for k in order { try await book.takeUnits([all[k]], token: nil) }
            #expect(try await book.units(.jot).map(\.op.body) == ["甲"], "\(order)")
        }
    }

    /// 随机折腾：记、改、又说起、不算了、忘掉、换地方、手记和知识库增删改、断网、做到一半被关、记号过期。
    /// 最后都连上：几台一样；没忘掉的每一版都在；忘掉、删掉的不回来，也不留在 iCloud 上；没有新东西时谁也不再传
    @Test(arguments: 0..<20) func shaken(_ seed: Int) async throws {
        var g = Dice(UInt64(seed) + 11), n = 0
        let wire = SyncFake(seed: UInt64(seed) + 5), rigs = try (0..<(2 + seed % 2)).map { try Rig("甲乙丙".map(String.init)[$0], wire) }, t0 = Date.now.timeIntervalSince1970 - 90_000
        var said: [String: Set<String>] = [:], dead = Set<String>(), pages: [UUID: Set<String>] = [:], torn = Set<UUID>()
        func word() -> String { n += 1; return "〔\(n)〕" }
        for _ in 0..<(30 + seed * 2) {
            let r = rigs[g.below(rigs.count)], here = try await r.vault.all(nil), when = Date(timeIntervalSince1970: t0 + Double(n * 60 + g.below(300)))
            let m = here.isEmpty ? nil : here[g.below(here.count)]
            switch g.below(20) {
            case 0...3:
                let w = word(), room = g.below(3) == 0 ? "群" : nil
                said[try await r.vault.add(Self.f(w), ai: "claude", project: nil, by: "ai", at: when, room: room, heard: room == nil ? [] : ["claude", "gpt"]).id] = [w]
            case 4...6:
                guard let m else { continue }
                let w = word()
                said[m.id]?.insert(w)
                if g.below(2) == 0 { try await r.vault.change(m.id, expect: m.rev, .edit, Self.f(w), by: "user") } else {
                    let x = try await r.vault.renew(m.id, expect: m.rev, .update, Self.f(w), by: "ai", me: "claude", room: m.room, heard: g.below(2) == 0 ? ["claude"] : ["claude", "gpt"], at: when)
                    if x.id != m.id { said[m.id]?.remove(w); said[x.id] = [w] }      // 有人当时没听见：分成两条
                }
            case 7: if let m { try await r.vault.again(m.id, at: when) }
            case 8: if let m, m.status == .active { try await r.vault.change(m.id, expect: m.rev, .revoke, by: "ai") }
            case 9: if let m { try await r.vault.forget(m.id, expect: m.rev, purge: g.below(2) == 0, by: "user"); dead.insert(m.id) }
            case 10: let j = Jot(ai: "claude", title: word(), text: "", at: when); r.jots.append(j); pages[j.id] = [j.title]
            case 11: if !r.jots.isEmpty { let i = g.below(r.jots.count), w = word(); (r.jots[i].title, r.jots[i].at) = (w, when); pages[r.jots[i].id, default: []].insert(w) }
            case 12: if !r.jots.isEmpty { let j = r.jots.remove(at: g.below(r.jots.count)); r.bin[.jot, default: []].insert(j.id); torn.insert(j.id) }
            case 13: let l = Lore(title: word(), keys: ["k"], text: ""); r.lore.append(l); pages[l.id] = [l.title]
            case 14: if !r.lore.isEmpty { let l = r.lore.remove(at: g.below(r.lore.count)); r.bin[.lore, default: []].insert(l.id); torn.insert(l.id) }
            case 17: let ai = ["claude", "gpt"][g.below(2)]; (r.terms[ai], r.chosen[ai]) = ([.own, .split, .shared][g.below(3)], when)
            case 15: await wire.set(flaky: [0, 0.1, 0.4][g.below(3)], chunk: [3, 7, 400][g.below(3)])
            case 16 where g.below(3) == 0: await wire.expire()
            default: do { try await r.pass(stop: g.below(3) == 0 ? 1 + g.below(8) : .max) } catch is Sync.Snag {}
            }
        }
        await wire.set(flaky: 0.05, chunk: 5)
        for _ in 0..<5 { for r in rigs { try await r.settle() } }
        await wire.set(flaky: 0)
        for _ in 0..<2 { for r in rigs { try await r.settle() } }

        let first = rigs[0], all = try await first.all()
        for r in rigs.dropFirst() {
            #expect(try await r.all() == all, "\(seed)：几台的记忆不一样")
            #expect(Set(r.jots.map(Sync.write)) == Set(first.jots.map(Sync.write)) && Set(r.lore.map(Sync.write)) == Set(first.lore.map(Sync.write)), "\(seed)：几台的手记、知识库不一样")
            #expect(r.terms == first.terms, "\(seed)：分不分记忆不一样")
        }
        #expect(Set(all.keys) == Set(said.keys).subtracting(dead), "\(seed)：多了或少了")
        for (id, s) in all { #expect(Set(s.revs.map(\.text)).isSuperset(of: said[id] ?? []), "\(seed)：丢了一版 \(said[id] ?? [])"); #expect(try await first.vault.memo(id)?.rev == s.revs.count) }
        #expect(Set((first.jots.map(\.id) + first.lore.map(\.id))).isDisjoint(with: torn), "\(seed)：删掉的回来了")
        let kept = Set(first.jots.map(\.title) + first.lore.map(\.title))
        for (id, w) in pages where !torn.contains(id) { #expect(!kept.isDisjoint(with: w), "\(seed)：丢了一页 \(w)") }
        // iCloud 上：每样只剩一条，忘掉的字一个也没有
        let ops = await wire.ops, gone = dead.flatMap { said[$0] ?? [] }
        #expect(Set(ops.values.map { $0.kind.rawValue + $0.id.uuidString }).count == ops.count, "\(seed)：旧的没清干净")
        #expect(!ops.values.contains { o in gone.contains { o.body.contains($0) } }, "\(seed)：忘掉的还在 iCloud 上")
        // 再走几趟：没有新东西就不再传
        for r in rigs + rigs { try await r.settle() }
        var now = await wire.ops.keys.sorted()
        #expect(now == ops.keys.sorted(), "\(seed)：来回传停不下来")
        let late = try Rig("丁", wire)
        for _ in 0..<2 { try await late.settle() }
        #expect(try await late.all() == all, "\(seed)：新设备不一样")
        #expect(Set(late.jots.map(Sync.write)) == Set(first.jots.map(Sync.write)), "\(seed)：新设备的手记不一样")
        now = await wire.ops.keys.sorted()
        #expect(now == ops.keys.sorted(), "\(seed)：新设备只收，不该多传")
    }
}
