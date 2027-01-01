import SwiftUI

/// 同步的第六步：对方让 AI 做的应用（规矩和为什么这么定：design/同步方案.md「第六步：自己做的应用」）。动态背景、AI 写的文档也走这一套（SyncDocs.swift）。
/// 代码和数据绑成一份走，不会新代码配着旧数据落下。两台各改了各的：分得清的合在一起；同一项两边都改了、分不清的，另存成「冲突副本」，不猜、不丢。
/// iCloud 里另开一个区 Apps，本机另一本账：这边出了事，对话和记忆照常
nonisolated extension Sync {
    /// 一个应用现在的样子
    struct Work: Codable, Equatable, Sendable {
        var name: String, icon: String? = nil, tint: String? = nil      // 图标是照片的整张带上（跟头像一样）
        var made: Double                        // 头一版是哪天做的
        var date: Double                        // 现在这一版代码是什么时候的
        var html: String, files: [String: String] = [:]
        var carry: String? = nil                // 用着哪份「资料」（Carried.id）：跟代码是一起的
        var data: [String: String] = [:]        // 存的数据：一项一项原样，不拆
        var from: [String] = []                 // 从哪几份一路改过来的（每份的 mark，最近的在后）：合的时候拿它找两边共同的那一份
        var doc: Bool? = nil                    // 是一份文档：name 带后缀，html 里是正文
        var scene: Bool? = nil                  // 是动态背景。它自己存的东西各台是各台的，不带；data 里是它还是应用的时候记下的（Stash.frozen）
        var apart: [String] = []                // 合不了、另存成副本的是哪几份：那台看见了，就知道自己手上那份已经在副本里
        var code: String { Sync.print(html + "\u{0}" + Sync.write(files) + (carry.map { "\u{0}" + $0 } ?? "") + (scene == true ? "\u{0}scene" : "")) }
        /// 同不同看这个：日期、来历不算
        var mark: String { Sync.print([name, icon ?? "", tint ?? "", code, Sync.write(data)].joined(separator: "\u{0}")) }
        var line: [String] { from + [mark] }
        var past: Past { Past(mark: mark, from: from, name: name, icon: icon, tint: tint, code: code, data: data) }
    }
    /// 这台见过的一份，代码只留指纹：两台各改了各的，拿两边共同的那一份当底，才知道哪边改了哪几项
    struct Past: Codable, Equatable, Sendable { var mark: String, from: [String], name: String, icon: String?, tint: String?, code: String, data: [String: String] }
    static func work(_ s: String) -> Work? { try? JSONDecoder().decode(Work.self, from: Data(s.utf8)) }
    private static let depth = 24      // 来历留多长

    /// 写 w 的那台，写的时候见没见过这一刻的
    static func knows(_ w: Op, _ stamp: String) -> Bool {
        let who = author(stamp)
        return author(w.stamp) == who && w.stamp >= stamp || w.born.split(separator: ",").contains { author(String($0)) == who && $0 >= stamp }
    }
    static func later(_ from: [String], _ one: String) -> [String] { Array((from.filter { $0 != one } + [one]).suffix(depth)) }
    /// 两份名单合成一份，重的留后面那个
    static func union(_ a: [String], _ b: [String]) -> [String] {
        var seen = Set<String>()
        return Array((a + b).reversed().filter { seen.insert($0).inserted }.prefix(depth).reversed())
    }
    /// 删掉的时候见过哪几份：从旧备份来的、跟它们一样的，也算删掉的，不当成别处的新改动
    static func grave(_ line: [String]) -> String { write(["seen": line]) }
    static func graved(_ o: Op) -> [String] { (try? JSONDecoder().decode([String: [String]].self, from: Data(o.body.utf8)))?["seen"] ?? [] }
    static func buried(_ o: Op, _ w: Work?) -> Bool { o.dead && w.map { graved(o).contains($0.mark) } == true }
    /// 两条都是「删了」：p 见过的包不包得住 q 见过的
    static func covers(_ p: Op, _ q: Op) -> Bool { Set(graved(q)).isSubset(of: graved(p)) && q.born.split(separator: ",").allSatisfy { knows(p, String($0)) } }

    /// 两台各改了各的，合成一份。base：两边都是从它改过来的。只有一边改过的照改过的；开关、时间这种两边都改了，后改的算；
    /// 一串记录、一段字两边都改了：合不了，回 nil。later：a 是后改的
    static func merge(_ a: Work, _ b: Work, base: Past?, later: Bool) -> Work? {
        func pick<T: Equatable>(_ x: T, _ y: T, _ o: T?) -> T { x == y ? x : o == x ? y : o == y ? x : later ? x : y }
        let one = a.code, two = b.code
        let code = one == two || base?.code == two ? a : base?.code == one ? b : (a.date, one) >= (b.date, two) ? a : b
        if one != two, a.data != b.data || a.doc == true, base?.code != one, base?.code != two { return nil }      // 两边都改了代码、数据也不一样：哪份数据配哪份代码说不准。文档两边都改了字的也不猜
        var w = Work(name: pick(a.name, b.name, base?.name), icon: pick(a.icon, b.icon, base.map(\.icon)), tint: pick(a.tint, b.tint, base.map(\.tint)), made: min(a.made, b.made), date: code.date, html: code.html, files: code.files, carry: code.carry, doc: a.doc, scene: code.scene)
        for k in Set(a.data.keys).union(b.data.keys) {
            let x = a.data[k], y = b.data[k], o = base.map { $0.data[k] }
            if x == y || o == .some(y) { w.data[k] = x } else if o == .some(x) { w.data[k] = y }
            else if let x, let y {
                guard small(x), small(y) else { return nil }
                w.data[k] = later ? x : y
            } else { w.data[k] = x ?? y }      // 一边拿掉、一边改过：留改过的
        }
        w.from = union(a.from + b.from, [a.mark, b.mark])
        w.apart = union(a.apart, b.apart)
        return w
    }
    /// 冲突副本叫什么：文档加在后缀前面
    static func copied(_ name: String, doc: Bool) -> String {
        let tail = String(localized: "（冲突副本）"), ext = doc ? (name as NSString).pathExtension : "", stem = ext.isEmpty ? name : String(name.dropLast(ext.count + 1))
        return stem.hasSuffix(tail) ? name : stem + tail + (ext.isEmpty ? "" : "." + ext)
    }
    /// 开关、时间、颜色这种：后改的盖掉也不心疼。有空格、中文的可能是对方写的字，不算
    private static func small(_ s: String) -> Bool { ["[]", "{}", "\"\""].contains(s) || s.count <= 32 && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "\"-+_.:/#%".contains($0)) } }
}

