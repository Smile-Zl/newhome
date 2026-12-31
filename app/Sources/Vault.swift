import Foundation

/// 记住的一件事，现在的样子。改过几次都在 history 里。
nonisolated struct Memo: Sendable, Identifiable, Equatable {
    enum Subject: String, Codable, Sendable, CaseIterable { case user, ai, us, unknown }      // 关于谁：对方、AI 自己、两个人
    enum Kind: String, Codable, Sendable, CaseIterable { case event, fact, preference, inference, agreement, state, boundary, unknown }
    enum Mode: String, Codable, Sendable, CaseIterable { case real, roleplay, hypothetical, quote, unknown }      // 真事、戏里、假如、引用
    enum Lasting: String, Codable, Sendable, CaseIterable { case once, period, ongoing, unknown }
    enum Proof: String, Codable, Sendable, CaseIterable { case selfSaid = "self_said", tool = "tool_verified", reported, inferred, imported = "imported_unverified", edited = "user_edit" }
    enum Review: String, Codable, Sendable, CaseIterable { case accepted, pending, disputed }
    enum Status: String, Codable, Sendable, CaseIterable { case active, ended, revoked, forgotten }
    enum Action: String, Codable, Sendable, CaseIterable { case create, correct, update, revoke, forget, imported = "import", edit }

    /// 一条记忆的内容和它的边界
    struct Facts: Sendable, Equatable {
        var text: String
        var subject = Subject.unknown
        var kind = Kind.unknown
        var mode = Mode.unknown
        var lasting = Lasting.unknown
        var condition: String?      // 什么时候适用，比如「角色扮演时」
        var proof = Proof.inferred
        var review = Review.accepted
        var proactive = true        // 聊到相关的会自己想起来
        var pinned = false          // 每次都带着
        var occurred: String?       // 发生在什么时候，只知道日期就只写日期
        var validFrom: String?
        var validTo: String?
        var cues: String?           // 联想词：聊到什么该想起它，空格隔开
    }

    struct Version: Sendable, Equatable {
        var rev: Int
        var action: Action
        var status: Status
        var facts: Facts
        var by: String
        var reason: String?
        var at: Date
    }

    var id: String
    var n: Int                // 给人和模型看的短编号，不会变
    var ai: String
    var scope: String
    var project: String?      // nil 是日常
    var path: String?         // 本子上的位置
    var legacy: Int?          // 以前的编号
    var head: Version
    var room: String? = nil      // 在哪个群里说的（群聊的编号）。单独聊的是 nil
    var warm: Date? = nil        // 最近一次又说起这件事
    var times = 0                // 又说起过几次
    var heard: [String] = []     // 当时在场、听见了的几家。在群里说的可是谁也没写：这个群自己的事，只在群里用

    var rev: Int { head.rev }
    var text: String { head.facts.text }
    var status: Status { head.status }

    /// 记得多牢，1 是刚说的，越久越淡。一时的事两周淡一半，喜好、说定的能放一年；反复说起的淡得慢，再说一次就又新鲜了。
    /// 碰不得的、每次都带的、对方亲手写的不淡
    func strength(_ now: Date = .now) -> Double {
        let f = head.facts
        if f.pinned || f.proof == .edited || f.kind == .boundary { return 1 }
        let days = max(0, now.timeIntervalSince(max(head.at, warm ?? head.at)) / 86_400)
        let half: Double = switch (f.kind, f.lasting) {
        case (_, .ongoing): 365      // 说明了是一直的：什么类型都放得久
        case (_, .once), (.event, _), (.state, _): 14
        case (_, .period): 30
        case (.preference, _), (.agreement, _): 365
        case (.fact, _): 240
        default: 90
        }
        return pow(0.5, days / (half * (1 + 0.6 * Double(min(times, 5)))))
    }

    /// 淡得差不多了：不自己冒出来，问起来还翻得到
    static let faint = 0.06
    var faded: Bool { status == .active && strength() < Memo.faint }
}

/// 原话在哪：哪段聊天的哪句话，第几个字节到第几个字节
nonisolated struct Quote: Sendable, Equatable {
    var source: String      // chat：这个 app 里的聊天；别的是导进来的档案
    var chat: String?
    var message: String
    var start: Int
    var end: Int
}

nonisolated enum VaultError: Error, Sendable, Equatable {
    case conflict(Int)      // 别处先改了，现在是第几版
    case missing
    case bad(String)

    var words: String {
        switch self {
        case .conflict: String(localized: "此记忆刚刚已被修改，请先查看当前内容")
        case .missing: String(localized: "找不到此记忆")
        case .bad(let s): s
        }
    }
}

