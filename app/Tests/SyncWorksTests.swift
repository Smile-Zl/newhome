import Foundation
import Testing
@testable import Newhome

/// 自己做的应用在几台设备间对上（SyncWorks）：规矩本身，和几台假设备连着一个假 iCloud 随机折腾。跟 App 接起来的那条在 SyncTests.Live 里
struct SyncWorksTests {
    /// 一台设备：真的账本，连着假的 iCloud。应用只是内存里的几份，跟 Home 里那一趟一样走
    final class Rig {
        let name: String, dir = SyncMemoryTests.tmp(), desk: SyncDesk
        var apps: [UUID: Sync.Work] = [:], based: [UUID: String] = [:], at: [UUID: Date] = [:], bin = Set<UUID>(), open = Set<UUID>()
        init(_ name: String, _ wire: SyncFake) throws {
            self.name = name
            desk = SyncDesk(book: try SyncBook(dir.appending(path: "sync/apps.sqlite")), shelf: Shelf(dir.appending(path: "chats")), wire: wire)
        }
        deinit { try? FileManager.default.removeItem(at: dir) }

        func pass(stop: Int = .max) async throws {
            var step = 0
            func at0() throws { step += 1; if step == stop { throw Sync.Snag.broken } }
            let book = desk.book
            try await book.landedWorks(based)
            if try await book.meta("primed") == nil { try await desk.pullWorks(); try await book.set("primed", "1") }
            try at0()
            for id in bin { try await book.noteWork(id, nil, at: .now) }
            bin = []
            for (id, w) in apps where !open.contains(id) { try await book.noteWork(id, w, at: at[id] ?? .now) }
            try await book.missingWorks(here: Set(apps.keys))
            try at0()
            try await desk.pullWorks()
            try at0()
            for n in try await book.looseWorks() where !open.contains(n.op.id) {
                let id = n.op.id
                if n.op.dead {
                    guard apps[id] == nil || apps[id]?.mark == n.face || n.face.isEmpty else { continue }
                    apps[id] = nil
                    try at0()
                    try await book.laidWork(id, tag: n.op.tag, mark: nil)
                    continue
                }
                guard apps[id] == nil || apps[id]?.mark == n.face, let w = Sync.work(n.op.body) else { continue }
                (apps[id], based[id]) = (w, n.op.tag)
                try at0()
                try await book.laidWork(id, tag: n.op.tag, mark: w.mark)
            }
            try at0()
            try await desk.push { true }
        }
        func settle() async throws { for _ in 0..<80 { do { try await pass(); return } catch let s as Sync.Snag where s == .offline {} }; Issue.record("一直没连上") }
        func change(_ id: UUID, at t: Date = .now, _ go: (inout Sync.Work) -> Void) { if var w = apps[id] { go(&w); apps[id] = w; at[id] = t } }
        var names: [String] { apps.values.map(\.name).sorted() }
        var marks: [UUID: String] { apps.mapValues(\.mark) }
    }
    private struct Dice {
        var s: UInt64
        init(_ seed: UInt64) { s = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
        mutating func below(_ n: Int) -> Int { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Int(s % UInt64(max(n, 1))) }
    }
    private static func work(_ name: String, _ html: String = "<p>一</p>", _ data: [String: String] = [:], _ date: Double = 100) -> Sync.Work { .init(name: name, made: 100, date: date, html: html, data: data) }
    private static func add(_ s: String?, _ one: String) -> String { let old = s.map { String($0.dropFirst().dropLast()) } ?? ""; return "[" + (old.isEmpty ? "" : old + ",") + "\"\(one)\"]" }

