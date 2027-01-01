import CryptoKit
import Foundation

/// 同步的第二步：记忆库里的每一条、手记、知识库（规矩和为什么这么定：design/同步方案.md「第二步：记忆」）。
/// 一样东西一条记录，iCloud 里跟对话分开放一个区，本机另有一本账；收发用的还是对话那一套。
/// 这个文件是规矩、账本和记忆库这一头，不碰界面；跟 App 接起来的在 SyncMemory.swift。
nonisolated extension Sync {
    /// 一条记忆传出去的样子。拆成几样分开合：合两份的结果跟先后、重复都没关系，几台最后一定一样
    struct Slip: Codable, Equatable, Sendable {
        /// 改过的一版。只增不减，照先后号排，最后一版就是现在的样子
        struct Rev: Codable, Equatable, Sendable {
            var tick = ""           // 先后号，算好以后不再变
            var action: String, status: String, by: String, reason: String? = nil, at: Double
            var text: String, subject: String, kind: String, mode: String, lasting: String, condition: String? = nil
            var proof: String, review: String, proactive: Bool, pinned: Bool
            var occurred: String? = nil, from: String? = nil, to: String? = nil, cues: String? = nil
        }
        /// 出自哪句原话。各台存的字不一定一样长（盖过字的），位置不能照搬：传那几个字的长度和指纹，到那台再找
        struct Cite: Codable, Hashable, Sendable {
            var tick: String, chat: String, line: String, size: Int, mark: String
            var key: String { [line, tick, String(size), mark, chat].joined(separator: "|") }
        }
        /// 归谁、哪个项目、在哪个群说的、谁听见了：整个换。跟着现在这一版走：私下改过的新说法，不会配上别的设备上「群里都听见了」的旧名单。同一版的，后改的赢
        struct Place: Codable, Equatable, Sendable { var ai: String, project: String? = nil, path: String? = nil, room: String? = nil, heard: [String] }

        var made: Double
        var place: Place
        var moved = ""              // 归属是哪一刻改的；空的是一直没动过
        var warm: Double?
        var times = 0
        var revs: [Rev]
        var cites: [Cite]

        static func join(_ a: Slip, _ b: Slip) -> Slip {
            var s = a
            s.made = min(a.made, b.made)
            func rank(_ x: Slip) -> (String, String, String) { (x.revs.last?.tick ?? "", x.moved, Sync.write(x.place)) }
            if rank(a) < rank(b) { (s.place, s.moved) = (b.place, b.moved) }
            s.warm = [a.warm, b.warm].compactMap { $0 }.max()
            s.times = max(a.times, b.times)
            let had = Set(a.revs.map(\.tick))
            s.revs = (a.revs + b.revs.filter { !had.contains($0.tick) }).sorted { $0.tick < $1.tick }
            s.cites = Set(a.cites + b.cites).sorted { $0.key < $1.key }
            return s
        }
    }
    static func slip(_ s: String) -> Slip? { try? JSONDecoder().decode(Slip.self, from: Data(s.utf8)) }

    /// 一版的先后号：「毫秒-第几版-内容的指纹」。毫秒取这一版的时间和前面最大的里大的那个：看过再改的一定排在后面；没联网各改各的，晚的在后。
    /// 从同一份备份来的两台，同一版算出来一样
    static func tick(_ item: String, _ rev: Int, _ v: Slip.Rev, after: Int64) -> String {
        var v = v
        v.tick = ""
        return Clock.pad(max(after, Int64(max(0, v.at) * 1000)), 13) + "-" + Clock.pad(Int64(rev), 5) + "-" + print(item + write(v))
    }
    static func ms(_ tick: String) -> Int64 { Int64(tick.prefix { $0 != "-" }) ?? 0 }

    // MARK: 原话在哪

    static func mark(_ b: ArraySlice<UInt8>) -> String { SHA256.hash(data: Data(b)).prefix(12).map { String(format: "%02x", $0) }.joined() }
    /// 在这台上的这句里找一模一样的那几个字。盖过、改过的找不到；一句里说了两遍的，两处都算
    static func spots(_ c: Slip.Cite, in text: String) -> [Range<Int>] {
        let b = Array(text.utf8)
        guard c.size > 0, c.size <= b.count else { return [] }
        return (0...(b.count - c.size)).filter { b[$0] & 0xC0 != 0x80 && mark(b[$0..<($0 + c.size)]) == c.mark }.map { $0..<($0 + c.size) }
    }

    /// 一个 AI 的记忆跟别家分不分。跟着一起走：手机上改成「各自保留」的，别的设备上也不能给别家看
    struct Terms: Codable, Equatable, Sendable {
        var ai: String, memory: Companion.Memory
        var id: UUID { Sync.derive(UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)), ai) }
    }
    /// 整条「后改的赢」的那几样，谁赢。开同步以前就有、说不准什么时候改的，时间是一串 0：分不分记忆的，挑严的那份
    static func weight(_ o: Op) -> [String] {
        if o.kind == .paper { return [o.dead ? "1" : "0", o.body.contains("\"words\":") ? "1" : "0", o.stamp, o.body, o.tag] }      // 一份文件只会多出转好的字：有字的赢没字的
        let old = o.stamp.hasPrefix("0000000000000-")
        var strict = ""
        if old, o.kind == .terms, let t = try? JSONDecoder().decode(Terms.self, from: Data(o.body.utf8)) { strict = t.memory == .own ? "2" : t.memory == .split ? "1" : "0" }
        return [o.dead && o.kind != .entry ? "1" : "0", old ? "" : o.stamp, strict, o.stamp, o.body, o.tag]      // 应用里的一笔：删了又加回来的算数，只比谁晚
    }
    /// 真的晚：只比时间，不比是哪台写的（同一份备份来的两台，同一条会各登记一回）
    static func later(_ a: String, _ b: String) -> Bool { a.prefix(19) > b.prefix(19) }
    static func beats(_ a: Op, _ b: Op) -> Bool { weight(b).lexicographicallyPrecedes(weight(a)) }

    // MARK: 手记、知识库

    /// 一份清单里换上收来的。回：哪几条放好了，放好以后本机那份的样子。刚又在这台上改了的（跟上回看见的不一样）先不动，下一趟先把它记下来
    static func fold<T: Codable & Identifiable>(_ k: Kind, _ loose: [Node], _ all: inout [T]) -> [(Node, String?)] where T.ID == UUID {
        var done: [(Node, String?)] = []
        for n in loose where n.op.kind == k {
            let i = all.firstIndex { $0.id == n.op.id }
            if n.op.dead, i == nil { done.append((n, nil)); continue }      // 已经没有了（上回写完文件、还没记账就被关掉）
            guard (i.map { write(all[$0]) } ?? "") == n.face else { continue }
            if n.op.dead, let i { all.remove(at: i); done.append((n, nil)); continue }
            guard let one = try? JSONDecoder().decode(T.self, from: Data(n.op.body.utf8)), one.id == n.op.id else { continue }
            if let i { all[i] = one } else { all.append(one) }
            done.append((n, write(one)))
        }
        return done
    }


    /// 手记、知识库里对方（或 AI 自己）删掉、还没记进账的：只认这里记着的，不从「文件里没有」推出来
    static var tossed: [String] { get { UserDefaults.standard.stringArray(forKey: "sync.tossed") ?? [] } set { UserDefaults.standard.set(newValue.isEmpty ? nil : newValue, forKey: "sync.tossed") } }
    static func binned(_ k: Kind) -> Set<UUID> { Set(tossed.filter { $0.hasPrefix(k.rawValue) }.compactMap { UUID(uuidString: String($0.dropFirst())) }) }
    static func toss(_ k: Kind, _ ids: [UUID]) {
        guard on, !ids.isEmpty else { return }
        tossed += ids.map { k.rawValue + $0.uuidString }
    }
}

