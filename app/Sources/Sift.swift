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
    static var began: Double { UserDefaults.standard.object(forKey: "sift.began") as? Double ?? Date.now.timeIntervalSince1970 }
    static func begin(again: Bool = false) { if again || UserDefaults.standard.object(forKey: "sift.began") == nil { UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: "sift.began") } }
    /// 今天还能跑几次
    static var left: Int { UserDefaults.standard.string(forKey: "sift.day") == Recall.day(.now) ? max(0, daily - UserDefaults.standard.integer(forKey: "sift.count")) : daily }
    static func spend() {
        let d = UserDefaults.standard, n = daily - left + 1
        d.set(Recall.day(.now), forKey: "sift.day")
        d.set(n, forKey: "sift.count")
    }

    struct Line: Sendable { var id: UUID; var mine: Bool; var text: String; var at: Date; var who: String? = nil; var ears: [String]? = nil; var call = false }

    /// 它挑出来的一条，还没对过
    struct Pick: Sendable, Equatable { var text: String; var quote: String; var kind = ""; var about = "user"; var cues: String?; var happened: String?; var until: String?; var replaces = 0; var to: String? }      // to：群聊里说给谁听的

    /// 这一次理哪些：从早的开始，一次别太多。最后一句要是对方的、它还没回，也照样算
    static func batch(_ all: [Line], after: Double, room: Int = 9000) -> [Line] {
        var out: [Line] = [], left = room
        for l in all where l.at.timeIntervalSince1970 > after && !l.text.isEmpty {
            let n = min(l.text.count, l.mine ? 3000 : 160)
            guard n <= left || out.isEmpty, out.count < 80 else { break }
            out.append(l)
            left -= n
        }
        return out
    }

    /// names：群聊里在场的几家（编号 → 名字）；单聊是空的
    static func ask(_ lines: [Line], known: [String], names: [(id: String, name: String)] = []) -> String {
        let talk = lines.map { l in
            let t = secret(l.text) ? "（这句不给看）" : l.text.split(whereSeparator: \.isNewline).joined(separator: " ")
            return "〔" + Home.stamp(l.at) + "〕" + (l.mine ? "对方：" : (names.first { $0.id == l.who }?.name ?? "AI") + "：") + String(t.prefix(l.mine ? 3000 : 160))
        }.joined(separator: "\n")
        let crowd = names.isEmpty ? "" : """
        \n这是群聊，在场的有 \(names.map(\.name).joined(separator: "、"))。每条多写一个 "to"：平常写 "all"（对方跟大家说的，在场的都记得）；明明只是跟某一家说的（给它起的称呼、跟它的约定），写那一家的名字；这个群自己的规矩和玩笑写 "group"。\n
        """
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
        \(crowd)
        已经记着的：
        \(known.isEmpty ? "（还没有）" : known.joined(separator: "\n"))

        聊天：
        \(talk)
        """
    }

    /// 它回的里面找那个数组。写歪的那条跳过，不连累别的
    /// 一个数组都找不到回 nil：它没听懂，这一批不算理过
    static func read(_ said: String) -> [Pick]? {
        guard let a = said.firstIndex(of: "["), let b = said.lastIndex(of: "]"), a < b, let any = JSON.loose(String(said[a...b])) as? [Any] else { return nil }
        let all = any.compactMap { $0 as? [String: Any] }
        if !any.isEmpty, !all.contains(where: { $0["t"] is String && $0["q"] is String }) { return nil }      // 有东西可是一条都不像样
        func s(_ v: Any?) -> String? { (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
        return all.prefix(12).compactMap { d in
            guard let t = s(d["t"]), let q = s(d["q"]), (4...160).contains(t.count) else { return nil }
            return Pick(text: t.split(whereSeparator: \.isNewline).joined(separator: " "), quote: q, kind: s(d["kind"]) ?? "", about: s(d["about"]) ?? "user", cues: Recall.cues(d["cues"]),
                        happened: s(d["happened"]), until: s(d["until"]), replaces: (d["replaces"] as? NSNumber)?.intValue ?? Int(s(d["replaces"])?.filter(\.isNumber) ?? "") ?? 0, to: s(d["to"]))
        }
    }

    /// 明说了要记的。打电话（实时语音）时它没有手去记，挂了电话替它补上：一句也理
    static func told(_ l: Line) -> Bool { l.mine && l.call && ["记住", "记一下", "记下来", "帮我记", "记得", "别忘", "remember", "don't forget", "note that"].contains { l.text.localizedCaseInsensitiveContains($0) } }

    /// 像证件号、卡号、密码的不存，它挑了也不要
    static func secret(_ s: String) -> Bool {
        s.filter { !" -".contains($0) }.contains(#/\d{15,}/#) || s.contains(#/(sk|ghp|gho|xoxb|AKIA)[-_A-Za-z0-9]{12,}/#) || ["密码", "验证码", "口令", "password", "身份证号", "卡号", "passcode", "verification code", "card number", "security code"].contains { s.localizedCaseInsensitiveContains($0) }
    }
}

nonisolated extension Sift {
    /// 里面的数：一长句只差「周三」和「周五」、「7 点」和「8 点」，字面上几乎一样，偏偏变的就是那个
    static func figures(_ s: String) -> String { s.filter { $0.isNumber || "零一二两三四五六七八九十百千万半".contains($0) } }

    /// 一句话是正着说还是反着说：「不」和「讨厌、过敏、怕」都翻一下。原话和记下来的对不上，多半是记反了
    static func turned(_ s: String) -> Bool {
        (Recall.flips(s) + ["讨厌", "过敏", "忌", "怕"].reduce(0) { $0 + s.components(separatedBy: $1).count - 1 }) % 2 == 1
    }
}

extension Home {
    /// 该不该理一理。away：离开这段聊天了（换了对话、退到后台），攒得少一点也理
    func sift(_ chat: UUID, away: Bool) {
        guard siftOK, vault != nil, Sift.left > 0, Date.now > siftRest[chat] ?? .distantPast else { return }
        if ProcessInfo.processInfo.arguments.contains("-chatFirst"), !ProcessInfo.processInfo.arguments.contains("-sift") { return }      // 自动测试：假 AI 不会答这个
        if sifting != nil { if away, !siftNext.contains(chat) { siftNext.append(chat) }; return }      // 正理着别的：排着
        let t = Task { () -> Void in
            do { try await siftNow(chat, away: away) }
            catch { if !Task.isCancelled { siftRest[chat] = .now.addingTimeInterval(15 * 60) } }      // 没连上、额度没了：这段歇一刻钟。没理的还在，下回接着
        }
        sifting = t
        Task {
            await t.value
            if sifting == t { sifting = nil }
            if !siftNext.isEmpty { sift(siftNext.removeFirst(), away: true) }
        }
    }

    private var siftOK: Bool { Sift.on && !off.contains(.memory) && !gripsOff.contains(.remember) }

    /// 退到后台：系统给半分钟左右，够理一次。没理完也不要紧，下回接着
    func siftAway() {
        let chat = id
        sift(chat, away: true)
        guard let t = sifting else { return }
        let lease = Lease("sift")      // 到时间系统会收回；没理完的下回接着
        Task { await t.value; lease.end() }
    }

    /// 打开 App：上回没来得及理的（直接划掉了、没网），补一补。只看最近聊过的几段
    func siftMissed() {
        let some = Home.recent(entries).prefix(4).filter {      // 自己排过顺序的，最上面的不一定是最近聊的
            $0.date.timeIntervalSince1970 > max(Sift.marks[$0.id.uuidString] ?? 0, Sift.began) }.map(\.id)
        guard !some.isEmpty else { return }
        Task {
            for c in some { sift(c, away: true); await sifting?.value }
        }
    }

    private func siftNow(_ chat: UUID, away: Bool) async throws {
        guard let vault else { return }
        let after = max(Sift.marks[chat.uuidString] ?? 0, Sift.began)
        // 单聊交给跟对方聊的那家；群聊在场的都看见了，让最后说话的那家理，只理一次。认不出归谁的不理：给谁都可能是给了不该看的人
        guard let e = entries.first(where: { $0.id == chat }) else { return }
        var crowd = e.group ?? []
        let was = forgets
        // 这段里还没理过的
        let raw: [Page.Line]
        // 攒得多了，没理过的可能已经收进早的那几截：从上回理到的地方起都拿出来，不跳过去
        let shelf = shelf
        if chat == id {
            let now = bubbles.filter { $0 !== current }.map(line), early = Array(parts.prefix(skip))
            if early.isEmpty { raw = now } else { raw = await Task.detached { shelf.since(chat, after, now, early) }.value }
        } else { raw = await Task.detached { shelf.tail(chat).map { shelf.since(chat, after, $0.lines, $0.parts ?? []) } ?? [] }.value }
        var last: Date?
        var all: [Sift.Line] = []
        for l in raw where l.cue != true && l.trouble == nil && l.far != true {
            let at = l.at ?? last      // 以前它的回复没记时间：算在它回的那句的时候
            last = at
            if let at { all.append(Sift.Line(id: l.id, mine: l.mine, text: l.text, at: at, who: l.who, ears: l.ears, call: l.call == true)) }
        }
        // 在场的是谁，照说那句话的时候算（群聊转回单聊、群里换过人）：人一变就切开，前面的先理，后面的下一次再理
        var split = false
        if let i = all.firstIndex(where: { $0.mine && !$0.text.isEmpty && $0.at.timeIntervalSince1970 > after }) {
            func room(_ l: Sift.Line) -> [String] { if let there = l.ears, there.count > 1 { return there } else { return e.group ?? [] } }
            crowd = room(all[i])
            if let j = all[i...].firstIndex(where: { $0.mine && Set(room($0)) != Set(crowd) }) { all = Array(all[..<j]); split = true }
        }
        let talked = all.last { l in !l.mine && l.who.map { crowd.contains($0) } == true }?.who
        guard let who = crowd.isEmpty ? e.who : ([talked].compactMap { $0 } + crowd).first(where: { c in minds.contains { $0.id == c } }), let mind = minds.first(where: { $0.id == who }) else { return }
        /// 等的时候忘掉了什么、删了这段、关掉了、断开了这家：这一次就不要了
        func still() -> Bool { !Task.isCancelled && forgets == was && siftOK && entries.contains { $0.id == chat } && minds.contains { $0.id == who } }
        let masks = try await vault.chatMasks(all.map(\.id.uuidString))
        for i in all.indices { all[i].text = Vault.cover(all[i].text, masks[all[i].id.uuidString] ?? []) }
        let part = Sift.batch(all, after: after), hers = part.filter(\.mine)
        let more = part.count < all.filter { $0.at.timeIntervalSince1970 > after && !$0.text.isEmpty }.count      // 一次装不下：已经够多了，不用等凑数
        guard let end = part.last, still() else { return }
        let enough = hers.count >= (away ? Sift.few : Sift.many) || more || split, long = hers.reduce(0) { $0 + $1.text.count } >= 40
        guard enough && long || away && hers.contains(where: Sift.told) else {
            if split, !more { Sift.marks[chat.uuidString] = end.at.timeIntervalSince1970 }      // 群里剩的那几句太短：跳过去，不卡住后面的
            return
        }

        // 已经记着、跟这些有关的摆给它看：别再记一遍，变了的换掉
        let me = mind.id
        var seen = await readable(vault, for: me)
        if !crowd.isEmpty { seen.room = chat.uuidString }
        let said = hers.map(\.text).joined(separator: "\n")
        var near = (try? await vault.hunt(String(said.suffix(1200)), scopes: [Vault.daily], limit: 20, who: seen)) ?? []
        near += ((try? await vault.usable(Vault.daily, limit: 12, who: seen)) ?? []).filter { m in !near.contains { $0.id == m.id } }
        near = near.filter { $0.head.facts.subject != .ai && !Sift.secret($0.text) }
        let known = Recall.fit(near.map { "#\($0.n) " + $0.text }, 1800)
        near = near.filter { m in known.contains { $0.hasPrefix("#\(m.n) ") } }      // 只有真给它看过的，才许它说要换掉
        let names = crowd.compactMap { c in minds.first { $0.id == c }.map { (id: c, name: $0.name) } }
        let ask = Sift.ask(part, known: known, names: names)
        var client = mind.client
        client.effort = "low"      // 不用想很久：省。不认这个的那家会自己去掉
        guard still(), !part.contains(where: { erased.contains($0.id) }) else { return }      // 里面有刚删掉的：下回不带它再理
        Sift.spend()      // 先记上一次：答到一半断了也算，免得一直重来
        let got = try await hear(client.reply([Turn(mine: true, text: ask)], model: mind.model, system: "你在帮一个人整理聊天里值得记住的事，只回 JSON。", hands: false), model: mind.model, base: mind.base)?.text ?? ""
        guard still(), !part.contains(where: { renamed[$0.id] != nil }) else { return }      // 等的时候对方改了里面哪句：拿旧的字记就记错了，下回照新的再理
        guard let picks = Sift.read(got) else {      // 没听懂：再给它一次，还不懂就跳过这一批，不一直花钱
            let k = chat.uuidString, n = (siftMuddle[k] ?? 0) + 1
            siftMuddle[k] = n
            if n >= 2 { siftMuddle[k] = nil; Sift.marks[k] = end.at.timeIntervalSince1970 }
            return
        }
        siftMuddle[chat.uuidString] = nil
        let lines = raw.map { (id: $0.id, mine: $0.mine, text: $0.text) }.filter { l in part.contains { $0.id == l.id } }      // 在原文上找，位置才准；碰到盖住的，库会拒绝
        var kept = 0, changed = false, lost = false
        for p in picks {
            guard still() else { return }
            let r: Kept
            do { r = try await keep(p, owner: me, chat: chat, lines: lines.filter { !erased.contains($0.id) && renamed[$0.id] == nil }, near: near, vault: vault, crowd: names, ears: Dictionary(part.compactMap { l in l.ears.map { (l.id.uuidString, $0) } }, uniquingKeysWith: { a, _ in a }),
                                         said: Dictionary(part.map { ($0.id.uuidString, $0.at) }, uniquingKeysWith: { a, _ in a }))
            } catch is DbError { lost = true; continue } catch { continue }      // 库写不进去（空间满了）和这条不该记，是两回事
            if r != .no { kept += 1 }
            if r == .replaced { changed = true }
        }
        if kept > 0 { memoryVersion += 1 }
        if changed { memoEdits += 1; bump() }
        guard !part.contains(where: { renamed[$0.id] != nil }) else { return }      // 往里记的这会儿又改了一句：下回照新的再理一遍，记过的不会重
        let w = chat.uuidString + "|write"
        if lost, (siftMuddle[w] ?? 0) < 2 { siftMuddle[w, default: 0] += 1; return }      // 有没写进去的：这批下回再理。三回都不行就跳过，不一直花钱
        siftMuddle[w] = nil
        Sift.marks[chat.uuidString] = end.at.timeIntervalSince1970
    }

    enum Kept { case no, added, replaced }

    /// 对过原话的才收。很像的：一样就不记，变了就换掉旧的（旧说法留在来历里）
    func keep(_ p: Sift.Pick, owner: String, chat: UUID, lines: [(id: UUID, mine: Bool, text: String)], near: [Memo], vault: Vault, crowd: [(id: String, name: String)] = [], ears at: [String: [String]] = [:], said: [String: Date] = [:]) async throws -> Kept {
        guard !Sift.secret(p.text + " " + p.quote + " " + (p.cues ?? "")), p.quote.filter({ $0.isLetter || $0.isNumber }).count >= 5, let s = Recall.locate(p.quote, chat: chat, in: lines), s.mine, !Recall.halved(s, in: lines) else { return .no }
        var f = Memo.Facts(text: p.text, subject: p.about == "us" ? .us : .user, kind: Memo.Kind(rawValue: p.kind) ?? .unknown, mode: .real, proof: .selfSaid)
        if Sift.turned(p.text) != Sift.turned(p.quote) { (f.review, f.proactive) = (.pending, false) }      // 一正一反：可能记反了，放着等对方确认
        f.cues = p.cues
        let then = said[s.quote.message] ?? .now      // 「下周三」从说那句话的时候算起，不是从整理的时候
        f.occurred = p.happened.flatMap { Recall.date($0, from: then, ahead: false) }
        f.validTo = p.until.flatMap { Recall.date($0, from: then) }
        // 群里：跟大家说的在场的都算听见；点了名的只归那一家；群自己的事只在群里用
        let one = crowd.first { p.to != nil && $0.name == p.to }, group = p.to == "group"
        let owner = one?.id ?? owner, room = crowd.isEmpty || one != nil ? nil : chat.uuidString, ears = group ? [] : at[s.quote.message] ?? crowd.map(\.id)      // 说那句话时在场的，不是现在在场的
        
        if crowd.isEmpty == false, one == nil, !group, f.subject == .us { f.subject = .user }      // 「你们之间」的约定没说是跟谁：当成跟大家说的一件事
        var seen = await readable(vault, for: owner)
        seen.room = room
        func gone() -> Bool { s.all.contains { UUID(uuidString: $0.message).map { erased.contains($0) || renamed[$0] != nil } == true } }      // 查的这一会儿原话被删了、改了：不写
        /// 换成现在的说法，旧的留在来历里。积压着的话理得晚：记着的那版比这句还新，就不拿旧的盖它
        func turned(into now: Memo) async throws -> Kept {
            guard then >= now.head.at, !gone() else { return .no }
            f.validFrom = Recall.day(.now)
            f.cues = f.cues ?? now.head.facts.cues
            (f.pinned, f.proactive) = (now.head.facts.pinned, now.head.facts.review == .accepted ? now.head.facts.proactive : true)
            try await vault.renew(now.id, expect: now.rev, .update, f, quotes: s.all, by: "sift", reason: "update", me: owner, room: room, heard: ears, at: then)
            return .replaced
        }
        /// 同一件事改了期（考试从周三挪到周五）：话一样，日子不一样。照新的来，不然到了旧的那天就当过去了
        func moved(_ m: Memo) -> Bool {
            let o = m.head.facts
            return m.room == room && then >= m.head.at && f.review == .accepted && o.review == .accepted && o.proof != .edited && f.validTo != nil && f.validTo != o.validTo && (m.ai == owner || m.ai == Recall.ai || room != nil)
        }
        if let same = try await vault.same(f.text, scope: Vault.daily, who: seen) {      // 别家各记各的：它看不到的不算记过
            if gone() { return .no }
            if moved(same) { return try await turned(into: same) }
            if let room, f.review == .accepted, same.head.facts.review == .accepted, same.ai != Recall.ai, same.room == nil || same.room == room {      // 原来只有一家知道，这回当着大家说了
                if same.room == nil, same.head.facts.condition != nil { try await vault.add(f, ai: owner, project: nil, quotes: s.all, by: "sift", room: room, heard: ears); return .added }
                try await vault.hear(same.id, room: room, ears)
            }
            if f.review == .accepted, same.head.facts.review == .accepted { try await vault.again(same.id, quotes: s.all) }
            guard f.review == .accepted, same.head.facts.review != .accepted, same.ai == owner || same.ai == Recall.ai || same.heard.contains(owner) else { return .no }
            try await vault.renew(same.id, expect: same.rev, .correct, f, quotes: s.all, by: "sift", reason: "整理时对上原话了", me: owner, room: room, heard: ears, at: then)
            return .added
        }
        let alike = try await vault.similar(f.text, scope: Vault.daily, who: seen).filter { x in
            x.memo.head.facts.subject != .ai && ![.roleplay, .hypothetical].contains(x.memo.head.facts.mode)
        }
        if gone() { return .no }
        if let m = alike.first(where: { $0.whole >= 0.85 && Recall.flips($0.memo.text) == Recall.flips(f.text) && Sift.figures($0.memo.text) == Sift.figures(f.text) && $0.memo.head.facts.review == .accepted })?.memo {
            if moved(m) { return try await turned(into: m) }
            try await vault.again(m.id, quotes: s.all)      // 又说起了：记得更牢
            return .no
        }
        // 它说的那条（要真在刚才摆给它看的里面），或者字差不多、意思说反了的那条（喜欢 → 不喜欢）。
        // 光是字面像不算（周三在食堂吃、周五也在食堂吃是两件事）。对方亲手写的不在后台改，两条都留着
        let flip = alike.first { $0.short >= 0.8 && $0.memo.head.facts.subject == f.subject && Sift.turned($0.memo.text) != Sift.turned(f.text) && Sift.figures($0.memo.text) == Sift.figures(f.text) }?.memo
        if f.review == .accepted, let old = near.first(where: { p.replaces > 0 && $0.n == p.replaces && $0.head.facts.subject == f.subject }) ?? flip, old.head.facts.proof != .edited, let now = try await vault.memo(old.id), now.rev == old.rev, now.status == .active, f.subject == .user || now.ai == owner || now.ai == Recall.ai || now.room != nil {
            return try await turned(into: now)
        }
        if gone() { return .no }
        try await vault.add(f, ai: owner, project: nil, quotes: s.all, by: "sift", at: then, room: room, heard: ears)
        return .added
    }
}
