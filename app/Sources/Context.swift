import Foundation

/// 压好的一份提要，还没换上。压的这会儿聊天可能又动了，换上以前要对一遍
struct Pressed {
    var chat: UUID
    var recap: Recap
    var base: Recap?                          // 压的时候原来那份是哪份
    var lines: [(id: UUID, text: String)]     // 眼前这些话里压进去的
    var far: Bool                             // 还压进了没拿出来的
    var skip: Int                             // 那时没拿出来的有几截
    var members: [String]                     // 那时群里有谁（提要里写着名字）
}

/// 正要忘掉的一件事：忘之前 forgets 是多少、认它的词、原话在哪几段对话里
nonisolated struct Forgot: Sendable {
    var at: Int
    var words: Set<String>
    var chats: Set<String>
    /// 这段字里说没说到它。有一个词对上就当说到了
    func told(_ text: String) -> Bool {
        let r = Cut.norm(text)
        return words.contains { r.contains($0) }
    }
}

/// 上下文：发给 AI 的是前情提要加最近的原话。快到上限了，把早的一半压进提要；平常趁刚回完在后台压好，下一句不用等
extension Home {
    /// 那一家说「装不下了」的各种说法
    nonisolated static func overflow(_ why: String) -> Bool {
        let w = why.lowercased()
        return ["prompt is too long", "context length", "context_length", "maximum context", "context window", "too many tokens", "input is too long", "reduce the length", "超出最大", "上下文长度", "超过最大", "上下文过长", "range of input length", "exceeded model token limit", "exceeds the maximum number of tokens", "exceed max message tokens", "maximum prompt length", "max_seq_len", "prompt 超长", "request_too_large"].contains { w.contains($0) }
            || w.contains("exceeds the maximum size") && !w.contains("image")      // 嫌的是某一张图太大：压聊天没用
    }

    /// 还要原样发的那些：提要盖过的不算。halfway：搜到一半、还没字的那段也要（真发给它的时候）
    func live(halfway: Bool = false) -> [Bubble] {
        let shown = bubbles.filter { !$0.empty || halfway && $0.halfway }
        guard let r = recap else { return shown }
        if let at = shown.firstIndex(where: { $0.id == r.upTo }) { return Array(shown[(at + 1)...]) }
        if edge != r.upTo {      // 也不是正好压到没拿出来的那截：那句没了，提要作废
            (recap, prompt) = (nil, nil)
            save()
        }
        return shown
    }

    private static func size(_ b: Bubble) -> Int { b.text.count + b.memo.count + b.acts.reduce(0) { $0 + $1.input.count + $1.result.count } }

    /// 发过去大概多少 token：按字数估（中文差不多一字一个，再加开头那段），跟这个模型上一次报的数取大的
    func estimate(_ model: String) -> Int {
        let guess = live().reduce(6000) { $0 + Home.size($1) } + (recap?.text.count ?? 0) + (bubbles.last(where: \.mine)?.kb.count ?? 0)
        return promptModel == model ? max(prompt ?? 0, guess) : guess
    }

    /// 提要盖住的那段里，被忘掉的话变了没有：变了提要作废（提要里可能还写着）。查不到就先不发
    /// 压的时候盖着字的那几句逐个对；之后再忘掉什么，forgets 一定会变，整份都作废（眼前只有最近一截，没法、也不用每句都查）
    func checkRecap() async throws {
        guard let r = recap else { return }
        guard edge == r.upTo || bubbles.contains(where: { $0.id == r.upTo && !$0.empty }) else { (recap, prompt) = (nil, nil); save(); return }
        let ids = Home.masked(r)
        let masks = try await vault?.chatMasks(ids) ?? [:]
        guard recap == r else { return }      // 查的这会儿换了一份
        if Home.print(masks, ids) != r.masks || r.at != forgets { (recap, prompt) = (nil, nil); save() }
    }