    /// 合两份：谁先谁后都一样；只有一边改过的照改过的；一串记录两边都改了就不合
    @Test func mergeKeepsBothSides() throws {
        let base = Self.work("喝水", "<p>一</p>", ["items": #"["早上"]"#, "theme": "light", "goal": "8"])
        var a = base, b = base
        a.data["items"] = #"["早上","中午"]"#
        (b.data["theme"], b.html, b.date) = ("dark", "<p>二</p>", 200)
        for later in [true, false] {
            let m = try #require(Sync.merge(a, b, base: base.past, later: later))
            #expect(m.mark == Sync.merge(b, a, base: base.past, later: !later)?.mark && m.html == "<p>二</p>" && m.data == ["items": #"["早上","中午"]"#, "theme": "dark", "goal": "8"])
        }
        (a.data["goal"], b.data["goal"]) = ("6", "10")
        #expect(Sync.merge(a, b, base: base.past, later: true)?.data["goal"] == "6" && Sync.merge(a, b, base: base.past, later: false)?.data["goal"] == "10")
        b.data["items"] = #"["早上","晚上"]"#
        #expect(Sync.merge(a, b, base: base.past, later: true) == nil && Sync.merge(b, a, base: base.past, later: true) == nil)
        // 一边清掉了、一边又记了：留记了的。没有底的：一样的合得上，一串记录不一样就不猜
        (a.data["items"], b.data) = (nil, a.data.merging(["items": #"["早上","晚上"]"#]) { $1 })
        #expect(Sync.merge(a, b, base: base.past, later: true)?.data["items"] == #"["早上","晚上"]"#)
        let x = Self.work("甲", "<p>一</p>", ["n": "写给明天的自己：先把水喝了，再去开会，会上别着急说话，听完再说，回来把纪要发出去。"]), y = Self.work("甲", "<p>一</p>", ["n": "买菜"])
        #expect(Sync.merge(x, y, base: nil, later: true) == nil && Sync.merge(x, x, base: nil, later: true)?.mark == x.mark)
        // 两边都改了代码：数据一样的，日子晚的算；数据也不一样的不合
        var c = base, d = base
        (c.html, c.date, d.html, d.date) = ("<p>三</p>", 300, "<p>四</p>", 400)
        #expect(Sync.merge(c, d, base: base.past, later: true)?.html == "<p>四</p>")
        c.data["goal"] = "9"
        #expect(Sync.merge(c, d, base: base.past, later: true) == nil)
    }

    /// 文档：两边都改了字的不合；副本的名字加在后缀前面
    @Test func docsAreNotGuessed() {
        func doc(_ t: String, _ d: Double) -> Sync.Work { Sync.Work(name: "周报.md", made: 1, date: d, html: t, doc: true) }
        let base = doc("一", 1), a = doc("一二", 2), b = doc("一三", 3)
        #expect(Sync.merge(a, b, base: base.past, later: true) == nil && Sync.merge(a, base, base: base.past, later: false)?.html == "一二" && Sync.merge(a, a, base: nil, later: true)?.html == "一二")
        let one = Sync.copied("周报.md", doc: true)
        #expect(one.hasPrefix("周报") && one.hasSuffix(".md") && one != "周报.md" && Sync.copied(one, doc: true) == one && Sync.copied("v1.2 计划", doc: false).hasPrefix("v1.2 计划"))
    }

    /// 做好一个，那台也有；那台记一笔，这台也有。没联网各改各的：分得清的合上，分不清的另存一份，几台都只有一份
    @Test func appsTravel() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire), c = try Rig("丙", wire), id = UUID(), t = Date.now
        func at(_ m: Double) -> Date { t.addingTimeInterval(m * 60 - 7200) }
        a.apps[id] = Self.work("喝水", "<p>一</p>", ["items": #"["1"]"#]); a.at[id] = at(1)
        for r in [a, b, c] { try await r.settle() }
        #expect(b.marks == a.marks && c.marks == a.marks)
        b.change(id, at: at(2)) { $0.data["items"] = #"["1","2"]"# }
        for r in [b, a, c] { try await r.settle() }
        #expect([a, b, c].allSatisfy { $0.apps[id]?.data["items"] == #"["1","2"]"# })
        // 一台改了代码，一台又记了一笔：两样都在
        a.change(id, at: at(3)) { ($0.html, $0.date) = ("<p>二</p>", 200) }
        b.change(id, at: at(4)) { $0.data["items"] = #"["1","2","3"]"# }
        for r in [a, b, c, a, b, c] { try await r.settle() }
        for r in [a, b, c] { #expect(r.apps.count == 1 && r.apps[id]?.html == "<p>二</p>" && r.apps[id]?.data["items"] == #"["1","2","3"]"#, "\(r.name)：\(r.apps)") }
        // 两台都记了：后记的在原处，另一份另存，代码也在
        a.change(id, at: at(5)) { $0.data["items"] = #"["1","2","3","甲"]"# }
        b.change(id, at: at(6)) { $0.data["items"] = #"["1","2","3","乙"]"# }
        for r in [a, b, c, a, b, c] { try await r.settle() }
        for r in [a, b, c] {
            #expect(r.apps[id]?.data["items"] == #"["1","2","3","乙"]"# && r.names == ["喝水", Sync.copied("喝水", doc: false)], "\(r.name)：\(r.names)")
            #expect(r.apps.values.first { $0.name != "喝水" }.map { $0.data["items"] == #"["1","2","3","甲"]"# && $0.html == "<p>二</p>" } == true)
            #expect(r.marks == a.marks)
        }
        // 接着用：不会再为上一回的事另存
        a.change(id, at: at(7)) { $0.data["items"] = #"["1","2","3","乙","合好了"]"# }
        for r in [a, b, c, a] { try await r.settle() }
        for r in [a, b, c] { #expect(r.apps.count == 2 && r.apps[id]?.data["items"]?.contains("合好了") == true) }
        // 删：几台都没了。别处有它没见过的一笔：留着，删的那台也再出现
        let copy = try #require(a.apps.first { $0.value.name != "喝水" }?.key)
        c.apps[copy] = nil; c.bin = [copy]
        for r in [c, a, b] { try await r.settle() }
        for r in [a, b, c] { #expect(r.names == ["喝水"]) }
        c.apps[id] = nil; c.bin = [id]
        b.change(id, at: at(8)) { $0.data["items"] = #"["刚记的"]"# }
        for r in [c, b, a, c] { try await r.settle() }
        for r in [a, b, c] { #expect(r.apps.count == 1 && r.apps[id]?.data["items"] == #"["刚记的"]"#, "\(r.name)：\(r.apps)") }
        let ops = await wire.ops
        #expect(ops.values.filter { !$0.dead }.count == 1 && ops.count == 2, "\(ops.keys)")
        for r in [a, b, c] { try await r.settle() }
        let now = await wire.ops
        #expect(now == ops, "没有新东西就不再传")
    }

    /// 从同一份备份来的两台，头一回开：一样的不多出一份；各记过的，另存一份。文件丢了、没点过删除的：放回来
    @Test func firstMeetingKeepsAll() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire), x = UUID(), y = UUID()
        a.apps = [x: Self.work("一样的", "<p>一</p>", ["items": #"["1"]"#]), y: Self.work("各记过的", "<p>一</p>", ["items": #"["1"]"#, "last": "10"])]
        b.apps = a.apps
        b.change(y) { $0.data = ["items": #"["1","2"]"#, "last": "20"] }
        for r in [a, b, a, b] { try await r.settle() }
        #expect(a.marks == b.marks && a.names == ["一样的", "各记过的", Sync.copied("各记过的", doc: false)].sorted(), "\(a.names) \(b.names)")
        a.apps[x] = nil
        for _ in 0..<2 { try await a.settle() }
        #expect(a.marks == b.marks)
        // 又来两台，都是从乙记之前那份备份来的：输掉的那份一样，只有一份副本
        let old = a.apps
        b.change(x) { $0.data["items"] = #"["1","新的"]"# }
        for r in [b, a] { try await r.settle() }
        let c = try Rig("丙", wire), d = try Rig("丁", wire)
        for r in [c, d] { r.apps = old; r.change(x, at: Date(timeIntervalSince1970: 1000)) { $0.data["items"] = #"["1","旧备份里的"]"# } }
        for r in [c, d, c, d, a, b] { try await r.settle() }
        for r in [a, b, c, d] { #expect(r.marks == a.marks && r.names.filter { $0.hasPrefix("一样的") }.count == 2, "\(r.name)：\(r.names)") }
        // 整个删了：又从旧备份来的一台，跟删的时候见过的一样的，照删；备份里有没见过的，留着
        let dead = try #require(a.apps[x])
        a.apps[x] = nil; a.bin = [x]
        for r in [a, b] { try await r.settle() }
        let e = try Rig("戊", wire), f = try Rig("己", wire)
        e.apps = [x: dead]
        for _ in 0..<2 { try await e.settle() }
        #expect(e.apps[x] == nil)
        f.apps = [x: dead]
        f.change(x) { $0.data["items"] = #"["没见过的"]"# }
        for r in [f, e, a] { try await r.settle() }
        for r in [f, e, a] { #expect(r.apps[x]?.data["items"] == #"["没见过的"]"#, "\(r.name)") }
    }

    /// 输了的那台正开着应用，还在上面接着写：都写进同一份副本，不再争原来那个；两台又各改一个开关，几趟以后停得下来
    @Test func openAppKeepsWriting() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire), id = UUID()
        a.apps[id] = Self.work("喝水", "<p>一</p>", ["items": #"["1"]"#, "x": "0", "y": "0"])
        for r in [a, b] { try await r.settle() }
        a.change(id) { $0.data["items"] = #"["1","甲"]"# }
        try await a.settle()
        b.change(id) { $0.data["items"] = #"["1","乙"]"# }
        try await b.settle()      // 乙后记的：在原处，甲那份另存
        a.open = [id]
        try await a.settle()
        #expect(a.apps[id]?.data["items"] == #"["1","甲"]"# && a.names == ["喝水", Sync.copied("喝水", doc: false)], "开着的先不换，副本先到")
        for i in 1...3 {      // 开着接着记；关一下、又开
            a.change(id) { $0.data["items"] = Self.add($0.data["items"], "甲\(i)"); $0.data["x"] = "\(i)" }
            b.change(id) { $0.data["y"] = "\(i)" }
            a.open = []
            try await a.desk.book.noteWork(id, a.apps[id], at: .now)
            a.open = [id]
            try await b.settle()
            try await a.settle()
        }
        a.open = []
        for r in [a, b, a, b, a] { try await r.settle() }
        for r in [a, b] {
            #expect(r.names == ["喝水", Sync.copied("喝水", doc: false)] && r.marks == a.marks, "\(r.name)：\(r.names)")
            #expect(r.apps[id]?.data["items"] == #"["1","乙"]"# && r.apps[id]?.data["y"] == "3", "\(r.apps[id]?.data ?? [:])")
            #expect(r.apps.first { $0.key != id }?.value.data["items"] == #"["1","甲","甲1","甲2","甲3"]"#, "\(r.apps.values.map(\.data))")
        }
        let ops = await wire.ops
        for r in [a, b, a] { try await r.settle() }
        let now = await wire.ops
        #expect(now == ops, "停得下来")
    }

    /// 赢的那台先看见、已经替这台另存过了：这台开着接着写，也归到那份副本。合好的还没放进来、又连着记了两笔的，不算两边都改
    @Test func winnerMayHaveSavedIt() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire), id = UUID()
        a.apps[id] = Self.work("喝水", "<p>一</p>", ["items": #"["1"]"#, "x": "0"])
        for r in [a, b] { try await r.settle() }
        b.open = [id]
        a.change(id) { $0.data["items"] = #"["1","甲"]"# }
        for r in [a, b] { try await r.settle() }      // 乙开着：收到了甲那份，还没换
        b.change(id) { $0.data["items"] = #"["1","乙"]"# }
        b.open = []
        a.open = [id]
        for r in [b, a] { try await r.settle() }
        for i in 1...2 {
            a.change(id) { $0.data["items"] = Self.add($0.data["items"], "甲\(i)") }
            a.open = []
            try await a.desk.book.noteWork(id, a.apps[id], at: .now)
            a.open = [id]
            for r in [b, a] { try await r.settle() }
        }
        a.open = []
        for r in [a, b, a, b] { try await r.settle() }
        for r in [a, b] { #expect(r.names == ["喝水", Sync.copied("喝水", doc: false)] && r.apps[id]?.data["items"] == #"["1","乙"]"# && r.apps.first { $0.key != id }?.value.data["items"] == #"["1","甲","甲1","甲2"]"#, "\(r.name)：\(r.apps.values.map(\.data))") }
        // 乙改开关，甲开着连记两笔
        b.change(id) { $0.data["x"] = "9" }
        try await b.settle()
        for i in 3...5 {
            a.change(id) { $0.data["items"] = Self.add($0.data["items"], "甲\(i)") }
            try await a.desk.book.noteWork(id, a.apps[id], at: .now)
            a.open = [id]
            try await a.settle()
        }
        a.open = []
        for r in [a, b, a] { try await r.settle() }
        for r in [a, b] { #expect(r.apps.count == 2 && r.apps[id]?.data == ["items": #"["1","乙","甲3","甲4","甲5"]"#, "x": "9"], "\(r.name)：\(r.apps[id]?.data ?? [:])") }
        // 甲删了原来那个；又来一台，是从甲输掉那时候的备份来的：照删
        a.apps[id] = nil; a.bin = [id]
        for r in [a, b] { try await r.settle() }
        let c = try Rig("丙", wire)
        c.apps[id] = Self.work("喝水", "<p>一</p>", ["items": #"["1","甲"]"#, "x": "0"])
        for r in [c, a, b, c] { try await r.settle() }
        for r in [a, b, c] { #expect(r.names == [Sync.copied("喝水", doc: false)], "\(r.name)：\(r.names)") }
    }

    /// 放进去了、没来得及记账就被关掉，又接着改：是照着放进去的那份改的。两台各删各的、见过的不一样：几台还是一个说法
    @Test func interruptedLandings() async throws {
        let wire = SyncFake(), a = try Rig("甲", wire), b = try Rig("乙", wire), c = try Rig("丙", wire), id = UUID()
        a.apps[id] = Self.work("喝水", "<p>一</p>", ["items": #"["1"]"#, "x": "0"])
        for r in [a, b] { try await r.settle() }
        a.change(id) { $0.data["items"] = #"["1","甲"]"# }
        try await a.settle()
        b.change(id) { $0.data["items"] = #"["1","乙"]"# }
        try await b.settle()
        // 甲输了，正要换成乙那份：换好了，没记账就被关掉；开着又记了一笔
        for _ in 0..<6 where a.apps[id]?.data["items"] != #"["1","乙"]"# { do { try await a.pass(stop: 4) } catch is Sync.Snag {} }      // 第四步就是刚放进去一个
        a.change(id) { $0.data["items"] = #"["1","乙","又记"]"# }
        for r in [a, b, a] { try await r.settle() }
        for r in [a, b] { #expect(r.names == ["喝水", Sync.copied("喝水", doc: false)] && r.apps[id]?.data["items"] == #"["1","乙","又记"]"# && r.apps.first { $0.key != id }?.value.data["items"] == #"["1","甲"]"#, "\(r.name)：\(r.apps.values.map(\.data))") }
        // 乙丙各删各的：丙见过的那份乙没见过
        try await c.settle()
        c.change(id) { $0.data["items"] = #"["1","乙","又记","丙"]"# }
        try await c.settle()
        try await a.settle()
        for r in [c, b] { r.apps[id] = nil; r.bin = [id] }
        try await c.settle()
        for r in [b, a, c, b, a, c] { try await r.settle() }
        #expect(a.marks == b.marks && b.marks == c.marks, "\(a.names) \(b.names) \(c.names)")
        let ops = await wire.ops
        for r in [a, b, c] { try await r.settle() }
        let now = await wire.ops
        #expect(now == ops)
    }

    /// 随机折腾：做、改代码、记一笔、改开关、删、开着、断网、做到一半被关。最后都连上：几台一样；记过的每一笔都在哪一份里，除非看见过它的人把那个应用删了
    @Test(arguments: 0..<24) func shaken(_ seed: Int) async throws {
        var g = Dice(UInt64(seed) + 31), n = 0
        let wire = SyncFake(seed: UInt64(seed) + 9), rigs = try (0..<(2 + seed % 2)).map { try Rig("甲乙丙".map(String.init)[$0], wire) }, t0 = Date.now.addingTimeInterval(-90_000)
        var words = Set<String>(), gone = Set<String>()
        for _ in 0..<(40 + seed * 2) {
            let r = rigs[g.below(rigs.count)], when = t0.addingTimeInterval(Double(n * 60 + g.below(300))), ids = r.apps.keys.sorted { $0.uuidString < $1.uuidString }, id = ids.isEmpty ? nil : ids[g.below(ids.count)]
            n += 1
            let w = "〔\(n)〕"
            switch g.below(16) {
            case 0, 1: let new = UUID(); r.apps[new] = Self.work("应用\(n)", "<p>\(n)</p>", ["items": Self.add(nil, w)], Double(n)); r.at[new] = when; words.insert(w)
            case 2...6: if let id { r.change(id, at: when) { $0.data["items"] = Self.add($0.data["items"], w) }; words.insert(w) }
            case 7: if let id { r.change(id, at: when) { $0.data["last"] = "\(n)" } }
            case 8, 9: if let id { r.change(id, at: when) { ($0.html, $0.date) = ("<p>\(n)</p>", Double(n)) } }
            case 10 where g.below(2) == 0: if let id { gone.formUnion(words.filter { r.apps[id]?.data["items"]?.contains($0) == true }); r.apps[id] = nil; r.bin.insert(id) }
            case 11: if let id { r.open = g.below(2) == 0 ? [id] : [] }
            case 12: await wire.set(flaky: [0, 0.1, 0.4][g.below(3)], chunk: [3, 7, 400][g.below(3)])
            case 13 where g.below(3) == 0: await wire.expire()
            default: do { try await r.pass(stop: g.below(3) == 0 ? 1 + g.below(6) : .max) } catch is Sync.Snag {}
            }
        }
        for r in rigs { r.open = [] }
        await wire.set(flaky: 0.05, chunk: 5)
        for _ in 0..<6 { for r in rigs { try await r.settle() } }
        await wire.set(flaky: 0)
        for _ in 0..<2 { for r in rigs { try await r.settle() } }
        let first = rigs[0], here = first.apps.values.compactMap { $0.data["items"] }.joined()
        for r in rigs.dropFirst() { #expect(r.marks == first.marks, "\(seed)：几台不一样 \(r.names) \(first.names)") }
        let lost = words.subtracting(gone).filter { !here.contains($0) }
        #expect(lost.isEmpty, "\(seed)：丢了 \(lost)")
        let ops = await wire.ops
        #expect(Set(ops.values.map(\.id)).count == ops.count, "\(seed)：旧的没清干净")
        for r in rigs + rigs { try await r.settle() }
        let now = await wire.ops
        #expect(now == ops, "\(seed)：来回传停不下来")
        let late = try Rig("丁", wire)
        for _ in 0..<2 { try await late.settle() }
        #expect(late.marks == first.marks, "\(seed)：新设备不一样")
    }
}