// MARK: 账本

extension SyncBook {
    func work(_ id: UUID) throws -> Sync.Node? { try db.one("SELECT * FROM nodes WHERE kind='A' AND id=?", .text(id.uuidString)).flatMap(SyncBook.read) }
    func looseWorks() throws -> [Sync.Node] { try db.rows("SELECT * FROM nodes WHERE kind='A' AND applied=0 ORDER BY stamp").compactMap(SyncBook.read) }

    /// 这台见过的几份，最近的在前
    private func pasts(_ id: UUID) throws -> [Sync.Past] {
        try db.rows("SELECT * FROM nodes WHERE kind='B' AND chat=? ORDER BY stamp DESC", [.text(id.uuidString)]).compactMap(SyncBook.read).compactMap { try? JSONDecoder().decode(Sync.Past.self, from: Data($0.op.body.utf8)) }
    }
    /// 记下这台见过的这一份，连同它另存过哪几份。留最近二十来份，数据大的少留几份。over：没传出去过的那份，别处不会有人照着它改，不用留
    private func keep(_ id: UUID, _ w: Sync.Work, over: String? = nil) throws {
        let stamp = clock.tick()
        if !w.apart.isEmpty { try set(aparts: Sync.union(try aparts(id), w.apart), id) }
        try write(Sync.Node(op: Sync.Op(kind: .past, chat: id, id: Sync.derive(id, stamp), tag: stamp, stamp: stamp, born: stamp, body: Sync.write(w.past)), sent: true, placed: true))
        var n = 0, size = 0
        for r in try db.rows("SELECT id, length(body) AS size, json_extract(body, '$.mark') AS mark FROM nodes WHERE kind='B' AND chat=? ORDER BY stamp DESC", [.text(id.uuidString)]) {
            (n, size) = (n + 1, size + (r["size"].i ?? 0))
            if n > 24 || n > 3 && size > 4_000_000 || n > 1 && over != nil && r["mark"].s == over { try db.run("DELETE FROM nodes WHERE kind='B' AND id=?", .text(r["id"].s ?? "")) }
        }
    }
    /// 两边共同的那一份：都是从它改过来的，光是见过不算
    private func base(_ id: UUID, _ a: Sync.Work, _ b: Sync.Work) throws -> Sync.Past? {
        let x = Set(a.line), y = Set(b.line)
        return try pasts(id).first { x.contains($0.mark) && y.contains($0.mark) }
    }
    /// 合不了的那一份另存成一个应用。编号照内容算，几台各存一回、同一份存两回也是同一个
    @discardableResult private func fork(_ id: UUID, _ w: Sync.Work, _ stamp: String) throws -> Sync.Work {
        let new = Sync.derive(id, w.mark)
        var c = w
        c.name = Sync.copied(w.name, doc: w.doc == true)
        c.from = Sync.later(w.from, w.mark)
        c.apart = []
        try set(aparts: Sync.later(try aparts(id), w.mark), id)
        if try work(new) == nil { try write(Sync.Node(op: Sync.Op(kind: .work, chat: new, id: new, tag: clock.tick(), stamp: stamp, born: stamp, body: Sync.write(c)), applied: false)) }
        return c
    }
    /// 这台上开着、还没换成别处那份的，已经另存过了：接着在上面写的也算在副本上，不再争原来那个
    private nonisolated struct Aside: Codable { var copy: UUID, mine: String, theirs: String }      // 哪个副本、这台上那份的样子、副本当时的样子
    private func aside(_ id: UUID) throws -> Aside? { try meta("aside." + id.uuidString).flatMap { try? JSONDecoder().decode(Aside.self, from: Data($0.utf8)) } }
    private func set(aside a: Aside?, _ id: UUID) throws { try put("aside." + id.uuidString, a.map { Sync.write($0) }) }
    private func aparts(_ id: UUID) throws -> [String] { try meta("apart." + id.uuidString).flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? [] }
    private func set(aparts a: [String], _ id: UUID) throws { try put("apart." + id.uuidString, a.isEmpty ? nil : Sync.write(a)) }