    /// 要忘掉一件事了：先看看它都怎么说过、原话在哪几段里。只在手上用一下，不存
    /// 说法里挑不出能认的词、有一处原话不知道是哪段的：回 nil，提要照旧全作废
    func recollect(_ m: Memo) async -> Forgot? {
        let at = forgets
        guard let vault, let all = try? await vault.history(m.id), let cites = try? await vault.cites(m.id), !cites.contains(where: { $0.source == "chat" && $0.chat == nil }) else { return nil }
        let words = Home.telling(all.map { $0.facts.text + " " + ($0.facts.cues ?? "") }.joined(separator: "\n"))
        return words.isEmpty ? nil : Forgot(at: at, words: words, chats: Set(cites.compactMap(\.chat)))
    }

    /// 忘完了：跟它不沾边的长对话，提要接着用。不沾边是说：它的原话不在那段里，提要、提要盖着的原话里也都没提过它。
    /// 不这样的话，忘一件不相干的事，每段长对话的提要都作废；重压只往前读四万字，更早说定的就都没了
    func spare(_ f: Forgot?) async {
        guard let f, forgets == f.at + 2 else { return }      // 前后各记一次。对不上：中间还忘掉过别的，不敢留
        let now = forgets, here = id, shelf = shelf
        if let r = recap, r.at == f.at, !f.chats.contains(here.uuidString) {
            let shown: [String] = bubbles.firstIndex { $0.id == r.upTo }.map { bubbles[...$0].map(\.text) } ?? [], names = parts.prefix(skip).map(\.name)
            let told = await Task.detached { f.told(r.text) || shown.contains { f.told($0) } || names.contains { n in shelf.part(here, n)?.contains { f.told($0.text) } ?? true } }.value
            if !told, forgets == now { if id != here { remark(here, from: f.at, to: now) } else if recap == r { recap?.at = now; save() } }      // 翻的这会儿切走了：改盘上那份
        }
        let others = entries.map(\.id).filter { $0 != here && !f.chats.contains($0.uuidString) }
        Task {
            let safe = await Task.detached {
                others.filter { c in
                    guard let p = shelf.tail(c), let r = p.recap, r.at == f.at, !f.told(r.text) else { return false }
                    var said: [Page.Line] = []
                    for one in p.parts ?? [] { guard let l = shelf.part(c, one.name) else { return false }; said += l }      // 有一截读不出来：里面说没说过不知道，不留
                    said += p.lines
                    guard let end = said.firstIndex(where: { $0.id == r.upTo }) else { return false }
                    return !said[...end].contains { f.told($0.text) }
                }
            }.value
            for c in safe where c != id { remark(c, from: f.at, to: now) }
        }
    }

    /// 一句话里拿来认这件事的词：两个字以上的，和单个有意思的字（狗、虾）。哪儿都有的（喜欢、觉得）不算
    nonisolated static func telling(_ s: String) -> Set<String> {
        let t = Cut.norm(s).replacingOccurrences(of: "对方", with: " ").replacingOccurrences(of: "用户", with: " ")
        let vague: Set<String> = ["喜欢", "不喜欢", "讨厌", "觉得", "希望", "需要", "想要", "以后", "以前", "已经", "开始", "一直", "经常", "有时", "时候", "自己", "今天", "昨天", "明天", "每天", "不要", "不能", "不会", "一起", "事情", "东西", "比较", "非常", "likes", "like", "user", "wants", "want"]
        let all = Cut.words(t, Cut.runs(t)).filter { w in !Cut.common.contains(w) && !vague.contains(w) && (w.count > 1 || !Cut.singles(w).isEmpty) }
        return Set(all + all.filter { $0.count > 2 && Cut.script($0.first!) != .other }.flatMap { Cut.grams(Array($0)) })      // 长的再拆成两个字两个字的：提要里可能只写了半截
    }

    /// 压的时候盖着字的是哪几句
    nonisolated static func masked(_ r: Recap?) -> [String] { (r?.masks ?? "").split(separator: ";").compactMap { $0.split(separator: ":").first.map(String.init) } }

    nonisolated static func print(_ masks: [String: [Range<Int>]], _ ids: [String]) -> String {
        ids.compactMap { id in masks[id].map { id + ":" + $0.map { "\($0.lowerBound)-\($0.upperBound)" }.joined(separator: ",") } }.joined(separator: ";")
    }

