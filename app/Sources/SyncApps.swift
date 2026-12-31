import SwiftUI

/// 同步的第三步，先做自带的那几个应用里存的数据：记账、倒数日、习惯打卡，和番茄钟的时长（方案和为什么只做这几个：design/同步方案.md「第三步：小应用」）。
/// 它们存成什么样我们自己清楚，才敢拆开合：一笔账、一个日子、一个习惯、一天的卡各是一条，两台各记一笔都在。别的应用不猜。
nonisolated extension Sync {
    /// 传出去的一条：哪个应用（中文原名）、第几条、内容
    struct Entry: Codable, Equatable, Sendable { var a: String, k: String, v: String }
    static let apps = ["记账", "倒数日", "习惯打卡", "番茄钟"]
    private static let zero = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
    /// 一个应用的那一摞，在账上归在一起
    static func pile(_ app: String) -> UUID { derive(zero, "app|" + app) }
    static func entry(_ app: String, _ k: String) -> UUID { derive(pile(app), k) }

    private static func json(_ x: Any) -> String { (try? JSONSerialization.data(withJSONObject: x, options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])).map { String(decoding: $0, as: UTF8.self) } ?? "" }
    private static func object(_ s: String) -> Any? { try? JSONSerialization.jsonObject(with: Data(s.utf8), options: .fragmentsAllowed) }
    private static let key = ["记账": "items", "倒数日": "days", "习惯打卡": "habits", "番茄钟": "lens"], name = ["记账": "t", "倒数日": "i", "习惯打卡": "id"]

    /// 拆成一条条。nil：存的不是认识的样子，这个应用先不同步；空的键跟没有这个键是两回事（没有：刚装上、文件丢了，不算都删了）
    static func split(_ app: String, _ state: [String: String]) -> (units: [String: String], there: Bool)? {
        guard let k = key[app] else { return nil }
        guard let raw = state[k] else { return ([:], false) }
        guard let id = name[app] else { return object(raw) is [String: Any] ? (["lens": raw], true) : nil }
        guard let all = object(raw) as? [[String: Any]] else { return nil }
        var out: [String: String] = [:], seen = Set<Double>(), owner: [Double: String] = [:]
        for o in all { if let n = (o[id] as? NSNumber)?.doubleValue, n.isFinite { let s = json(o); owner[n] = min(owner[n] ?? s, s) } }      // 编号重了的，谁留着原来的号：照内容定，跟排第几没关系
        seen = Set(owner.keys)
        for one in all {
            var o = one
            if app == "记账", o["f"] == nil, let a = (o["a"] as? NSNumber)?.doubleValue, a.isFinite, abs(a) < 1e12 { o["f"] = Int((a * 100).rounded()); o["a"] = nil }      // 早先按元存的
            var n = (o[id] as? NSNumber)?.doubleValue ?? .nan
            if n.isFinite, let mine = owner[n], mine == json(one) { owner[n] = nil } else {      // 没编号的、重了的（AI 以前写的）：照内容算一个，哪台算都一样
                o[id] = nil
                n = 1e12 + Double(Int(print(json(o)).prefix(9), radix: 16) ?? 0)
                while seen.contains(n) { n += 1 }
                o[id] = n
            }
            seen.insert(n)
            if app == "习惯打卡" {
                guard let days = (o["days"] ?? [String]()) as? [String] else { return nil }
                for d in days { out["d/\(n)/" + d] = "1" }
                o["days"] = nil
            }
            out["i/\(n)"] = json(o)
        }
        return (out, true)
    }

    /// 拼回去。排法照编号（编号就是记的那一刻），几台一样；别的键照旧
    static func build(_ app: String, _ units: [String: String], over state: [String: String]) -> [String: String] {
        guard let k = key[app] else { return state }
        var s = state
        guard name[app] != nil else { s[k] = units["lens"] ?? s[k]; return s }
        var days: [String: [String]] = [:]
        for u in units.keys where u.hasPrefix("d/") { let p = u.split(separator: "/", maxSplits: 2).map(String.init); if p.count == 3 { days[p[1], default: []].append(p[2]) } }
        let all = units.compactMap { u, v -> (Double, [String: Any])? in
            guard u.hasPrefix("i/"), let n = Double(u.dropFirst(2)), var o = object(v) as? [String: Any] else { return nil }
            if app == "习惯打卡" { o["days"] = (days[String(u.dropFirst(2))] ?? []).sorted() }
            return (n, o)
        }
        s[k] = json(all.sorted { $0.0 < $1.0 }.map(\.1))
        return s
    }
}

// MARK: 账本