// MARK: 账本

extension SyncBook {
    /// 本机的一样东西现在什么样。body 是 nil：忘掉了、删了。at：它是哪一刻改的（以前没记过的空着）
    nonisolated struct Sight: Sendable { var kind: Sync.Kind, id: UUID, body: String?, sig = "", at: Date? = nil }
    func stamp(_ d: Date?) -> String { Sync.Clock.pad(Int64((d?.timeIntervalSince1970 ?? 0) * 1000), 13) + "-00000-" + clock.device }

    private func unit(_ k: Sync.Kind, _ id: UUID, in pile: UUID? = nil) throws -> Sync.Node? {
        try db.one("SELECT * FROM nodes WHERE kind=? AND chat=? AND id=?", .text(k.rawValue), .text((pile ?? id).uuidString), .text(id.uuidString)).flatMap(SyncBook.read)
    }
    func units(_ k: Sync.Kind) throws -> [Sync.Node] { try db.rows("SELECT * FROM nodes WHERE kind=?", [.text(k.rawValue)]).compactMap(SyncBook.read) }

    /// 上回看的时候什么样（记忆那几条的短样子）。放好以后还没重新看过的是空的
    func sigs(_ k: Sync.Kind) throws -> [UUID: String] {
        Dictionary(try db.rows("SELECT id, mask FROM nodes WHERE kind=?", [.text(k.rawValue)]).compactMap { r in r["id"].s.flatMap(UUID.init(uuidString:)).map { ($0, r["mask"].s ?? "") } }, uniquingKeysWith: { a, _ in a })
    }