    /// 另写一条
    private func turn(_ n: inout Sync.Node, _ body: String, dead: Bool = false, _ stamp: String, knowing: String) {
        Sync.touch(&n, body, &clock)
        (n.op.stamp, n.op.born, n.op.dead) = (stamp, knowing, dead)
        clock.see(stamp)
    }

    /// 本机的一个应用现在什么样。nil：对方点了删除。at：改的那一刻
    func noteWork(_ id: UUID, _ now: Sync.Work?, at: Date) throws {
        try tx {
            let had = try work(id), seen = had.map { $0.mask.isEmpty ? stamp(nil) : $0.mask } ?? stamp(nil), last = try pasts(id).first
            func when(_ old: String) -> String { let t = stamp(at); return Sync.later(t, old) ? t : clock.tick() }      // 看过再改的总得排在后面
            guard var w = now else {
                guard var n = had else { return }
                try set(aside: nil, id)
                if !n.op.dead {
                    if !n.applied { (n.placed, n.face) = (false, ""); return try write(n) }      // 别处有对方在这台上没见过的改动：留着，再放回来
                    let t = when(n.op.stamp)
                    turn(&n, Sync.grave(Sync.union(try aparts(id), last.map { Sync.later($0.from, $0.mark) } ?? [])), dead: true, t, knowing: seen)
                    n.mask = Sync.known(seen, t)
                }
                (n.face, n.applied, n.placed) = ("", true, false)
                try write(n)
                try db.run("DELETE FROM nodes WHERE kind='B' AND chat=?", .text(id.uuidString))
                return
            }
            let mark = w.mark
            w.from = last.map { $0.mark == mark ? $0.from : Sync.later($0.from, $0.mark) } ?? []
            w.apart = try aparts(id)
            guard var n = had else {
                let t = stamp(at), tag = clock.tick()
                clock.see(t)
                try write(Sync.Node(op: Sync.Op(kind: .work, chat: id, id: id, tag: tag, stamp: t, born: stamp(nil), body: Sync.write(w)), face: mark, mask: t, placed: true))
                return try keep(id, w)
            }
            guard !n.placed || n.face != mark else { return }
            let far = n.op, there = far.dead ? nil : Sync.work(far.body), was = n.face, known = n.placed
            (n.face, n.placed) = (mark, true)
            try keep(id, w, over: n.applied && !n.sent ? there?.mark : nil)      // 合的时候要当底：还没换成别处那份、又接着写的，也得从这一份算起
            if there?.mark == mark { return try write(n) }      // 跟账上一样：同一份备份来的、上回放完没来得及记账的
            if n.applied {      // 照着账上这份改的
                let t = when(far.stamp)
                turn(&n, Sync.write(w), t, knowing: seen)
                n.mask = Sync.known(seen, t)
                return try write(n)
            }
            // 账上有别处来的、还没放：两台各改了各的
            let t = stamp(at), all = Sync.known(seen, t, far.born, far.stamp)
            n.mask = Sync.known(seen, t)
            guard let there else {
                if !known, Sync.buried(far, w) { return try write(n) }      // 从旧备份来的，跟删掉的那份一样：照删
                let now = when(far.stamp)      // 别处删了，这台有它没见过的改动：活过来
                turn(&n, Sync.write(w), now, knowing: all)
                (n.applied, n.mask) = (true, Sync.known(all, now))
                return try write(n)
            }
            if var a = try aside(id), a.mine == was, var k = try work(a.copy), !k.op.dead, var c = Sync.work(k.op.body), c.mark == a.theirs {
                let old = c
                c = w
                (c.name, c.from) = (old.name, Sync.later(old.from, old.mark))
                turn(&k, Sync.write(c), clock.tick(), knowing: Sync.known(k.mask, k.op.born, k.op.stamp))
                k.applied = false
                try write(k)
                (a.mine, a.theirs) = (mark, c.mark)
                try set(aside: a, id)
                return try write(n)
            }
            let later = t > far.stamp
            if let both = Sync.merge(w, there, base: try base(id, w, there), later: later) {
                if both.mark != there.mark {      // 别处那份里没有我的改动：合好的另写一条
                    turn(&n, Sync.write(both), clock.tick(), knowing: all)
                    n.applied = both.mark == mark
                    if n.applied { n.mask = Sync.known(all, n.op.stamp) }
                }
            } else if later {
                try fork(id, there, far.stamp)
                w.apart = try aparts(id)      // 写上另存过谁：那台要是正开着它的那份接着写，就知道该写到副本上
                turn(&n, Sync.write(w), t, knowing: all)
                (n.applied, n.mask) = (true, Sync.known(all, t))
            } else {
                let c = try fork(id, w, t)
                try set(aside: Aside(copy: Sync.derive(id, mark), mine: mark, theirs: c.mark), id)
            }
            try write(n)
        }
    }

