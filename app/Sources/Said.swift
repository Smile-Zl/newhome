import Foundation

/// 以前说过的话的目录：翻原话不用把所有聊天从头读一遍。只是目录，原话在聊天文件里；放在缓存里，删了会自己重建，不进备份。
/// 忘掉的话翻出来时由调用的地方盖上，盖完对不上的不给
actor Said {
    private let queue = DispatchSerialQueue(label: "said")
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }
    private let db: Db

    nonisolated struct Hit: Sendable, Equatable {
        var chat: UUID, line: UUID, mine: Bool, who: String?, at: Date?, text: String
        var score = 0.0
        var unit = "", seq = 0
    }

    init(at dir: URL, protect: Bool = true) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: protect ? [.protectionKey: FileProtectionType.complete] : nil)
        let path = dir.appending(path: "said.sqlite")
        if let d = try? Said.open(path, protect) { db = d } else {      // 坏了：本来就是能重建的，扔掉重来
            for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path.path(percentEncoded: false) + s) }
            db = try Said.open(path, protect)
        }
    }

    nonisolated private static func open(_ path: URL, _ protect: Bool) throws -> Db {
        let db = try Db(path: path.path(percentEncoded: false), protect: protect)
        try db.exec("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;")
        try db.exec("""
            CREATE TABLE IF NOT EXISTS units(chat TEXT NOT NULL, unit TEXT NOT NULL, sig TEXT NOT NULL, PRIMARY KEY(chat, unit));
            CREATE TABLE IF NOT EXISTS said(n INTEGER PRIMARY KEY, chat TEXT NOT NULL, unit TEXT NOT NULL, seq INTEGER NOT NULL, line TEXT NOT NULL, mine INTEGER NOT NULL, who TEXT, at REAL, text TEXT NOT NULL);
            CREATE INDEX IF NOT EXISTS said_unit ON said(chat, unit, seq);
            CREATE INDEX IF NOT EXISTS said_at ON said(at);
            CREATE VIRTUAL TABLE IF NOT EXISTS said_fts USING fts5(grams, uni, words, \(Vault.tokenizer));
            """)
        return db
    }

    /// 跟聊天文件对一遍：新的、改过的那几截重新编，删掉的拿走。一截一两百句，改一句只重编那一截
    func sync(_ shelf: Shelf, _ chats: [(id: UUID, owner: String?)]) async throws {
        let keep = Set(chats.map(\.id.uuidString))
        for r in try db.rows("SELECT DISTINCT chat FROM units") { if let c = r["chat"].s, !keep.contains(c) { try db.tx { try wipe(c, nil) } } }
        for one in chats {
            let id = one.id.uuidString, now = shelf.units(one.id)
            guard !now.isEmpty else { continue }
            let had = Dictionary(try db.rows("SELECT unit, sig FROM units WHERE chat=?", [.text(id)]).map { ($0["unit"].s ?? "", $0["sig"].s ?? "") }, uniquingKeysWith: { a, _ in a })
            for u in had.keys where !now.contains(where: { $0.name == u }) { try db.tx { try wipe(id, u) } }
            for u in now where had[u.name] != u.sig {
                try Task.checkCancellation()
                guard let lines = u.name.isEmpty ? shelf.tail(one.id)?.lines : shelf.part(one.id, u.name) else { continue }
                try db.tx {
                    try wipe(id, u.name)
                    for (k, l) in lines.enumerated() where !l.text.isEmpty && l.cue != true {
                        try db.run("INSERT INTO said(chat, unit, seq, line, mine, who, at, text) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                                   .text(id), .text(u.name), Val(k), .text(l.id.uuidString), Val(l.mine), Val(l.mine ? nil : l.who ?? one.owner), l.at.map { .real($0.timeIntervalSince1970) } ?? .null, .text(l.text))
                        let t = Cut.plain(String(l.text.prefix(4000)))
                        try db.run("INSERT INTO said_fts(rowid, grams, uni, words) VALUES (?, ?, ?, ?)", .int(db.lastRow), .text(t.grams.joined(separator: " ")), .text(t.uni.joined(separator: " ")), .text(t.words.joined(separator: " ")))
                    }
                    try db.run("INSERT OR REPLACE INTO units(chat, unit, sig) VALUES (?, ?, ?)", .text(id), .text(u.name), .text(u.sig))
                }
                await Task.yield()
            }
        }
    }

    private func wipe(_ chat: String, _ unit: String?) throws {
        let only = unit == nil ? "chat=?" : "chat=? AND unit=?", args = [Val.text(chat)] + (unit.map { [Val.text($0)] } ?? [])
        try db.rows("DELETE FROM said_fts WHERE rowid IN (SELECT n FROM said WHERE \(only))", args)
        try db.rows("DELETE FROM said WHERE \(only)", args)
        try db.rows("DELETE FROM units WHERE \(only)", args)
    }

    nonisolated private static func read(_ r: DbRow) -> Hit? {
        guard let c = r["chat"].s.flatMap(UUID.init(uuidString:)), let l = r["line"].s.flatMap(UUID.init(uuidString:)) else { return nil }
        return Hit(chat: c, line: l, mine: r["mine"].on, who: r["who"].s, at: r["at"].d.map { Date(timeIntervalSince1970: $0) }, text: r["text"].s ?? "", score: -(r["score"].d ?? 0), unit: r["unit"].s ?? "", seq: r["seq"].i ?? 0)
    }

    /// 找说到这些的话，最像的在前。only：只在这几段里；skip：眼前就带着的那几句不用找；days：只看这几天的
    func find(_ words: String, limit: Int = 12, only: Set<UUID>? = nil, skip: Set<UUID> = [], days: ClosedRange<Date>? = nil) throws -> [Hit] {
        guard let match = Cut.ask(words) else { return [] }
        let when = days == nil ? "" : " AND s.at >= ? AND s.at <= ?", args = days.map { [Val.real($0.lowerBound.timeIntervalSince1970), .real($0.upperBound.timeIntervalSince1970)] } ?? []
        var hits = try db.rows("SELECT s.*, bm25(said_fts, 1.0, 0.6, 1.0) AS score FROM said_fts JOIN said s ON s.n = said_fts.rowid WHERE said_fts MATCH ?\(when) ORDER BY score LIMIT 300", [.text(match)] + args)
            .compactMap(Said.read).filter { only?.contains($0.chat) ?? true && !skip.contains($0.line) }
        for i in hits.indices where hits[i].mine { hits[i].score *= 1.2 }      // 问起以前，多半是问对方自己说过的
        hits.sort { $0.score > $1.score }
        guard let top = hits.first?.score else { return [] }
        return Array(hits.filter { $0.score >= top * 0.35 }.prefix(limit))
    }

    /// 那几天对方说过的，按时间
    func during(_ days: ClosedRange<Date>, only: Set<UUID>? = nil, skip: Set<UUID> = [], limit: Int = 200) throws -> [Hit] {
        try db.rows("SELECT * FROM said WHERE mine=1 AND at >= ? AND at <= ? ORDER BY at LIMIT ?", [.real(days.lowerBound.timeIntervalSince1970), .real(days.upperBound.timeIntervalSince1970), Val(limit * 3)])
            .compactMap(Said.read).filter { only?.contains($0.chat) ?? true && !skip.contains($0.line) }.prefix(limit).map { $0 }
    }

    /// 那句的前一句、后一句：要问的名字常常在旁边那句里
    func beside(_ h: Hit) throws -> [Hit] {
        try db.rows("SELECT * FROM said WHERE chat=? AND unit=? AND seq IN (?, ?) ORDER BY seq", [.text(h.chat.uuidString), .text(h.unit), Val(h.seq - 1), Val(h.seq + 1)]).compactMap(Said.read)
    }

    func count() throws -> Int { try db.one("SELECT count(*) AS n FROM said")?["n"].i ?? 0 }
}