    /// 本机现在的样子记进账。回：别处早删了、这台正改着的那几样，要换个编号留着（旧编号 → 新编号）
    @discardableResult func note(_ all: [Sight]) throws -> [UUID: UUID] {
        try tx {
            var again: [UUID: UUID] = [:]
            for s in all {
                let had = try unit(s.kind, s.id)
                guard let body = s.body else {
                    if var n = had, n.op.dead {      // 别处也删了
                        (n.applied, n.placed, n.face, n.mask) = (true, false, "", s.sig)
                        if n != had { try write(n) }
                        continue
                    }
                    let t = clock.tick()
                    var n = Sync.bury(had ?? Sync.Node(op: Sync.Op(kind: s.kind, chat: s.id, id: s.id, tag: t, stamp: t, born: t)), &clock)
                    n.mask = s.sig
                    if s.kind != .memo, let had { n.op.born = had.mask.isEmpty ? had.op.stamp : had.mask }      // 带上删的时候见过的是哪一刻的：别处后来又改过、这台还没看见的，那份要留着
                    try write(n)
                    continue
                }
                guard var n = had else {
                    let t = clock.tick()
                    // 开同步以前就有的：手记照它自己记着的时间，两台从同一份备份来、各改过的，才分得出谁新
                    let when = s.kind == .memo ? t : stamp(s.at)
                    try write(Sync.Node(op: Sync.Op(kind: s.kind, chat: s.id, id: s.id, tag: t, stamp: when, born: s.kind == .face ? stamp(nil) : t, body: body), face: body, mask: s.kind == .memo ? s.sig : when, placed: true))      // 资料的 born 是「见过哪些」：头一回写，别处的一份也没见过
                    continue
                }
                if n.op.dead {
                    if s.kind != .memo, n.applied || n.placed && n.face != body { again[s.id] = Sync.derive(s.id, n.op.tag) }      // 正改着它的时候在别处删了：改好的这份换个编号留着
                    else { (n.applied, n.placed, n.mask) = (false, true, s.sig); if n.face.isEmpty { n.face = body } }      // 等着放的时候删
                    if n != had { try write(n) }
                    continue
                }
                if s.kind == .memo {
                    guard var mine = Sync.slip(body), let book = Sync.slip(n.op.body) else { continue }
                    let moved = Sync.slip(n.face).map { $0.place != mine.place } ?? false      // 这台上挪过归属。没挪过又跟账上不一样：是收来的还没放
                    mine.moved = moved ? clock.tick() : mine.place == book.place ? book.moved : ""
                    let now = Sync.write(Sync.Slip.join(book, mine))
                    if now != n.op.body { Sync.touch(&n, now, &clock) }
                } else if body != n.face, body != n.op.body {
                    let old = n.op.stamp, seen = n.mask.isEmpty ? stamp(nil) : n.mask
                    if n.placed, n.applied {      // 照着账上这份改的：记改的那一刻，不记发现的这一刻（没联网时改的，连上才看见）
                        let when = stamp(s.at)
                        Sync.touch(&n, body, &clock)
                        if Sync.later(when, old) { n.op.stamp = when; clock.see(when) }
                        if s.kind == .face { n.op.born = seen }      // 照着哪几份改的：两台各改各的，认得出
                    } else {      // 账上已经有别处来的、还没放进来：比谁后改
                        var mine = n.op
                        (mine.stamp, mine.body) = (stamp(s.at), body)
                        if s.kind == .lore, !n.placed, s.at == nil || Sync.ms(n.op.stamp) == 0 { try spare(.lore, body, mine.stamp, quiet: true) }      // 头一回看见，说不准谁新：账上的留在原来的编号上，本机这份也留着
                        else if Sync.beats(mine, n.op) {
                            let lost = n.op
                            Sync.touch(&n, body, &clock)
                            n.op.stamp = mine.stamp
                            if s.kind == .face { n.op.born = seen; try sparePrompt(n.op, lost) }
                        } else if s.kind == .face { try sparePrompt(n.op, mine) }
                    }
                }
                (n.face, n.placed) = (body, true)
                if s.kind == .memo { n.mask = s.sig } else if s.kind == .face { if n.applied { n.mask = Sync.known(n.mask, n.op.born, n.op.stamp) } } else if n.applied { n.mask = n.op.stamp }      // 手记那几样：这台上看得见的是哪一刻的那份
                if n != had { try write(n) }
            }
            return again
        }
    }

