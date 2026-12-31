import SwiftUI

/// 同步的第六步：对方让 AI 做的应用（规矩和为什么这么定：design/同步方案.md「第六步：自己做的应用」）。
/// 代码和数据绑成一份走，不会新代码配着旧数据落下。两台各改了各的：分得清的合在一起；同一项两边都改了、分不清的，另存成「冲突副本」，不猜、不丢。
/// iCloud 里另开一个区 Apps，本机另一本账：这边出了事，对话和记忆照常
nonisolated extension Sync {
    /// 一个应用现在的样子
    struct Work: Codable, Equatable, Sendable {
        var name: String, icon: String? = nil, tint: String? = nil      // 图标是照片的整张带上（跟头像一样）
        var made: Double                        // 头一版是哪天做的
        var date: Double                        // 现在这一版代码是什么时候的
        var html: String, files: [String: String] = [:]
        var data: [String: String] = [:]        // 存的数据：一项一项原样，不拆
        var code: String { Sync.print(html + "\u{0}" + Sync.write(files)) }
        /// 同不同看这个：日期不算
        var mark: String { Sync.print([name, icon ?? "", tint ?? "", code, Sync.write(data)].joined(separator: "\u{0}")) }
        var past: Past { Past(name: name, icon: icon, tint: tint, code: code, data: data) }
    }
    /// 这台见过的一版，代码只留指纹：两台各改了各的，拿都见过的那版当底，才知道哪边改了哪几项
    struct Past: Codable, Equatable, Sendable { var name: String, icon: String?, tint: String?, code: String, data: [String: String] }
    static func work(_ s: String) -> Work? { try? JSONDecoder().decode(Work.self, from: Data(s.utf8)) }

    /// 写 w 的那台，写的时候见没见过这一刻的
    static func knows(_ w: Op, _ stamp: String) -> Bool {
        let who = author(stamp)
        return author(w.stamp) == who && w.stamp >= stamp || w.born.split(separator: ",").contains { author(String($0)) == who && $0 >= stamp }
    }

    /// 两台各改了各的，合成一份。只有一边改过的照改过的；开关、时间这种小东西两边都改了，后改的算；
    /// 一串记录、一段字两边都改了：合不了，回 nil。later：a 是后改的
    static func merge(_ a: Work, _ b: Work, base: Past?, later: Bool) -> Work? {
        func pick<T: Equatable>(_ x: T, _ y: T, _ o: T?) -> T { x == y ? x : o == x ? y : o == y ? x : later ? x : y }
        let one = a.code, two = b.code
        let code = one == two || base?.code == two ? a : base?.code == one ? b : (a.date, one) >= (b.date, two) ? a : b
        if one != two, a.data != b.data, base?.code != one, base?.code != two { return nil }      // 两边都改了代码、数据也不一样：哪份数据配哪份代码说不准
        var w = Work(name: pick(a.name, b.name, base?.name), icon: pick(a.icon, b.icon, base.map(\.icon)), tint: pick(a.tint, b.tint, base.map(\.tint)), made: min(a.made, b.made), date: code.date, html: code.html, files: code.files)
        for k in Set(a.data.keys).union(b.data.keys) {
            let x = a.data[k], y = b.data[k], o = base.map { $0.data[k] }
            if x == y || o == .some(y) { w.data[k] = x } else if o == .some(x) { w.data[k] = y }
            else if let x, let y {
                guard small(x), small(y) else { return nil }
                w.data[k] = later ? x : y
            } else { w.data[k] = x ?? y }      // 一边拿掉、一边改过：留改过的
        }
        return w
    }
    /// 开关、时间、名字这种：后改的盖掉也不心疼
    private static func small(_ s: String) -> Bool { s.count <= 40 && !s.contains { "[{\n".contains($0) } || s == "[]" || s == "{}" }
}

// MARK: 账本

extension SyncBook {
    func work(_ id: UUID) throws -> Sync.Node? { try db.one("SELECT * FROM nodes WHERE kind='A' AND id=?", .text(id.uuidString)).flatMap(SyncBook.read) }
    func looseWorks() throws -> [Sync.Node] { try db.rows("SELECT * FROM nodes WHERE kind='A' AND applied=0 ORDER BY stamp").compactMap(SyncBook.read) }