    /// 已经放进本机、没来得及记账就被关掉的：先补上。不补的话，接着在上面改的会被当成照着放以前那份改的。based：本机每个应用上回是照哪一条放的
    func landedWorks(_ based: [UUID: String]) throws {
        for r in try db.rows("SELECT id, tag FROM nodes WHERE kind='A' AND applied=0 AND dead=0") {
            guard let id = r["id"].s.flatMap(UUID.init(uuidString:)), let tag = r["tag"].s, based[id] == tag, let n = try work(id) else { continue }
            try laidWork(id, tag: tag, mark: Sync.work(n.op.body)?.mark)
        }
    }

    /// 这台上没有、也没人点过删除：照账上的再放一遍
    func missingWorks(here: Set<UUID>) throws {
        for r in try db.rows("SELECT id FROM nodes WHERE kind='A' AND placed=1 AND dead=0") {
            guard let id = r["id"].s.flatMap(UUID.init(uuidString:)), !here.contains(id), var n = try work(id) else { continue }
            (n.applied, n.placed, n.face, n.mask) = (false, false, "", "")
            try write(n)
        }
    }

    /// 收到的一批，跟收到哪儿了一起记下
    func takeWorks(_ ops: [Sync.Op], token: Data?) throws {
        try tx {
            for r in ops where r.kind == .work {
                clock.see(r.tag)
                clock.see(r.stamp)
                guard let o = try work(r.id) else { try write(Sync.Node(op: r, sent: true, out: true, applied: false)); continue }
                var n = o
                n.out = true
                guard o.op.tag != r.tag else { n.sent = true; try write(n); continue }
                let a = o.op.dead ? nil : Sync.work(o.op.body), b = r.dead ? nil : Sync.work(r.body)
                guard r.dead || b != nil else { continue }
                var win = (r.stamp, r.tag) > (o.op.stamp, o.op.tag)      // 一模一样的两条：留晚的那条
                let all = Sync.known(o.op.born, o.op.stamp, r.born, r.stamp)
                /// 还是删了，另写一条：两边见过的都记上。光留着自己这条的话，别的设备不知道它见过哪些，会各说各的
                func rest(_ seen: [String]) throws {
                    n.was.append(r.tag)
                    turn(&n, Sync.grave(seen), dead: true, clock.tick(), knowing: all)
                    n.applied = !n.placed
                    try write(n)
                }
                if o.op.dead, r.dead {      // 两台各删各的
                    let mine = Sync.covers(o.op, r), theirs = Sync.covers(r, o.op)
                    guard mine || theirs else { try rest(Sync.union(Sync.graved(o.op), Sync.graved(r))); continue }
                    if mine != theirs { win = theirs }
                } else if o.op.dead != r.dead || a?.mark != b?.mark, r.stamp != o.op.stamp {
                    if Sync.knows(r, o.op.stamp) || Sync.buried(r, a) { win = true } else if Sync.knows(o.op, r.stamp) { win = false } else if Sync.buried(o.op, b) { try rest(Sync.graved(o.op)); continue } else {      // 各改了各的
                        let later = o.op.stamp > r.stamp
                        var both = a ?? b      // 一边删了、一边有它没见过的改动：留着
                        if let a, let b { both = Sync.merge(a, b, base: try base(r.id, a, b), later: later) }
                        if let both {
                            n.was.append(r.tag)
                            turn(&n, Sync.write(both), clock.tick(), knowing: all)
                            n.applied = n.placed && both.mark == n.face
                            if n.applied { n.mask = Sync.known(n.mask, all, n.op.stamp); try keep(r.id, both) }
                            try write(n)
                            continue
                        }
                        win = !later
                        if let a, let b {
                            let c = try fork(r.id, later ? b : a, later ? r.stamp : o.op.stamp)
                            if win, n.placed, n.face == a.mark { try set(aside: Aside(copy: Sync.derive(r.id, a.mark), mine: a.mark, theirs: c.mark), r.id) }
                        }
                    }
                }
                if win, let a, let b, b.apart.contains(a.mark), n.placed, n.face == a.mark, try aside(r.id) == nil {      // 那台先看见、已经替这台另存过了：这台接着写的归到那份副本
                    let c = try fork(r.id, a, o.op.stamp)
                    try set(aside: Aside(copy: Sync.derive(r.id, a.mark), mine: a.mark, theirs: c.mark), r.id)
                }
                if win { n.was.append(o.op.tag); n.op = r; n.sent = true } else { n.was.append(r.tag) }
                n.applied = n.op.dead ? !n.placed : n.placed && (win ? b : a)?.mark == n.face
                if n.applied { n.mask = Sync.known(n.mask, o.op.born, o.op.stamp, r.born, r.stamp) }
                try write(n)
            }
            if let token { try put("token", token.base64EncodedString()) }
        }
    }