    /// 手记、知识库现在的整份清单，gone 是点过删除的。at：这一条自己记着的时间
    func note<T: Codable & Identifiable & Sendable>(_ k: Sync.Kind, _ all: [T], gone: Set<UUID>, at: @Sendable (T) -> Date?) throws -> [UUID: UUID] where T.ID == UUID {
        let here = Set(all.map(\.id))
        let again = try note(all.map { Sight(kind: k, id: $0.id, body: Sync.write($0), at: at($0)) } + gone.subtracting(here).map { Sight(kind: k, id: $0, body: nil) })
        try missing(k, here: here)
        return again
    }

    /// 本机没有、也没人点过删除：照账上的再放一遍
    func missing(_ k: Sync.Kind, here: Set<UUID>) throws {
        try tx {
            for var n in try units(k) where n.placed && !n.op.dead && !here.contains(n.op.id) {
                (n.applied, n.placed, n.face, n.mask) = (false, false, "", "")
                try write(n)
            }
        }
    }

    /// 收到的一批，跟收到哪儿了一起记下
    func takeUnits(_ ops: [Sync.Op], token: Data?) throws {
        try tx {
            for r in ops where [.memo, .jot, .lore, .terms, .entry, .face, .paper, .film].contains(r.kind) {
                clock.see(r.tag)
                clock.see(r.stamp)
                guard let o = try unit(r.kind, r.id, in: r.chat) else { try write(Sync.Node(op: r, sent: true, out: true, applied: false)); continue }
                var m = o
                m.out = true
                guard o.op.tag != r.tag else { m.sent = true; try write(m); continue }
                var win = Sync.beats(r, o.op)      // 删掉的永远赢（应用里的一笔除外），再比谁后改
                if r.kind == .memo, !r.dead, !o.op.dead, let a = Sync.slip(o.op.body), let b = Sync.slip(r.body) {
                    let both = Sync.write(Sync.Slip.join(a, b))
                    if both != o.op.body, both != r.body {      // 两边各有对方没有的：另写一条
                        m.was += [o.op.tag, r.tag]
                        let t = clock.tick()
                        (m.op.tag, m.op.stamp, m.op.body, m.sent, m.applied) = (t, t, both, false, false)
                        try write(m)
                        continue
                    }
                    win = both == r.body && (both != o.op.body || r.tag > o.op.tag)
                } else if r.kind == .lore, !r.dead, !o.op.dead, r.body != o.op.body, r.stamp.hasPrefix("0000000000000-"), o.op.stamp.hasPrefix("0000000000000-") {
                    try spare(.lore, win ? o.op.body : r.body, win ? o.op.stamp : r.stamp, quiet: true)      // 两台从同一份备份来、各改过，同时打开的：说不准谁新，另一份也留着
                }
                if r.kind == .jot || r.kind == .lore, r.dead != o.op.dead {      // 一边删了、一边改过，删的那边没见过改好的：改好的换个编号留着。两台各留一回也是同一条
                    let (gone, kept) = r.dead ? (r, o.op) : (o.op, r)
                    if Sync.later(kept.stamp, gone.born) { try spare(r.kind, kept.body, kept.stamp, quiet: false) }
                }
                if r.kind == .face { try sparePrompt(win ? r : o.op, win ? o.op : r) }
                if win { m.was.append(o.op.tag); m.op = r; m.sent = true } else { m.was.append(r.tag) }
                if m.op.dead != o.op.dead || m.op.body != o.op.body { m.applied = false }
                if r.kind == .face, m.applied { m.mask = Sync.known(m.mask, r.born, r.stamp) }      // 没赢的那份也算见过了：以后照着现在的改，别处不用再留一回
                try write(m)
            }
            if let token { try put("token", token.base64EncodedString()) }
        }
    }

