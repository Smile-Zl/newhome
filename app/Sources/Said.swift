import Foundation

/// 以前说过的话的目录：翻原话不用把所有聊天从头读一遍。只是目录，原话在聊天文件里；放在缓存里，删了会自己重建，不进备份。
/// 忘掉的话翻出来时由调用的地方盖上，盖完对不上的不给
actor SaidIndex {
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
        db = try SaidIndex.sound(path, protect)
    }

    /// 打开；真坏了（不是锁着屏读不到）才扔掉重来：本来就是能重建的
    nonisolated private static func sound(_ path: URL, _ protect: Bool) throws -> Db {
        do { return try open(path, protect) } catch let e as DbError where [11, 26].contains(e.code & 0xFF) {
            for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path.path(percentEncoded: false) + s) }
            return try open(path, protect)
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
            CREATE TABLE IF NOT EXISTS vecs(n INTEGER PRIMARY KEY, model TEXT NOT NULL, vec TEXT NOT NULL);
            CREATE VIRTUAL TABLE IF NOT EXISTS said_fts USING fts5(grams, uni, words, \(Vault.tokenizer));
            """)
        return db
    }

    /// 跟聊天文件对一遍：新的、改过的那几截重新编，删掉的拿走。一截一两百句，改一句只重编那一截。
    /// until：到这时候还没对完就先停（聊天在等着），剩下的后台接着对
    func sync(_ shelf: Shelf, _ chats: [(id: UUID, owner: String?)], until: Date = .distantFuture) async throws {
        let keep = Set(chats.map(\.id.uuidString))
        for r in try db.rows("SELECT DISTINCT chat FROM units") { if let c = r["chat"].s, !keep.contains(c) { try db.tx { try wipe(c, nil) } } }
        for one in chats {
            if Date.now > until { return }
            let id = one.id.uuidString
            let had = Dictionary(try db.rows("SELECT unit, sig FROM units WHERE chat=?", [.text(id)]).map { ($0["unit"].s ?? "", $0["sig"].s ?? "") }, uniquingKeysWith: { a, _ in a })
            let now = shelf.units(one.id, had: had)
            if now.isEmpty { try db.tx { try wipe(id, nil) }; continue }      // 文件没了：别处删的
            for u in had.keys where !now.contains(where: { $0.name == u }) { try db.tx { try wipe(id, u) } }
            // 主文件放最后：它记上了，就说明前面几截都编好了（下回看它没变，就不用再读它）
            for u in now.sorted(by: { !$0.name.isEmpty && $1.name.isEmpty }) where had[u.name] != u.sig {
                try Task.checkCancellation()
                if Date.now > until { return }
                guard let lines = u.name.isEmpty ? shelf.tail(one.id)?.lines : shelf.part(one.id, u.name) else { continue }
                try db.tx {
                    try wipe(id, u.name)
                    for (k, l) in lines.enumerated() where !l.text.isEmpty && l.cue != true {
                        try db.run("INSERT INTO said(chat, unit, seq, line, mine, who, at, text) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                                   .text(id), .text(u.name), Val(k), .text(l.id.uuidString), Val(l.mine), Val(l.mine ? nil : l.who ?? one.owner), .real(l.at?.timeIntervalSince1970 ?? 0), .text(l.text))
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
        try db.rows("DELETE FROM vecs WHERE n IN (SELECT n FROM said WHERE \(only))", args)
        try db.rows("DELETE FROM said_fts WHERE rowid IN (SELECT n FROM said WHERE \(only))", args)
        try db.rows("DELETE FROM said WHERE \(only)", args)
        try db.rows("DELETE FROM units WHERE \(only)", args)
    }

    nonisolated private static func read(_ r: DbRow) -> Hit? {
        guard let c = r["chat"].s.flatMap(UUID.init(uuidString:)), let l = r["line"].s.flatMap(UUID.init(uuidString:)) else { return nil }
        return Hit(chat: c, line: l, mine: r["mine"].on, who: r["who"].s, at: r["at"].d.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }, text: r["text"].s ?? "", score: -(r["score"].d ?? 0), unit: r["unit"].s ?? "", seq: r["seq"].i ?? 0)
    }

    /// 找说到这些的话，最像的在前。only：只在这几段里；skip：眼前就带着的那几句不用找；days：只看这几天的
    func find(_ words: String, limit: Int = 12, only: Set<UUID>? = nil, skip: Set<UUID> = [], days: ClosedRange<Date>? = nil) throws -> [Hit] {
        guard let match = Cut.ask(words) else { return [] }
        let w = SaidIndex.narrow(only, skip, days)      // 先筛再取前几百条：不该看的、眼前就有的不占名额
        var hits = try db.rows("SELECT s.*, bm25(said_fts, 1.0, 0.6, 1.0) AS score FROM said_fts JOIN said s ON s.n = said_fts.rowid WHERE said_fts MATCH ?\(w.sql) ORDER BY score LIMIT 200", [.text(match)] + w.args)
            .compactMap(SaidIndex.read)
        for i in hits.indices where hits[i].mine { hits[i].score *= 1.2 }      // 问起以前，多半是问对方自己说过的
        hits.sort { $0.score > $1.score }
        guard let top = hits.first?.score else { return [] }
        return Array(hits.filter { $0.score >= top * 0.35 }.prefix(limit))
    }

    /// 那几天对方说过的，按时间
    func during(_ days: ClosedRange<Date>, only: Set<UUID>? = nil, skip: Set<UUID> = [], limit: Int = 200) throws -> [Hit] {
        let w = SaidIndex.narrow(only, skip, days)
        return try db.rows("SELECT s.* FROM said s WHERE s.mine=1\(w.sql) ORDER BY s.at LIMIT ?", w.args + [Val(limit)]).compactMap(SaidIndex.read)
    }

    nonisolated private static func narrow(_ only: Set<UUID>?, _ skip: Set<UUID>, _ days: ClosedRange<Date>?) -> (sql: String, args: [Val]) {
        var sql = "", args: [Val] = []
        func list(_ n: Int) -> String { Array(repeating: "?", count: n).joined(separator: ",") }
        if let only { sql += " AND s.chat IN (\(list(only.count)))"; args += only.map { .text($0.uuidString) } }
        if !skip.isEmpty { sql += " AND s.line NOT IN (\(list(skip.count)))"; args += skip.map { .text($0.uuidString) } }
        if let days { sql += " AND s.at >= ? AND s.at <= ?"; args += [.real(days.lowerBound.timeIntervalSince1970), .real(days.upperBound.timeIntervalSince1970)] }
        return (sql, args)
    }

    /// 按意思找用的向量：只算对方说的、不太短的，从新的往老的补，最多八千句。一次几句，中间让一让
    func fill() async throws {
        guard Sense.any else { return }
        let names = Sense.names, marks = names.map { _ in "?" }.joined(separator: ",")
        let floor = try db.one("SELECT at FROM said WHERE mine=1 AND length(text) >= 6 ORDER BY at DESC LIMIT 1 OFFSET 8000")?["at"].d ?? -1      // 比这更早的不算
        var at = Double.greatestFiniteMagnitude, n = Int.max
        while !Task.isCancelled {
            let part = try db.rows("SELECT s.n, s.at, s.text FROM said s LEFT JOIN vecs x ON x.n = s.n WHERE (s.at < ? OR (s.at = ? AND s.n < ?)) AND s.at > ? AND s.mine=1 AND length(s.text) >= 6 AND (x.vec IS NULL OR x.model NOT IN (\(marks))) ORDER BY s.at DESC, s.n DESC LIMIT 6",
                                   [.real(at), .real(at), Val(n), .real(floor)] + names.map { .text($0) })
            guard let last = part.last, let k = last["n"].i else { break }
            (at, n) = (last["at"].d ?? 0, k)
            let got = part.compactMap { r in Sense.vector(String((r["text"].s ?? "").prefix(300))).map { (n: r["n"].i ?? 0, model: $0.model, vec: $0.vec) } }
            try db.tx { for g in got { try db.run("INSERT OR REPLACE INTO vecs(n, model, vec) VALUES (?, ?, ?)", Val(g.n), .text(g.model), .text(Sense.pack16(g.vec))) } }
            try await Task.sleep(for: .milliseconds(120))
        }
        // 只找某几段、某几天时用得上早先算好的，多留一些；四万句以外的不留了（原话和按字找的都还在）
        if !Task.isCancelled, let old = try db.one("SELECT at FROM said WHERE mine=1 AND length(text) >= 6 ORDER BY at DESC LIMIT 1 OFFSET 40000")?["at"].d { try db.run("DELETE FROM vecs WHERE n IN (SELECT n FROM said WHERE at < ?)", .real(old)) }
    }

    /// 意思相近的原话：问「上回聚餐的地点」，找得到「那顿饭在莫干小馆」
    func near(_ words: String, limit: Int = 8, floor: Float = 0.3, only: Set<UUID>? = nil, skip: Set<UUID> = [], days: ClosedRange<Date>? = nil) throws -> [Hit] {
        guard let q = Sense.vector(words) else { return [] }
        let w = SaidIndex.narrow(only, skip, days)
        let rows = try db.rows("SELECT s.n, x.vec FROM vecs x JOIN said s ON s.n = x.n WHERE x.model = ?\(w.sql) ORDER BY s.at DESC LIMIT 8000", [.text(q.model)] + w.args)
        let all = rows.compactMap { r in (r["vec"].s.flatMap(Sense.unpack16)).map { (n: r["n"].i ?? 0, vec: $0) } }
        let top = zip(Sense.rank(q, all.map(\.vec)), all).filter { $0.0 >= floor }.sorted { $0.0 > $1.0 }.prefix(limit)
        return try top.compactMap { s, one in try db.one("SELECT * FROM said WHERE n=?", Val(one.n)).flatMap(SaidIndex.read).map { h in var h = h; h.score = Double(s); return h } }
    }

    /// 还跟聊天文件对得上的才给：目录没来得及跟上的那截（刚删了、改了一句），先不拿出来
    func fresh(_ hits: [Hit], _ shelf: Shelf) throws -> [Hit] {
        var ok: [String: Bool] = [:]
        for c in Set(hits.map(\.chat)) {
            let had = Dictionary(try db.rows("SELECT unit, sig FROM units WHERE chat=?", [.text(c.uuidString)]).map { ($0["unit"].s ?? "", $0["sig"].s ?? "") }, uniquingKeysWith: { a, _ in a })
            for u in shelf.units(c, had: had) { ok[c.uuidString + u.name] = had[u.name] == u.sig }
        }
        // 目录里现在的那一句也得还是这些字（翻出来以后目录可能刚跟上）
        return try hits.compactMap { h in
            guard var now = try db.one("SELECT * FROM said WHERE chat=? AND line=?", .text(h.chat.uuidString), .text(h.line.uuidString)).flatMap(SaidIndex.read),
                  now.text == h.text, ok[now.chat.uuidString + now.unit] == true else { return nil }
            now.score = h.score
            return now
        }
    }

    /// 那句的前一句、后一句：要问的名字常常在旁边那句里
    func beside(_ h: Hit) throws -> [Hit] {
        let three = try db.rows("SELECT * FROM said WHERE chat=? AND unit=? AND seq BETWEEN ? AND ? ORDER BY seq", [.text(h.chat.uuidString), .text(h.unit), Val(h.seq - 1), Val(h.seq + 1)]).compactMap(SaidIndex.read)
        guard three.contains(where: { $0.seq == h.seq && $0.line == h.line }) else { return [] }      // 这一截刚重编过，位置变了：不猜
        return three.filter { $0.seq != h.seq }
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
        let t = plain(query)
        let parts = [("grams", pick(t.grams, 60)), ("uni", pick(t.uni, 40)), ("words", pick(t.words.filter { $0.count > 1 }, 30))].filter { !$0.1.isEmpty }
        return parts.isEmpty ? nil : parts.map { $0.0 + ":(" + $0.1.map(q).joined(separator: " OR ") + ")" }.joined(separator: " OR ")
    }
}

nonisolated extension Recall {
    /// 这句是不是在问以前的事
    static func past(_ s: String) -> Bool {
        guard s.count >= 4 else { return false }
        if ["上次", "上回", "那次", "说过", "提过", "聊过", "讲过", "问过", "记得", "还记", "记不记", "来着", "last time", "do you remember", "you said", "i said", "i told you", "you told me", "we talked about", "we discussed", "you mentioned", "i mentioned"].contains(where: { s.localizedCaseInsensitiveContains($0) }) { return true }      // 英文的不分大小写
        guard asking(s) else { return false }
        return span(s) != nil || !ahead(s) && ["之前", "以前", "那天", "那家", "当时", "最早", "第一次", "earlier", "previously", "back then", "that day", "the first time"].contains(where: { s.localizedCaseInsensitiveContains($0) })
    }

    /// 说的是以后
    static func ahead(_ s: String) -> Bool { ["明年", "后年", "明天", "后天", "下个月", "下月", "下周", "下星期", "下礼拜", "tomorrow", "next week", "next month", "next year"].contains { s.localizedCaseInsensitiveContains($0) } }

    /// 去掉「上次、记得、昨天」这些，剩下真要找的词。什么都不剩就是空的
    static func topic(_ s: String) -> String {
        var t = s
        for p in ["还?记不?记?得(吗|不)?", "上上?(次|回)", "(之|以)前", "那(次|天|时候)", "当时", "来着", "(我|你|咱们?|我们)?(说|提|聊|讲|问)过(的)?", "大前天|前天|昨天|昨晚", "上上?个?(周|星期|礼拜)[一二三四五六日天末]?", "上个?月(底|末)?", "去年|前年",
                  "(我们|咱们?|你们|我|你)都?(聊|说|讲|谈|干)(了|到|些|嘛|啥|什么)+",
                  "(叫|是)?(什么|哪儿?|谁|几|多少|怎么)(时候|个|家|样)?", "[那这](个|家|部|首|次|件|位|本|只|条|张|些|边|里)?", "(是|就)?因为|现在|我们|咱们|你们|我|你|在|是|有没有|说", "[？?吗呢啊呀吧了的。，,！!~～]+"] { t = t.replacingOccurrences(of: p, with: " ", options: .regularExpression) }
        return t.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// 要找的词剩不下什么（「那家店」「她去」）：光靠它找不准，得把前一句也算上
    static func thin(_ topic: String) -> Bool {
        topic.replacingOccurrences(of: "[那这哪她他它我你们个家件边次去在是有说放过跟和都还也]", with: "", options: .regularExpression).filter { $0.isLetter || $0.isNumber }.count < 2
    }

    /// 没头没尾的话：光看它不知道说的是谁、是哪件
    static func dangling(_ s: String) -> Bool { s.filter { $0.isLetter || $0.isNumber }.count <= 8 || ["她", "他", "它", "那个", "这个", "那家", "那件", "那边"].contains { s.contains($0) } }

    static func asking(_ s: String) -> Bool { ["？", "?", "吗", "什么", "哪", "谁", "几", "怎么", "多少", "来着", "有没有", "是不是"].contains { s.contains($0) } }

    /// 话里说到的过去的日子：昨天、三天前、上周三、上周、上个月、12月5号、去年。回从哪天到哪天（含两头）。「今天」不算：太常挂在嘴边
    static func span(_ s: String, now: Date = .now) -> ClosedRange<Date>? {
        if ahead(s) { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        func days(_ a: Date, _ b: Date) -> ClosedRange<Date>? {
            guard let end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: b)), a < now else { return nil }
            return cal.startOfDay(for: a)...max(cal.startOfDay(for: a), end.addingTimeInterval(-0.001))
        }
        func key(_ k: String) -> ClosedRange<Date>? {
            switch k.count {
            case 10: return parse(k).flatMap { days($0, $0) }
            case 7: return parse(k + "-01").flatMap { a in cal.date(byAdding: .month, value: 1, to: a).flatMap { cal.date(byAdding: .day, value: -1, to: $0) }.flatMap { days(a, $0) } }
            case 4: return parse(k + "-01-01").flatMap { a in parse(k + "-12-31").flatMap { days(a, $0) } }
            default: return nil
            }
        }
        /// 「去年12月5号」→「2025年12月5号」
        func year(_ t: String) -> String {
            for (w, n) in [("去年", 1), ("前年", 2), ("今年", 0)] where t.hasPrefix(w) { return "\(cal.component(.year, from: now) - n)年" + t.dropFirst(2) }
            return t
        }
        let num = "[0-9一二两三四五六七八九十]"
        for p in ["大前天", "前天", "昨天", "昨晚", "\(num){1,3}天前", "上上?个?(周|星期|礼拜)[一二三四五六日天]", "([0-9]{4}年|去年|前年|今年)?\(num){1,3}月\(num){1,3}[日号]"] {
            if let r = s.range(of: p, options: .regularExpression), let k = date(year(String(s[r])), from: now, ahead: false), let d = key(k) { return d }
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
        if s.range(of: "上上个?周末", options: .regularExpression) != nil { return week(-2, 5) }
        if s.range(of: "上个?周末", options: .regularExpression) != nil { return week(-1, 5) }
        if s.range(of: "上上个?(周|星期|礼拜)", options: .regularExpression) != nil { return week(-2) }
        if s.range(of: "上个?(周|星期|礼拜)", options: .regularExpression) != nil { return week(-1) }
        if s.range(of: "上个?月(底|末)", options: .regularExpression) != nil, let k = date("上个月", from: now), let d = key(k), let a = cal.date(byAdding: .day, value: -6, to: d.upperBound) { return days(a, d.upperBound) }
        for p in ["上个?月", "([0-9]{4}年|去年|前年|今年)?\(num){1,2}月(份)?(?!\(num))"] {
            guard let r = s.range(of: p, options: .regularExpression) else { continue }
            var t = String(s[r])
            if t.hasSuffix("份") { t.removeLast() }
            t = year(t)
            if let k = date(t, from: now, ahead: false), let d = key(k) { return d }
        }
        return s.contains("去年") ? key(String(cal.component(.year, from: today) - 1)) : nil
    }
}

extension Home {
    /// 原话的目录。锁着屏打不开的，下回再开
    func echoes() -> SaidIndex? {
        if saidIndex == nil { saidIndex = try? SaidIndex(at: URL.cachesDirectory.appending(path: "said/" + shelf.home.lastPathComponent)) }
        return saidIndex
    }

    /// 目录跟上新说的话，意思的向量也补上。打开 App、回到前台时在后台做
    func freshenEchoes() async {
        guard !freshening, let said = echoes() else { return }
        freshening = true
        defer { freshening = false }
        try? await said.sync(shelf, entries.map { (id: $0.id, owner: $0.who) })
        guard Sense.on else { return }
        if !Sense.any { await Sense.prepare(Sense.wanted) }      // 没装好的先备；这台没有就算了，按字找
        try? await said.fill()
    }

    /// 在以前的原话里翻：按字找的和按意思找的合起来。眼前还带着的不翻；忘掉的盖上，盖完对不上的不要
    func dig(_ words: String, limit: Int, only: Set<UUID>?, days: ClosedRange<Date>? = nil) async -> [SaidIndex.Hit] {
        guard let said = echoes(), let vault else { return [] }
        flush()
        try? await said.sync(shelf, entries.map { (id: $0.id, owner: $0.who) }, until: .now.addingTimeInterval(1.2))      // 聊天在等：对不完先用有的
        let skip = Set(live().map(\.id)), topic = Recall.topic(words)
        let a = topic.isEmpty ? [] : (try? await said.find(topic, limit: 16, only: only, skip: skip, days: days)) ?? []
        // 按意思的拿整句去找：12-17 量过，去掉虚词只剩几个词，20 道从 14 掉到 7
        let b = topic.isEmpty || !Sense.on ? [] : (try? await said.near(words, limit: 8, only: only, skip: skip, days: days)) ?? []
        var score: [UUID: Double] = [:], hit: [UUID: SaidIndex.Hit] = [:]
        for (k, h) in a.enumerated() { score[h.line, default: 0] += 1 / Double(10 + k) + 1e-9; hit[h.line] = h }
        for (k, h) in b.enumerated() { score[h.line, default: 0] += 1 / Double(10 + k); hit[h.line] = h }
        var hits = score.sorted { $0.value > $1.value }.compactMap { hit[$0.key] }
        for one in [a.first, b.first].compactMap({ $0 }) where hits.firstIndex(where: { $0.line == one.line }) ?? 0 >= limit {      // 两边各自的头一名都留着：别被两边都沾一点的挤掉
            hits.removeAll { $0.line == one.line }
            hits.insert(one, at: max(limit - 1, 0))
        }
        if hits.isEmpty, let days, Recall.thin(topic) { hits = ((try? await said.during(days, only: only, skip: skip)) ?? []).sorted { $0.text.count > $1.text.count } }      // 光问那几天：挑话长的几句
        hits = (try? await said.fresh(hits, shelf)) ?? []
        guard let masks = try? await vault.chatMasks(hits.map(\.line.uuidString)) else { return [] }
        for i in hits.indices { if let m = masks[hits[i].line.uuidString] { hits[i].text = Vault.cover(hits[i].text, m) } }
        return Array(hits.filter { h in masks[h.line.uuidString] == nil || Cut.alike(topic, h.text) > 0 }.prefix(limit))
    }

    /// 今天翻出来贴过的是哪几句：它们被删、被改了，贴过的就不能再发
    func remember(told ids: [UUID]) {
        let day = Recall.day(.now)
        var all = UserDefaults.standard.dictionary(forKey: "told") as? [String: [String]] ?? [:]
        all = [day: Array(Set((all[day] ?? []) + ids.map(\.uuidString)))]
        UserDefaults.standard.set(all, forKey: "told")
    }

    /// 这几句没了、改了：别的聊天里贴过的话，今天贴的都不再发
    func untold(_ ids: [UUID]) {
        let all = Set((UserDefaults.standard.dictionary(forKey: "told") as? [String: [String]] ?? [:]).values.flatMap { $0 })
        if !all.isEmpty, ids.contains(where: { all.contains($0.uuidString) }) { memoEdits += 1; epoch += 1 }      // 贴在话上的、这一回里刚翻出来的，都作废
    }

    /// 一句原话写给 AI 看的样子。beside：连前后一句一起
    func told(_ h: SaidIndex.Hit, _ words: String, room: Int = 160, beside: Bool = false) async -> String {
        func by(_ x: SaidIndex.Hit) -> String { x.mine ? "对方" : x.who == nil || x.who == memoryOwner ? "你" : Crowd.name(x.who!, minds: minds) }
        var ids = [h.line]
        defer { remember(told: ids) }
        var s = (h.at.map { Recall.day($0) + " " } ?? "") + "聊天里" + by(h) + "说：" + Recall.snippet(h.text, words, room: room)
        if beside, let said = echoes(), let vault, let near = try? await said.beside(h), !near.isEmpty, let masks = try? await vault.chatMasks(near.map(\.line.uuidString)) {
            ids += near.map(\.line)
            s += "（" + near.map { ($0.seq < h.seq ? "前一句" : "后一句") + by($0) + "：" + String(Vault.cover($0.text, masks[$0.line.uuidString] ?? []).split(whereSeparator: \.isNewline).joined(separator: " ").prefix(60)) }.joined(separator: "；") + "）"
        }
        return s.split(whereSeparator: \.isNewline).joined(separator: " ")
    }
}