nonisolated extension Cut {
    /// 编原话目录用的切法：两字一组、单个汉字、别的文字按词。不分词，快
    static func plain(_ text: String) -> (grams: [String], uni: [String], words: [String]) {
        let rs = runs(norm(text))
        return (rs.filter { $0.0 != .other }.flatMap { grams($0.1) }, singles(text), rs.filter { $0.0 == .other }.map { folded(String($0.1)) })
    }

    /// 查原话目录的问法
    static func ask(_ query: String) -> String? {
        func q(_ t: String) -> String { "\"" + t.replacing("\"", with: "\"\"") + "\"" }
        func pick(_ all: [String], _ n: Int) -> [String] {
            var seen = Set<String>()
            return Array(all.lazy.filter { !common.contains($0) && seen.insert($0).inserted }.prefix(n))
        }
        let t = plain(query)
        let parts = [("grams", pick(t.grams, 60)), ("uni", pick(t.uni, 40)), ("words", pick(t.words.filter { $0.count > 1 }, 30))].filter { !$0.1.isEmpty }
        return parts.isEmpty ? nil : parts.map { $0.0 + ":(" + $0.1.map(q).joined(separator: " OR ") + ")" }.joined(separator: " OR ")
    }
}

nonisolated extension Recall {
    /// 这句是不是在问以前的事
    static func past(_ s: String) -> Bool {
        guard s.count >= 4 else { return false }
        return ["上次", "上回", "之前", "以前", "那次", "那天", "那家", "说过", "提过", "聊过", "讲过", "问过", "记得", "还记", "记不记", "来着", "当时", "最早", "第一次"].contains { s.contains($0) } || span(s) != nil && asking(s)
    }

    static func asking(_ s: String) -> Bool { ["？", "?", "吗", "什么", "哪", "谁", "几", "怎么", "多少", "来着", "有没有", "是不是"].contains { s.contains($0) } }

    /// 话里说到的过去的日子：昨天、三天前、上周三、上周、上个月、12月5号、去年。回从哪天到哪天（含两头）。「今天」不算：太常挂在嘴边
    static func span(_ s: String, now: Date = .now) -> ClosedRange<Date>? {
        if ["明年", "后年", "下个月", "下月", "下周", "下星期", "下礼拜"].contains(where: s.contains) { return nil }      // 说的是以后
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        func days(_ a: Date, _ b: Date) -> ClosedRange<Date>? {
            guard let end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: b)), a < now else { return nil }
            return cal.startOfDay(for: a)...max(cal.startOfDay(for: a), end.addingTimeInterval(-1))
        }
        func key(_ k: String) -> ClosedRange<Date>? {
            switch k.count {
            case 10: return parse(k).flatMap { days($0, $0) }
            case 7: return parse(k + "-01").flatMap { a in cal.date(byAdding: .month, value: 1, to: a).flatMap { cal.date(byAdding: .day, value: -1, to: $0) }.flatMap { days(a, $0) } }
            case 4: return parse(k + "-01-01").flatMap { a in parse(k + "-12-31").flatMap { days(a, $0) } }
            default: return nil
            }
        }
        let num = "[0-9一二两三四五六七八九十]"
        for p in ["大前天", "前天", "昨天", "昨晚", "\(num){1,3}天前", "上上?个?(周|星期|礼拜)[一二三四五六日天]", "([0-9]{4}年)?\(num){1,3}月\(num){1,3}[日号]"] {
            if let r = s.range(of: p, options: .regularExpression), let k = date(String(s[r]), from: now, ahead: false), let d = key(k) { return d }
        }
        // 「两周前」「三个月前」不是正好那一天：前后放宽些
        for (p, wide) in [("\(num){1,2}(个?星期|周|个?礼拜)前", 3), ("\(num){1,2}个月前", 16), ("\(num){1,2}年前", 183)] {
            if let r = s.range(of: p, options: .regularExpression), let k = date(String(s[r]), from: now, ahead: false), let d = parse(k),
               let a = cal.date(byAdding: .day, value: -wide, to: d), let b = cal.date(byAdding: .day, value: wide, to: d) { return days(a, min(b, now)) }
        }
        let today = cal.startOfDay(for: now), monday = cal.date(byAdding: .day, value: -((cal.component(.weekday, from: today) + 5) % 7), to: today) ?? today
        func week(_ n: Int, _ from: Int = 0) -> ClosedRange<Date>? {
            guard let a = cal.date(byAdding: .day, value: n * 7 + from, to: monday), let b = cal.date(byAdding: .day, value: n * 7 + 6, to: monday) else { return nil }
            return days(a, b)
        }
        if s.range(of: "上个?周末", options: .regularExpression) != nil { return week(-1, 5) }
        if s.range(of: "上上个?(周|星期|礼拜)", options: .regularExpression) != nil { return week(-2) }
        if s.range(of: "上个?(周|星期|礼拜)", options: .regularExpression) != nil { return week(-1) }
        for p in ["上个?月", "([0-9]{4}年|去年|今年)?\(num){1,2}月(份)?(?!\(num))"] {
            guard let r = s.range(of: p, options: .regularExpression) else { continue }
            var t = String(s[r])
            if t.hasSuffix("份") { t.removeLast() }
            if t.hasPrefix("去年") || t.hasPrefix("今年") {
                let y = cal.component(.year, from: today) - (t.hasPrefix("去年") ? 1 : 0)
                t = "\(y)年" + t.dropFirst(2)
            }
            if let k = date(t, from: now, ahead: false), let d = key(k) { return d }
        }
        return s.contains("去年") ? key(String(cal.component(.year, from: today) - 1)) : nil
    }
}