    /// 手记、知识库里换个编号另留一份。编号是算出来的、时间照原来那份：几台各留一回也还是同一条
    /// quiet：先停用着。说不准是不是旧的，不自己拿给 AI
    private func spare(_ k: Sync.Kind, _ body: String, _ when: String, quiet: Bool) throws {
        let salt = Sync.print(body), id: UUID, now: String
        if k == .jot, var j = try? JSONDecoder().decode(Jot.self, from: Data(body.utf8)) {
            j.id = Sync.derive(j.id, salt)
            (id, now) = (j.id, Sync.write(j))
        } else if k == .lore, var l = try? JSONDecoder().decode(Lore.self, from: Data(body.utf8)) {
            l.id = Sync.derive(l.id, salt)
            if quiet { l.on = false }
            (id, now) = (l.id, Sync.write(l))
        } else { return }
        guard try unit(k, id) == nil else { return }
        let t = clock.tick()
        try write(Sync.Node(op: Sync.Op(kind: k, chat: id, id: id, tag: t, stamp: when, born: t, body: now), applied: false))
    }

    /// 收来的、还没放进本机的
    func looseUnits() throws -> [Sync.Node] { try db.rows("SELECT * FROM nodes WHERE applied=0 AND kind IN ('M','J','K','W','P','C','V')").compactMap(SyncBook.read) }

    /// 放好了。face：放好以后本机那份的样子；lack：还有几处原话没找到。放的这会儿账又变了的不算，下一趟再放
    func laid(_ k: Sync.Kind, _ id: UUID, tag: String, face: String?, lack: Int = 0) throws {
        try tx {
            guard var n = try unit(k, id), n.op.tag == tag else { return }
            (n.applied, n.placed, n.face, n.mask, n.hush) = (true, face != nil, face ?? "", k == .memo || face == nil ? "" : k == .face ? Sync.known(n.mask, n.op.born, n.op.stamp) : n.op.stamp, lack)
            try write(n)
        }
    }