extension SyncBook {
    /// 一个应用的一摞
    func pile(_ app: String) throws -> [UUID: Sync.Node] {
        Dictionary(try db.rows("SELECT * FROM nodes WHERE kind='D' AND chat=?", [.text(Sync.pile(app).uuidString)]).compactMap(SyncBook.read).map { ($0.op.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// 应用不在这台上了、换了一个新装的、里面的东西丢了：不算一条条删了，从账上再放
    func unplace(_ app: String) throws {
        try tx {
            for var n in try pile(app).values where n.placed || !n.face.isEmpty {
                (n.placed, n.face) = (false, "")
                if !n.op.dead { n.applied = false }
                try write(n)
            }
        }
    }

    /// 应用里现在的样子记进账。wrote：文件上回写的时候。root：本机的编号，换了就是新装的
    /// 回 false：一下少了一大半，先不信，隔一趟再读还是这样才算
    @discardableResult func note(_ app: String, root: Int, _ units: [String: String], there: Bool, wrote: Date) throws -> Bool {
        if try meta("root." + app) != String(root) || !there {
            try unplace(app)
            try set("root." + app, String(root))
        }
        return try tx {
            let had = try pile(app), chat = Sync.pile(app), first = try meta("seen." + app) == nil
            var here: [UUID: String] = [:]
            for (k, v) in units { here[Sync.entry(app, k)] = Sync.write(Sync.Entry(a: app, k: k, v: v)) }
            let lost = had.values.filter { $0.placed && !$0.op.dead && here[$0.op.id] == nil }, mine = had.values.filter { $0.placed && !$0.op.dead }.count
            let doubt = Sync.print(here.keys.map(\.uuidString).sorted().joined())
            if lost.count > 20, lost.count * 2 > mine, try meta("doubt." + app) != doubt { try put("doubt." + app, doubt); return false }
            try put("doubt." + app, nil)
            func when(_ old: String) -> String {      // 改的那一刻；比账上的还早（钟不准、分不出先后）就用现在这一刻，看过再改的总得排在后面
                let t = stamp(wrote)
                return Sync.later(t, old) ? t : clock.tick()
            }
            for var n in had.values where n.placed && n.op.dead && here[n.op.id] == nil {      // 别处删了的，这台上也已经没有了（上回放完、还没记账就被关掉）
                (n.applied, n.placed, n.face) = (true, false, "")
                try write(n)
            }
            for var n in lost {
                if !n.applied, !Sync.later(stamp(wrote), n.op.stamp) {      // 别处后来又改过、还没放进来：留着，照改过的放回来
                    (n.placed, n.face) = (false, "")
                    try write(n)
                    continue
                }
                let t = when(n.op.stamp)
                Sync.touch(&n, "", &clock)
                (n.op.stamp, n.op.dead, n.face, n.applied, n.placed) = (t, true, "", true, false)
                clock.see(t)
                try write(n)
            }
            for (id, body) in here {
                guard var n = had[id] else {
                    let t = clock.tick(), at = first ? stamp(nil) : when("")      // 开同步以前就有的，说不准是哪一刻的：谁改过谁赢
                    try write(Sync.Node(op: Sync.Op(kind: .entry, chat: chat, id: id, tag: t, stamp: at, born: t, body: body), face: body, placed: true))
                    continue
                }
                guard !n.placed || n.face != body else { continue }
                if n.op.dead ? n.applied : n.placed && n.applied && body != n.op.body {      // 照着眼前的改的；删了又加回来的也是
                    let t = when(n.op.stamp)
                    Sync.touch(&n, body, &clock)
                    (n.op.stamp, n.op.dead) = (t, false)
                    clock.see(t)
                } else if n.placed, body != n.op.body || n.op.dead {      // 别处来的还没放进来，这台又改了：比谁后改
                    var x = n.op
                    (x.stamp, x.body, x.dead) = (stamp(wrote), body, false)
                    if Sync.beats(x, n.op) { Sync.touch(&n, body, &clock); (n.op.stamp, n.op.dead) = (x.stamp, false) }
                }
                (n.face, n.placed) = (body, true)
                try write(n)
            }
            // 习惯在别处删了、这边正好又打了一天，后来又加回来了：那一天也放回去
            for var n in had.values where !n.placed && n.applied && !n.op.dead && here[n.op.id] == nil {
                guard let k = (try? JSONDecoder().decode(Sync.Entry.self, from: Data(n.op.body.utf8)))?.k, k.hasPrefix("d/"), units["i/" + (k.split(separator: "/").dropFirst().first ?? "")] != nil else { continue }
                n.applied = false
                try write(n)
            }
            try put("seen." + app, "1")
            return true
        }
    }

    /// 有收来的、还没放进去的是哪几个应用
    func loosePiles() throws -> [String] {
        let some = Set(try db.rows("SELECT DISTINCT chat FROM nodes WHERE kind='D' AND applied=0").compactMap { $0["chat"].s })
        return Sync.apps.filter { some.contains(Sync.pile($0).uuidString) }
    }

    /// 一个应用照账上该是哪几条。回 nil：本机刚又改了，跟上回看见的不一样，下一趟先记下来
    func want(_ app: String, now: [String: String]) throws -> [String: String]? {
        var out: [String: String] = [:], faces: [String: String] = [:]
        for n in try pile(app).values {
            func read(_ s: String) -> Sync.Entry? { try? JSONDecoder().decode(Sync.Entry.self, from: Data(s.utf8)) }
            if n.placed, let e = read(n.face) { faces[e.k] = e.v }
            if !n.op.dead, let e = read(n.op.body), e.a == app { out[e.k] = e.v }
        }
        return faces == now ? out : nil
    }

    /// 放好了。now：放好以后应用里是哪几条。算的那会儿账又变了的不算
    func laid(_ app: String, tags: [UUID: String], now: [String: String]) throws {
        try tx {
            var here: [UUID: String] = [:]
            for (k, v) in now { here[Sync.entry(app, k)] = Sync.write(Sync.Entry(a: app, k: k, v: v)) }
            for var n in try pile(app).values where tags[n.op.id] == n.op.tag {
                let was = n
                (n.applied, n.placed, n.face) = (true, here[n.op.id] != nil, here[n.op.id] ?? "")
                if n != was { try write(n) }
            }
        }
    }
}

// MARK: 跟 App 接起来

extension Home {
    /// 自带的那几个应用，这台上装着哪些（装了两个的认后做的）
    private func stocked(_ app: String) -> Thing? { apps.first { preset($0)?.name == app } }

    /// 里面的数据。读不出来、早先存在浏览器里还没搬过来的回 nil：不当成空的
    private func contents(_ t: Thing) async -> [String: String]? {
        guard await stash.prepare(t.root, first: first(t.root)) else { return nil }
        stash.flush()
        return stash.sure(t.root)
    }
    private func wrote(_ t: Thing) -> Date { (try? FileManager.default.attributesOfItem(atPath: box.data(t.root).path(percentEncoded: false)))?[.modificationDate] as? Date ?? .now }

    /// 本机改了什么，记进账
    func noteApps(_ book: SyncBook, _ off: () -> Bool) async throws {
        let deck = SyncDeck.shared
        deck.sampled = true
        for app in Sync.apps {
            guard let t = stocked(app) else {
                if deck.apps[app] != "" { try await book.unplace(app); deck.apps[app] = "" }      // 这台上删了、没装：账上的留着
                continue
            }
            Sync.shunned.removeAll { $0 == app }      // 删过又装回来了
            guard let s = await contents(t), !off() else { continue }
            let trace = "\(t.root)|\(s.hashValue)"
            guard deck.apps[app] != trace, let now = Sync.split(app, s) else { continue }
            if try await book.note(app, root: t.root, now.units, there: now.there, wrote: wrote(t)) { deck.apps[app] = trace }
            guard !off() else { return }
        }
    }

    /// 收来的放进应用。正开着的先不放：它读进内存以后会整个写回来，这时候塞进去的会被盖掉、还会当成删了
    func placeApps(_ book: SyncBook, _ off: () -> Bool) async throws {
        let deck = SyncDeck.shared
        for app in try await book.loosePiles() {
            guard !off(), !writing, drifting == 0 else { return }      // 哪个 AI 正回到一半：它可能刚读过，待会儿照读到的写回去
            var t = stocked(app)
            if t == nil {      // 这台没装：有记下的东西才装上。在这台上删掉的，不自己装回来
                guard !Sync.shunned.contains(app), app != "番茄钟", let p = Preset.all.first(where: { $0.name == app }), try await book.want(app, now: [:])?.isEmpty == false, await install(p).hasPrefix("做好了") else { continue }
                t = stocked(app)
                if let t { try await book.set("root." + app, String(t.root)) }
            }
            guard !off(), let t, !stash.open(t.root), let s = await contents(t), let now = Sync.split(app, s) else { continue }
            let tags = try await book.pile(app).mapValues(\.op.tag)
            guard let want = try await book.want(app, now: now.units) else { continue }
            let next = Sync.build(app, want, over: s)
            guard let then = Sync.split(app, next), !off(), !writing, !stash.open(t.root), stash.sure(t.root) == s, stocked(app)?.id == t.id, drifting == 0 else { continue }      // 算的这会儿又打开了、又改了、换了一版
            if then.units != now.units {
                guard Stash.size(next) <= Stash.limit, stash.restore(t.root, next) else { continue }
                reshoot(t.root)
            }
            deck.apps[app] = nil      // 下一趟重新看一遍：放完马上又改回原样的，也认得出
            try await book.laid(app, tags: tags, now: then.units)
        }
    }

    /// 没联网的时候也看一眼：改了什么、哪一刻改的先记下来，不等连上才算到那一刻
    func noteAppsOffline() async {
        guard !SyncDeck.shared.sampled, vault != nil, UIApplication.shared.isProtectedDataAvailable, let book = try? SyncDeck.shared.memoryDesk(shelf).book, (try? await book.meta("primed")) != nil else { return }
        let turn = SyncDeck.shared.turn
        try? await noteApps(book) { turn != SyncDeck.shared.turn || Task.isCancelled }
    }
}

nonisolated extension Sync {
    /// 在这台上删掉的自带应用：别的设备上还有数据，也不自己装回来
    static var shunned: [String] { get { UserDefaults.standard.stringArray(forKey: "sync.shunned") ?? [] } set { if newValue != shunned { UserDefaults.standard.set(newValue.isEmpty ? nil : newValue, forKey: "sync.shunned") } } }
}