    /// 放好了。mark：放好以后本机那份的样子，nil 是删掉了。放的这会儿账又变了的不算
    func laidWork(_ id: UUID, tag: String, mark: String?) throws {
        try tx {
            guard var n = try work(id), n.op.tag == tag else { return }
            (n.applied, n.placed, n.face, n.mask) = (true, mark != nil, mark ?? "", Sync.known(n.mask, n.op.born, n.op.stamp))
            try write(n)
            try set(aside: nil, id)
            if mark != nil, let w = Sync.work(n.op.body) { try keep(id, w) } else { try db.run("DELETE FROM nodes WHERE kind='B' AND chat=?", .text(id.uuidString)) }
        }
    }
}

nonisolated extension SyncDesk {
    /// 收到没有新的为止，记进账里
    @concurrent func pullWorks() async throws {
        var again = false
        while true {
            do {
                let r = try await wire.changes(since: try await book.token())
                try await book.takeWorks(r.ops, token: r.token)
                if !r.more { return }
            } catch Sync.Snag.stale where !again {
                again = true
                try await book.forgetToken()
            }
        }
    }
}

// MARK: 跟 App 接起来

extension Home {
    /// 归这一步管的：自己做的应用、动态背景。自带的不算
    func syncs(_ t: Thing) -> Bool { !stock(t) }