    /// 原话还没在这台上找全的那几条：它们的对话刚收到，再放一回
    func relook(_ chats: Set<String>) throws {
        guard !chats.isEmpty else { return }
        try tx {
            for var n in try db.rows("SELECT * FROM nodes WHERE kind='M' AND dead=0 AND applied=1 AND hush>0").compactMap(SyncBook.read) {
                guard let all = Sync.slip(n.op.body), all.cites.contains(where: { chats.contains($0.chat) }) else { continue }
                n.applied = false
                try write(n)
            }
        }
    }
}

// MARK: 记忆库

extension Vault {
    /// 动过没有：没变就不用一条条比
    func pulse() throws -> Int { try raw.one("SELECT total_changes() AS n")?["n"].i ?? 0 }

    /// 每条现在的短样子：第几版、归谁、说起过几次、几处原话。变了的才读全
    func sketch() throws -> [String: String] {
        var cited: [String: String] = [:], ears: [String: [String]] = [:], out: [String: String] = [:]
        for r in try raw.rows("SELECT item, count(*) AS c, max(rowid) AS m FROM quotes GROUP BY item") { cited[r["item"].s ?? ""] = "\(r["c"].i ?? 0).\(r["m"].i ?? 0)" }
        for r in try raw.rows("SELECT item, ai FROM heard ORDER BY item, ai") { ears[r["item"].s ?? "", default: []].append(r["ai"].s ?? "") }
        for r in try raw.rows("SELECT id, head, ai, scope, path, room, warm, times FROM items") {
            guard let id = r["id"].s else { continue }
            out[id] = [String(r["head"].i ?? 0), r["ai"].s ?? "", r["scope"].s ?? "", r["path"].s ?? "", r["room"].s ?? "", r["warm"].d.map { String($0) } ?? "", String(r["times"].i ?? 0), cited[id] ?? "", ears[id, default: []].joined(separator: ",")].joined(separator: "|")
        }
        return out
    }

    nonisolated struct Loose: Sendable { var row: Int, chat: String?, line: String, span: Range<Int> }
    /// 这几条的原话里，还没算过指纹的
    func unmarked(_ ids: [String]) throws -> [Loose] {
        try ids.flatMap { id in
            try raw.rows("SELECT rowid AS k, chat, message, start, end FROM quotes WHERE item=? AND source='chat' AND mark IS NULL", [.text(id)]).map {
                Loose(row: $0["k"].i ?? 0, chat: $0["chat"].s, line: $0["message"].s ?? "", span: ($0["start"].i ?? 0)..<max($0["start"].i ?? 0, $0["end"].i ?? 0))
            }
        }
    }
    /// 空的是找不到那句了：不传，也不再找
    func mark(_ all: [(row: Int, mark: String)]) throws { try inTx { for one in all { try raw.run("UPDATE quotes SET mark=? WHERE rowid=?", .text(one.mark), Val(one.row)) } } }

    /// 一条现在的样子。忘掉了的回 nil
    func slips(_ ids: [String]) throws -> [String: Sync.Slip] { try inTx { try ids.reduce(into: [:]) { $0[$1] = try slipIn($1) } } }