    /// 压一次，压好就换上。后台正压着的等它，不重压一份。压不动（没有更早的了）就回 false，照原样发
    /// must：那一家已经说装不下了，非压不可
    func squeeze(_ client: Client, mind: Mind, before head: UUID?, chat: UUID, must: Bool = false) async throws -> Bool {
        var done = false
        if let t = tidying {
            let p = await t.value
            if Task.isCancelled || id != chat { return false }
            if let p, press(p) { done = true }
            if done, estimate(mind.model) <= mind.context * 8 / 10 { return true }
        }
        guard let p = try await condense(client, mind: mind, before: head, chat: chat, half: true, must: must) else { return done }
        return press(p) || done
    }

    /// 刚回完：快到上限了、或者前面没拿出来的那些还没有提要，在后台压。下一句发出去就不用等
    func tidy(_ client: Client, mind: Mind, before head: UUID?, chat: UUID) {
        let full = estimate(mind.model) > mind.context * 65 / 100
        guard tidying == nil, !tidyStuck, id == chat, full || recap == nil && skip > 0 else { return }
        let t = Task { () -> Pressed? in
            do { return try await condense(client, mind: mind, before: head, chat: chat, half: full) }
            catch { if !Task.isCancelled, id == chat { tidyStuck = true }; return nil }
        }
        tidying = t
        Task {
            let p = await t.value
            while writing, id == chat { try? await Task.sleep(for: .milliseconds(300)) }      // 它正说着：等说完再换，说到一半换了开头，缓存和思考都接不上
            if let p { _ = press(p) }
            if tidying == t { tidying = nil }
        }
    }

    /// 换上压好的：压的这会儿换了对话、改过删过压进去的话、又忘掉过什么，就不用了
    func press(_ p: Pressed) -> Bool {
        guard id == p.chat, recap == p.base, forgets == p.recap.at, members == p.members, !p.far || skip == p.skip else { return false }
        let now = Dictionary(bubbles.map { ($0.id, $0.text) }, uniquingKeysWith: { a, _ in a })
        guard p.lines.allSatisfy({ now[$0.id] == $0.text }) else { return false }
        recap = p.recap
        prompt = nil
        (tidyStuck, squeezeWait) = (false, nil)      // 压成了：以后后台接着压
        save()
        return true
    }

    /// 没拿出来的那些里，最近的一截（提要作废了、要重压时用）。从头全压一遍又慢又贵，再早的靠记忆和 recall 翻
    private func deep(_ room: Int) async -> [Bubble] {
        let shelf = shelf, id = id, names = parts.prefix(skip).map(\.name)
        let lines = await Task.detached { () -> [Page.Line] in
            var out: [Page.Line] = [], n = 0
            for name in names.reversed() where n < room {
                guard let one = shelf.part(id, name) else { break }
                out = one + out
                n += one.reduce(0) { $0 + $1.text.count }
            }
            return out
        }.value
        return lines.filter { !$0.blank }.map(Bubble.init)
    }

