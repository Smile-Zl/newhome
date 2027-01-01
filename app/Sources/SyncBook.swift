import Foundation

/// 同步的账本：每句话、每段对话现在算哪一版，传没传、放没放，收到哪儿了。一个小 SQLite，放在 chats 外面：不进备份，也不跟着备份换。
/// 内容、待传的、收到哪儿了一起提交：半路被关掉，要么都算，要么都不算。
actor SyncBook {
    let db: Db      // SyncUnits 里也用
    var clock: Sync.Clock

    /// protect：里面有记忆的那本，跟记忆库一样只在解锁时能读
    init(_ file: URL, protect: Bool = false) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let db = try Db(path: file.path(percentEncoded: false), protect: protect)
        try db.exec("PRAGMA journal_mode=WAL; PRAGMA secure_delete=ON;")      // 盖住、删掉的字不留在空页里
        if try db.one("PRAGMA user_version")?["user_version"].i != 1 {      // 发出去以前的样子：扔掉。以后账本再变，要一列列搬过来，不能扔：待删的、账户都在里面
            for t in ["nodes", "trash", "chats", "files", "held", "meta"] { try db.exec("DROP TABLE IF EXISTS " + t) }
            try db.exec("PRAGMA user_version=1")
        }
        try db.exec("""
        CREATE TABLE IF NOT EXISTS nodes(kind TEXT NOT NULL, chat TEXT NOT NULL, id TEXT NOT NULL, tag TEXT NOT NULL, stamp TEXT NOT NULL, born TEXT NOT NULL, dead INT NOT NULL, veil INT NOT NULL, parent TEXT, mid INT NOT NULL,
          body TEXT NOT NULL, face TEXT NOT NULL, mask TEXT NOT NULL, hush INT NOT NULL, sent INT NOT NULL, out INT NOT NULL, applied INT NOT NULL, placed INT NOT NULL, PRIMARY KEY(kind, chat, id)) WITHOUT ROWID;
        CREATE INDEX IF NOT EXISTS unsent ON nodes(tag) WHERE sent=0;
        CREATE INDEX IF NOT EXISTS unplaced ON nodes(chat) WHERE applied=0;
        CREATE TABLE IF NOT EXISTS trash(name TEXT PRIMARY KEY, kind TEXT, chat TEXT, id TEXT) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS chats(id TEXT PRIMARY KEY, sig TEXT, doubt TEXT) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS files(name TEXT NOT NULL, chat TEXT NOT NULL, up INT NOT NULL DEFAULT 0, want INT NOT NULL DEFAULT 0, tries INT NOT NULL DEFAULT 0, next REAL NOT NULL DEFAULT 0, PRIMARY KEY(name, chat)) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS held(id TEXT PRIMARY KEY) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS meta(k TEXT PRIMARY KEY, v TEXT) WITHOUT ROWID;
        """)
        func kept(_ k: String) throws -> String? { try db.one("SELECT v FROM meta WHERE k=?", .text(k))?["v"].s }
        let device: String
        if let d = try kept("device") { device = d } else {
            device = String(UUID().uuidString.replacing("-", with: "").prefix(8)).lowercased()
            try db.run("INSERT INTO meta VALUES('device', ?)", .text(device))
        }
        self.db = db
        clock = Sync.Clock(ms: Int64(try kept("ms") ?? "") ?? 0, n: Int(try kept("n") ?? "") ?? 0, device: device)
    }

    func meta(_ k: String) throws -> String? { try db.one("SELECT v FROM meta WHERE k=?", .text(k))?["v"].s }
    func set(_ k: String, _ v: String?) throws { try put(k, v) }
    func put(_ k: String, _ v: String?) throws {
        if let v { try db.run("INSERT INTO meta VALUES(?,?) ON CONFLICT(k) DO UPDATE SET v=excluded.v", .text(k), .text(v)) } else { try db.run("DELETE FROM meta WHERE k=?", .text(k)) }
    }

    /// 一整件事，连同走到哪儿的钟
    func tx<T>(_ body: () throws -> T) throws -> T {
        let was = clock
        do {
            return try db.tx {
                let r = try body()
                if clock != was { try put("ms", String(clock.ms)); try put("n", String(clock.n)) }
                return r
            }
        } catch { clock = was; throw error }
    }

    // MARK: 读写一行

    static func read(_ r: DbRow) -> Sync.Node? {
        guard let k = r["kind"].s.flatMap(Sync.Kind.init), let c = r["chat"].s.flatMap(UUID.init(uuidString:)), let i = r["id"].s.flatMap(UUID.init(uuidString:)) else { return nil }
        let op = Sync.Op(kind: k, chat: c, id: i, tag: r["tag"].s ?? "", stamp: r["stamp"].s ?? "", born: r["born"].s ?? "", dead: r["dead"].on, veil: r["veil"].i ?? 0, parent: r["parent"].s.flatMap(UUID.init(uuidString:)), mid: r["mid"].on, body: r["body"].s ?? "")
        return Sync.Node(op: op, face: r["face"].s ?? "", mask: r["mask"].s ?? "", hush: r["hush"].i ?? 0, sent: r["sent"].on, out: r["out"].on, applied: r["applied"].on, placed: r["placed"].on)
    }
    func write(_ n: Sync.Node) throws {
        let o = n.op
        try db.rows("INSERT INTO nodes VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(kind,chat,id) DO UPDATE SET tag=excluded.tag, stamp=excluded.stamp, born=excluded.born, dead=excluded.dead, veil=excluded.veil, parent=excluded.parent, mid=excluded.mid, body=excluded.body, face=excluded.face, mask=excluded.mask, hush=excluded.hush, sent=excluded.sent, out=excluded.out, applied=excluded.applied, placed=excluded.placed",
                    [.text(o.kind.rawValue), .text(o.chat.uuidString), .text(o.id.uuidString), .text(o.tag), .text(o.stamp), .text(o.born), Val(o.dead), Val(o.veil), Val(o.parent?.uuidString), Val(o.mid), .text(o.body), .text(n.face), .text(n.mask), Val(n.hush), Val(n.sent), Val(n.out), Val(n.applied), Val(n.placed)])
        for s in n.was where s != o.tag { try db.run("INSERT OR IGNORE INTO trash VALUES(?,?,?,?)", .text(Sync.Op.name(o.kind, o.id, s)), .text(o.kind.rawValue), .text(o.chat.uuidString), .text(o.id.uuidString)) }
    }
    private func lines(_ chat: UUID) throws -> [UUID: Sync.Node] {
        Dictionary(try db.rows("SELECT * FROM nodes WHERE kind='L' AND chat=?", [.text(chat.uuidString)]).compactMap(SyncBook.read).map { ($0.op.id, $0) }, uniquingKeysWith: { a, _ in a })
    }
    private func talkIn(_ chat: UUID) throws -> Sync.Node? { try db.one("SELECT * FROM nodes WHERE kind='T' AND chat=?", .text(chat.uuidString)).flatMap(SyncBook.read) }
    /// 跟原来不一样的才写
    private func store(_ now: [UUID: Sync.Node], was: [UUID: Sync.Node]) throws { for (k, n) in now where was[k] != n { try write(n) } }

    func nodes(_ chat: UUID) throws -> [UUID: Sync.Node] { try lines(chat) }
    func talk(_ chat: UUID) throws -> Sync.Node? { try talkIn(chat) }

    // MARK: 扫

    /// 上回扫这段时文件长什么样
    func sigs() throws -> [UUID: String] {
        Dictionary(try db.rows("SELECT id, sig FROM chats WHERE sig IS NOT NULL").compactMap { r in r["id"].s.flatMap(UUID.init(uuidString:)).map { ($0, r["sig"].s ?? "") } }, uniquingKeysWith: { a, _ in a })
    }

    /// 这段刚扫的不算，下一趟重读
    func reread(_ chat: UUID) throws { try db.run("UPDATE chats SET sig=NULL WHERE id=?", .text(chat.uuidString)) }

    /// 把一段现在的样子记进账。一次少了太多句的先不信：隔一趟再读，还是同一个样子才算
    @discardableResult func scan(_ s: SyncDesk.Shot) throws -> Sync.Found {
        let (chat, rows, files, body, sig) = (s.chat, s.rows, s.files, s.talk, s.sig)
        return         try tx {
            let had = try talkIn(chat)
            guard had?.op.dead != true else { return .same }      // 整段已经删了：等会儿放的时候处理
            let was = try lines(chat)
            var now = was
            if let put = try laying(chat), rows.contains(where: { put[$0.id] != nil }) {      // 上回写进了文件、没来得及记账就被关掉：先补上。不补的话，对方接着删掉其中一句，会当成从没放过、又补回来
                for (id, face) in put { if var n = now[id], !n.op.dead, !n.placed { (n.placed, n.face) = (true, face); now[id] = n } }
            }
            let doubt = try db.one("SELECT doubt FROM chats WHERE id=?", .text(chat.uuidString))?["doubt"].s
            let found = Sync.scan(rows, &now, chat: chat, &clock, sure: doubt == sig)
            guard found != .doubtful else {
                try db.run("INSERT INTO chats(id, doubt) VALUES(?,?) ON CONFLICT(id) DO UPDATE SET doubt=excluded.doubt", .text(chat.uuidString), .text(sig))
                return found
            }
            try store(now, was: was)
            let used = Set(files.values.flatMap { $0 })
            for (id, n) in now where n.op.dead {      // 删了的那几句带的图和录音：没别处用着的，iCloud 上的也拿掉
                guard let o = was[id], !o.op.dead else { continue }
                for f in Sync.read(o.op.body).map(Sync.files) ?? [] where !used.contains(f) && !MemeBox.ok(f) {
                    try db.run("DELETE FROM files WHERE name=?", .text(f))
                    try db.run("INSERT OR IGNORE INTO trash VALUES(?,'L',?,?)", .text("F" + f), .text(chat.uuidString), .text(id.uuidString))
                }
            }
            for r in rows where now[r.id]?.sent == false {
                for f in files[r.id] ?? [] { try db.run("INSERT OR IGNORE INTO files(name, chat, up) VALUES(?1,?2,EXISTS(SELECT 1 FROM files WHERE name=?1 AND up=1))", .text(f), .text(chat.uuidString)) }
            }      // 新说的带着文件：等着传
            let face = Sync.print(body)
            if var t = had {
                if t.face != face {
                    if t.op.body != body, !t.face.isEmpty || t.applied {
                        let old = t.op.stamp
                        Sync.touch(&t, body, &clock)
                        if let w = s.turned, Sync.later(stamp(w), old) { t.op.stamp = stamp(w); clock.see(t.op.stamp) }
                    }
                    (t.face, t.placed) = (face, true)
                    try write(t)
                }
            } else {
                let s = clock.tick()
                try write(Sync.Node(op: Sync.Op(kind: .talk, chat: chat, id: chat, tag: s, stamp: s, born: s, body: body), face: face, placed: true))
            }
            try db.run("INSERT INTO chats(id, sig) VALUES(?,?) ON CONFLICT(id) DO UPDATE SET sig=excluded.sig, doubt=NULL", .text(chat.uuidString), .text(sig))
            try lay(nil, chat)
            return found
        }
    }

    /// 正要把哪几句头一回写进文件、写的是什么样（指纹）：写以前先记下，记完账划掉
    private func laying(_ chat: UUID) throws -> [UUID: String]? { try meta("laying." + chat.uuidString).flatMap { try? JSONDecoder().decode([UUID: String].self, from: Data($0.utf8)) } }
    func lay(_ faces: [UUID: String]?, _ chat: UUID) throws { try put("laying." + chat.uuidString, faces.flatMap { $0.isEmpty ? nil : Sync.write($0) }) }

    /// 对方点了删除整段：账上只留一条「删了」，里面每句的记录等着从 iCloud 上拿掉
    /// ids：点删除的时候文件里有哪几句
    func kill(_ chat: UUID, seen ids: [UUID]) throws {
        try tx {
            let had = try talkIn(chat), at = clock.tick()
            guard had?.op.dead != true else { return }
            let seen = Sync.pack(ids + (try lines(chat).keys))      // 还没来得及登记就删了：也留一条，不然别的设备上有的话又回来了
            var t = had ?? Sync.Node(op: Sync.Op(kind: .talk, chat: chat, id: chat, tag: at, stamp: at, born: at))
            t = Sync.bury(t, &clock)
            t.op.body = seen
            try write(t)
            try clear(chat, files: true)
        }
    }

    /// 一段的每一句从账上拿掉，iCloud 上的也等着拿掉。files：连同它们带的图（救出来另开一段的还要用，那台不删）
    private func clear(_ chat: UUID, files: Bool) throws {
        for n in try lines(chat).values {
            try db.run("INSERT OR IGNORE INTO trash VALUES(?,'T',?,?)", .text(n.op.name), .text(chat.uuidString), .text(chat.uuidString))
            for f in files ? Sync.read(n.op.body).map(Sync.files) ?? [] : [] where !MemeBox.ok(f) {
                try db.run("DELETE FROM files WHERE name=?", .text(f))
                try db.run("INSERT OR IGNORE INTO trash VALUES(?,'T',?,?)", .text("F" + f), .text(chat.uuidString), .text(chat.uuidString))
            }
        }
        try db.run("UPDATE trash SET kind='T', id=chat WHERE kind='L' AND chat=?", .text(chat.uuidString))      // 本来等某一句传稳了才删的：改成等「删了」那条传稳
        try db.run("DELETE FROM nodes WHERE kind='L' AND chat=?", .text(chat.uuidString))
        try db.run("DELETE FROM chats WHERE id=?", .text(chat.uuidString))
        try lay(nil, chat)
    }

    // MARK: 收

    func token() throws -> Data? { try meta("token").flatMap { Data(base64Encoded: $0) } }
    func forgetToken() throws { try put("token", nil) }

    /// 收到的一批，跟收到哪儿了一起记下
    func take(_ ops: [Sync.Op], token: Data?) throws {
        try tx {
            for (chat, some) in Dictionary(grouping: ops, by: \.chat) {
                let t0 = try talkIn(chat)
                var t = t0.map { [chat: $0] } ?? [:]
                for o in some where o.kind == .talk { Sync.take(o, &t, &clock) }
                if let n = t[chat], n != t0 { try write(n) }
                let was = try lines(chat)
                var now = was
                for o in some where o.kind == .line {
                    if t[chat]?.op.dead == true {      // 整段都删了，这句是另一台没来得及知道时传的：不要，顺手从 iCloud 上拿掉
                        clock.see(o.stamp)
                        if now[o.id] == nil { try db.run("INSERT OR IGNORE INTO trash VALUES(?,'T',?,?)", .text(o.name), .text(chat.uuidString), .text(chat.uuidString)); continue }
                    }
                    Sync.take(o, &now, &clock)
                }
                try store(now, was: was)
            }
            if let token { try put("token", token.base64EncodedString()) }
        }
    }

    // MARK: 放

    /// 有收来的、还没放进文件的是哪几段
    func loose() throws -> [UUID] { try db.rows("SELECT DISTINCT chat FROM nodes WHERE applied=0").compactMap { $0["chat"].s.flatMap(UUID.init(uuidString:)) } }

    /// 放好了，写稳了。done：哪几句已经在文件里（或者该没的没了）；rows：它们现在的投影。算的那会儿账又变过的不算
    func laid(_ chat: UUID, _ nodes: [UUID: Sync.Node], done: Set<UUID>, rows: [Sync.Row], talk: Sync.Node?, talkFace: String, sig: String?, want: [String]) throws {
        try tx {
            let now = try lines(chat), rows = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for id in done {
                guard var n = now[id], n.op.tag == nodes[id]?.op.tag else { continue }
                (n.applied, n.placed) = (true, !n.op.dead)
                if n.op.dead { n.face = "" } else if let r = rows[id] { Sync.square(&n, r, &clock) }
                if n != now[id] { try write(n) }
            }
            if var t = try talkIn(chat), let talk, t.op.tag == talk.op.tag, !t.op.dead {
                (t.applied, t.placed, t.face) = (true, true, Sync.print(talkFace))
                try write(t)
            }
            for f in want { try db.run("INSERT INTO files(name, chat, up, want) VALUES(?,?,1,1) ON CONFLICT(name, chat) DO UPDATE SET want=1", .text(f), .text(chat.uuidString)) }
            try db.run("INSERT INTO chats(id, sig) VALUES(?,?) ON CONFLICT(id) DO UPDATE SET sig=excluded.sig, doubt=NULL", .text(chat.uuidString), Val(sig))
            try lay(nil, chat)
        }
    }

    /// 文件没了，对方又没点过删除：照账上的再放一遍
    func lose(_ chat: UUID) throws {
        try tx {
            try db.run("UPDATE nodes SET applied=0, placed=0, face='' WHERE chat=? AND dead=0", .text(chat.uuidString))
            try db.run("DELETE FROM chats WHERE id=?", .text(chat.uuidString))
        }
    }

    /// 整段在别的设备上删了：那台删的时候没见过的，是哪几句（要另开一段留着）。照编号认，不照时间：传漏过一句、从旧备份来的，时间都说明不了
    /// 别的设备说的不管：由说的那台自己留
    func castaways(_ chat: UUID, among ids: [UUID]) throws -> Set<UUID> {
        guard let t = try talkIn(chat), t.op.dead else { return [] }
        let seen = Sync.seen(t.op.body), known = try lines(chat)
        return Set(ids.filter { id in
            if seen.contains(Sync.short(id)) { return false }
            guard let n = known[id] else { return true }      // 刚说的，还没登记
            return !n.op.dead && Sync.author(n.op.born) == clock.device
        })
    }

    /// 别的设备删掉的那一段，本机也收好了
    func buried(_ chat: UUID) throws {
        try tx {
            guard var t = try talkIn(chat), t.op.dead else { return }
            (t.applied, t.placed) = (true, false)
            try write(t)
            try clear(chat, files: false)
        }
    }

    // MARK: 发

    /// 这一趟没核对成的那几段（正在回、刚又忘掉了什么）：手上记着的可能是旧样子，先不传
    func hold(_ chats: Set<UUID>) throws {
        try tx {
            try db.run("DELETE FROM held")
            for c in chats { try db.run("INSERT INTO held VALUES(?)", .text(c.uuidString)) }
        }
    }

    /// 等着传的，先登记的在前
    func outbox(_ most: Int, bytes: Int) throws -> [Sync.Op] {
        var out: [Sync.Op] = [], size = 0
        for r in try db.rows("SELECT * FROM nodes WHERE sent=0 AND chat NOT IN (SELECT id FROM held) ORDER BY tag LIMIT ?", [Val(most)]) {
            guard let n = SyncBook.read(r) else { continue }
            size += n.op.body.utf8.count + 300
            if !out.isEmpty, size > bytes { break }
            out.append(n.op)
        }
        return out
    }
    /// 传稳了的。传的这会儿又变了的，编号对不上，下一趟再传
    func sent(_ ops: [Sync.Op]) throws {
        try tx { for o in ops { try db.rows("UPDATE nodes SET sent=1, out=1 WHERE kind=? AND chat=? AND id=? AND tag=?", [.text(o.kind.rawValue), .text(o.chat.uuidString), .text(o.id.uuidString), .text(o.tag)]) } }
    }
    /// 可以从 iCloud 上删的旧记录：顶替它的那条已经传稳了。没赢的 Prompt、应用要等另存的那份也传稳。忘掉的记忆不等：iCloud 满了传不上去，也先把字拿掉（记忆库里一直记着它忘掉了，丢不了）
    func stale(_ most: Int) throws -> [String] {
        try db.rows("SELECT t.name AS name FROM trash t LEFT JOIN nodes n ON n.kind=t.kind AND n.chat=t.chat AND n.id=t.id WHERE n.sent IS NULL OR n.sent=1 AND (t.kind NOT IN ('P','A') OR NOT EXISTS(SELECT 1 FROM nodes k WHERE k.kind IN ('K','A') AND k.sent=0)) OR n.kind='M' AND n.dead=1 LIMIT ?", [Val(most)]).compactMap { $0["name"].s }
    }
    func swept(_ names: [String]) throws { try tx { for n in names { try db.run("DELETE FROM trash WHERE name=?", .text(n)) } } }

    /// 等着传的文件、等着取的文件。没成的越往后隔得越久再试，不挡着别的
    func rising(_ most: Int, _ now: Date = .now) throws -> [String] {
        try db.rows("SELECT DISTINCT name FROM files WHERE up=0 AND next<=? AND chat NOT IN (SELECT id FROM held) LIMIT ?", [Val(now.timeIntervalSince1970), Val(most)]).compactMap { $0["name"].s }
    }
    func wanted(_ most: Int, _ now: Date = .now) throws -> [String] {
        try db.rows("SELECT DISTINCT name FROM files WHERE want=1 AND next<=? ORDER BY tries LIMIT ?", [Val(now.timeIntervalSince1970), Val(most)]).compactMap { $0["name"].s }
    }
    func risen(_ names: Set<String>) throws { try tx { for n in names { try db.run("UPDATE files SET up=1, tries=0, next=0 WHERE name=?", .text(n)) } } }
    func fetched(_ names: Set<String>) throws { try tx { for n in names { try db.run("UPDATE files SET want=0, tries=0, next=0 WHERE name=?", .text(n)) } } }
    func later(_ names: some Sequence<String> & Sendable, _ now: Date = .now) throws {
        try tx { for n in names { try db.run("UPDATE files SET tries=tries+1, next=?+MIN(3600, 15*(1<<MIN(tries, 8))) WHERE name=?", Val(now.timeIntervalSince1970), .text(n)) } }
    }
    func retry() throws { try db.run("UPDATE files SET next=0") }

    /// 还有几样没对完：没传的话、没传没取的图。held 的那几段不算
    func left() throws -> Int {
        func n(_ sql: String) throws -> Int { try db.one(sql)?["n"].i ?? 0 }
        return try n("SELECT count(*) AS n FROM nodes WHERE sent=0 AND chat NOT IN (SELECT id FROM held)") + n("SELECT count(DISTINCT name) AS n FROM files WHERE (up=0 OR want=1) AND chat NOT IN (SELECT id FROM held)")
    }
}