    private func slipIn(_ id: String) throws -> Sync.Slip? {
        guard let i = try raw.one("SELECT i.ai, i.path, i.room, i.warm, i.times, i.made, s.kind AS k, s.name FROM items i JOIN scopes s ON s.id=i.scope WHERE i.id=?", .text(id)) else { return nil }
        let rows = try raw.rows("SELECT * FROM versions WHERE item=? ORDER BY rev", [.text(id)])
        guard let head = rows.last, head["status"].s != Memo.Status.forgotten.rawValue else { return nil }
        var revs: [Sync.Slip.Rev] = [], last: Int64 = 0, ticks: [Int: String] = [:]
        for r in rows {
            let rev = r["rev"].i ?? 0
            var v = Sync.Slip.Rev(action: r["action"].s ?? "", status: r["status"].s ?? "", by: r["by"].s ?? "", reason: r["reason"].s, at: r["at"].d ?? 0,
                                  text: r["text"].s ?? "", subject: r["subject"].s ?? "", kind: r["kind"].s ?? "", mode: r["mode"].s ?? "", lasting: r["lasting"].s ?? "", condition: r["condition"].s,
                                  proof: r["proof"].s ?? "", review: r["review"].s ?? "", proactive: r["proactive"].on, pinned: r["pinned"].on,
                                  occurred: r["occurred"].s, from: r["valid_from"].s, to: r["valid_to"].s, cues: r["cues"].s)
            if let t = r["tick"].s { v.tick = t } else {
                v.tick = Sync.tick(id, rev, v, after: last)
                try raw.run("UPDATE versions SET tick=? WHERE item=? AND rev=?", .text(v.tick), .text(id), Val(rev))
            }
            last = max(last, Sync.ms(v.tick))
            ticks[rev] = v.tick
            revs.append(v)
        }
        let cites = try raw.rows("SELECT rev, chat, message, start, end, mark FROM quotes WHERE item=? AND source='chat' AND mark != ''", [.text(id)]).compactMap { q -> Sync.Slip.Cite? in
            guard let t = ticks[q["rev"].i ?? 0], let c = q["chat"].s, let a = q["start"].i, let b = q["end"].i, b > a else { return nil }
            return .init(tick: t, chat: c, line: q["message"].s ?? "", size: b - a, mark: q["mark"].s ?? "")
        }
        let heard = try raw.rows("SELECT ai FROM heard WHERE item=? ORDER BY ai", [.text(id)]).compactMap { $0["ai"].s }
        return Sync.Slip(made: i["made"].d ?? 0, place: .init(ai: i["ai"].s ?? "", project: i["k"].s == "project" ? i["name"].s : nil, path: i["path"].s, room: i["room"].s, heard: heard),
                         warm: i["warm"].d, times: i["times"].i ?? 0, revs: revs, cites: Set(cites).sorted { $0.key < $1.key })
    }