    /// 记下这台见过的这一版。只留最近四版
    private func keep(_ id: UUID, _ stamp: String, _ w: Sync.Work) throws {
        try write(Sync.Node(op: Sync.Op(kind: .past, chat: id, id: Sync.derive(id, stamp), tag: stamp, stamp: stamp, born: stamp, body: Sync.write(w.past)), sent: true, placed: true))
        for r in try db.rows("SELECT id FROM nodes WHERE kind='B' AND chat=? ORDER BY stamp DESC LIMIT -1 OFFSET 4", [.text(id.uuidString)]) { try db.run("DELETE FROM nodes WHERE kind='B' AND id=?", .text(r["id"].s ?? "")) }
    }
    /// 这台见过、写那条的那台也见过的，最近的一版
    private func base(_ id: UUID, for o: Sync.Op) throws -> Sync.Past? {
        try db.rows("SELECT * FROM nodes WHERE kind='B' AND chat=? ORDER BY stamp DESC", [.text(id.uuidString)]).compactMap(SyncBook.read).first { Sync.knows(o, $0.op.stamp) }.flatMap { try? JSONDecoder().decode(Sync.Past.self, from: Data($0.op.body.utf8)) }
    }
    /// 合不了的那一份另存成一个应用。编号是算出来的，几台各存一回也是同一个
    private func fork(_ id: UUID, _ w: Sync.Work, _ stamp: String) throws {
        let new = Sync.derive(id, stamp), tail = String(localized: "（冲突副本）")
        guard try work(new) == nil else { return }
        var c = w
        if !c.name.hasSuffix(tail) { c.name += tail }
        try write(Sync.Node(op: Sync.Op(kind: .work, chat: new, id: new, tag: clock.tick(), stamp: stamp, born: stamp, body: Sync.write(c)), applied: false))
    }
    /// 另写一条
    private func turn(_ n: inout Sync.Node, _ w: Sync.Work?, _ stamp: String, knowing: String) {
        Sync.touch(&n, w.map { Sync.write($0) } ?? "", &clock)
        (n.op.stamp, n.op.born, n.op.dead) = (stamp, knowing, w == nil)
        clock.see(stamp)
    }

