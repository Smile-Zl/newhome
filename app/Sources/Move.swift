import Foundation
import CryptoKit

/// 搬家包：manifest.json 加两份 JSONL（记忆、聊天），同一时刻导出的
nonisolated struct Manifest: Codable, Sendable {
    struct File: Codable, Sendable { var name: String; var count: Int; var sha256: String }
    var schema: Int
    var source: String      // 从哪个库来的，换台机器导也是同一个
    var cutoff: String
    var memories: File
    var messages: File
    /// 包里别的文件（经期、记账这些）是什么：没写的照文件名收
    var extras: [Extra]?
    struct Extra: Codable, Sendable { var name: String; var about: String }
}

/// 旧库里的一条记忆，只取认得的字段，原样另存一份
nonisolated struct OldMemo: Sendable {
    var line: Int
    var id: String
    var text: String
    var category: String?
    var superseded = false
    var status: String?
    var supersededBy: String?
    var supersededReason: String?
    var replaces: String?
    var path: String?
    var src: String?
    var srcQuote: String?
    var scope: String?
    var subject: String?
    var kind: String?
    var validFrom: String?
    var validTo: String?
    var occurred: String?
    var recorded: Date?
    var sourceMessageIds: [String] = []
    var provenance: String?
    var draft = false
    var raw: String
    var hash: String

    var inactive: Bool { superseded || status == "superseded" }
}

/// 旧聊天里的一句
nonisolated struct OldLine: Sendable {
    var id: String
    var speaker: String      // user / ai / system
    var text: String
    var at: String?
    var terms = Cut.Terms()
}

/// 搬家后逐条的结果：每条有且只有一个
nonisolated struct Moved: Codable, Sendable, Equatable {
    var total = 0
    var outcomes: [String: Int] = [:]
    var issues: [Issue] = []        // 只写编号和原因，不写内容
    var messages = 0
    var newMessages = 0
    var flags: [String: Int] = [:]  // 可以重叠的标签：旧稿、被替换、没原话
    var badMessages = 0             // 聊天里读不懂、没搬的行

    struct Issue: Codable, Sendable, Equatable { var origin: String; var outcome: String; var why: String }

    var closed: Bool { outcomes.values.reduce(0, +) == total }
}