    /// 几台都认的编号。以前做的没有：照头一版的编号和日子算，从同一份备份来的两台算出来一样
    private func uid(_ t: Thing) -> UUID? {
        if let u = t.uid { return UUID(uuidString: u) }
        let first = things.filter { $0.root == t.root }.min { $0.id < $1.id } ?? t
        let u = Sync.derive(UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)), "work|\(t.root)|\(Int64(first.date.timeIntervalSince1970 * 1000))")
        return keepThings { all in for i in all.indices where all[i].root == t.root { all[i].uid = u.uuidString } } ? u : nil
    }

    /// 现在什么样。读不全的、读的这会儿又变了的回 nil：不当成空的，也不拿旧代码配新数据
    private func snapshot(_ t: Thing) async -> Sync.Work? {
        guard let s = t.scene ? await iced(t) : await contents(t), things.last(where: { $0.root == t.root })?.id == t.id, t.scene || stash.sure(t.root) == s,
              let html = try? String(contentsOf: box.page(t.id), encoding: .utf8), let files = box.whole(t.id), let icon = packed(t.icon) else { return nil }
        return Sync.Work(name: t.called ?? t.name, icon: icon.isEmpty ? nil : icon, tint: t.tint, made: first(t.root).timeIntervalSince1970, date: t.date.timeIntervalSince1970, html: html, files: files, carry: t.carry, data: s, scene: t.scene ? true : nil)
    }
    /// 背景带着走的那份数据。这一版以前就改成了背景的没冻过：这会儿冻一份
    private func iced(_ t: Thing) async -> [String: String]? {
        if let s = stash.frozen(t.root) { return s }
        guard things.contains(where: { $0.root == t.root && !$0.scene }) else { return [:] }      // 一直是背景
        guard let s = await contents(t), stash.freeze(t.root, s) else { return nil }
        return s
    }
    /// 收来的数据放进去。背景自己存的不动，只换跟着来的那几项（别处拿掉了的，这里也拿掉）
    private func pour(_ w: Sync.Work, _ root: Int, over t: Thing?) -> Bool {
        guard w.scene == true else { return stash.restore(root, w.data) }
        let old = stash.frozen(root) ?? [:], mine = t?.scene == true ? (stash.sure(root) ?? [:]).filter { old[$0.key] == nil } : [:]
        return stash.freeze(root, w.data) && stash.restore(root, mine.merging(w.data) { $1 })
    }
    /// 正开着、正要打开的。铺着的背景不算：它一直开着，换上来的又是另一版，碍不着它
    private func inUse(_ t: Thing) -> Bool { stash.open(t.root) || playing?.root == t.root || playNext?.thing.root == t.root }

    /// 本机改了什么，记进账。开着的不记：数据天天在变，关了再传一份
    private func noteWorks(_ book: SyncBook, _ off: () -> Bool) async throws {
        let deck = SyncDeck.shared, gone = binned(.work)
        for id in gone {
            if let t = things.last(where: { $0.uid == id.uuidString }) { bin(t, told: true) }      // 删到一半被关掉的：接着删
            try await book.noteWork(id, nil, at: .now)
        }
        emptied(.work, gone)
        func sig(_ u: URL) -> String { (try? FileManager.default.attributesOfItem(atPath: u.path(percentEncoded: false))).map { "\(($0[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)|\($0[.size] ?? 0)" } ?? "" }
        for t in newest where syncs(t) && !inUse(t) {
            guard !off(), let id = uid(t) else { return }
            stash.flush()
            let trace = [String(t.id), t.name, t.icon ?? "", t.tint ?? "", sig(box.page(t.id)), t.scene ? "scene" : sig(box.data(t.root))].joined(separator: "|")
            guard deck.works[id] != trace, let w = await snapshot(t), !off(), !inUse(t) else { continue }
            try await book.noteWork(id, w, at: !t.scene && Backup.exists(box.data(t.root)) ? max(t.date, wrote(t)) : t.date)
            deck.works[id] = trace
        }
        try await noteDocs(book, off)
        guard !off() else { return }
        try await book.missingWorks(here: Set(things.compactMap { $0.uid.flatMap(UUID.init(uuidString:)) } + docIDs))
    }

    /// 收来的放进本机。正开着的、AI 正在回话的先不放（跟自带应用一样）
    private func placeWorks(_ book: SyncBook, _ off: () -> Bool) async throws {
        for n in try await book.looseWorks() {
            guard !off(), !writing, drifting == 0 else { return }
            let id = n.op.id, t = things.last { $0.uid == id.uuidString }, w = n.op.dead ? nil : Sync.work(n.op.body)
            if let w, w.doc == true {
                guard let mark = putDoc(w, id, n.op.tag, face: n.face) else { continue }
                SyncDeck.shared.works[id] = nil
                try await book.laidWork(id, tag: n.op.tag, mark: mark)
                continue
            }
            if n.op.dead, let name = docName(id), let u = fileURL(name) {
                guard sameDoc(u, n.face), tossDoc(u, told: true) else { continue }
                filesVersion += 1
                try await book.laidWork(id, tag: n.op.tag, mark: nil)
                continue
            }
            guard n.op.dead || w != nil, t.map({ syncs($0) && !inUse($0) }) ?? !Sync.shunned.contains(id.uuidString) else { continue }      // shunned：背景还不同步的时候（0.1.0 (1798824152) 和以前），在这台上改成背景又删掉的，不再装回来
            if let t {      // 刚又改了的：下一趟先记下来
                guard let now = await snapshot(t), now.mark == n.face, !off(), !writing, drifting == 0, !inUse(t), things.last(where: { $0.root == t.root }) == t, t.scene || stash.sure(t.root) == now.data else { continue }
                guard let w else {
                    bin(t, told: true)
                    if !things.contains(where: { $0.root == t.root }) { try await book.laidWork(id, tag: n.op.tag, mark: nil) }
                    continue
                }
                guard stash.brace(t.root, n.op.tag) else { continue }
                let done = put(w, id, n.op.tag, over: t, sameCode: now.code == w.code)
                stash.unbrace(t.root, landed: done)
                guard done else { continue }
            } else {
                guard let w else { try await book.laidWork(id, tag: n.op.tag, mark: nil); continue }
                guard put(w, id, n.op.tag, over: nil, sameCode: false) else { continue }
            }
            SyncDeck.shared.works[id] = nil
            guard let made = things.last(where: { $0.uid == id.uuidString }), let now = await snapshot(made) else { continue }
            try await book.laidWork(id, tag: n.op.tag, mark: now.mark)
        }
    }

    /// 换上收来的这一份。代码变了的接成新的一版，以前的还在「历史版本」里。回存成了没有。
    /// 都是先写数据、后写清单，清单上记着是照哪一条放的（tag）：写到一半、没记账就被关掉，都认得出放没放成
    private func put(_ w: Sync.Work, _ uid: UUID, _ tag: String, over t: Thing?, sameCode: Bool) -> Bool {
        var icon = w.icon
        if let i = icon, i.hasPrefix("pic:") { let got = unpacked(i); guard got.ok else { return false }; icon = got.mark }
        if sameCode, let t {
            guard pour(w, t.root, over: t), keepThings({ all in for i in all.indices where all[i].root == t.root { (all[i].icon, all[i].tint, all[i].based) = (icon, w.tint, tag) } }) else { return false }
            reshoot(t.root)
            return true
        }
        let id = UserDefaults.standard.integer(forKey: "thing") + 1, root = t?.root ?? id
        UserDefaults.standard.set(id, forKey: "thing")
        do {
            try FileManager.default.createDirectory(at: box.home, withIntermediateDirectories: true)
            try w.html.write(to: box.page(id), atomically: true, encoding: .utf8)
            for (p, c) in w.files where Box.okPath(p) {
                let u = box.files(id).appending(path: p)
                try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                try c.write(to: u, atomically: true, encoding: .utf8)
            }
        } catch { return false }
        guard pour(w, root, over: t) else { return false }
        if t == nil { stash.arrived(root) }
        var name = t?.name ?? w.name, n = 1
        while t == nil, things.contains(where: { $0.name == name }) { n += 1; name = "\(w.name) \(n)" }      // 名字是 AI 认应用的办法，不能重
        var date = Date(timeIntervalSince1970: w.date)
        if let last = things.last(where: { $0.root == root })?.date, last >= date { date = last.addingTimeInterval(0.001) }
        let one = Thing(id: id, root: root, name: name, scene: w.scene == true, date: date, carry: w.carry, icon: icon, tint: w.tint, uid: uid.uuidString, called: name == w.name ? nil : w.name, based: tag)
        guard keepThings({ all in
            for i in all.indices where all[i].root == root { (all[i].icon, all[i].tint) = (icon, w.tint) }
            all.insert(one, at: t == nil ? all.firstIndex { $0.date > one.date } ?? all.count : all.count)      // 头一回过来的几十个旧应用，照日子插进去，不顶到最前面
        }) else { return false }
        quiet(root, html: w.html, files: w.files)
        reshoot(root)
        if w.carry != nil { markCarried() }
        return true
    }

    /// 应用的一趟
    func syncWorks(_ me: String, _ off: () -> Bool) async throws {
        let deck = SyncDeck.shared, turn = deck.turn, desk = try deck.appsDesk(shelf), book = desk.book
        if try await book.meta("me") != me {
            guard try await book.meta("me") == nil, try await desk.wire.ready(fresh: true) == me else { throw Sync.Snag.account }
            try await book.set("me", me)
        }
        try await book.landedWorks(Dictionary(things.compactMap { t in t.uid.flatMap(UUID.init(uuidString:)).flatMap { u in t.based.map { (u, $0) } } }, uniquingKeysWith: { $1 }).merging(docBases) { $1 })
        if try await book.meta("primed") == nil {      // 头一回先收：早就删掉的，才不会从旧备份里又传回去
            try await desk.pullWorks()
            try await book.set("primed", "1")
        }
        guard !off() else { return }
        try await noteWorks(book, off)
        guard !off() else { return }
        try await desk.pullWorks()
        if !deck.covered {      // 上回收下了、还没拍封面就被关掉的：打开后补一回
            deck.covered = true
            for t in newest where syncs(t) && !Backup.exists(box.shot(t.id)) { reshoot(t.root) }
        }
        try await placeWorks(book, off)
        guard !off() else { return }
        try await desk.push { await MainActor.run { turn == deck.turn && !Task.isCancelled } }
    }
}