    nonisolated enum Fate: Sendable { case gone, same, added, changed }
    /// 别的设备上的合进来，拿这一刻库里的样子合：刚又改了的也不会丢。
    /// held：上回看的时候它归在哪。这会儿又在这台上挪了的，归属先不动，下一趟这边的会传出去
    /// spots：原话在这台上的位置。veiled：盖住了新的原话
    func graft(_ id: String, _ far: Sync.Slip, held: Sync.Slip.Place?, spots: [Sync.Slip.Cite: [Range<Int>]]) throws -> (fate: Fate, now: Sync.Slip?, veiled: Bool) {
        try inTx {
            let known = try raw.one("SELECT 1 AS y FROM items WHERE id=?", .text(id)) != nil, mine = try slipIn(id)
            guard mine != nil || !known else { return (.gone, nil, false) }      // 这台刚忘掉的
            let all = mine.map { Sync.Slip.join($0, far) } ?? far
            guard !all.revs.isEmpty else { return (.same, mine, false) }
            if mine == nil {
                try raw.run("INSERT INTO items(id, ai, scope, path, head, made) VALUES (?, ?, ?, ?, 0, ?)", .text(id), .text(far.place.ai), .text(try scopeIn(far.place.project)), Val(far.place.path), .real(far.made))
            }
            let had = mine?.revs.map(\.tick) ?? [], want = all.revs.map(\.tick)
            var changed = had != want
            if changed {
                var quotes: [(tick: String, row: DbRow)] = []
                if !want.starts(with: had) {      // 插在中间：第几版重新编，原话跟着
                    quotes = try raw.rows("SELECT * FROM quotes WHERE item=? ORDER BY rowid", [.text(id)]).compactMap { q in (q["rev"].i ?? 0) >= 1 && (q["rev"].i ?? 0) <= had.count ? (had[(q["rev"].i ?? 1) - 1], q) : nil }
                    try raw.run("DELETE FROM quotes WHERE item=?", .text(id))
                    try raw.run("DELETE FROM versions WHERE item=?", .text(id))
                }
                let from = want.starts(with: had) ? had.count : 0
                for (i, v) in all.revs.enumerated() where i >= from { try lay(id, i + 1, v) }
                for q in quotes {
                    guard let at = want.firstIndex(of: q.tick) else { continue }
                    try raw.rows("INSERT INTO quotes(item, rev, source, chat, message, start, end, mark) VALUES (?, ?, ?, ?, ?, ?, ?, ?)", [.text(id), Val(at + 1), q.row["source"], q.row["chat"], q.row["message"], q.row["start"], q.row["end"], q.row["mark"]])
                }
                try raw.run("UPDATE items SET head=? WHERE id=?", Val(want.count), .text(id))
                if vecs { try raw.run("DELETE FROM memo_vec WHERE item=?", .text(id)) }
            }
            // 现在这一版是别处来的：归属跟着它走，哪怕这会儿在这台上刚挪过（那是照旧的那版挪的）。还是同一版：这台没挪过才换
            let shift = want.last != far.revs.last?.tick ? false : want.last != had.last ? true : mine?.place == held && far.place != held
            if shift {
                changed = true
                try raw.run("UPDATE items SET ai=?, scope=?, path=?, room=? WHERE id=?", .text(far.place.ai), .text(try scopeIn(far.place.project)), Val(far.place.path), Val(far.place.room), .text(id))
                try raw.run("DELETE FROM heard WHERE item=?", .text(id))
                for a in far.place.heard { try raw.run("INSERT OR IGNORE INTO heard(item, ai) VALUES (?, ?)", .text(id), .text(a)) }
            }
            try raw.run("UPDATE items SET warm=?, times=? WHERE id=?", all.warm.map { Val($0) } ?? .null, Val(all.times), .text(id))
            for (c, all) in spots { for at in all {
                guard let rev = want.firstIndex(of: c.tick) else { continue }
                if try raw.one("SELECT 1 AS y FROM quotes WHERE item=? AND rev=? AND source='chat' AND message=? AND start=? AND end=?", .text(id), Val(rev + 1), .text(c.line), Val(at.lowerBound), Val(at.upperBound)) != nil { continue }
                try raw.rows("INSERT INTO quotes(item, rev, source, chat, message, start, end, mark) VALUES (?, ?, 'chat', ?, ?, ?, ?, ?)", [.text(id), Val(rev + 1), .text(c.chat), .text(c.line), Val(at.lowerBound), Val(at.upperBound), .text(c.mark)])
            } }
            var veiled = false
            if let off = all.revs.lastIndex(where: { $0.action == Memo.Action.revoke.rawValue }) {      // 说过「不算了」：到那一版为止的原话都盖住
                try raw.run("INSERT OR IGNORE INTO masks(source, message, start, end) SELECT source, message, start, end FROM quotes WHERE item=? AND rev<=?", .text(id), Val(off + 1))
                veiled = raw.changes > 0
                if veiled { try noteMasked() }
            }
            try index(id)
            var now = try slipIn(id)
            if let mine, let held, !shift, mine.place != held { now?.place = held }      // 这台上刚挪过归属、还没记进账：下一趟照样看得出来
            return (mine == nil ? .added : changed ? .changed : .same, now, veiled)
        }
    }

    private func lay(_ id: String, _ rev: Int, _ v: Sync.Slip.Rev) throws {
        try raw.rows("""
        INSERT INTO versions(item, rev, action, status, text, subject, kind, mode, lasting, condition, proof, review, proactive, pinned,
            occurred, valid_from, valid_to, by, reason, at, cues, tick) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """, [.text(id), Val(rev), .text(v.action), .text(v.status), .text(v.text), .text(v.subject), .text(v.kind), .text(v.mode), .text(v.lasting), Val(v.condition), .text(v.proof), .text(v.review),
              Val(v.proactive), Val(v.pinned), Val(v.occurred), Val(v.from), Val(v.to), .text(v.by), Val(v.reason), .real(v.at), Val(v.cues), .text(v.tick)])
    }
}
