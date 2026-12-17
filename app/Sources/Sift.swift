import SwiftUI

/// 聊完自动整理：聊的时候没记下的，事后把对方说过的话过一遍，补上。
/// 从上回整理到的地方接着来，不漏也不重；每条都要抄得出对方的原话，App 自己回聊天里对，对不上的不收。
/// 花的是对方自己的额度，所以攒够了、或者离开这段聊天时才跑一次，每天有上限
nonisolated enum Sift {
    static var on: Bool { UserDefaults.standard.object(forKey: "sift") as? Bool ?? true }
    static let many = 20, few = 4      // 还在聊：攒够二十句再理；走开了：四句就理
    static let daily = 12              // 一天最多几次

    /// 每段对话整理到哪句了（那句的时间）
    static var marks: [String: Double] {
        get { UserDefaults.standard.dictionary(forKey: "sift.marks") as? [String: Double] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "sift.marks") }
    }
    /// 装上这个功能以前的聊天不回头翻：又慢又费
    static var began: Double {
        let d = UserDefaults.standard
        if let t = d.object(forKey: "sift.began") as? Double { return t }
        d.set(Date.now.timeIntervalSince1970, forKey: "sift.began")
        return Date.now.timeIntervalSince1970
    }
    /// 今天还能跑几次
    static var left: Int { UserDefaults.standard.string(forKey: "sift.day") == Recall.day(.now) ? max(0, daily - UserDefaults.standard.integer(forKey: "sift.count")) : daily }
    static func spend() {
        let d = UserDefaults.standard, n = daily - left + 1
        d.set(Recall.day(.now), forKey: "sift.day")
        d.set(n, forKey: "sift.count")
    }

    struct Line: Sendable { var id: UUID; var mine: Bool; var text: String; var at: Date }

    /// 它挑出来的一条，还没对过
    struct Pick: Sendable, Equatable { var text: String; var quote: String; var kind = ""; var about = "user"; var cues: String?; var happened: String?; var until: String?; var replaces = 0 }

    /// 这一次理哪些：从早的开始，一次别太多。最后一句要是对方的、它还没回，也照样算
    static func batch(_ all: [Line], after: Double, room: Int = 7000) -> [Line] {
        var out: [Line] = [], left = room
        for l in all where l.at.timeIntervalSince1970 > after && !l.text.isEmpty {
            let n = min(l.text.count, l.mine ? 600 : 160)
            guard n <= left, out.count < 80 else { break }
            out.append(l)
            left -= n
        }
        return out
    }

    static func ask(_ lines: [Line], known: [String]) -> String {
        let talk = lines.map { l in
            let t = l.text.split(whereSeparator: \.isNewline).joined(separator: " ")
            return "〔" + Home.stamp(l.at) + "〕" + (l.mine ? "对方：" : "AI：") + String(t.prefix(l.mine ? 600 : 160))
        }.joined(separator: "\n")
        return """
        下面是一段聊天。把「对方」说过的、以后用得上的事挑出来，一件一条。没有就回 []。只回 JSON 数组，别写别的：
        [{"t":"记什么","q":"原话","kind":"fact","about":"user","cues":["词","词"],"happened":"2026-12-17","until":"","replaces":0}]

        t：单看也懂的一句话，写清是谁的事，不超过 60 字。不写「今天」「昨晚」「下周」这种过几天就看不懂的词，换成具体日期，或者不提时间。
        q：一字不差抄「对方」那句里的一段，10 到 40 个字，要能证明 t。抄不出来的（只有 AI 说过的、你猜的）不要写。
        kind：event 发生过的一件事、fact 情况、preference 喜好、agreement 说定的、state 眼下一阵子的状态、boundary 碰不得的（过敏、忌口、生病、不让提的事）。只说过一次的事、一时的情绪是 event，不能写成「总是」「喜欢」。
        about：user 关于对方；us 两个人之间说定的、怎么相处。
        cues：以后聊到什么该想起它，4 到 8 个平常会说出口的短词，别重复 t 里有的。
        happened：哪天的事；until：到哪天为止就不算了。不知道就写空。
        replaces：下面「已经记着的」里有一条说的是同一件事、现在变了，写它的编号，t 写现在完整的说法；没有写 0。

        不要挑：随口一句的闲聊；AI 说的、AI 建议的；演戏、讲故事、假设、玩笑里的话；对方转述别人的、贴来的文章；已经记着而且没变的；密码、证件号、银行卡号、验证码。
        对方认真提的意见照原样记，不要改成别的意思。

        已经记着的：
        \(known.isEmpty ? "（还没有）" : known.joined(separator: "\n"))

        聊天：
        \(talk)
        """
    }

    /// 它回的里面找那个数组。写歪的那条跳过，不连累别的
    static func read(_ said: String) -> [Pick] {
        guard let a = said.firstIndex(of: "["), let b = said.lastIndex(of: "]"), a < b,
              let all = try? JSONSerialization.jsonObject(with: Data(said[a...b].utf8)) as? [[String: Any]] else { return [] }
        func s(_ v: Any?) -> String? { (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
        return all.prefix(12).compactMap { d in
            guard let t = s(d["t"]), let q = s(d["q"]), (4...160).contains(t.count) else { return nil }
            return Pick(text: t.split(whereSeparator: \.isNewline).joined(separator: " "), quote: q, kind: s(d["kind"]) ?? "", about: s(d["about"]) ?? "user", cues: Recall.cues(d["cues"]),
                        happened: s(d["happened"]), until: s(d["until"]), replaces: (d["replaces"] as? NSNumber)?.intValue ?? Int(s(d["replaces"])?.filter(\.isNumber) ?? "") ?? 0)
        }
    }

    /// 像证件号、卡号、密码的不存，它挑了也不要
    static func secret(_ s: String) -> Bool {
        s.contains(#/\d{15,}/#) || ["密码", "验证码", "口令", "password", "身份证号", "卡号"].contains { s.localizedCaseInsensitiveContains($0) }
    }
}

extension Home {
    /// 该不该理一理。away：离开这段聊天了（换了对话、退到后台），攒得少一点也理
    func sift(_ chat: UUID, away: Bool) {
        guard Sift.on, !off.contains(.memory), !gripsOff.contains(.remember), vault != nil, sifting == nil, Date.now > siftRest, Sift.left > 0 else { return }
        if ProcessInfo.processInfo.arguments.contains("-chatFirst"), !ProcessInfo.processInfo.arguments.contains("-sift") { return }      // 自动测试：假 AI 不会答这个
        let t = Task { () -> Void in
            do { try await siftNow(chat, away: away) }
            catch { siftRest = .now.addingTimeInterval(15 * 60) }      // 没连上、额度没了：歇一刻钟。没理的还在，下回接着
        }
        sifting = t
        Task { await t.value; if sifting == t { sifting = nil } }
    }

    /// 退到后台：系统给半分钟左右，够理一次。没理完也不要紧，下回接着
    func siftAway() {
        let chat = id
        sift(chat, away: true)
        guard let t = sifting else { return }
        let bg = UIApplication.shared.beginBackgroundTask(withName: "sift") { t.cancel() }
        Task { await t.value; UIApplication.shared.endBackgroundTask(bg) }
    }

    /// 打开 App：上回没来得及理的（直接划掉了、没网），补一补。只看最近聊过的几段
    func siftMissed() {
        let some = entries.prefix(4).filter { $0.id != id && $0.date.timeIntervalSince1970 > max(Sift.marks[$0.id.uuidString] ?? 0, Sift.began) }.map(\.id)
        guard !some.isEmpty else { return }
        Task {
            for c in some { sift(c, away: true); await sifting?.value }
        }
    }

    private func siftNow(_ chat: UUID, away: Bool) async throws {
        guard let vault else { return }
        let after = max(Sift.marks[chat.uuidString] ?? 0, Sift.began)
        guard let e = entries.first(where: { $0.id == chat }), let mind = minds.first(where: { $0.id == (e.who ?? e.group?.first ?? using) }) else { return }
        // 这段里还没理过的
        let raw: [Page.Line]
        if chat == id { raw = bubbles.filter { $0 !== current }.map(line) } else { let shelf = shelf; raw = await Task.detached { shelf.tail(chat)?.lines ?? [] }.value }
        var last: Date?
        var all: [Sift.Line] = []
        for l in raw where l.cue != true && l.trouble == nil {
            let at = l.at ?? last      // 以前它的回复没记时间：算在它回的那句的时候
            last = at
            if let at { all.append(Sift.Line(id: l.id, mine: l.mine, text: l.text, at: at)) }
        }
        let masks = try await vault.chatMasks(all.map(\.id.uuidString))
        for i in all.indices { all[i].text = Vault.cover(all[i].text, masks[all[i].id.uuidString] ?? []) }
        let part = Sift.batch(all, after: after), hers = part.filter(\.mine)
        let more = part.count < all.filter { $0.at.timeIntervalSince1970 > after && !$0.text.isEmpty }.count      // 一次装不下：已经够多了，不用等凑数
        guard let end = part.last, hers.count >= (away ? Sift.few : Sift.many) || more, hers.reduce(0, { $0 + $1.text.count }) >= 40 else { return }

        // 已经记着、跟这些有关的摆给它看：别再记一遍，变了的换掉
        let me = mind.id, who = await readable(vault, for: me), said = hers.map(\.text).joined(separator: "\n")
        var near = (try? await vault.hunt(String(said.suffix(1200)), scopes: [Vault.daily], limit: 20, who: who)) ?? []
        near += ((try? await vault.usable(Vault.daily, limit: 12)) ?? []).filter { m in Companion.sees(me, owner: m.ai, subject: m.head.facts.subject) && !near.contains { $0.id == m.id } }
        near = near.filter { ![.ai].contains($0.head.facts.subject) }
        let known = Recall.fit(near.map { "#\($0.n) " + $0.text }, 1800)
        let was = forgets, ask = Sift.ask(part, known: known)
        var got = ""
        Sift.spend()      // 先记上一次：答到一半断了也算，免得一直重来
        for try await news in mind.client.reply([Turn(mine: true, text: ask)], model: mind.model, system: "你在帮一个人整理聊天里值得记住的事，只回 JSON。", hands: false) {
            if case .end(let r) = news { got = r.text; spend(r.usage, on: nil, model: mind.model, base: mind.base) }
        }
        try Task.checkCancellation()
        guard forgets == was, entries.contains(where: { $0.id == chat }), Sift.on, !off.contains(.memory) else { return }      // 等的时候忘掉了什么、删了这段、关掉了：这次不要
        let lines = raw.map { (id: $0.id, mine: $0.mine, text: $0.text) }.filter { l in part.contains { $0.id == l.id } }      // 在原文上找，位置才准；碰到盖住的，库会拒绝
        var kept = 0, changed = false
        for p in Sift.read(got) {
            guard let r = try? await keep(p, owner: me, chat: chat, lines: lines, near: near, vault: vault) else { continue }
            if r != .no { kept += 1 }
            if r == .replaced { changed = true }
        }
        Sift.marks[chat.uuidString] = end.at.timeIntervalSince1970
        if kept > 0 { memoryVersion += 1 }
        if changed { memoEdits += 1; bump() }
    }

    enum Kept { case no, added, replaced }

    /// 对过原话的才收。很像的：一样就不记，变了就换掉旧的（旧说法留在来历里）
    func keep(_ p: Sift.Pick, owner: String, chat: UUID, lines: [(id: UUID, mine: Bool, text: String)], near: [Memo], vault: Vault) async throws -> Kept {
        guard !Sift.secret(p.text), !Sift.secret(p.quote), let s = Recall.locate(p.quote, chat: chat, in: lines), s.mine, !Recall.halved(s, in: lines) else { return .no }
        var f = Memo.Facts(text: p.text, subject: p.about == "us" ? .us : .user, kind: Memo.Kind(rawValue: p.kind) ?? .unknown, mode: .real, proof: .selfSaid)
        f.cues = p.cues
        f.occurred = p.happened.flatMap { Recall.date($0, ahead: false) }
        f.validTo = p.until.flatMap { Recall.date($0) }
        if let same = try await vault.same(f.text, scope: Vault.daily) {
            guard same.head.facts.review != .accepted, same.ai == owner || same.ai == Recall.ai else { return .no }
            try await vault.change(same.id, expect: same.rev, .correct, f, quotes: s.all, by: "sift", reason: "整理时对上原话了")
            return .added
        }
        let alike = try await vault.similar(f.text, scope: Vault.daily).filter { x in
            x.memo.head.facts.subject != .ai && Companion.sees(owner, owner: x.memo.ai, subject: x.memo.head.facts.subject) && ![.roleplay, .hypothetical].contains(x.memo.head.facts.mode)
        }
        if alike.contains(where: { $0.whole >= 0.85 && Recall.flips($0.memo.text) == Recall.flips(f.text) && $0.memo.head.facts.review == .accepted }) { return .no }
        // 它说的那条（要真在刚才摆给它看的里面），或者字面上很像的那条。对方亲手写的不在后台改，两条都留着
        let old = near.first { p.replaces > 0 && $0.n == p.replaces && $0.head.facts.subject == f.subject } ?? alike.first { $0.short >= 0.8 && $0.memo.head.facts.subject == f.subject }?.memo
        if let old, old.head.facts.proof != .edited, let now = try await vault.memo(old.id), now.rev == old.rev, now.status == .active, f.subject == .user || now.ai == owner || now.ai == Recall.ai {
            f.validFrom = Recall.day(.now)
            f.cues = f.cues ?? now.head.facts.cues
            (f.pinned, f.proactive) = (now.head.facts.pinned, now.head.facts.review == .accepted ? now.head.facts.proactive : true)
            try await vault.change(now.id, expect: now.rev, .update, f, quotes: s.all, by: "sift", reason: "update")
            return .replaced
        }
        try await vault.add(f, ai: owner, project: nil, quotes: s.all, by: "sift")
        return .added
    }
}