/// 记忆库：一个 SQLite 文件，只在自己的队列上动。事务里不 await。
actor Vault {
    private let queue = DispatchSerialQueue(label: "vault")
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }
    private let db: Db
    nonisolated let canSearch: Bool      // 这台机器的 SQLite 带不带全文检索
    var moving = false                   // 正在搬家，同时只搬一个
    var indexed = true                   // 检索表补完了没有；没补完先一句句对
    var vecs = false                     // 句向量表建了没有（按意思找第一次用时才建）
    nonisolated static let daily = "daily"

    init(at dir: URL, protect: Bool = true) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: protect ? [.protectionKey: FileProtectionType.complete] : nil)
        let db = try Db(path: dir.appending(path: "vault.sqlite").path(percentEncoded: false), protect: protect)
        guard try db.one("PRAGMA journal_mode=WAL")?["journal_mode"].s == "wal" else { throw VaultError.bad("记忆库开不了 WAL") }
        try db.exec("PRAGMA synchronous=FULL; PRAGMA foreign_keys=ON;")
        canSearch = Vault.probe(db)
        try Vault.build(db, search: canSearch)
        vecs = (try? db.one("SELECT count(*) AS n FROM sqlite_master WHERE type='table' AND name='memo_vec'")?["n"].i) == 1
        self.db = db
        // 刚升级、刚恢复备份：检索表是空的，补完以前先一条条对
        indexed = !canSearch || (try? db.one("SELECT (SELECT count(*) FROM memo_fts) = (SELECT count(*) FROM items i JOIN versions v ON v.item=i.id AND v.rev=i.head WHERE v.status='active' AND v.text != '') AS y")?["y"].i) == 1
    }

    /// 跑一遍建表、插一句、搜一下，成了才算有全文检索
    nonisolated private static func probe(_ db: Db) -> Bool {
        do {
            try db.exec("CREATE VIRTUAL TABLE temp.probe USING fts5(a, " + Vault.tokenizer + ")")
            defer { try? db.exec("DROP TABLE temp.probe") }
            try db.run("INSERT INTO temp.probe(a) VALUES (?)", .text("莫干 干山 café ภาษาไทย"))
            let hit = { (q: String) in try db.one("SELECT count(*) AS n FROM temp.probe WHERE probe MATCH ?", .text(q))?["n"].i == 1 }
            return try hit("\"干山\"") && hit("\"café\"") && !hit("\"cafe\"") && hit("\"ภาษาไทย\"")
        } catch { return false }
    }

    /// 看看这台机器的 SQLite 带了什么、探测卡在哪一步
    nonisolated static func diagnose() -> String {
        guard let db = try? Db(path: ":memory:", protect: false) else { return "开不了" }
        var out = "version " + ((try? db.one("SELECT sqlite_version() AS v")?["v"].s) ?? "?")
        out += " opts " + ((try? db.rows("PRAGMA compile_options").compactMap { $0["compile_options"].s }.filter { $0.contains("FTS") || $0.contains("ICU") }.joined(separator: ",")) ?? "?")
        for sql in ["CREATE VIRTUAL TABLE t0 USING fts5(a)", "CREATE VIRTUAL TABLE t1 USING fts5(a, tokenize='unicode61')",
                    "CREATE VIRTUAL TABLE t2 USING fts5(a, tokenize='unicode61 remove_diacritics 0')", "CREATE VIRTUAL TABLE t3 USING fts5(a, " + tokenizer + ")",
                    "CREATE VIRTUAL TABLE t4 USING fts4(a)"] {
            do { try db.exec(sql); out += " | ok" } catch { out += " | \(error)" }
        }
        return out
    }

    /// 重音留着（另有 fold 列）、组合符号算字的一部分（泰文的元音声调）
    nonisolated static let tokenizer = "tokenize=\"unicode61 remove_diacritics 0 categories 'L* N* Co M*'\""

    nonisolated private static func build(_ db: Db, search: Bool) throws {
        let at = try db.one("PRAGMA user_version")?["user_version"].i ?? 0
        if at < 1 {
            try db.tx {
                try db.exec("""
                CREATE TABLE scopes(n INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE, kind TEXT NOT NULL, name TEXT NOT NULL COLLATE NOCASE, made REAL NOT NULL, UNIQUE(kind, name));
                CREATE TABLE items(n INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE, ai TEXT NOT NULL, scope TEXT NOT NULL REFERENCES scopes(id),
                    path TEXT, legacy INTEGER UNIQUE, head INTEGER NOT NULL, made REAL NOT NULL);
                CREATE TABLE versions(item TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE, rev INTEGER NOT NULL, action TEXT NOT NULL, status TEXT NOT NULL,
                    text TEXT NOT NULL, subject TEXT NOT NULL, kind TEXT NOT NULL, mode TEXT NOT NULL, lasting TEXT NOT NULL, condition TEXT,
                    proof TEXT NOT NULL, review TEXT NOT NULL, proactive INTEGER NOT NULL, pinned INTEGER NOT NULL,
                    occurred TEXT, valid_from TEXT, valid_to TEXT, by TEXT NOT NULL, reason TEXT, at REAL NOT NULL, PRIMARY KEY(item, rev));
                CREATE TABLE quotes(item TEXT NOT NULL, rev INTEGER NOT NULL, source TEXT NOT NULL, chat TEXT, message TEXT NOT NULL, start INTEGER NOT NULL, end INTEGER NOT NULL,
                    FOREIGN KEY(item, rev) REFERENCES versions(item, rev) ON DELETE CASCADE);
                CREATE INDEX quotes_message ON quotes(source, message);
                CREATE TABLE masks(source TEXT NOT NULL, message TEXT NOT NULL, start INTEGER NOT NULL, end INTEGER NOT NULL, PRIMARY KEY(source, message, start, end));
                CREATE TABLE archive(n INTEGER PRIMARY KEY, source TEXT NOT NULL, message TEXT NOT NULL, speaker TEXT NOT NULL, text TEXT NOT NULL, at TEXT,
                    run TEXT, live INTEGER NOT NULL DEFAULT 0, UNIQUE(source, message));
                CREATE TABLE runs(id TEXT PRIMARY KEY, source TEXT NOT NULL, sha TEXT NOT NULL, began REAL NOT NULL, ended REAL, state TEXT NOT NULL, report TEXT);
                CREATE TABLE origins(source TEXT NOT NULL, origin TEXT NOT NULL, item TEXT, rev INTEGER, outcome TEXT NOT NULL, why TEXT, hash TEXT, raw TEXT, run TEXT, PRIMARY KEY(source, origin));
                CREATE INDEX origins_item ON origins(item);
                CREATE TABLE hushed(source TEXT NOT NULL, origin TEXT NOT NULL, at REAL NOT NULL, PRIMARY KEY(source, origin));
                CREATE TABLE working(chat TEXT NOT NULL, key TEXT NOT NULL, value TEXT NOT NULL, at REAL NOT NULL, PRIMARY KEY(chat, key));
                """)
                try db.run("INSERT INTO scopes(id, kind, name, made) VALUES (?, 'daily', '日常', ?)", .text(daily), .real(Date.now.timeIntervalSince1970))
                try db.exec("PRAGMA user_version=1")
            }
        }
        if at < 2 {      // 12-17：记的时候带上联想词
            try db.tx {
                if try db.one("SELECT 1 AS y FROM pragma_table_info('versions') WHERE name='cues'") == nil { try db.exec("ALTER TABLE versions ADD COLUMN cues TEXT") }
                try db.exec("PRAGMA user_version=2")
            }
        }
        if at < 3 {      // 12-17：群里说的，谁在场谁就记得
            try db.tx {
                if try db.one("SELECT 1 AS y FROM pragma_table_info('items') WHERE name='room'") == nil { try db.exec("ALTER TABLE items ADD COLUMN room TEXT") }
                try db.exec("CREATE TABLE IF NOT EXISTS heard(item TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE, ai TEXT NOT NULL, PRIMARY KEY(item, ai))")
                try db.exec("PRAGMA user_version=3")
            }
        }
        if at < 4 {      // 12-17：遗忘，又说起过几次、最近一次是什么时候
            try db.tx {
                for (c, t) in [("warm", "REAL"), ("times", "INTEGER NOT NULL DEFAULT 0")] {
                    if try db.one("SELECT 1 AS y FROM pragma_table_info('items') WHERE name='\(c)'") == nil { try db.exec("ALTER TABLE items ADD COLUMN \(c) \(t)") }
                }
                try db.exec("PRAGMA user_version=4")
            }
        }
        if at < 5 {      // 27-01-01：几台设备对得上。tick：这一版的先后号；mark：原话那几个字的指纹（都等第一次要同步时才写）
            try db.tx {
                for (t, c) in [("versions", "tick"), ("quotes", "mark")] {
                    if try db.one("SELECT 1 AS y FROM pragma_table_info('\(t)') WHERE name='\(c)'") == nil { try db.exec("ALTER TABLE \(t) ADD COLUMN \(c) TEXT") }
                }
                try db.exec("CREATE INDEX IF NOT EXISTS quotes_item ON quotes(item, rev); PRAGMA user_version=5")
            }
        }
        // 检索表能整个重建，机器不支持就不建
        if search {
            let had = try db.rows("PRAGMA table_info(memo_fts)").compactMap { $0["name"].s }
            if !had.isEmpty, !had.contains("cue") { try db.exec("DROP TABLE memo_fts") }      // 以前那张没有单字和联想词：丢掉重建，里面的字都在 versions 里
            try db.exec("CREATE VIRTUAL TABLE IF NOT EXISTS memo_fts USING fts5(scope_key, words, grams, fold, uni, cue, \(tokenizer))")
            try db.exec("CREATE VIRTUAL TABLE IF NOT EXISTS archive_fts USING fts5(scope_key, words, grams, fold, \(tokenizer))")
        }
    }

    // MARK: 范围

    /// 日常，或者一个项目；项目没有就开一个
    func scope(_ project: String?) throws -> String { try db.tx { try scopeIn(project) } }

    func scopeIn(_ project: String?) throws -> String {
        guard let name = project?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return Vault.daily }
        if let id = try db.one("SELECT id FROM scopes WHERE kind='project' AND name=?", .text(name))?["id"].s { return id }
        let id = "p-" + UUID().uuidString.lowercased()
        try db.run("INSERT INTO scopes(id, kind, name, made) VALUES (?, 'project', ?, ?)", .text(id), .text(name), .real(Date.now.timeIntervalSince1970))
        return id
    }

    /// 按最近动过的排
    func projects() throws -> [String] {
        try db.rows("""
        SELECT s.name, max(v.at) AS last FROM scopes s JOIN items i ON i.scope = s.id JOIN versions v ON v.item = i.id AND v.rev = i.head
        WHERE s.kind = 'project' AND v.status != 'forgotten' GROUP BY s.id ORDER BY last DESC
        """).compactMap { $0["name"].s }
    }

    private func scopeKey(_ id: String) throws -> String {
        guard let n = try db.one("SELECT n FROM scopes WHERE id=?", .text(id))?["n"].i else { throw VaultError.bad("没有这个范围") }
        return "s\(n)"
    }

    // MARK: 写

    /// 记一条新的
    @discardableResult func add(_ f: Facts, ai: String, project: String?, path: String? = nil, legacy: Int? = nil, quotes: [Quote] = [],
                                by: String, reason: String? = nil, at: Date = .now, room: String? = nil, heard: [String] = []) throws -> Memo {
        try db.tx {
            let m = try addIn(f, ai: ai, scope: scopeIn(project), path: path, legacy: legacy, quotes: quotes, action: .create, status: .active, by: by, reason: reason, at: at)
            guard let room else { return m }
            try hearIn(m.id, room, heard)
            return try memoIn(m.id) ?? m
        }
    }

    /// 这条是在哪个群里说的、谁听见了（再有人听见就添上）
    private func hearIn(_ id: String, _ room: String, _ ais: [String]) throws {
        try db.run("UPDATE items SET room=? WHERE id=?", .text(room), .text(id))
        for a in ais { try db.run("INSERT OR IGNORE INTO heard(item, ai) VALUES (?, ?)", .text(id), .text(a)) }
    }
    func hear(_ id: String, room: String, _ ais: [String]) throws { try db.tx { try hearIn(id, room, ais) } }

    /// 又说起了：记得更牢一点，同一天里说几次只算一次。这回的原话也记上：以后忘掉这件事，两处原话一起盖
    func again(_ id: String, quotes: [Quote] = [], at: Date = .now) throws {
        try db.tx {
            guard let m = try memoIn(id) else { return }
            let fresh = try quotes.filter { q in try db.one("SELECT 1 AS y FROM quotes WHERE item=? AND source=? AND message=? AND start=?", .text(id), .text(q.source), .text(q.message), Val(q.start)) == nil }
            // 就是记过的那句（同一批重新整理，截的地方可能不一样）：不算又说起
            let told = try quotes.isEmpty || quotes.contains { q in try db.one("SELECT 1 AS y FROM quotes WHERE item=? AND source=? AND message=?", .text(id), .text(q.source), .text(q.message)) == nil }
            let new = m.warm.map { Recall.day($0) != Recall.day(at) } ?? true
            if told { try db.run("UPDATE items SET times = times + ?, warm = ? WHERE id=?", Val(new ? 1 : 0), .real(at.timeIntervalSince1970), .text(id)) }
            for q in fresh {
                try db.rows("INSERT INTO quotes(item, rev, source, chat, message, start, end) VALUES (?, ?, ?, ?, ?, ?, ?)", [.text(id), Val(m.rev), .text(q.source), Val(q.chat), .text(q.message), Val(q.start), Val(q.end)])
            }
        }
    }

    /// 那几天发生的、那几天记下的事
    func within(_ days: ClosedRange<Date>, limit: Int = 8, who: Readable? = nil) throws -> [Memo] {
        let a = Recall.day(days.lowerBound), b = Recall.day(days.upperBound)
        return try db.rows(Vault.pick + " WHERE v.status='active' AND v.review='accepted' AND ((v.occurred GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]*' AND substr(v.occurred,1,10) BETWEEN ? AND ?) OR (coalesce(v.occurred,'')='' AND v.kind IN ('event','state') AND v.at BETWEEN ? AND ?))"
                           + (who?.sql ?? "") + " ORDER BY v.at DESC LIMIT ?",
                           [.text(a), .text(b), .real(days.lowerBound.timeIntervalSince1970), .real(days.upperBound.timeIntervalSince1970)] + (who?.args ?? []) + [Val(limit)]).map(Vault.read)
    }

    /// 群里拉进来新的：它看得到群里以前的话，大家都听见的那些它也算听见
    func welcome(_ room: String, _ ais: [String]) throws {
        try db.tx {
            for a in ais { try db.run("INSERT OR IGNORE INTO heard(item, ai) SELECT i.id, ? FROM items i WHERE i.room=? AND EXISTS (SELECT 1 FROM heard h WHERE h.item = i.id)", .text(a), .text(room)) }
        }
    }

    /// 换成新说法。room、heard：这回是在哪儿说的、谁听见了（单独聊的 room 是 nil，听见的只有 me）
    /// 大家都知道的那条，这回听见的换成新的；当时听见、这回不在场的（请出去了的、在别处说的），还是旧的
    @discardableResult func renew(_ id: String, expect: Int, _ action: Memo.Action, _ f: Facts, quotes: [Quote] = [], by: String, reason: String? = nil,
                                  me: String, room: String?, heard: [String], at: Date = .now) throws -> Memo {
        try db.tx {
            guard let now = try memoIn(id) else { throw VaultError.missing }
            guard now.rev == expect else { throw VaultError.conflict(now.rev) }
            let ears = room == nil ? [me] : heard, rest = now.heard.filter { !ears.contains($0) }
            if now.room == nil || rest.isEmpty {      // 群自己的事没写谁听见（heard 是空的），也走这里
                try changeIn(id, expect: expect, action, f, quotes: quotes, by: by, reason: reason, at: at)
                if now.room != nil, now.room != room {      // 原来听见的都在这儿了：整条搬到这回说的地方
                    try db.run("UPDATE items SET room=NULL, ai=? WHERE id=?", .text(me), .text(id))
                    try db.run("DELETE FROM heard WHERE item=?", .text(id))
                }
                if let room, now.ai != "main" { try hearIn(id, room, heard) }      // 没分 AI 时记的、对方自己写的：本来就谁都看得到，不收窄
                guard let m = try memoIn(id) else { throw VaultError.missing }
                return m
            }
            for a in ears { try db.run("DELETE FROM heard WHERE item=? AND ai=?", .text(id), .text(a)) }
            let m = try addIn(f, ai: me, scope: now.scope, path: nil, legacy: nil, quotes: quotes, action: .create, status: .active, by: by, reason: reason, at: at)
            if let room { try hearIn(m.id, room, heard) }
            return try memoIn(m.id) ?? m
        }
    }

    typealias Facts = Memo.Facts

    func addIn(_ f: Facts, ai: String, scope: String, path: String?, legacy: Int?, quotes: [Quote], action: Memo.Action, status: Memo.Status,
               by: String, reason: String?, at: Date) throws -> Memo {
        let text = f.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw VaultError.bad("没写要记什么") }
        var f = f
        f.text = text
        let id = UUID().uuidString.lowercased()
        try db.run("INSERT INTO items(id, ai, scope, path, legacy, head, made) VALUES (?, ?, ?, ?, ?, 1, ?)",
                   .text(id), .text(ai), .text(scope), Val(path), Val(legacy), .real(at.timeIntervalSince1970))
        try write(id, Memo.Version(rev: 1, action: action, status: status, facts: f, by: by, reason: reason, at: at), quotes: quotes)
        try index(id)
        guard let m = try memoIn(id) else { throw VaultError.missing }
        return m
    }

    /// 改一条。expect 是看到的那一版，别处先改了就不动。
    @discardableResult func change(_ id: String, expect: Int, _ action: Memo.Action, _ f: Facts? = nil, quotes: [Quote] = [],
                                   by: String, reason: String? = nil) throws -> Memo {
        try db.tx { try changeIn(id, expect: expect, action, f, quotes: quotes, by: by, reason: reason) }
    }

    func changeIn(_ id: String, expect: Int, _ action: Memo.Action, _ f: Facts?, quotes: [Quote], by: String, reason: String?, at: Date = .now) throws -> Memo {
        guard let now = try memoIn(id) else { throw VaultError.missing }
        guard now.rev == expect else { throw VaultError.conflict(now.rev) }
        guard now.status != .forgotten else { throw VaultError.missing }
        var next = Memo.Version(rev: now.rev + 1, action: action, status: .active, facts: f ?? now.head.facts, by: by, reason: reason, at: at)
        switch action {
        case .correct, .edit, .imported:
            guard f != nil else { throw VaultError.bad("没写改成什么") }
        case .update:
            guard f != nil else { throw VaultError.bad("没写现在是什么") }
        case .revoke:
            next.status = .revoked
            next.facts.proactive = false
            next.facts.pinned = false
        case .forget, .create:
            throw VaultError.bad("这样改不了")
        }
        if [.correct, .edit, .update].contains(action), by == "user" { next.facts.proof = .edited; next.facts.review = .accepted }
        try appendIn(id, next, quotes: quotes)
        if action == .revoke { try cover(id) }      // 她说不算了：以前的原话也不再拿出来
        guard let m = try memoIn(id) else { throw VaultError.missing }
        return m
    }

    /// 有没有要盖的聊天原话，记在库外面：库打不开时靠它知道能不能发。没记过（刚升级上来、刚恢复备份）当有
    func noteMasked() throws {
        let some = try !db.rows("SELECT 1 FROM masks WHERE source='chat' LIMIT 1").isEmpty
        UserDefaults.standard.set(some, forKey: "vault.masked")
    }

    /// 一条记忆的原话都盖住：检索、带给模型都跳过
    func cover(_ id: String) throws {
        try db.run("INSERT OR IGNORE INTO masks(source, message, start, end) SELECT source, message, start, end FROM quotes WHERE item=?", .text(id))
        try noteMasked()
        for r in try db.rows("SELECT DISTINCT source, message FROM quotes WHERE item=?", [.text(id)]) {
            try reindexArchive(source: r["source"].s ?? "", message: r["message"].s ?? "")
        }
    }

    /// 在末尾接一版，它就是现在的样子
    func appendIn(_ id: String, _ v: Memo.Version, quotes: [Quote]) throws {
        try write(id, v, quotes: quotes)
        try db.run("UPDATE items SET head=? WHERE id=?", .int(Int64(v.rev)), .text(id))
        try index(id)
    }

    /// 忘掉：再也不拿出来用，也挡住重新导入和原话。purge 连本机存的字一起清掉。
    func forget(_ id: String, expect: Int, purge: Bool, by: String, quotes: [Quote] = []) throws {
        try db.tx {
            guard let now = try memoIn(id) else { throw VaultError.missing }
            guard now.rev == expect else { throw VaultError.conflict(now.rev) }
            var facts = now.head.facts
            (facts.proactive, facts.pinned) = (false, false)
            if purge { facts.text = "" }
            let rev = now.rev + 1
            try write(id, Memo.Version(rev: rev, action: .forget, status: .forgotten, facts: facts, by: by, reason: nil, at: .now), quotes: quotes)
            try db.run("UPDATE items SET head=? WHERE id=?", .int(Int64(rev)), .text(id))
            try cover(id)
            try db.run("INSERT OR IGNORE INTO hushed(source, origin, at) SELECT source, origin, ? FROM origins WHERE item=?", .real(Date.now.timeIntervalSince1970), .text(id))
            if purge {
                try db.run("UPDATE versions SET text='', condition=NULL, cues=NULL WHERE item=?", .text(id))
                try db.run("DELETE FROM quotes WHERE item=?", .text(id))
                try db.run("UPDATE origins SET raw=NULL WHERE item=?", .text(id))
            }
            try index(id)
        }
    }

    func write(_ id: String, _ v: Memo.Version, quotes: [Quote]) throws {
        if vecs { try db.run("DELETE FROM memo_vec WHERE item=?", .text(id)) }      // 旧版的向量不留（里面有旧的意思）
        let f = v.facts
        try db.rows("""
        INSERT INTO versions(item, rev, action, status, text, subject, kind, mode, lasting, condition, proof, review, proactive, pinned,
            occurred, valid_from, valid_to, by, reason, at, cues) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """, [.text(id), .int(Int64(v.rev)), .text(v.action.rawValue), .text(v.status.rawValue), .text(f.text), .text(f.subject.rawValue),
              .text(f.kind.rawValue), .text(f.mode.rawValue), .text(f.lasting.rawValue), Val(f.condition), .text(f.proof.rawValue),
              .text(f.review.rawValue), Val(f.proactive), Val(f.pinned), Val(f.occurred), Val(f.validFrom), Val(f.validTo),
              .text(v.by), Val(v.reason), .real(v.at.timeIntervalSince1970), Val(f.cues)])
        for q in quotes {
            guard q.start >= 0, q.end > q.start else { throw VaultError.bad("原话的位置不对") }
            // 忘掉过的那段话不能再拿来作证
            if try db.one("SELECT 1 AS y FROM masks WHERE source=? AND message=? AND start < ? AND end > ?", .text(q.source), .text(q.message), Val(q.end), Val(q.start)) != nil {
                throw VaultError.bad("这段原话忘掉过，不能再拿来记")
            }
            try db.rows("INSERT INTO quotes(item, rev, source, chat, message, start, end) VALUES (?, ?, ?, ?, ?, ?, ?)",
                        [.text(id), .int(Int64(v.rev)), .text(q.source), Val(q.chat), .text(q.message), Val(q.start), Val(q.end)])
        }
    }

    // MARK: 检索表

    /// 只有还在用的才进检索
    func index(_ id: String) throws {
        guard canSearch, let row = try db.one("SELECT i.n, i.scope, v.status, v.text, v.cues FROM items i JOIN versions v ON v.item=i.id AND v.rev=i.head WHERE i.id=?", .text(id)),
              let n = row["n"].i else { return }
        try db.run("DELETE FROM memo_fts WHERE rowid=?", Val(n))
        guard row["status"].s == Memo.Status.active.rawValue, let text = row["text"].s, !text.isEmpty else { return }
        let c = Cut.terms(text)
        try db.run("INSERT INTO memo_fts(rowid, scope_key, words, grams, fold, uni, cue) VALUES (?, ?, ?, ?, ?, ?, ?)", Val(n), .text(try scopeKey(row["scope"].s ?? "")),
                   .text(c.words), .text(c.grams), .text(c.fold), .text(Cut.singles(text).joined(separator: " ")), .text(Cut.cue(row["cues"].s ?? "")))
    }

    /// 档案里一句话盖住一部分以后，检索只认没盖住的
    func reindexArchive(source: String, message: String) throws {
        guard canSearch, let row = try db.one("SELECT n, text, live FROM archive WHERE source=? AND message=?", .text(source), .text(message)), let n = row["n"].i else { return }
        try db.run("DELETE FROM archive_fts WHERE rowid=?", Val(n))
        guard row["live"].on else { return }
        let c = Cut.terms(try masked(source: source, message: message, row["text"].s ?? ""))
        try db.run("INSERT INTO archive_fts(rowid, scope_key, words, grams, fold) VALUES (?, ?, ?, ?, ?)", Val(n), .text(Vault.archiveKey(source)), .text(c.words), .text(c.grams), .text(c.fold))
    }

    nonisolated static func archiveKey(_ source: String) -> String { "a" + String(source.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) && $0.isASCII }.map(Character.init)) }

    /// 盖住的那几段换成「…」
    func masked(source: String, message: String, _ text: String) throws -> String {
        let cuts = try db.rows("SELECT start, end FROM masks WHERE source=? AND message=? ORDER BY start", [.text(source), .text(message)])
        return Vault.cover(text, cuts.map { ($0["start"].i ?? 0)..<($0["end"].i ?? 0) })
    }

    nonisolated static func cover(_ text: String, _ cuts: [Range<Int>]) -> String {
        guard !cuts.isEmpty else { return text }
        let bytes = Array(text.utf8)
        var out: [UInt8] = [], at = 0
        for c in cuts.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            var s = max(at, min(c.lowerBound, bytes.count)), e = max(s, min(c.upperBound, bytes.count))
            while s > at, s < bytes.count, bytes[s] & 0xC0 == 0x80 { s -= 1 }      // 落在一个字中间：整个字盖住，不切成乱码
            while e < bytes.count, e > 0, bytes[e] & 0xC0 == 0x80 { e += 1 }
            out += bytes[at..<s]
            out += Array("…".utf8)
            at = e
        }
        out += bytes[at...]
        return String(decoding: out, as: UTF8.self)
    }

    /// 一句话改过以后，原来盖住的那几处落在哪：没动到的部分跟着挪，改过的字不盖（按字节算，跟 masks 一样）
    nonisolated static func carry(_ cuts: [Range<Int>], was: String, now: String) -> [Range<Int>] {
        let a = Array(was.utf8), b = Array(now.utf8), most = min(a.count, b.count)
        var p = 0
        while p < most, a[p] == b[p] { p += 1 }
        while p > 0, p < b.count, b[p] & 0xC0 == 0x80 { p -= 1 }      // 不把一个字切成两半
        var s = 0
        while s < most - p, a[a.count - 1 - s] == b[b.count - 1 - s] { s += 1 }
        while s > 0, b[b.count - s] & 0xC0 == 0x80 { s -= 1 }
        let tail = a.count - s, shift = b.count - a.count
        var out: [Range<Int>] = []
        for c in cuts {
            if c.lowerBound < min(c.upperBound, p) { out.append(c.lowerBound..<min(c.upperBound, p)) }
            let from = max(c.lowerBound, tail), to = min(c.upperBound, a.count)
            if from < to { out.append((from + shift)..<(to + shift)) }
            // 两头都改了、中间这几个字没动：照原字找回来
            let mid = max(c.lowerBound, p)..<max(max(c.lowerBound, p), min(c.upperBound, tail))
            guard mid.count >= 4 else { continue }
            func seek(_ w: [UInt8]) -> Bool {
                var at = p, hit = false
                while at + w.count <= b.count - s {
                    if b[at..<(at + w.count)].elementsEqual(w) { out.append(at..<(at + w.count)); at += w.count; hit = true } else { at += 1 }
                }
                return hit
            }
            if seek(Array(a[mid])) { continue }
            // 中间改了不止一处标点：只比字，标点不管。字的先后一样就是同一段，连里面的标点一起盖
            func solid(_ c: Character) -> Bool { c.isLetter || c.isNumber }
            let old = String(decoding: a[mid], as: UTF8.self), goal: [Character] = old.filter(solid).map { $0 }
            var keys: [Character] = [], spots: [Range<Int>] = [], pos = p
            for ch in String(decoding: b[p..<(b.count - s)], as: UTF8.self) {
                let n = String(ch).utf8.count
                if solid(ch) { keys.append(ch); spots.append(pos..<(pos + n)) }
                pos += n
            }
            var i = 0, hit = false
            while !goal.isEmpty, i + goal.count <= keys.count {
                if keys[i..<(i + goal.count)].elementsEqual(goal) { out.append(spots[i].lowerBound..<spots[i + goal.count - 1].upperBound); i += goal.count; hit = true } else { i += 1 }
            }
            if !hit { for w in old.split(whereSeparator: { !solid($0) }) where w.utf8.count >= 6 { _ = seek(Array(w.utf8)) } }      // 字也改了：没改的那几段还盖着
        }
        return out
    }

    /// 改了一句、换了编号：盖住的字跟过去
    func carryMasks(from: String, to: String, was: String, now: String) throws {
        let cuts = try masks(source: "chat", message: from)
        for r in Vault.carry(cuts, was: was, now: now) {
            try db.run("INSERT OR IGNORE INTO masks(source, message, start, end) VALUES('chat', ?, ?, ?)", .text(to), .int(Int64(r.lowerBound)), .int(Int64(r.upperBound)))
        }
        try carryQuotes(from: from, to: to, was: was, now: now)
    }

    /// 记忆指着的原话也跟过去：只改了标点、错字的，以后再忘掉这件事，改过的这句照样盖得住，点来源也找得到。那段话大半都改了的不跟：已经不是那句了
    private func carryQuotes(from: String, to: String, was: String, now: String) throws {
        try db.tx {
            for r in try db.rows("SELECT rowid AS k, item, rev, chat, start, end FROM quotes WHERE source='chat' AND message=?", [.text(from)]) {
                let one = (r["start"].i ?? 0)..<max(r["start"].i ?? 0, r["end"].i ?? 0), kept = Vault.carry([one], was: was, now: now)
                guard !one.isEmpty, kept.reduce(0, { $0 + $1.count }) * 3 >= one.count * 2 else { continue }
                for q in kept {
                    try db.run("INSERT INTO quotes(item, rev, source, chat, message, start, end) VALUES (?, ?, 'chat', ?, ?, ?, ?)", .text(r["item"].s ?? ""), Val(r["rev"].i), Val(r["chat"].s), .text(to), Val(q.lowerBound), Val(q.upperBound))
                }
                try db.run("DELETE FROM quotes WHERE rowid=?", Val(r["k"].i))
            }
        }
    }

    /// 一段原样并进另一句里：盖住的跟着挪过去。by：它前面多出多少字节
    func shiftMasks(from: String, to: String, by: Int) throws {
        for r in try masks(source: "chat", message: from) {
            try db.run("INSERT OR IGNORE INTO masks(source, message, start, end) VALUES('chat', ?, ?, ?)", .text(to), .int(Int64(r.lowerBound + by)), .int(Int64(r.upperBound + by)))
        }
    }

    /// 这个 app 里的聊天，哪几句有盖住的地方
    func chatMasks(_ ids: [String]) throws -> [String: [Range<Int>]] {
        guard !ids.isEmpty else { return [:] }
        var out: [String: [Range<Int>]] = [:]
        for at in stride(from: 0, to: ids.count, by: 400) {
            let part = ids[at..<min(at + 400, ids.count)]
            for r in try db.rows("SELECT message, start, end FROM masks WHERE source='chat' AND message IN (\(part.map { _ in "?" }.joined(separator: ",")))", part.map { .text($0) }) {
                out[r["message"].s ?? "", default: []].append((r["start"].i ?? 0)..<(r["end"].i ?? 0))
            }
        }
        return out
    }

    /// 所有聊天里盖住的
    func chatMasks() throws -> [String: [Range<Int>]] {
        var out: [String: [Range<Int>]] = [:]
        for r in try db.rows("SELECT message, start, end FROM masks WHERE source='chat'") {
            out[r["message"].s ?? "", default: []].append((r["start"].i ?? 0)..<(r["end"].i ?? 0))
        }
        return out
    }

    /// 检索表跟正文对不上（比如以前这台机器没开全文检索）就整个重做一遍
    func reindexIfNeeded() async throws {
        guard canSearch else { return }
        let want = try db.one("SELECT count(*) AS n FROM items i JOIN versions v ON v.item=i.id AND v.rev=i.head WHERE v.status='active' AND v.text != ''")?["n"].i ?? 0
        let have = try db.one("SELECT count(*) AS n FROM memo_fts")?["n"].i ?? 0
        if want != have {
            indexed = false
            try db.tx {
                try db.exec("DELETE FROM memo_fts")
                for r in try db.rows("SELECT id FROM items") { try index(r["id"].s ?? "") }
            }
        }
        let live = try db.one("SELECT count(*) AS n FROM archive WHERE live=1 AND speaker != 'system'")?["n"].i ?? 0
        let done = try db.one("SELECT count(*) AS n FROM archive_fts")?["n"].i ?? 0
        guard live != done else { indexed = true; return }
        indexed = false
        defer { indexed = true }
        try db.exec("DELETE FROM archive_fts")
        let rows = try db.rows("SELECT source, message FROM archive WHERE live=1 AND speaker != 'system'")
        for at in stride(from: 0, to: rows.count, by: 500) {
            try db.tx { for r in rows[at..<min(at + 500, rows.count)] { try reindexArchive(source: r["source"].s ?? "", message: r["message"].s ?? "") } }
            await Task.yield()
        }
    }

    // MARK: 读

    /// 哪几家记的能看：all 全能看，user 只看得到「关于对方」的。在 SQL 里筛，别家看不到的不占名额。
    /// 群里说的按「谁听见了」算，不看是谁记的；room：现在就在哪个群里，那个群自己的事能看
    nonisolated struct Readable: Sendable {
        var all: [String], user: [String], room: String? = nil
        private func may(_ ai: String) -> String {
            let a = all.map { _ in "?" }.joined(separator: ","), u = user.map { _ in "?" }.joined(separator: ",")
            return "(\(ai) IN (\(a))" + (user.isEmpty ? "" : " OR (\(ai) IN (\(u)) AND v.subject='user')") + ")"
        }
        fileprivate var sql: String { " AND ((i.room IS NULL AND \(may("i.ai"))) OR (i.room = ? AND NOT EXISTS (SELECT 1 FROM heard h WHERE h.item = i.id)) OR EXISTS (SELECT 1 FROM heard h WHERE h.item = i.id AND \(may("h.ai"))))" }
        fileprivate var args: [Val] {
            let names = (all + user).map { Val.text($0) }
            return names + [.text(room ?? "-")] + names
        }
    }

    /// 库里有哪几家记过
    func owners() throws -> [String] { try db.rows("SELECT ai FROM items UNION SELECT ai FROM heard").compactMap { $0["ai"].s } }

    nonisolated private static let pick = """
    SELECT i.id, i.n AS num, i.ai, i.scope, i.path, i.legacy, i.room, i.warm, i.times, (SELECT group_concat(h.ai, char(31)) FROM heard h WHERE h.item = i.id) AS ears, s.kind AS skind, s.name AS sname, v.* FROM items i
    JOIN versions v ON v.item = i.id AND v.rev = i.head JOIN scopes s ON s.id = i.scope
    """

    func memoIn(_ id: String) throws -> Memo? { try db.one(Vault.pick + " WHERE i.id=?", .text(id)).map(Vault.read) }

    func memo(_ id: String) throws -> Memo? { try memoIn(id) }
    func memo(legacy: Int) throws -> Memo? { try db.one(Vault.pick + " WHERE i.legacy=?", Val(legacy)).map(Vault.read) }

    /// 一个范围里还记着的，新的在前。忘掉的不算。
    func all(_ project: String?) throws -> [Memo] {
        let scope: String
        if let p = project { guard let id = try db.one("SELECT id FROM scopes WHERE kind='project' AND name=?", .text(p))?["id"].s else { return [] }; scope = id }
        else { scope = Vault.daily }
        return try db.rows(Vault.pick + " WHERE i.scope=? AND v.status != 'forgotten' ORDER BY v.at DESC, i.n DESC", [.text(scope)]).map(Vault.read)
    }

    func memo(n: Int) throws -> Memo? { try db.one(Vault.pick + " WHERE i.n=?", Val(n)).map(Vault.read) }

    func scopes() throws -> [String] { try db.rows("SELECT id FROM scopes ORDER BY n").compactMap { $0["id"].s } }

    /// 能自己拿出来用的：在用、确认过、没被关掉。scope 是 nil 就是全部
    /// only：只要这几类的，在 SQL 里就筛（先取最近几百条再挑，老的会漏掉）
    /// room：只要这个群自己的事
    func usable(_ scope: String?, limit: Int = 200, subjects: [Memo.Subject] = [], kinds: [Memo.Kind] = [], who: Readable? = nil, room: String? = nil) throws -> [Memo] {
        let now = Vault.current()
        func only(_ column: String, _ all: [String]) -> String { all.isEmpty ? "" : " AND v.\(column) IN (" + all.map { "'\($0)'" }.joined(separator: ",") + ")" }      // 都是自己定的英文名，不会有引号
        return try db.rows(Vault.pick + " WHERE v.status='active' AND v.proactive=1 AND v.review='accepted'" + only("subject", subjects.map(\.rawValue)) + only("kind", kinds.map(\.rawValue)) + now.sql + (scope == nil ? "" : " AND i.scope=?") + (who?.sql ?? "") + (room == nil ? "" : " AND i.room=? AND NOT EXISTS (SELECT 1 FROM heard h WHERE h.item = i.id)")
                    + " ORDER BY v.pinned DESC, v.at DESC, i.n DESC LIMIT ?", now.args + (scope.map { [Val.text($0)] } ?? []) + (who?.args ?? []) + (room.map { [Val.text($0)] } ?? []) + [Val(limit)]).map(Vault.read)
    }

    /// 每个项目里它看得到几条，最近动过的项目在前
    func tally(who: Readable) throws -> [(project: String, n: Int)] {
        let rows = try db.rows("""
            SELECT s.name, count(*) AS c, max(v.at) AS last FROM items i JOIN versions v ON v.item=i.id AND v.rev=i.head JOIN scopes s ON s.id=i.scope
            WHERE s.kind='project' AND v.status='active'\(who.sql) GROUP BY s.id ORDER BY last DESC
            """, who.args)
        return rows.map { ($0["name"].s ?? "", $0["c"].i ?? 0) }
    }

    /// 今天在有效期里的：没写、写得不是日期的都算；只写到年或月的，按那一整年、整月算
    nonisolated static func current(_ d: Date = .now) -> (sql: String, args: [Val]) {
        let today = d.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        // 只认 2026、2026-12、2026-12-07（后面可以跟时间）这三种写法；「2026年夏天」这种当没写
        // 只认真有这天的：2026、2026-12、2026-12-07（后面可以跟 T 时间）。2026-12-99、2026-02-30、「2026-12 等通知」都不算
        func date(_ c: String) -> String {
            let y = "[0-9][0-9][0-9][0-9]", m = "-[0-9][0-9]", x = "coalesce(\(c),'')"
            return "(\(x) GLOB '\(y)' OR (\(x) GLOB '\(y)\(m)' AND date(\(x) || '-01') = \(x) || '-01')"
                + " OR ((\(x) GLOB '\(y)\(m)\(m)' OR (\(x) GLOB '\(y)\(m)\(m)T[0-9][0-9]:[0-9][0-9]*' AND datetime(\(x)) IS NOT NULL)) AND date(substr(\(x),1,10)) = substr(\(x),1,10)))"
        }
        // 没写期限的照常用；写了但认不出是哪天的（老数据里的「下周三」），不自己拿出来，免得每周三都算
        return (" AND (coalesce(v.valid_from,'') = '' OR (\(date("v.valid_from")) AND substr(v.valid_from,1,10) <= ?))"
                + " AND (coalesce(v.valid_to,'') = '' OR (\(date("v.valid_to")) AND substr(v.valid_to,1,10) >= substr(?,1,length(substr(v.valid_to,1,10)))))", [.text(today), .text(today)])
    }

    /// 同一范围里一字不差、还在用的
    func same(_ text: String, scope: String, who: Readable? = nil) throws -> Memo? {
        try db.rows(Vault.pick + " WHERE i.scope=? AND v.status='active' AND v.text=?" + (who?.sql ?? "") + " LIMIT 1", [.text(scope), .text(text)] + (who?.args ?? [])).first.map(Vault.read)
    }

    func counts() throws -> [String: Int] {
        var out: [String: Int] = [:]
        for r in try db.rows("SELECT s.name, count(*) AS c FROM items i JOIN versions v ON v.item=i.id AND v.rev=i.head JOIN scopes s ON s.id=i.scope WHERE s.kind='project' AND v.status='active' GROUP BY s.id") {
            out[r["name"].s ?? ""] = r["c"].i ?? 0
        }
        return out
    }

    /// 搬进来的旧聊天里找。盖住的不给。
    struct Echo: Sendable, Equatable { var source: String; var message: String; var speaker: String; var text: String; var at: String? }

    /// 搬过来的旧聊天里那天（本地日子）的话，按时间排，盖住的盖上
    func archiveDay(_ key: String, limit: Int = 200) throws -> [(at: Date, speaker: String, text: String)] {
        let iso = ISO8601DateFormatter(), frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let near = [-1, 0, 1].compactMap { k in Calendar.current.date(byAdding: .day, value: k, to: Recall.parse(key) ?? .now).map(Recall.day) }
        var out: [(at: Date, speaker: String, text: String)] = []
        for r in try db.rows("SELECT source, message, speaker, text, at FROM archive WHERE live = 1 AND speaker != 'system' AND substr(at,1,10) IN (?, ?, ?) ORDER BY n", near.map { .text($0) }) {
            guard let s = r["at"].s, let at = iso.date(from: s) ?? frac.date(from: s), Recall.day(at) == key else { continue }
            out.append((at, r["speaker"].s ?? "", try masked(source: r["source"].s ?? "", message: r["message"].s ?? "", r["text"].s ?? "")))
        }
        return Array(out.enumerated().sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }.map(\.element).prefix(limit))
    }

    func searchArchive(_ words: String, limit: Int = 5) throws -> [Echo] {
        let sources = try db.rows("SELECT DISTINCT source FROM archive WHERE live=1").compactMap { $0["source"].s }
        guard !sources.isEmpty else { return [] }
        guard canSearch, indexed, let match = Cut.match(words, scopes: sources.map(Vault.archiveKey)) else {
            // 没有全文检索、还在补索引、或者只有一两个字：一句句对，盖住的地方先盖上，归一化以后再比
            let key = Cut.norm(words).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { return [] }
            var out: [Echo] = []
            for r in try db.rows("SELECT source, message, speaker, text, at FROM archive WHERE live = 1 AND speaker != 'system' ORDER BY n DESC") {
                let src = r["source"].s ?? "", msg = r["message"].s ?? ""
                guard Cut.norm(r["text"].s ?? "").contains(key) else { continue }
                let text = try masked(source: src, message: msg, r["text"].s ?? "")
                if Cut.norm(text).contains(key) { out.append(Echo(source: src, message: msg, speaker: r["speaker"].s ?? "", text: text, at: r["at"].s)) }
                if out.count >= limit { break }
            }
            return out
        }
        return try db.rows("""
        SELECT a.source, a.message, a.speaker, a.text, a.at FROM archive_fts f JOIN archive a ON a.n = f.rowid
        WHERE archive_fts MATCH ? AND a.live = 1 AND a.speaker != 'system' ORDER BY bm25(archive_fts, 0.0, 5.0, 1.0, 2.0) LIMIT ?
        """, [.text(match), Val(limit)]).map {
            let src = $0["source"].s ?? "", msg = $0["message"].s ?? ""
            return Echo(source: src, message: msg, speaker: $0["speaker"].s ?? "", text: try masked(source: src, message: msg, $0["text"].s ?? ""), at: $0["at"].s)
        }
    }

    /// 一个 AI 关于自己记了几条（真事的，在用的，待确认的也算）
    func selfCount(ai: String) throws -> Int {
        try db.one("SELECT count(*) AS n FROM items i JOIN versions v ON v.item=i.id AND v.rev=i.head WHERE i.ai=? AND v.subject='ai' AND v.status='active' AND v.mode != 'roleplay'", .text(ai))?["n"].i ?? 0
    }

    func count() throws -> Int { try db.one("SELECT count(*) AS n FROM items i JOIN versions v ON v.item=i.id AND v.rev=i.head WHERE v.status != 'forgotten'")?["n"].i ?? 0 }

    /// 改过的每一版，旧的在前
    func history(_ id: String) throws -> [Memo.Version] {
        try db.rows("SELECT * FROM versions WHERE item=? ORDER BY rev", [.text(id)]).map(Vault.readVersion)
    }

    /// 情况变了以前的那几版（当时是对的，后来变了；记错改掉的不算）：编号 → [(以前的说法, 哪天变的)]
    func formerly(_ ids: [String]) throws -> [String: [(text: String, until: Date)]] {
        guard !ids.isEmpty else { return [:] }
        let marks = ids.map { _ in "?" }.joined(separator: ",")
        var out: [String: [(text: String, until: Date)]] = [:]
        for r in try db.rows("""
            SELECT a.item AS item, a.text AS text, b.at AS at FROM versions a JOIN versions b ON b.item = a.item AND b.rev = a.rev + 1
            WHERE b.action = 'update' AND a.status = 'active' AND a.item IN (\(marks))
            AND a.review = 'accepted'
            AND EXISTS (SELECT 1 FROM items h JOIN versions hv ON hv.item = h.id AND hv.rev = h.head WHERE h.id = a.item AND hv.status = 'active')
            AND NOT EXISTS (SELECT 1 FROM versions z WHERE z.item = a.item AND z.rev > a.rev AND z.action IN ('revoke', 'forget'))
            ORDER BY a.item, a.rev
            """, ids.map { .text($0) }) {
            guard let t = r["text"].s, !t.isEmpty, let id = r["item"].s else { continue }
            out[id, default: []].append((t, Date(timeIntervalSince1970: r["at"].d ?? 0)))
        }
        return out
    }

    /// 在「情况变了以前」的旧说法里找：问以前的事（以前住哪）用。现在已经不算、忘掉的不找
    func searchFormer(_ words: String, scopes: [String], limit: Int = 5) throws -> [Memo] {
        let k = Cut.norm(words).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !scopes.isEmpty, !k.isEmpty, limit > 0 else { return [] }
        let marks = scopes.map { _ in "?" }.joined(separator: ",")
        let rows = try db.rows("""
            SELECT a.item AS item, a.text AS text FROM versions a JOIN versions b ON b.item = a.item AND b.rev = a.rev + 1 JOIN items i ON i.id = a.item
            WHERE b.action = 'update' AND a.status = 'active' AND i.scope IN (\(marks))
            AND a.review = 'accepted'
            AND EXISTS (SELECT 1 FROM items h JOIN versions hv ON hv.item = h.id AND hv.rev = h.head WHERE h.id = a.item AND hv.status = 'active')
            AND NOT EXISTS (SELECT 1 FROM versions z WHERE z.item = a.item AND z.rev > a.rev AND z.action IN ('revoke', 'forget'))
            ORDER BY i.n DESC LIMIT 2000
            """, scopes.map { .text($0) })
        var seen = Set<String>(), out: [Memo] = []
        for r in rows {
            guard let id = r["item"].s, let t = r["text"].s, Cut.norm(t).contains(k) || Cut.alike(words, t) >= 0.3, seen.insert(id).inserted else { continue }
            if let m = try memo(id), m.status == .active { out.append(m) }
            if out.count >= limit { break }
        }
        return out
    }

    func quotes(_ id: String, rev: Int) throws -> [Quote] {
        try db.rows("SELECT * FROM quotes WHERE item=? AND rev=? ORDER BY rowid", [.text(id), Val(rev)]).map {
            Quote(source: $0["source"].s ?? "", chat: $0["chat"].s, message: $0["message"].s ?? "", start: $0["start"].i ?? 0, end: $0["end"].i ?? 0)
        }
    }

    /// 这件事的原话都在哪：每一版的都算
    func cites(_ id: String) throws -> [Quote] {
        try db.rows("SELECT * FROM quotes WHERE item=?", [.text(id)]).map {
            Quote(source: $0["source"].s ?? "", chat: $0["chat"].s, message: $0["message"].s ?? "", start: $0["start"].i ?? 0, end: $0["end"].i ?? 0)
        }
    }

    /// 档案里的一句原话，盖住的部分不给
    /// 档案里一句的原文（不盖），只给按位置切原话用；切出来的跟 masks 比过才能给人看
    func archivedRaw(source: String, message: String) throws -> String? {
        try db.one("SELECT text FROM archive WHERE source=? AND message=? AND live=1", .text(source), .text(message))?["text"].s
    }

    func masks(source: String, message: String) throws -> [Range<Int>] {
        try db.rows("SELECT start, end FROM masks WHERE source=? AND message=?", [.text(source), .text(message)]).map { ($0["start"].i ?? 0)..<($0["end"].i ?? 0) }
    }

    func archived(source: String, message: String) throws -> (speaker: String, text: String)? {
        guard let r = try db.one("SELECT speaker, text FROM archive WHERE source=? AND message=? AND live=1", .text(source), .text(message)) else { return nil }
        return (r["speaker"].s ?? "", try masked(source: source, message: message, r["text"].s ?? ""))
    }

    func vectors(_ id: String) throws -> Int {
        guard vecs else { return 0 }
        return try db.one("SELECT count(*) AS n FROM memo_vec WHERE item = ?", .text(id))?["n"].i ?? 0
    }

    private func vecTable() throws {
        guard !vecs else { return }
        try db.exec("CREATE TABLE IF NOT EXISTS memo_vec(item TEXT NOT NULL, rev INTEGER NOT NULL, model TEXT NOT NULL, vec TEXT NOT NULL, PRIMARY KEY(item, rev))")
        vecs = true
    }

    /// 算向量的是哪些字：联想词也算进去，意思更全
    nonisolated private static func full(_ m: Memo) -> String { m.text + (m.head.facts.cues.map { "（" + $0 + "）" } ?? "") }

    private func keepVec(_ all: [(m: Memo, model: String, vec: [Float])]) throws {
        guard !all.isEmpty else { return }
        try db.tx { for one in all { try db.run("INSERT OR REPLACE INTO memo_vec(item, rev, model, vec) VALUES (?, ?, ?, ?)", .text(one.m.id), Val(one.m.rev), .text(one.model), .text(Sense.pack(one.vec))) } }
    }

    /// 还没算过向量的，在后台一点点补上。一次五条，中间让一让，不挡着聊天
    func fillVectors() async throws {
        guard Sense.any else { return }
        try vecTable()
        let names = Sense.names, marks = names.map { _ in "?" }.joined(separator: ",")
        var at = Int.max      // 从新的往老的翻，翻过的不回头：算不出来的（那种语言没模型）不会一直挡在前面
        while !Task.isCancelled {
            // 没算过的，和以前用别的模型、别的版本算的
            let part = try db.rows(Vault.pick + " LEFT JOIN memo_vec x ON x.item = i.id AND x.rev = i.head WHERE i.n < ? AND v.status = 'active' AND v.text != '' AND (x.vec IS NULL OR x.model NOT IN (\(marks))) ORDER BY i.n DESC LIMIT 5",
                                   [Val(at)] + names.map { .text($0) }).map(Vault.read)
            guard let last = part.last else { break }
            at = last.n
            var done: [(m: Memo, model: String, vec: [Float])] = []
            for m in part { if let v = Sense.vector(Vault.full(m)) { done.append((m, v.model, v.vec)) } }
            try keepVec(done)
            try await Task.sleep(for: .milliseconds(80))
        }
    }

    /// 意思相近的，最像的在前。usable：只在能自己拿出来用的里面挑；主动翻（recall）时是所有还在用的。
    /// floor：差得远的不要。没算过向量的顺手算几条，多的留给后台补
    func near(_ words: String, scopes: [String], limit: Int = 10, floor: Float = 0.2, usable: Bool = true, who: Readable? = nil) throws -> [Memo] {
        guard !scopes.isEmpty, limit > 0, let q = Sense.vector(words) else { return [] }
        try vecTable()
        let now = Vault.current()
        let marks = scopes.map { _ in "?" }.joined(separator: ",")
        let only = (usable ? " AND v.proactive = 1 AND v.review = 'accepted'" + now.sql : "") + (who?.sql ?? "")
        let ms = try db.rows(Vault.pick + " WHERE v.status = 'active' AND i.scope IN (\(marks))\(only) ORDER BY i.n DESC LIMIT 5000",
                             scopes.map { .text($0) } + (usable ? now.args : []) + (who?.args ?? [])).map(Vault.read)
        // 只读这些条的向量
        var have: [String: (rev: Int, model: String, vec: String)] = [:]
        for part in stride(from: 0, to: ms.count, by: 400) {
            let ids = ms[part..<min(part + 400, ms.count)].map(\.id)
            for r in try db.rows("SELECT item, rev, model, vec FROM memo_vec WHERE item IN (\(ids.map { _ in "?" }.joined(separator: ",")))", ids.map { .text($0) }) {
                have[r["item"].s ?? ""] = (r["rev"].i ?? 0, r["model"].s ?? "", r["vec"].s ?? "")
            }
        }
        var found: [(m: Memo, vec: [Float])] = [], fresh: [(m: Memo, model: String, vec: [Float])] = []
        for m in ms {
            if let h = have[m.id], h.rev == m.rev, h.model.hasPrefix("ctx-") {      // 别的语言、别的版本算的，跟这句比不了
                if h.model == q.model, let v = Sense.unpack(h.vec) { found.append((m, v)) }
            } else if fresh.count < 4, let c = Sense.vector(Vault.full(m)) {
                fresh.append((m, c.model, c.vec))
                if c.model == q.model { found.append((m, c.vec)) }
            }
        }
        try keepVec(fresh)
        return zip(Sense.rank(q, found.map(\.vec)), found).filter { $0.0 >= floor }.sorted { $0.0 > $1.0 }.prefix(limit).map(\.1.m)
    }

    /// 按字找的和按意思找的合在一起排（两边的名次都算分，按字找的同分在前）。意思那边没开就只按字。fade：淡了的往后排（聊天时自己想起来用；问以前的事不用）
    func blend(_ words: String, scopes: [String], limit: Int = 20, semantic: Bool = Sense.on, who: Readable? = nil, fade: Bool = false) throws -> [Memo] {
        let a = try hunt(words, scopes: scopes, limit: limit, usable: true, who: who)
        let b = !semantic ? [] : (try? near(words, scopes: scopes, limit: min(limit, 12), who: who)) ?? []      // 向量那边出错：照旧用按字找的
        var score: [String: Double] = [:], memo: [String: Memo] = [:]
        for (i, m) in a.enumerated() { score[m.id, default: 0] += 1 / Double(20 + i) + 1e-9; memo[m.id] = m }
        for (i, m) in b.enumerated() { score[m.id, default: 0] += 1 / Double(20 + i); memo[m.id] = m }
        // 淡了的往后排；淡得差不多了，除非正好就说到它，不自己冒出来
        if fade {
            let sure = b.isEmpty ? Set(a.prefix(1).map(\.id)) : Set(a.prefix(3).map(\.id)).intersection(b.prefix(3).map(\.id))      // 按字、按意思都说是它
            for (id, m) in memo {
                let k = min(1, m.strength())
                if k < Memo.faint, !sure.contains(id) { score[id] = nil } else { score[id]? *= 0.4 + 0.6 * k }
            }
        }
        return score.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(limit).compactMap { memo[$0.key] }
    }

    /// 聊天时自己想起来：单个字、换了说法（联想词）也算对上。比最像的那条差太多的不要
    /// 12-17 出了 70 句平常话测过（Tests/MemoryEval.swift、tools/sense.swift）
    func hunt(_ words: String, scopes: [String], limit: Int = 10, usable: Bool = true, gate: Double = 0.3, who: Readable? = nil) throws -> [Memo] {
        guard canSearch, indexed else { return try search(words, scopes: scopes, limit: limit, usable: usable, who: who) }
        guard limit > 0, !scopes.isEmpty, let match = Cut.loose(words, scopes: try scopes.map(scopeKey)) else { return [] }
        let now = Vault.current()
        let marks = scopes.map { _ in "?" }.joined(separator: ","), only = (usable ? " AND v.proactive = 1 AND v.review = 'accepted'" + now.sql : "") + (who?.sql ?? "")
        let score = "bm25(memo_fts, 0.0, 1.0, 1.0, 1.0, 0.6, 1.2)"
        let rows = try db.rows(Vault.pick.replacingOccurrences(of: "SELECT i.id", with: "SELECT \(score) AS score, i.id") + """
             JOIN memo_fts f ON f.rowid = i.n WHERE memo_fts MATCH ? AND v.status = 'active' AND i.scope IN (\(marks))\(only)
             ORDER BY score, i.n DESC LIMIT ?
            """, [.text(match)] + scopes.map { Val.text($0) } + (usable ? now.args : []) + (who?.args ?? []) + [Val(limit)])
        guard let top = rows.first?["score"].d, top < 0 else { return rows.map(Vault.read) }      // bm25 越小越像，是负数
        return rows.filter { ($0["score"].d ?? 0) <= top * gate }.map(Vault.read)
    }

    /// 跟它差不多的，最像的在前：记新的之前对一下，免得一件事记好几遍、或者两条说反了都留着
    func similar(_ text: String, scope: String, who: Readable? = nil) throws -> [(memo: Memo, short: Double, whole: Double)] {
        try hunt(text, scopes: [scope], limit: 12, usable: false, gate: 0, who: who)
            .map { m in let o = Cut.overlap(text, m.text); return (memo: m, short: o.short, whole: o.whole) }
            .filter { $0.short >= 0.5 }.sorted { $0.short > $1.short }
    }

    /// 在给定的范围里找还在用的，最像的在前
    /// usable：只要能自己拿出来用的（确认过、没关），在 SQL 里就筛，免得待确认的挤掉名额
    func search(_ words: String, scopes: [String], limit: Int = 10, usable: Bool = false, who: Readable? = nil) throws -> [Memo] {
        guard !scopes.isEmpty, limit > 0 else { return [] }
        let now = Vault.current()
        let marks = scopes.map { _ in "?" }.joined(separator: ","), only = (usable ? " AND v.proactive = 1 AND v.review = 'accepted'" + now.sql : "") + (who?.sql ?? "")
        let ids = scopes.map { Val.text($0) } + (usable ? now.args : []) + (who?.args ?? [])
        if canSearch, indexed, let match = Cut.match(words, scopes: try scopes.map(scopeKey)) {
            return try db.rows(Vault.pick + """
             JOIN memo_fts f ON f.rowid = i.n WHERE memo_fts MATCH ? AND v.status = 'active' AND i.scope IN (\(marks))\(only)
             ORDER BY bm25(memo_fts, 0.0, 5.0, 1.0, 2.0), i.n LIMIT ?
            """, [.text(match)] + ids + [Val(limit)]).map(Vault.read)
        }
        // 一两个字的昵称、表情：在范围里直接找有没有这几个字
        let short = Cut.norm(words).trimmingCharacters(in: .whitespacesAndNewlines)
        if canSearch && indexed || short.count <= 3 {
            guard !short.isEmpty, short.count <= 12 else { return [] }
            let all = try db.rows(Vault.pick + " WHERE v.status = 'active' AND i.scope IN (\(marks))\(only) ORDER BY i.n DESC", ids).map(Vault.read)
            return Array(all.lazy.filter { Cut.norm($0.text).contains(short) }.prefix(limit))
        }
        // 没有全文检索：在范围里一条条对，最多看五千条
        let all = try db.rows(Vault.pick + " WHERE v.status = 'active' AND i.scope IN (\(marks))\(only) ORDER BY i.n DESC LIMIT 5000", ids).map(Vault.read)
        return all.map { (Cut.alike(words, $0.text), $0) }.filter { $0.0 >= 0.3 }.sorted { $0.0 > $1.0 }.prefix(limit).map(\.1)
    }

    nonisolated private static func read(_ r: DbRow) -> Memo {
        Memo(id: r["id"].s ?? "", n: r["num"].i ?? 0, ai: r["ai"].s ?? "", scope: r["scope"].s ?? "", project: r["skind"].s == "project" ? r["sname"].s : nil,
             path: r["path"].s, legacy: r["legacy"].i, head: readVersion(r), room: r["room"].s, warm: r["warm"].d.map { Date(timeIntervalSince1970: $0) }, times: r["times"].i ?? 0, heard: (r["ears"].s ?? "").split(separator: "\u{1F}").map(String.init))
    }

    nonisolated static func readVersion(_ r: DbRow) -> Memo.Version {
        func e<T: RawRepresentable>(_ k: String, _ d: T) -> T where T.RawValue == String { r[k].s.flatMap(T.init) ?? d }
        let f = Facts(text: r["text"].s ?? "", subject: e("subject", .unknown), kind: e("kind", .unknown), mode: e("mode", .unknown),
                      lasting: e("lasting", .unknown), condition: r["condition"].s, proof: e("proof", .inferred), review: e("review", .pending),
                      proactive: r["proactive"].on, pinned: r["pinned"].on, occurred: r["occurred"].s, validFrom: r["valid_from"].s, validTo: r["valid_to"].s, cues: r["cues"].s)
        return Memo.Version(rev: r["rev"].i ?? 0, action: e("action", .create), status: e("status", .active), facts: f,
                            by: r["by"].s ?? "", reason: r["reason"].s, at: Date(timeIntervalSince1970: r["at"].d ?? 0))
    }

    // MARK: 搬家

    /// 以前的 memory.json 一次搬进来，条数对上才算数；搬过的不再搬
    func adopt(_ old: Memory, ai: String) throws -> Int {
        try db.tx {
            var moved = 0
            for n in old.notes {
                if n.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { moved += 1; continue }      // 以前能存空白的，跳过不搬
                if try db.one("SELECT 1 AS y FROM items WHERE legacy=?", Val(n.id)) != nil { moved += 1; continue }
                let f = Facts(text: n.text, proof: .imported)
                let m = try addIn(f, ai: ai, scope: scopeIn(n.project), path: nil, legacy: n.id, quotes: [], action: .imported, status: .active,
                                  by: "import", reason: "memory.json", at: n.date)
                try db.run("INSERT OR REPLACE INTO origins(source, origin, item, outcome) VALUES ('memory.json', ?, ?, 'imported')", .text(String(n.id)), .text(m.id))
                moved += 1
            }
            guard moved == old.notes.count else { throw VaultError.bad("搬过来的条数对不上") }
            return moved
        }
    }

    /// 给导入用：一件事在一个事务里做完
    func inTx<T>(_ body: () throws -> T) throws -> T { try db.tx(body) }
    var raw: Db { db }
}