    /// 写一份提要：这一回她说的话之前、还原样发着的那些，早的一半（half）写进去。head：这一回从哪句开始（不压）
    /// 没有旧提要、前面又还有没拿出来的：那些里最近的一截也写进去
    private func condense(_ client: Client, mind: Mind, before head: UUID?, chat: UUID, half: Bool, must: Bool = false) async throws -> Pressed? {
        try await checkRecap()      // 旧提要要并进去：先看它还作不作数
        guard id == chat, !Task.isCancelled else { return nil }
        let all = live(), base = recap, at0 = forgets, skip0 = skip, members0 = members
        guard let head, let end = all.firstIndex(where: { $0.id == head }) else { return nil }      // 认不出这一回从哪开始：不压，免得把这一回也压了
        var cut = 0, left = all[..<end].reduce(0) { $0 + Home.size($1) }
        let keep = min(left / 2, mind.context * 4 / 10)
        if half, left > 3000 {      // 原话本来就没多少：占地方的是别的，压了也没用
            while cut < end, left > keep { left -= Home.size(all[cut]); cut += 1 }
            while cut < end, !all[cut].mine { cut += 1 }      // 切在一来一回之后，接着的是她说的
        }
        let edge = edge, before = base == nil && skip > 0 ? await deep(40_000) : []
        guard cut > 0 || !before.isEmpty, id == chat, !Task.isCancelled else { return nil }
        let now = Array(all[..<cut]), part = before + now
        guard let upTo = now.last?.id ?? edge else { return nil }
        let old = Home.masked(base), ids = old + part.map(\.id.uuidString).filter { !old.contains($0) }
        let masks = try await vault?.chatMasks(ids) ?? [:]      // 忘掉的话不进提要
        var crowd = false      // 这几句是还在群里时说的（后来转回了单聊）：一律写名字，以后换谁来看都分得清
        let lines = part.map { b -> String in
            if b.mine { crowd = b.ears.count > 1 }
            let other = isGroup || crowd && !b.who.isEmpty
            // 记忆那几只手的参数里有记下、忘掉的原话，不带
            // 群里：写名字（提要是几家共用的，写「你」分不清是谁说的）
            return (b.mine ? "对方：" : other ? Crowd.name(Crowd.author(b, members: members), minds: minds) + "：" : "你：") + Vault.cover(b.text, masks[b.id.uuidString] ?? [])
                + b.acts.filter { !Recall.tools.contains($0.name) }.map { "（动手：\($0.brief)\($0.fate)）" }.joined()
        }
        let kept = now.map { (id: $0.id, text: $0.text) }
        // 一次装不下就分几段，一段一段并进提要（每段不超过这个模型装得下的三分之一）
        let room = max(8000, mind.window / 3)
        var chunks: [[String]] = [[]], used = 0
        for l in lines {
            var rest = Substring(l)      // 一句就比一段还长的（贴进来的长文）：拆开，几段都压，不丢后半截
            repeat {
                let one = rest.prefix(room)
                rest = rest.dropFirst(one.count)
                if used + one.count > room, !chunks[chunks.count - 1].isEmpty { chunks.append([]); used = 0 }
                chunks[chunks.count - 1].append(String(one))
                used += one.count
            } while !rest.isEmpty
        }
        var text = base?.text ?? ""
        for c in chunks {
            guard id == chat, forgets == at0, !Task.isCancelled else { return nil }      // 等的时候对方忘掉了什么：手上这些不再发
            var ask = "下面是你和对方早些时候的聊天，太长了，要压成一份前情提要，以后接着聊时给你自己看（这段原话以后就不带了）。"
                + "要留下：对方的情况、喜好和说过的要求，你们定下的事，做到一半的事，提到的人名、数字、日子，你们说话的语气和称呼。"
                + "按事情写，不要逐句复述，不加评论，2000 字以内。直接写提要。"
            if !text.isEmpty { ask += "\n\n之前的提要（要并进去）：\n" + text }
            ask += "\n\n聊天：\n" + c.joined(separator: "\n")
            func write(_ ask: String, _ client: Client) async throws -> Said? {
                try await hear(client.reply([Turn(mine: true, text: ask)], model: mind.model, system: "你在帮自己整理聊天，只写提要本身。", hands: false), model: mind.model, base: mind.base)
            }
            var said = try await write(ask, client)
            if said?.cut == true {      // 写到一半被截断：后面的事都没了，以后也补不回来。写短一点再来一遍
                guard id == chat, forgets == at0, !Task.isCancelled else { return nil }
                var brief = client
                brief.effort = "low"
                said = try await write(ask + "\n\n（上一次写得太长，被截断了。这次控制在 1000 字以内。）", brief)
            }
            let got = (said?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !got.isEmpty, must || said?.cut != true else { throw Trouble.other(String(localized: "未能压缩较早的聊天内容，请重试")) }
            text = got
        }
        guard id == chat, !Task.isCancelled else { return nil }      // 压的时候换了聊天、停了：不要了
        return Pressed(chat: chat, recap: Recap(text: text, upTo: upTo, masks: Home.print(masks, ids), at: at0), base: base, lines: kept, far: !before.isEmpty, skip: skip0, members: members0)
    }
}