    /// 本机的一个应用现在什么样。nil：对方点了删除。at：改的那一刻
    func noteWork(_ id: UUID, _ w: Sync.Work?, at: Date) throws {
        try tx {
            let had = try work(id), seen = had.map { $0.mask.isEmpty ? stamp(nil) : $0.mask } ?? stamp(nil)
            func when(_ old: String) -> String { let t = stamp(at); return Sync.later(t, old) ? t : clock.tick() }      // 看过再改的总得排在后面
            guard let w else {
                guard var n = had else { return }
                if !n.op.dead {
                    let t = when(n.op.stamp)
                    turn(&n, nil, t, knowing: seen)
                    n.mask = Sync.known(seen, t)
                }
                (n.face, n.applied, n.placed) = ("", true, false)
                try write(n)
                try db.run("DELETE FROM nodes WHERE kind='B' AND chat=?", .text(id.uuidString))
                return
            }
            let mark = w.mark
            guard var n = had else {
                let t = stamp(at), tag = clock.tick()
                clock.see(t)
                try write(Sync.Node(op: Sync.Op(kind: .work, chat: id, id: id, tag: tag, stamp: t, born: stamp(nil), body: Sync.write(w)), face: mark, mask: t, placed: true))
                return try keep(id, t, w)
            }
            guard !n.placed || n.face != mark else { return }
            if !n.op.dead, Sync.work(n.op.body)?.mark == mark {      // 跟账上一样：同一份备份来的、上回放完没来得及记账的
                (n.face, n.placed) = (mark, true)
                return try write(n)
            }
            if n.applied, n.placed || n.op.dead {      // 照着账上这份改的
                let t = when(n.op.stamp)
                turn(&n, w, t, knowing: seen)
                (n.face, n.mask, n.placed) = (mark, Sync.known(seen, t), true)
                try write(n)
                return try keep(id, t, w)
            }
            // 账上有别处来的、还没放：两台各改了各的
            let t = stamp(at), far = n.op, all = Sync.known(seen, t, far.born, far.stamp)
            (n.face, n.placed) = (mark, true)
            guard !far.dead, let there = Sync.work(far.body) else {      // 别处删了，这台有它没见过的改动：活过来
                let now = when(far.stamp)
                turn(&n, w, now, knowing: all)
                (n.applied, n.mask) = (true, Sync.known(all, now))
                try write(n)
                return try keep(id, now, w)
            }
            let later = t > far.stamp
            n.mask = Sync.known(seen, t)
            if let both = Sync.merge(w, there, base: try base(id, for: far), later: later) {
                if both.mark != there.mark {      // 别处那份里没有我的改动：合好的另写一条
                    turn(&n, both, clock.tick(), knowing: all)
                    n.applied = both.mark == mark
                    if n.applied { n.mask = Sync.known(all, n.op.stamp); try keep(id, n.op.stamp, both) }
                }
            } else {
                try fork(id, later ? there : w, later ? far.stamp : t)
                if later {
                    turn(&n, w, t, knowing: all)
                    (n.applied, n.mask) = (true, Sync.known(all, t))
                    try keep(id, t, w)
                }
            }
            try write(n)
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
                if o.op.dead != r.dead || a?.mark != b?.mark, r.stamp != o.op.stamp {
                    if Sync.knows(r, o.op.stamp) { win = true } else if Sync.knows(o.op, r.stamp) { win = false } else {      // 各改了各的
                        let later = o.op.stamp > r.stamp, all = Sync.known(o.op.born, o.op.stamp, r.born, r.stamp)
                        let both: Sync.Work? = if let a, let b { Sync.merge(a, b, base: try base(r.id, for: r), later: later) } else { a ?? b }      // 一边删了、一边有它没见过的改动：留着
                        if let both {
                            n.was.append(r.tag)
                            turn(&n, both, clock.tick(), knowing: all)
                            n.applied = n.placed && both.mark == n.face
                            if n.applied { n.mask = Sync.known(n.mask, all, n.op.stamp); try keep(r.id, n.op.stamp, both) }
                            try write(n)
                            continue
                        }
                        if let a, let b { try fork(r.id, later ? b : a, later ? r.stamp : o.op.stamp) }
                        win = !later
                    }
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
            if mark != nil, let w = Sync.work(n.op.body) { try keep(id, n.op.stamp, w) }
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
    /// 归这一步管的：自己做的应用。背景、带着「资料」的（资料只在这台上）、自带的不算
    private var ours: [Thing] { apps.filter { $0.carry == nil && !stock($0) } }

    /// 几台都认的编号。以前做的没有：照头一版的编号和日子算，从同一份备份来的两台算出来一样
    private func uid(_ t: Thing) -> UUID? {
        if let u = t.uid { return UUID(uuidString: u) }
        let first = things.filter { $0.root == t.root }.min { $0.id < $1.id } ?? t
        let u = Sync.derive(UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)), "work|\(t.root)|\(Int64(first.date.timeIntervalSince1970 * 1000))")
        return keepThings { all in for i in all.indices where all[i].root == t.root { all[i].uid = u.uuidString } } ? u : nil
    }

    /// 现在什么样。读不全的回 nil：不当成空的。head：账上叫什么。这台上重了名、后面加了数字的，算还叫那个
    private func snapshot(_ t: Thing, head: String?) async -> Sync.Work? {
        guard let s = await contents(t), let html = try? String(contentsOf: box.page(t.id), encoding: .utf8), let icon = packed(t.icon) else { return nil }
        let alias = head.map { h in t.name.hasPrefix(h + " ") && Int(t.name.dropFirst(h.count + 1)) != nil } ?? false
        return Sync.Work(name: alias ? head ?? t.name : t.name, icon: icon.isEmpty ? nil : icon, tint: t.tint, made: first(t.root).timeIntervalSince1970, date: t.date.timeIntervalSince1970, html: html, files: box.read(t.id), data: s)
    }

    /// 本机改了什么，记进账。开着的不记：数据天天在变，关了再传一份
    private func noteWorks(_ book: SyncBook, _ off: () -> Bool) async throws {
        let deck = SyncDeck.shared, gone = binned(.work)
        for id in gone { try await book.noteWork(id, nil, at: .now) }
        emptied(.work, gone)
        func sig(_ u: URL) -> String { (try? FileManager.default.attributesOfItem(atPath: u.path(percentEncoded: false))).map { "\(($0[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)|\($0[.size] ?? 0)" } ?? "" }
        for t in ours where !stash.open(t.root) {
            guard !off(), let id = uid(t) else { return }
            stash.flush()
            let trace = [String(t.id), t.name, t.icon ?? "", t.tint ?? "", sig(box.page(t.id)), sig(box.data(t.root))].joined(separator: "|")
            guard deck.works[id] != trace else { continue }
            let head = try await book.work(id).flatMap { Sync.work($0.op.body)?.name }
            guard let w = await snapshot(t, head: head), !off(), !stash.open(t.root) else { continue }
            try await book.noteWork(id, w, at: Backup.exists(box.data(t.root)) ? max(t.date, wrote(t)) : t.date)
            deck.works[id] = trace
        }
        guard !off() else { return }
        try await book.missingWorks(here: Set(things.compactMap { $0.uid.flatMap(UUID.init(uuidString:)) }))
    }

    /// 收来的放进本机。正开着的、AI 正在回话的先不放（跟自带应用一样）
    private func placeWorks(_ book: SyncBook, _ off: () -> Bool) async throws {
        for n in try await book.looseWorks() {
            guard !off(), !writing, drifting == 0 else { return }
            let id = n.op.id, t = apps.first { $0.uid == id.uuidString }
            func busy(_ t: Thing) -> Bool { stash.open(t.root) || playing?.root == t.root || off() || writing || drifting != 0 }
            if n.op.dead {
                if let t {
                    guard !busy(t), let now = await snapshot(t, head: nil), now.mark == n.face || n.face.isEmpty, !busy(t) else { continue }
                    bin(t, told: true)
                    guard !things.contains(where: { $0.root == t.root }) else { continue }
                }
                try await book.laidWork(id, tag: n.op.tag, mark: nil)
                continue
            }
            guard let w = Sync.work(n.op.body) else { continue }
            var root: Int?
            if let t {
                guard !busy(t), let now = await snapshot(t, head: w.name), now.mark == n.face, !busy(t) else { continue }      // 刚又改了：下一趟先记下来
                root = put(w, id, over: t, sameCode: now.code == w.code)
            } else {
                guard !things.contains(where: { $0.uid == id.uuidString }) else { continue }      // 在这台上改成背景了
                root = put(w, id, over: nil, sameCode: false)
            }
            guard let root, let made = things.last(where: { $0.root == root }), let now = await snapshot(made, head: w.name) else { continue }
            SyncDeck.shared.works[id] = nil
            try await book.laidWork(id, tag: n.op.tag, mark: now.mark)
        }
    }

    /// 换上收来的这一份。代码变了的接成新的一版，以前的还在「历史版本」里。回本机的编号，没存成是 nil
    private func put(_ w: Sync.Work, _ uid: UUID, over t: Thing?, sameCode: Bool) -> Int? {
        var icon = w.icon
        if let i = icon, i.hasPrefix("pic:") { let got = unpacked(i); guard got.ok else { return nil }; icon = got.mark }
        guard sameCode, let t else {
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
            } catch { return nil }
            var name = t?.name ?? w.name, n = 1
            while t == nil, things.contains(where: { $0.name == name }) { n += 1; name = "\(w.name) \(n)" }      // 名字是 AI 认应用的办法，不能重
            var date = Date(timeIntervalSince1970: w.date)
            if let last = things.last(where: { $0.root == root })?.date, last >= date { date = last.addingTimeInterval(0.001) }
            let one = Thing(id: id, root: root, name: name, scene: false, date: date, icon: icon, tint: w.tint, uid: uid.uuidString)
            guard keepThings({ all in
                for i in all.indices where all[i].root == root { (all[i].icon, all[i].tint) = (icon, w.tint) }
                all.insert(one, at: t == nil ? all.firstIndex { $0.date > one.date } ?? all.count : all.count)      // 头一回过来的几十个旧应用，照日子插进去，不顶到最前面
            }) else { return nil }
            return stash.restore(root, w.data) ? finish(root) : nil
        }
        guard keepThings({ all in for i in all.indices where all[i].root == t.root { (all[i].icon, all[i].tint) = (icon, w.tint) } }), stash.restore(t.root, w.data) else { return nil }
        return finish(t.root)
    }
    private func finish(_ root: Int) -> Int { reshoot(root); return root }

    /// 应用的一趟
    func syncWorks(_ me: String, _ off: () -> Bool) async throws {
        let deck = SyncDeck.shared, turn = deck.turn, desk = try deck.appsDesk(shelf), book = desk.book
        if try await book.meta("me") != me {
            guard try await book.meta("me") == nil, try await desk.wire.ready(fresh: true) == me else { throw Sync.Snag.account }
            try await book.set("me", me)
        }
        if try await book.meta("primed") == nil {      // 头一回先收：早就删掉的，才不会从旧备份里又传回去
            try await desk.pullWorks()
            try await book.set("primed", "1")
        }
        guard !off() else { return }
        try await noteWorks(book, off)
        guard !off() else { return }
        try await desk.pullWorks()
        try await placeWorks(book, off)
        guard !off() else { return }
        try await desk.push { await MainActor.run { turn == deck.turn && !Task.isCancelled } }
    }
}