nonisolated enum Move {
    struct Pack: Sendable {
        var manifest: Manifest
        var memos: [OldMemo]
        var unreadable: [(line: Int, why: String)]
        var lines: [OldLine]
        var badMessages = 0      // 聊天里读不懂的行
    }

    enum Trouble: Error, Equatable { case manifest, file(String), count(String), sha(String) }

    static func sha(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

    /// 读包、对校验和与条数。在后台做，不占记忆库的队列。
    static func read(_ dir: URL) throws -> Pack {
        guard Backup.plain(dir, "manifest.json"), let m = try? JSONDecoder().decode(Manifest.self, from: Data(contentsOf: dir.appending(path: "manifest.json"))), m.schema == 1 else { throw Trouble.manifest }
        func load(_ f: Manifest.File) throws -> [Substring] {
            guard Backup.safe(f.name), !f.name.contains("/"), Backup.plain(dir, f.name), let d = try? Data(contentsOf: dir.appending(path: f.name)) else { throw Trouble.file(f.name) }
            guard sha(d) == f.sha256.lowercased() else { throw Trouble.sha(f.name) }
            let rows = String(decoding: d, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: true).filter { !$0.allSatisfy(\.isWhitespace) }
            guard rows.count == f.count else { throw Trouble.count(f.name) }
            return rows
        }
        var memos: [OldMemo] = [], bad: [(Int, String)] = []
        for (i, row) in try load(m.memories).enumerated() {
            if let o = memo(String(row), line: i + 1) { memos.append(o) } else { bad.append((i + 1, "读不懂")) }
        }
        var lines: [OldLine] = [], badMessages = 0
        for (i, row) in try load(m.messages).enumerated() {
            guard let d = JSON.read(String(row)) else { badMessages += 1; continue }
            let from = d["from"] as? String ?? ""
            let speaker = from == "user" ? "user" : from == "system" ? "system" : "ai"
            let id = (d["id"] as? String) ?? (d["id"] as? NSNumber)?.stringValue ?? "line:\(i + 1)"
            var l = OldLine(id: id, speaker: speaker, text: d["text"] as? String ?? "", at: time(d["time"]))
            if speaker != "system" { l.terms = Cut.terms(l.text) }
            lines.append(l)
        }
        return Pack(manifest: m, memos: memos, unreadable: bad, lines: lines, badMessages: badMessages)
    }

    static func date(_ s: String) -> Date? {
        (try? Date(s, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(s, strategy: .iso8601))
    }

    static func time(_ v: Any?) -> String? {
        guard let v else { return nil }
        switch v {
        case let s as String: return s.isEmpty ? nil : s
        case let n as NSNumber:
            let t = n.doubleValue
            return Date(timeIntervalSince1970: t > 1e12 ? t / 1000 : t).formatted(.iso8601)
        default: return nil
        }
    }

    static func memo(_ row: String, line: Int) -> OldMemo? {
        guard let d = JSON.read(row), let id = (d["id"] as? String) ?? (d["id"] as? NSNumber)?.stringValue, let text = d["text"] as? String,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }      // 空的也算读不懂，单列出来，不让整批回滚
        func s(_ k: String) -> String? { (d[k] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        func date(_ k: String) -> Date? { time(d[k]).flatMap(Move.date) }
        var o = OldMemo(line: line, id: id, text: text, raw: row, hash: sha(Data(row.utf8)))
        o.category = s("category")
        o.superseded = d["superseded"] as? Bool ?? false
        o.status = s("status")
        o.supersededBy = s("supersededBy")
        o.supersededReason = s("supersededReason")
        o.replaces = s("replaces")
        o.path = s("path")
        o.src = s("src")
        o.srcQuote = s("srcQuote")
        o.scope = s("scope")
        o.subject = s("subject")
        o.kind = s("kind")
        o.recorded = date("recordedAt") ?? date("updatedAt")
        // 「下周三」是哪天，按那条记下的日子算；不知道哪天记的就原样留着（认不出的不会自己拿出来用）
        func when(_ v: String, ahead: Bool) -> String {
            if v.wholeMatch(of: #/\d{4}-\d{2}-\d{2}(T.*)?/#) != nil { return v }      // 已经是标准写法（带时间的留着时间）
            let a = Recall.date(v, from: .now, ahead: ahead), b = Recall.date(v, from: .now.addingTimeInterval(400 * 86_400), ahead: ahead)
            if let a, a == b { return a }      // 跟哪天说的无关：本来就是个日子
            guard let said = o.recorded else { return v }      // 「下周三」：不知道哪天记的就原样留着，不自己拿出来用
            return Recall.date(v, from: said, ahead: ahead) ?? v
        }
        o.validFrom = (s("validFrom") ?? s("since")).map { when($0, ahead: false) }
        o.validTo = (s("validTo") ?? s("until")).map { when($0, ahead: true) }
        o.occurred = (time(d["occurredAt"]) ?? time(d["eventAt"])).map { when($0, ahead: false) }
        o.sourceMessageIds = (d["sourceMessageIds"] as? [Any])?.compactMap { ($0 as? String) ?? ($0 as? NSNumber)?.stringValue } ?? []
        o.provenance = s("provenanceStatus")
        o.draft = d["draft"] as? Bool ?? false
        return o
    }

    // MARK: 排好怎么搬

    /// 一件要建的事：一条或一串（被替换过的按先后排）
    struct Step: Sendable {
        var chain: [OldMemo]
        var outcome: String      // imported / conflict
        var why: String?
        var disputed = false
    }

    /// 替换关系：谁后面接着谁。两头写的都算；指向包里没有的记下来
    static func edges(_ byId: [String: OldMemo], _ order: [String]) -> (next: [String: Set<String>], dangling: Set<String>) {
        var next: [String: Set<String>] = [:], dangling: Set<String> = []
        for id in order {
            let m = byId[id]!
            if let r = m.replaces { if byId[r] != nil { next[r, default: []].insert(id) } else { dangling.insert(id) } }
            if let s = m.supersededBy { if byId[s] != nil { next[id, default: []].insert(s) } else { dangling.insert(id) } }
        }
        return (next, dangling)
    }

    /// 只认人工标好的整句
    static let once = ["只发生过这一次，不能推成长期偏好", "（这件事只发生过这一次）"]
    static let play = ["这是戏里的话"]

    static func project(_ scope: String?) -> String? {
        guard let s = scope, s.hasPrefix("workspace:") else { return nil }
        let name = String(s.dropFirst("workspace:".count)).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    /// 按替换关系串起来。串得清楚的（一条线、同一范围同一本子位置、只有最后一条在用）算一件事；串不清楚的每条单放、标成待处理
    static func plan(_ memos: [OldMemo]) -> (steps: [Step], duplicates: [OldMemo]) {
        var byId: [String: OldMemo] = [:], order: [String] = [], dup: [OldMemo] = []
        for m in memos { if byId[m.id] == nil { byId[m.id] = m; order.append(m.id) } else { dup.append(m) } }
        let (next, dangling) = edges(byId, order)
        var prev: [String: Set<String>] = [:]
        for (a, bs) in next { for b in bs { prev[b, default: []].insert(a) } }
        // 连在一起的分成一组
        var group: [String: Int] = [:], groups: [[String]] = []
        for id in order where group[id] == nil {
            var stack = [id], members: [String] = []
            group[id] = groups.count
            while let x = stack.popLast() {
                members.append(x)
                for y in next[x, default: []].union(prev[x, default: []]) where group[y] == nil { group[y] = groups.count; stack.append(y) }
            }
            groups.append(members.sorted { byId[$0]!.line < byId[$1]!.line })
        }
        var steps: [Step] = []
        for g in groups {
            if g.count == 1, next[g[0], default: []].contains(g[0]) {
                steps.append(Step(chain: [byId[g[0]]!], outcome: "conflict", why: "自己替换自己", disputed: true))
                continue
            }
            if g.count == 1 {
                let m = byId[g[0]]!
                steps.append(Step(chain: [m], outcome: "imported", why: dangling.contains(m.id) ? "替换关系接不上" : nil))
                continue
            }
            func split(_ why: String) { for id in g { steps.append(Step(chain: [byId[id]!], outcome: "conflict", why: why, disputed: true)) } }
            guard g.allSatisfy({ next[$0, default: []].count <= 1 && prev[$0, default: []].count <= 1 }) else { split("分了叉"); continue }
            let starts = g.filter { prev[$0, default: []].isEmpty }
            guard starts.count == 1 else { split("绕成了圈"); continue }
            var chain = [byId[starts[0]]!]
            while let n = next[chain.last!.id]?.first, chain.count <= g.count { chain.append(byId[n]!) }
            guard chain.count == g.count else { split("绕成了圈"); continue }
            guard Set(chain.map(\.scope)).count == 1 else { split("跨了范围"); continue }
            guard Set(chain.map(\.path)).count == 1 else { split("本子位置不一样"); continue }
            guard chain.dropLast().allSatisfy(\.inactive) else { split("被替换的还标着在用"); continue }
            steps.append(Step(chain: chain, outcome: "imported", why: dangling.isDisjoint(with: g) ? nil : "替换关系接不上"))
        }
        // 本子同一个位置有两件都在用：都放进待处理，谁也不自动赢
        var live: [String: [Int]] = [:]
        for (i, s) in steps.enumerated() where s.chain.last.map({ !$0.inactive && $0.path != nil }) == true {
            live["\(s.chain[0].scope ?? "")|\(s.chain[0].path!)", default: []].append(i)
        }
        for ids in live.values where ids.count > 1 {
            for i in ids { steps[i].outcome = "conflict"; steps[i].why = "本子同一个位置有两条都在用"; steps[i].disputed = true }
        }
        return (steps, dup)
    }

    /// 旧的一条变成新的内容。quote 是在搬来的聊天里对上的原话。
    static func facts(_ o: OldMemo, quote: Bool, disputed: Bool) -> Memo.Facts {
        var f = Memo.Facts(text: o.text)
        let subjects: [String: Memo.Subject] = ["user": .user, "relationship": .us, "assistant": .ai]
        let kinds: [String: Memo.Kind] = ["event": .event, "stable_fact": .fact, "preference": .preference, "decision": .agreement, "health": .fact, "boundary": .boundary]
        f.subject = subjects[o.subject ?? ""] ?? .unknown
        f.kind = kinds[o.kind ?? ""] ?? .unknown
        if play.contains(where: { o.text.contains($0) }) { f.mode = .roleplay }
        if once.contains(where: { o.text.contains($0) }) { f.lasting = .once }
        f.proof = quote ? .selfSaid : .imported
        f.review = disputed ? .disputed : o.draft ? .pending : .accepted
        f.proactive = !o.inactive && !o.draft && !disputed && o.provenance != "unavailable"
        f.occurred = o.occurred
        f.validFrom = o.validFrom
        f.validTo = o.validTo
        return f
    }

    /// 原话：说的人是她、那句里正好出现一次，才算对上
    static func quote(_ o: OldMemo, source: String, lines: [String: OldLine]) -> Quote? {
        guard let q = o.srcQuote, !q.isEmpty else { return nil }
        for id in o.sourceMessageIds {
            guard let l = lines[id], l.speaker == "user" else { continue }
            let hay = Array(l.text.utf8), needle = Array(q.utf8)
            guard needle.count <= hay.count else { continue }
            let hits = (0...(hay.count - needle.count)).filter { hay[$0..<($0 + needle.count)].elementsEqual(needle) }
            if hits.count == 1 { return Quote(source: source, chat: nil, message: id, start: hits[0], end: hits[0] + needle.count) }
        }
        return nil
    }
}

extension Vault {
    /// 把一个搬家包搬进来。先放聊天（看不见），再一次把记忆和这一包的聊天一起亮出来。
    /// 再搬一次结果一样；不冲掉这边改过的、忘掉的；上回没搬完的，同一个包接着用，不是同一个包就丢掉。
    func move(_ pack: Move.Pack, ai: String, batch: Int = 500) async throws -> Moved {
        guard !moving else { throw VaultError.bad(String(localized: "正在导入另一个迁移包，请等待完成")) }
        moving = true
        defer { moving = false }
        let source = pack.manifest.source, run = UUID().uuidString.lowercased()
        let sha = Move.sha(Data((pack.manifest.memories.sha256 + pack.manifest.messages.sha256).utf8))
        try inTx {
            for r in try raw.rows("SELECT id, sha FROM runs WHERE source=? AND state='messages'", [.text(source)]) {
                let old = r["id"].s ?? ""
                if r["sha"].s == sha {
                    try raw.run("UPDATE archive SET run=? WHERE run=? AND live=0", .text(run), .text(old))
                } else {
                    if canSearch { try raw.run("DELETE FROM archive_fts WHERE rowid IN (SELECT n FROM archive WHERE run=? AND live=0)", .text(old)) }
                    try raw.run("DELETE FROM archive WHERE run=? AND live=0", .text(old))
                }
                try raw.run("UPDATE runs SET state='dropped' WHERE id=?", .text(old))
            }
            try raw.run("INSERT INTO runs(id, source, sha, began, state) VALUES (?, ?, ?, ?, 'messages')", .text(run), .text(source), .text(sha), .real(Date.now.timeIntervalSince1970))
        }
        var fresh = 0, stored: [String: (text: String, speaker: String)] = [:]
        for at in stride(from: 0, to: pack.lines.count, by: batch) {
            let (n, s) = try stage(pack.lines[at..<min(at + batch, pack.lines.count)], source: source, run: run)
            fresh += n
            stored.merge(s) { a, _ in a }
            await Task.yield()      // 中间让聊天的检索插个队
        }
        return try inTx { try self.finish(pack, ai: ai, run: run, fresh: fresh, stored: stored) }
    }

    /// 放进暂存。返回新放的条数，和库里已有、但正文跟包里不一样的那些（原话的位置要按库里的算）
    private func stage(_ part: ArraySlice<OldLine>, source: String, run: String) throws -> (Int, [String: (text: String, speaker: String)]) {
        try inTx {
            var n = 0, stored: [String: (text: String, speaker: String)] = [:]
            for l in part {
                try raw.run("INSERT OR IGNORE INTO archive(source, message, speaker, text, at, run, live) VALUES (?, ?, ?, ?, ?, ?, 0)",
                            .text(source), .text(l.id), .text(l.speaker), .text(l.text), Val(l.at), .text(run))
                guard raw.changes > 0 else {
                    // 库里已有：正文按字节比（é 和 e+重音看着一样，位置不一样），说话人也比
                    if let r = try raw.one("SELECT text, speaker FROM archive WHERE source=? AND message=?", .text(source), .text(l.id)),
                       let t = r["text"].s, let who = r["speaker"].s, !Array(t.utf8).elementsEqual(l.text.utf8) || who != l.speaker { stored[l.id] = (t, who) }
                    continue
                }
                n += 1
                if canSearch, l.speaker != "system" {
                    try raw.run("INSERT INTO archive_fts(rowid, scope_key, words, grams, fold) VALUES (?, ?, ?, ?, ?)",
                                .int(raw.lastRow), .text(Vault.archiveKey(source)), .text(l.terms.words), .text(l.terms.grams), .text(l.terms.fold))
                }
            }
            return (n, stored)
        }
    }

    private func finish(_ pack: Move.Pack, ai: String, run: String, fresh: Int, stored: [String: (text: String, speaker: String)]) throws -> Moved {
        let source = pack.manifest.source
        var out = Moved(total: pack.manifest.memories.count, messages: pack.manifest.messages.count, newMessages: fresh)
        out.badMessages = pack.badMessages
        if !stored.isEmpty { out.flags["message_changed"] = stored.count }
        func note(_ origin: String, _ outcome: String, _ why: String? = nil) {
            out.outcomes[outcome, default: 0] += 1
            if let why { out.issues.append(.init(origin: origin, outcome: outcome, why: why)) }
        }
        try raw.run("UPDATE archive SET live=1 WHERE run=?", .text(run))      // 只亮这一包的
        if canSearch {      // 续搬接过来的、中途被重建清掉的，补进检索
            for r in try raw.rows("SELECT source, message FROM archive WHERE run=? AND speaker != 'system' AND n NOT IN (SELECT rowid FROM archive_fts)", [.text(run)]) {
                try reindexArchive(source: r["source"].s ?? "", message: r["message"].s ?? "")
            }
        }
        var lines = Dictionary(pack.lines.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for (id, t) in stored { lines[id]?.text = t.text; lines[id]?.speaker = t.speaker }      // 原话按库里存着的算
        for b in pack.unreadable {
            try raw.run("INSERT OR REPLACE INTO origins(source, origin, outcome, why, run) VALUES (?, ?, 'unreadable', ?, ?)", .text(source), .text("line:\(b.line)"), .text(b.why), .text(run))
            note("line:\(b.line)", "unreadable", b.why)
        }
        let (steps, dup) = Move.plan(pack.memos)
        for d in dup { note(d.id, "duplicate", "第 \(d.line) 行编号重复") }
        for o in pack.memos {
            if o.draft { out.flags["draft", default: 0] += 1 }
            if o.inactive { out.flags["superseded", default: 0] += 1 }
            if o.superseded != (o.status == "superseded"), o.status != nil { out.flags["status_mismatch", default: 0] += 1 }
        }
        // 忘掉的，沿着替换关系往后的都挡住（分叉了也挡）
        let hushed = Set(try raw.rows("SELECT origin FROM hushed WHERE source=?", [.text(source)]).compactMap { $0["origin"].s })
        var byId: [String: OldMemo] = [:], order: [String] = []
        for m in pack.memos where byId[m.id] == nil { byId[m.id] = m; order.append(m.id) }
        let next = Move.edges(byId, order).next
        var blocked = hushed, todo = Array(hushed)
        for m in pack.memos where m.replaces.map(hushed.contains) == true && blocked.insert(m.id).inserted { todo.append(m.id) }      // 前一条不在包里、但忘掉过
        while let x = todo.popLast() { for y in next[x, default: []] where blocked.insert(y).inserted { todo.append(y) } }
        for b in blocked.subtracting(hushed) where byId[b] != nil {      // 挡下的也记住，下回只带它也不放进来
            try raw.run("INSERT OR IGNORE INTO hushed(source, origin, at) VALUES (?, ?, ?)", .text(source), .text(b), .real(Date.now.timeIntervalSince1970))
        }

        for s in steps {
            var known: [(OldMemo, DbRow)] = [], new: [OldMemo] = []
            for o in s.chain {
                if blocked.contains(o.id) { note(o.id, "hushed", hushed.contains(o.id) ? nil : "接在忘掉的那条后面"); continue }
                if let r = try raw.one("SELECT item, hash, rev FROM origins WHERE source=? AND origin=? AND item IS NOT NULL", .text(source), .text(o.id)) { known.append((o, r)) } else { new.append(o) }
            }
            func edited(_ item: String) throws -> Bool { try raw.one("SELECT 1 AS y FROM versions WHERE item=? AND by != 'import'", .text(item)) != nil }
            for (o, r) in known {
                guard r["hash"].s != o.hash else { note(o.id, "already"); continue }
                let item = r["item"].s ?? ""
                // 旧库改的是以前的版本：记下来，现在这版不动
                guard o.id == s.chain.last?.id else {
                    try raw.run("UPDATE origins SET hash=?, raw=?, run=? WHERE source=? AND origin=?", .text(o.hash), .text(o.raw), .text(run), .text(source), .text(o.id))
                    note(o.id, "history_changed", "旧库里改了以前的一版，这边现在的不动")
                    continue
                }
                guard let m = try memoIn(item), m.status != .forgotten else { note(o.id, "hushed"); continue }
                guard try !edited(item), m.rev == r["rev"].i else { note(o.id, "changed_both", "这边改过，那边也变了，先放着"); continue }
                let q = Move.quote(o, source: source, lines: lines)
                try appendIn(item, Memo.Version(rev: m.rev + 1, action: .imported, status: o.inactive ? .ended : .active, facts: Move.facts(o, quote: q != nil, disputed: s.disputed),
                                                by: "import", reason: "旧库里变了", at: o.recorded ?? .now), quotes: q.map { [$0] } ?? [])
                try raw.run("UPDATE origins SET hash=?, raw=?, run=?, rev=? WHERE source=? AND origin=?", .text(o.hash), .text(o.raw), .text(run), Val(m.rev + 1), .text(source), .text(o.id))
                note(o.id, "updated")
            }
            guard !new.isEmpty else { continue }
            let items = Set(known.compactMap { $0.1["item"].s })
            if items.count > 1 {
                for o in new { note(o.id, "conflict", "接在两件不同的事后面") }
                continue
            }
            // 链里排在已有那几条前面的新行，是补上的旧版本：记下来，不顶掉现在的
            if let lastKnown = known.last?.0.id, let at = s.chain.firstIndex(where: { $0.id == lastKnown }) {
                let before = new.filter { o in (s.chain.firstIndex { $0.id == o.id } ?? 0) < at }
                for o in before {
                    try raw.run("INSERT OR REPLACE INTO origins(source, origin, item, outcome, why, hash, raw, run) VALUES (?, ?, ?, 'history_added', ?, ?, ?, ?)",
                                .text(source), .text(o.id), Val(known.last?.1["item"].s), .text("补上的旧版本"), .text(o.hash), .text(o.raw), .text(run))
                    note(o.id, "history_added", "补上的旧版本，现在的不动")
                }
                new.removeAll { o in before.contains { $0.id == o.id } }
                if new.isEmpty { continue }
            }
            var item = items.first, prevReason = known.last?.0.supersededReason
            // 接在这边已有的那件后面：这边改过、或者现在那版不是旧库里的最后一版，就先放着
            if let id = item, let m = try memoIn(id) {
                let lastRev = known.last?.1["rev"].i, touched = try edited(id)
                if m.status == .forgotten || touched || lastRev != m.rev {
                    for o in new { note(o.id, "changed_both", "这边改过，旧库又接了新的，先放着") }
                    continue
                }
            }
            for o in new {
                let q = Move.quote(o, source: source, lines: lines)
                let f = Move.facts(o, quote: q != nil, disputed: s.disputed)
                let status: Memo.Status = o.inactive ? .ended : .active
                let at = o.recorded ?? .now
                var rev = 1
                if let id = item, let m = try memoIn(id) {
                    rev = m.rev + 1
                    try appendIn(id, Memo.Version(rev: rev, action: .imported, status: status, facts: f, by: "import", reason: prevReason, at: at), quotes: q.map { [$0] } ?? [])
                } else {
                    item = try addIn(f, ai: ai, scope: scopeIn(Move.project(o.scope)), path: o.path, legacy: nil, quotes: q.map { [$0] } ?? [],
                                     action: .imported, status: status, by: "import", reason: nil, at: at).id
                }
                prevReason = o.supersededReason
                if q == nil, o.srcQuote != nil { out.flags["quote_unmatched", default: 0] += 1 }
                try raw.run("INSERT OR REPLACE INTO origins(source, origin, item, rev, outcome, why, hash, raw, run) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                            .text(source), .text(o.id), Val(item), Val(rev), .text(s.outcome), Val(s.why), .text(o.hash), .text(o.raw), .text(run))
                note(o.id, s.outcome, s.why)
            }
        }
        guard out.closed else { throw VaultError.bad(String(localized: "迁移数量核对不一致：\(out.outcomes.values.reduce(0, +)) / \(out.total)")) }
        let report = (try? JSONEncoder().encode(out)).map { String(decoding: $0, as: UTF8.self) }
        try raw.run("UPDATE runs SET state='done', ended=?, report=? WHERE id=?", .real(Date.now.timeIntervalSince1970), Val(report), .text(run))
        return out
    }
}