extension Home {
    /// 在以前的原话里翻。眼前还带着的不翻；忘掉的盖上，盖完对不上的不要。语义模型在的话，前二十几条再按意思排一遍
    func dig(_ words: String, limit: Int, only: Set<UUID>?, days: ClosedRange<Date>? = nil) async -> [Said.Hit] {
        guard let said, let vault else { return [] }
        let all = entries.map { (id: $0.id, owner: $0.who) }
        try? await said.sync(shelf, all)
        let skip = Set(live().map(\.id))
        var hits = (try? await said.find(words, limit: 24, only: only, skip: skip, days: days)) ?? []
        if hits.isEmpty, let days { hits = ((try? await said.during(days, only: only, skip: skip)) ?? []).sorted { $0.text.count > $1.text.count } }      // 光问那几天：挑话长的几句
        guard let masks = try? await vault.chatMasks(hits.map(\.line.uuidString)) else { return [] }
        for i in hits.indices { if let m = masks[hits[i].line.uuidString] { hits[i].text = Vault.cover(hits[i].text, m) } }
        hits = hits.filter { h in masks[h.line.uuidString] == nil || Cut.alike(words, h.text) > 0 }
        if Sense.on, hits.count > limit {
            let texts = hits.map { Recall.snippet($0.text, words, room: 160) }
            let order = await Task.detached { () -> [Int] in
                guard let q = Sense.vector(words) else { return [] }
                let vs = texts.map { Sense.vector($0) }
                let ok = vs.indices.filter { vs[$0]?.model == q.model }
                let near = zip(ok, Sense.rank(q, ok.map { vs[$0]!.vec })).sorted { $0.1 > $1.1 }.map(\.0)
                var score = [Int: Double]()
                for (k, i) in texts.indices.enumerated() { score[i, default: 0] += 1 / Double(10 + k) }
                for (k, i) in near.enumerated() { score[i, default: 0] += 1 / Double(10 + k) }
                return score.sorted { $0.value > $1.value }.map(\.key)
            }.value
            if !order.isEmpty { hits = order.map { hits[$0] } }
        }
        return Array(hits.prefix(limit))
    }

    /// 一句原话写给 AI 看的样子。beside：连前后一句一起
    func told(_ h: Said.Hit, _ words: String, room: Int = 160, beside: Bool = false) async -> String {
        func by(_ x: Said.Hit) -> String { x.mine ? "对方" : x.who == nil || x.who == memoryOwner ? "你" : Crowd.name(x.who!, minds: minds) }
        var s = (h.at.map { Recall.day($0) + " " } ?? "") + "聊天里" + by(h) + "说：" + Recall.snippet(h.text, words, room: room)
        if beside, let said, let vault, let near = try? await said.beside(h), !near.isEmpty, let masks = try? await vault.chatMasks(near.map(\.line.uuidString)) {
            s += "（" + near.map { ($0.seq < h.seq ? "前一句" : "后一句") + by($0) + "：" + String(Vault.cover($0.text, masks[$0.line.uuidString] ?? []).split(whereSeparator: \.isNewline).joined(separator: " ").prefix(60)) }.joined(separator: "；") + "）"
        }
        return s.split(whereSeparator: \.isNewline).joined(separator: " ")
    }
}
