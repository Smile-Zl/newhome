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
        var faces: [String: String] = [:], faced: [String: Date] = [:]      // 「编号|哪一样」
        var hold: Hold { Hold(home: dir.appending(path: "chats/carried")) }
        var apps: [String: [String: String]] = [:], roots: [String: Int] = [:], wrote: [String: Date] = [:], open = Set<String>()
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
            try await desk.notePapers(hold, try #require(hold.sure), gone: bin[.paper] ?? [])
            bin = [:]
            for i in jots.indices { jots[i].id = j[jots[i].id] ?? jots[i].id }
            for i in lore.indices { lore[i].id = l[lore[i].id] ?? lore[i].id }
            var sights: [SyncBook.Sight] = []
            for (ai, m) in terms { let t = Sync.Terms(ai: ai, memory: m); sights.append(.init(kind: .terms, id: t.id, body: Sync.write(t), at: chosen[ai])) }
            for (key, v) in faces { let f = Self.face(key, v); sights.append(.init(kind: .face, id: f.id, body: Sync.write(f), at: faced[key])) }
            try await book.note(sights)
            for (app, s) in apps { if let u = Sync.split(app, s) { try await book.note(app, root: roots[app] ?? 1, u.units, there: u.there, wrote: wrote[app] ?? .now) } }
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
            for n in loose where n.op.kind == .face {
                let f = try #require(Sync.face(n.op.body)), key = f.ai + "|" + f.k.rawValue
                (faces[key], faced[key]) = (f.v, Date(timeIntervalSince1970: Double(Sync.ms(n.op.stamp)) / 1000))
                try await book.laid(.face, n.op.id, tag: n.op.tag, face: n.op.body)
            }
            for (n, face) in Sync.fold(.jot, loose, &jots) { try await book.laid(.jot, n.op.id, tag: n.op.tag, face: face) }
            try at()
            for (n, face) in Sync.fold(.lore, loose, &lore) { try await book.laid(.lore, n.op.id, tag: n.op.tag, face: face) }
            try at()
            for app in try await book.loosePiles() where !open.contains(app) {
                let s = apps[app] ?? [:], now = try #require(Sync.split(app, s)), tags = try await book.pile(app).mapValues(\.op.tag)
                if apps[app] == nil { try await book.set("root." + app, String(roots[app] ?? 1)) }
                guard let want = try await book.want(app, now: now.units) else { continue }
                let next = Sync.build(app, want, over: s), then = try #require(Sync.split(app, next))
                try at()
                if then.units != now.units { apps[app] = next }
                try at()
                try await book.laid(app, tags: tags, now: then.units)
            }
            _ = try await desk.placePapers(hold) { [] }
            try await desk.push { true }
            try await book.retry()
            if try await desk.ferryFiles(by: 2, { true }) > 0 { _ = try await desk.placePapers(hold) { [] } }
        }
        /// 收一个文件进「资料」
        func file(_ name: String, _ text: String) throws -> Carried {
            let u = dir.appending(path: "in/" + name)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: u)
            return try hold.take(u, from: "自己放的")
        }
        func files() -> [String: String] { Dictionary(hold.all().map { ($0.name, hold.read($0) ?? "") }, uniquingKeysWith: { a, _ in a }) }
        static func face(_ key: String, _ v: String) -> Sync.Face { let p = key.split(separator: "|", omittingEmptySubsequences: false); return .init(ai: String(p[0]), k: .init(rawValue: String(p[1]))!, v: v) }
        func set(_ key: String, _ v: String, at: Date = .now) { (faces[key], faced[key]) = (v, at) }
        /// 应用里的一摞，读成好比的样子
        func units(_ app: String) -> [String: String] { apps[app].flatMap { Sync.split(app, $0)?.units } ?? [:] }
        func write(_ app: String, _ json: String, at: Date = .now) { let k = ["记账": "items", "倒数日": "days", "习惯打卡": "habits", "番茄钟": "lens"][app]!; apps[app, default: [:]][k] = json; wrote[app] = at }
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

    /// 「资料」：几台都有；同名不同样的排个号、聊天里的卡片各认各的；转好的字跟着走；没下全的重取；删了几台都没了，iCloud 上也不留
    @Test func filesTravel() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire)
        let one = try a.file("报价.txt", "甲的报价"), two = try b.file("报价.txt", "乙的报价"), tape = try a.file("会.m4a", "\u{0}\u{1}")
        a.hold.keepText(tape, "（录音里说的话）\n周三交")
        for r in [a, b, a] { try await r.pass() }
        #expect(a.files() == ["报价.txt": "甲的报价", "报价 2.txt": "乙的报价", "会.m4a": "（录音里说的话）\n周三交"], "\(a.files())")
        #expect(b.files() == ["报价.txt": "乙的报价", "报价 2.txt": "甲的报价", "会.m4a": "（录音里说的话）\n周三交"], "\(b.files())")
        let all = b.hold.all()
        #expect(Home.paper("报价.txt", id: one.id, far: true, in: all)?.name == "报价 2.txt" && Home.paper("报价.txt", id: nil, far: true, in: all)?.id == one.id && Home.paper("报价.txt", id: two.id, far: false, in: all)?.id == two.id)
        #expect(Home.paper("报价.txt", id: nil, far: false, in: all)?.id == two.id && Home.paper("报价.txt", id: UUID().uuidString, far: true, in: all) == nil && Home.paper("别的.txt", id: nil, far: true, in: all) == nil, "没过来的不拿同名的顶")
        let was = await wire.names
        for r in [a, b, a, b] { try await r.pass() }
        #expect(await wire.names == was, "没变就不再传")
        // 在那台上转好了字、这台还没有
        b.hold.keepText(try #require(b.hold.find("会.m4a")), "（录音里说的话）\n改到周四")
        for r in [b, a, b] { try await r.pass() }
        #expect(a.files()["会.m4a"] == "（录音里说的话）\n改到周四" && a.hold.all().count == 3)
        // 刚打开同步的第三台：上回只取到一半
        let c = try Rig("丙", wire), key = try #require(UUID(uuidString: one.id))
        try FileManager.default.createDirectory(at: c.hold.spot(key).deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("甲".utf8).write(to: c.hold.spot(key))
        for _ in 0..<3 { try await c.pass() }
        #expect(c.files().count == 3 && Set(c.files().values) == Set(a.files().values), "\(c.files())")
        // 目录还在、原件缺了一截的：不往外传，取一份完整的回来
        try Data("甲".utf8).write(to: b.hold.spot(key))
        for _ in 0..<2 { try await b.pass() }
        #expect(b.hold.size(key) == one.size && b.hold.all().count == 3)
        // 从同一份备份来的两台，一台早就转好了字：有字的赢
        let p = Sync.Paper(id: UUID(), name: "课.m4a", about: "课.m4a", from: "", size: 2, at: .now)
        var q = p
        q.words = "第一讲"
        func op(_ x: Sync.Paper, _ dev: String) -> Sync.Op { .init(kind: .paper, chat: x.id, id: x.id, tag: "0001-00000-" + dev, stamp: "0001-00000-" + dev, born: "0001-00000-" + dev, body: Sync.write(x)) }
        #expect(Sync.beats(op(q, "aaaaaaaa"), op(p, "bbbbbbbb")) && !Sync.beats(op(p, "bbbbbbbb"), op(q, "aaaaaaaa")))
        // 删
        a.bin[.paper] = [key]
        try a.hold.drop(one, told: true)
        try FileManager.default.createDirectory(at: a.hold.spot(key).deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("甲的报价".utf8).write(to: a.hold.spot(key))      // 删的时候正好取来一份
        for r in [a, b, c, a] { try await r.pass() }
        #expect(a.hold.size(key) == nil)
        for r in [a, b, c] { #expect(r.hold.all().count == 2 && !r.files().values.contains("甲的报价"), "\(r.name)：\(r.files())") }
        let left = await wire.fileNames, ops = await wire.ops
        #expect(left.count == 2 && !left.contains(Sync.blob(.paper, key)) && !ops.values.contains { $0.body.contains(one.id.uppercased()) })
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

    /// 名字、头像、Prompt：后改的算。两台各写了一份 Prompt 的，另一份进知识库、停用着，几台都只有一条；接着往下改的不算两份
    @Test func promptsAreNotLost() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire), c = try Rig("丙", wire), t = Date.now, p = "claude|prompt"
        func at(_ m: Double) -> Date { t.addingTimeInterval(m * 60 - 3600) }
        a.set("claude|name", "小满", at: at(1))
        a.set(p, "说话短一点", at: at(1))
        for r in [a, b, c, a] { try await r.settle() }
        for r in [a, b, c] { #expect(r.faces == ["claude|name": "小满", p: "说话短一点"] && r.lore.isEmpty) }
        // 照着改、再接着改：不算两份，哪怕中间那份别的设备没见过
        b.set(p, "说话短一点，别用感叹号", at: at(2)); try await b.settle()
        b.set(p, "说话短一点，别用感叹号。叫我小树", at: at(3)); try await b.settle()
        for r in [a, c, b] { try await r.settle(); #expect(r.faces[p] == "说话短一点，别用感叹号。叫我小树" && r.lore.isEmpty) }
        // 没联网时各写各的，其中一台接着写了好几回
        a.set(p, "甲写的", at: at(10))
        for i in 0..<4 { b.set(p, "乙写的\(i)", at: at(8 + Double(i) * 2)); try await b.desk.book.note([.init(kind: .face, id: Rig.face(p, "").id, body: Sync.write(Rig.face(p, b.faces[p]!)), at: b.faced[p])]) }
        a.set("claude|name", "阿满", at: at(9)); b.set("claude|name", "满满", at: at(11))
        for r in [a, b, c, a, b, c, a] { try await r.settle() }
        for r in [a, b, c] {
            #expect(r.faces == ["claude|name": "满满", p: "乙写的3"], "\(r.name)：\(r.faces)")
            #expect(r.lore.map(\.text) == ["甲写的"] && r.lore.allSatisfy { !$0.on }, "\(r.name)：\(r.lore.map(\.text))")
            #expect(r.lore == a.lore)
        }
        // 对方把那份副本删了：再改也不会又冒出来
        c.bin[.lore] = Set(c.lore.map(\.id)); c.lore = []
        for r in [c, a, b] { try await r.settle() }
        a.set(p, "最后一版", at: at(30))
        for r in [a, b, c, a] { try await r.settle() }
        for r in [a, b, c] { #expect(r.faces[p] == "最后一版" && r.lore.isEmpty, "\(r.name)：\(r.lore.map(\.text))") }
        let ops = await wire.ops
        #expect(ops.values.filter { $0.kind == .face }.count == 2, "旧的清掉了")
        for r in [a, b, c] { try await r.settle() }
        let now = await wire.ops
        #expect(now == ops, "没有新东西就不再传")
    }

    /// 开同步以前两台就各有一份：说不准谁新的、有一台后来改过的，都不丢；一样的不多留
    @Test func oldPromptsBothStay() async throws {
        for (x, y) in [(nil, nil), (Date(timeIntervalSince1970: 5000), nil), (nil, Date(timeIntervalSince1970: 5000)), (Date(timeIntervalSince1970: 5000), Date(timeIntervalSince1970: 9000))] as [(Date?, Date?)] {
            let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire)
            (a.faces, b.faces) = (["gpt|prompt": "甲", "kimi|prompt": "一样"], ["gpt|prompt": "乙", "kimi|prompt": "一样"])
            (a.faced["gpt|prompt"], b.faced["gpt|prompt"]) = (x, y)
            for r in [a, b, a, b] { try await r.settle() }
            #expect(a.faces == b.faces && a.lore == b.lore && a.lore.count == 1, "\(a.faces) \(b.faces) \(a.lore.map(\.text)) \(b.lore.map(\.text))")
            #expect(Set(a.lore.map(\.text) + [a.faces["gpt|prompt"] ?? ""]) == ["甲", "乙"])
            if x != nil || y != nil { #expect(a.faces["gpt|prompt"] == (y != nil ? "乙" : "甲"), "改过的算新的") }
        }
    }

    /// 三台：丙自己写的一份，甲、乙都没见过。不管什么先后收到，都留得下来；照着别人的接着改的，中间那份没收到也不多留
    @Test func strangersPromptIsKept() async throws {
        let dir = SyncMemoryTests.tmp(), id = Rig.face("gpt|prompt", "").id
        defer { try? FileManager.default.removeItem(at: dir) }
        func op(_ v: String, _ ms: Int64, _ who: String, _ known: String) -> Sync.Op { let t = Sync.Clock.pad(ms, 13) + "-00000-" + who; return Sync.Op(kind: .face, chat: id, id: id, tag: t, stamp: t, born: known, body: Sync.write(Rig.face("gpt|prompt", v))) }
        let old = op("最早", 0, "aaaaaaaa", "0000000000000-00000-aaaaaaaa")
        let b = op("乙写的", 30, "bbbbbbbb", old.stamp), a = op("乙写的，甲接着改", 40, "aaaaaaaa", Sync.known(b.born, b.stamp)), c = op("丙写的", 20, "cccccccc", "0000000000000-00000-cccccccc")
        for (i, order) in [[b, a, c], [c, b, a], [a, c, b], [b, c, a], [c, a, b], [a, b, c]].enumerated() {
            let book = try SyncBook(dir.appending(path: "\(i).sqlite"))
            for o in order { try await book.takeUnits([o], token: nil) }
            let now = try await book.units(.face).map(\.op.body), left = try await book.units(.lore).map(\.op.body)
            #expect(now == [a.body] && left.count == 1 && left[0].contains("丙写的"), "\(i)")
        }
        let book = try SyncBook(dir.appending(path: "z.sqlite"))
        for o in [old, a] { try await book.takeUnits([o], token: nil) }      // 跳过了乙那份
        #expect(try await book.units(.lore).isEmpty)
        #expect(Sync.known("3-0-a,1-0-b", "2-0-a", "5-0-b") == "3-0-a,5-0-b")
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

    /// 应用里的数据拆开再拼回去：意思不变，别的键不动；认不出的样子不碰
    @Test func appDataSplitsAndJoins() throws {
        let day = #"[{"t":1767200000000.125,"d":"2026-12-31","k":"out","c":"餐饮","f":3800,"n":"午饭"},{"t":1767100000000,"d":"2026-12-30","k":"in","c":"工资","a":12.5}]"#
        let a = try #require(Sync.split("记账", ["items": day, "x": "别的"]))
        #expect(a.there && a.units.count == 2 && Set(a.units.keys) == ["i/1767200000000.125", "i/1767100000000.0"])
        let back = Sync.build("记账", a.units, over: ["items": day, "x": "别的"])
        #expect(back["x"] == "别的" && Sync.split("记账", back)?.units == a.units)
        let list = try #require(try JSONSerialization.jsonObject(with: Data(back["items"]!.utf8)) as? [[String: Any]])
        #expect(list.map { ($0["f"] as? NSNumber)?.intValue } == [1250, 3800] && list[0]["a"] == nil && list[1]["n"] as? String == "午饭" && (list[1]["t"] as? NSNumber)?.doubleValue == 1767200000000.125)
        // 打卡：一天一条；没编号的、编号重了的，哪台算都一样
        let h = #"[{"id":5.5,"n":"喝水","days":["2026-12-30","2026-12-31"],"more":3},{"n":"早睡","days":[]},{"id":5.5,"n":"跑步","days":["2026-12-31"]}]"#
        let b = try #require(Sync.split("习惯打卡", ["habits": h])), again = Sync.build("习惯打卡", b.units, over: [:])
        #expect(b.units.count == 6 && b.units["d/5.5/2026-12-30"] == "1" && Sync.split("习惯打卡", ["habits": h])?.units == b.units && Sync.split("习惯打卡", again)?.units == b.units)
        let turned = #"[{"id":5.5,"n":"跑步","days":["2026-12-31"]},{"id":5.5,"n":"喝水","days":["2026-12-30","2026-12-31"],"more":3},{"n":"早睡","days":[]}]"#
        #expect(Sync.split("习惯打卡", ["habits": turned])?.units == b.units, "谁留着原来的号，跟排第几没关系")
        #expect(Sync.split("记账", ["items": "{}"]) == nil && Sync.split("习惯打卡", ["habits": #"[{"id":1,"days":3}]"#]) == nil && Sync.split("番茄钟", ["lens": "[1]"]) == nil)
        #expect(Sync.split("记账", [:])?.there == false && Sync.split("记账", ["items": "[]"])?.there == true)
    }

    /// 两台没联网时各记一笔、各打一天卡：都在。改过的听后改的，删掉的没了
    @Test func bothEntriesSurvive() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire), t = Date.now
        a.write("记账", #"[{"t":1,"d":"2026-12-30","k":"out","c":"餐饮","f":100,"n":"早饭"},{"t":2,"d":"2026-12-30","k":"out","c":"交通","f":200,"n":""}]"#, at: t.addingTimeInterval(-900))
        a.write("习惯打卡", #"[{"id":7,"n":"喝水","days":["2026-12-29"]}]"#, at: t.addingTimeInterval(-900))
        a.write("番茄钟", #"{"f":25,"s":5,"l":15}"#, at: t.addingTimeInterval(-900))
        for r in [a, b] { try await r.settle() }
        #expect(b.units("记账") == a.units("记账") && b.units("习惯打卡") == a.units("习惯打卡") && b.units("番茄钟") == a.units("番茄钟"))
        a.write("记账", #"[{"t":1,"d":"2026-12-30","k":"out","c":"餐饮","f":100,"n":"早饭"},{"t":2,"d":"2026-12-30","k":"out","c":"交通","f":250,"n":"打车"},{"t":3,"d":"2026-12-31","k":"out","c":"购物","f":300,"n":"甲记的"}]"#, at: t.addingTimeInterval(-600))
        b.write("记账", #"[{"t":2,"d":"2026-12-30","k":"out","c":"交通","f":220,"n":"地铁"},{"t":4,"d":"2026-12-31","k":"in","c":"红包","f":400,"n":"乙记的"}]"#, at: t.addingTimeInterval(-300))
        a.write("习惯打卡", #"[{"id":7,"n":"喝水","days":["2026-12-29","2026-12-30"]}]"#, at: t.addingTimeInterval(-600))
        b.write("习惯打卡", #"[{"id":7,"n":"喝八杯水","days":["2026-12-29","2026-12-31"]}]"#, at: t.addingTimeInterval(-300))
        for r in [a, b, a, b] { try await r.settle() }
        for r in [a, b] {
            #expect(Set(r.units("记账").keys) == ["i/2.0", "i/3.0", "i/4.0"] && r.units("记账")["i/2.0"]?.contains("地铁") == true)
            #expect(Set(r.units("习惯打卡").keys) == ["i/7.0", "d/7.0/2026-12-29", "d/7.0/2026-12-30", "d/7.0/2026-12-31"] && r.units("习惯打卡")["i/7.0"]?.contains("喝八杯水") == true)
        }
        // 取消打卡、又打上：听最后一下
        b.write("习惯打卡", #"[{"id":7,"n":"喝八杯水","days":["2026-12-29","2026-12-30"]}]"#)
        for r in [b, a] { try await r.settle() }
        #expect(a.units("习惯打卡")["d/7.0/2026-12-31"] == nil)
        a.write("习惯打卡", #"[{"id":7,"n":"喝八杯水","days":["2026-12-29","2026-12-30","2026-12-31"]}]"#)
        for r in [a, b] { try await r.settle() }
        #expect(b.units("习惯打卡")["d/7.0/2026-12-31"] == "1")
        // 页面正开着：先不放，这台接着记的也不会把别处来的当成删了
        b.open = ["记账"]
        a.write("记账", Sync.build("记账", a.units("记账").merging(["i/5.0": #"{"t":5,"d":"2027-01-01","k":"out","c":"餐饮","f":500,"n":"甲又记的"}"#]) { $1 }, over: [:])["items"]!)
        for r in [a, b] { try await r.settle() }
        #expect(b.units("记账")["i/5.0"] == nil)
        b.write("记账", Sync.build("记账", b.units("记账").merging(["i/6.0": #"{"t":6,"d":"2027-01-01","k":"out","c":"餐饮","f":600,"n":"乙又记的"}"#]) { $1 }, over: [:])["items"]!)
        try await b.settle()
        b.open = []
        for r in [b, a, b] { try await r.settle() }
        for r in [a, b] { #expect(Set(r.units("记账").keys) == ["i/2.0", "i/3.0", "i/4.0", "i/5.0", "i/6.0"]) }
    }

    /// 应用在这台上删了、重装了、文件丢了：不当成一条条删了。一下少了一大半的，先不信
    @Test func reinstallingBringsItBack() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire)
        func ledger(_ n: Range<Int>) -> String { "[" + n.map { #"{"t":\#($0),"d":"2026-12-30","k":"out","c":"餐饮","f":100,"n":"第\#($0)笔"}"# }.joined(separator: ",") + "]" }
        a.write("记账", ledger(1..<41))
        for r in [a, b] { try await r.settle() }
        #expect(b.units("记账").count == 40)
        try await b.desk.book.unplace("记账")      // 在乙上删了应用，又装了一个新的，先记了一笔
        (b.apps["记账"], b.roots["记账"]) = (nil, 2)
        b.write("记账", ledger(90..<91))
        for r in [b, a, b] { try await r.settle() }
        #expect(b.units("记账").count == 41 && a.units("记账") == b.units("记账"))
        b.apps["记账"] = [:]      // 文件丢了
        for r in [b, a, b] { try await r.settle() }
        #expect(b.units("记账").count == 41 && a.units("记账").count == 41)
        // 一下只剩三笔：头一趟先不信，再读还是这样才算
        a.write("记账", ledger(1..<4))
        try await a.settle()
        try await b.settle()
        #expect(b.units("记账").count == 41)
        for r in [a, b] { try await r.settle() }
        #expect(b.units("记账").count == 3 && a.units("记账").count == 3)
    }

    /// 随机折腾：记、改、又说起、不算了、忘掉、换地方、手记和知识库增删改、断网、做到一半被关、记号过期。
    /// 最后都连上：几台一样；没忘掉的每一版都在；忘掉、删掉的不回来，也不留在 iCloud 上；没有新东西时谁也不再传
    @Test(arguments: 0..<20) func shaken(_ seed: Int) async throws {
        var g = Dice(UInt64(seed) + 11), n = 0
        let wire = SyncFake(seed: UInt64(seed) + 5), rigs = try (0..<(2 + seed % 2)).map { try Rig("甲乙丙".map(String.init)[$0], wire) }, t0 = Date.now.timeIntervalSince1970 - 90_000
        var said: [String: Set<String>] = [:], dead = Set<String>(), pages: [UUID: Set<String>] = [:], torn = Set<UUID>(), entries = Set<String>(), cut = Set<String>()
        func word() -> String { n += 1; return "〔\(n)〕" }
        for _ in 0..<(30 + seed * 2) {
            let r = rigs[g.below(rigs.count)], here = try await r.vault.all(nil), when = Date(timeIntervalSince1970: t0 + Double(n * 60 + g.below(300)))
            let m = here.isEmpty ? nil : here[g.below(here.count)]
            switch g.below(22) {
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
            case 20, 21: let k = ["claude|prompt", "claude|name", "gpt|prompt", "|name"][g.below(4)], w = word(); r.set(k, w, at: when)
            case 18, 19:      // 记账、打卡：记一笔、改一笔、删一笔
                let app = g.below(2) == 0 ? "记账" : "习惯打卡"
                if g.below(3) == 0 { r.open = g.below(2) == 0 ? [app] : [] }
                var u = r.units(app)
                let mine = u.keys.filter { $0.hasPrefix("i/") }.sorted(), one = mine.isEmpty ? nil : mine[g.below(mine.count)]
                switch one == nil ? 0 : g.below(6) {
                case 0...2: n += 1; let k = "\(Double(1000 + n))"; u["i/" + k] = app == "记账" ? #"{"d":"2026-12-30","f":1,"k":"out","t":\#(k)}"# : #"{"id":\#(k),"n":"\#(n)"}"#; entries.insert(app + k)
                case 3: n += 1; u[one!] = app == "记账" ? #"{"d":"2026-12-30","f":\#(n),"k":"out","t":\#(one!.dropFirst(2))}"# : #"{"id":\#(one!.dropFirst(2)),"n":"\#(n)"}"#
                case 4 where app == "习惯打卡": let d = "d/\(one!.dropFirst(2))/2026-12-1\(g.below(9))"; if u[d] == nil { u[d] = "1" } else { u[d] = nil }
                case 5: u = u.filter { !$0.key.contains(String(one!.dropFirst(2))) }; cut.insert(app + String(one!.dropFirst(2)))
                default: break
                }
                r.write(app, Sync.build(app, u, over: [:])[app == "记账" ? "items" : "habits"]!, at: when)
            case 15: await wire.set(flaky: [0, 0.1, 0.4][g.below(3)], chunk: [3, 7, 400][g.below(3)])
            case 16 where g.below(3) == 0: await wire.expire()
            default: do { try await r.pass(stop: g.below(3) == 0 ? 1 + g.below(8) : .max) } catch is Sync.Snag {}
            }
        }
        for r in rigs { r.open = [] }
        await wire.set(flaky: 0.05, chunk: 5)
        for _ in 0..<5 { for r in rigs { try await r.settle() } }
        await wire.set(flaky: 0)
        for _ in 0..<2 { for r in rigs { try await r.settle() } }

        let first = rigs[0], all = try await first.all()
        for r in rigs.dropFirst() {
            #expect(try await r.all() == all, "\(seed)：几台的记忆不一样")
            #expect(Set(r.jots.map(Sync.write)) == Set(first.jots.map(Sync.write)) && Set(r.lore.map(Sync.write)) == Set(first.lore.map(Sync.write)), "\(seed)：几台的手记、知识库不一样")
            #expect(r.terms == first.terms, "\(seed)：分不分记忆不一样")
            #expect(r.faces == first.faces, "\(seed)：名字、Prompt 不一样")
            for app in ["记账", "习惯打卡"] { #expect(r.units(app) == first.units(app), "\(seed)：几台的\(app)不一样") }
        }
        #expect(Set(all.keys) == Set(said.keys).subtracting(dead), "\(seed)：多了或少了")
        for (id, s) in all { #expect(Set(s.revs.map(\.text)).isSuperset(of: said[id] ?? []), "\(seed)：丢了一版 \(said[id] ?? [])"); #expect(try await first.vault.memo(id)?.rev == s.revs.count) }
        #expect(Set((first.jots.map(\.id) + first.lore.map(\.id))).isDisjoint(with: torn), "\(seed)：删掉的回来了")
        let kept = Set(first.jots.map(\.title) + first.lore.map(\.title))
        for (id, w) in pages where !torn.contains(id) { #expect(!kept.isDisjoint(with: w), "\(seed)：丢了一页 \(w)") }
        let left = Set(["记账", "习惯打卡"].flatMap { app in first.units(app).keys.filter { $0.hasPrefix("i/") }.map { app + String($0.dropFirst(2)) } })
        #expect(left.isSubset(of: entries) && entries.subtracting(cut).isSubset(of: left), "\(seed)：账多了或少了")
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
        #expect(["记账", "习惯打卡"].allSatisfy { late.units($0) == first.units($0) }, "\(seed)：新设备的账不一样")
        #expect(Set(late.jots.map(Sync.write)) == Set(first.jots.map(Sync.write)) && late.faces == first.faces, "\(seed)：新设备的手记、Prompt 不一样")
        now = await wire.ops.keys.sorted()
        #expect(now == ops.keys.sorted(), "\(seed)：新设备只收，不该多传")
    }
}
