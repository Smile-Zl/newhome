import Foundation

/// 上下文：每家装得下的有上限。快满了，把早的一半压成「前情提要」，最近的原话留着
extension Home {
    /// 那一家说「装不下了」的各种说法
    nonisolated static func overflow(_ why: String) -> Bool {
        let w = why.lowercased()
        return ["prompt is too long", "context length", "context_length", "maximum context", "context window", "too many tokens", "input is too long", "reduce the length", "超出最大", "上下文长度", "超过最大", "上下文过长"].contains { w.contains($0) }
    }

    /// 还要原样发的那些：提要盖过的不算
    func live() -> [Bubble] {
        let shown = bubbles.filter { !$0.empty }
        guard let r = recap else { return shown }
        guard let at = shown.firstIndex(where: { $0.id == r.upTo }) else {      // 那句没了：提要作废
            (recap, prompt) = (nil, nil)
            save()
            return shown
        }
        return Array(shown[(at + 1)...])
    }

    private static func size(_ b: Bubble) -> Int { b.text.count + b.memo.count + b.acts.reduce(0) { $0 + $1.input.count + $1.result.count } }

    /// 发过去大概多少 token：按字数估（中文差不多一字一个，再加开头那段），跟这个模型上一次报的数取大的
    func estimate(_ model: String) -> Int {
        let guess = live().reduce(6000) { $0 + Home.size($1) } + (recap?.text.count ?? 0)
        return promptModel == model ? max(prompt ?? 0, guess) : guess
    }

    /// 提要盖住的那段里，被忘掉的话变了没有：变了提要作废（提要里可能还写着）。查不到就先不发
    func checkRecap() async throws {
        guard let r = recap else { return }
        let shown = bubbles.filter { !$0.empty }
        guard let at = shown.firstIndex(where: { $0.id == r.upTo }) else { (recap, prompt) = (nil, nil); save(); return }
        let ids = shown[...at].map(\.id.uuidString)
        let masks = try await vault?.chatMasks(ids) ?? [:]
        if Home.print(masks, ids) != r.masks || r.at != forgets { (recap, prompt) = (nil, nil); save() }
    }

    private static func print(_ masks: [String: [Range<Int>]], _ ids: [String]) -> String {
        ids.compactMap { id in masks[id].map { id + ":" + $0.map { "\($0.lowerBound)-\($0.upperBound)" }.joined(separator: ",") } }.joined(separator: ";")
    }

    /// 压一次：这一回她说的话之前、还原样发着的那些，早的一半写成提要。head：这一回从哪句开始（不压）
    /// 压不动（没有更早的了）就回 false，照原样发
    func squeeze(_ client: Client, mind: Mind, before head: UUID?, chat: UUID) async throws -> Bool {
        let all = live()
        guard let head, let end = all.firstIndex(where: { $0.id == head }) else { return false }      // 认不出这一回从哪开始：不压，免得把这一回也压了
        let total = all[..<end].reduce(0) { $0 + Home.size($1) }
        var cut = 0, sum = 0
        while cut < end, sum < total / 2 { sum += Home.size(all[cut]); cut += 1 }
        while cut < end, !all[cut].mine { cut += 1 }      // 切在一来一回之后，接着的是她说的
        guard cut > 0 else { return false }
        let part = Array(all[..<cut])
        let shown = bubbles.filter { !$0.empty }
        guard let at = shown.firstIndex(where: { $0.id == part[part.count - 1].id }) else { return false }
        let ids = shown[...at].map(\.id.uuidString)
        let masks = try await vault?.chatMasks(ids) ?? [:]      // 忘掉的话不进提要
        let lines = part.map { b in
            // 记忆那几只手的参数里有记下、忘掉的原话，不带
            // 群里：写名字（提要是几家共用的，写「你」分不清是谁说的）
            (b.mine ? "对方：" : isGroup ? Crowd.name(Crowd.author(b, members: members), minds: minds) + "：" : "你：") + Vault.cover(b.text, masks[b.id.uuidString] ?? [])
                + b.acts.filter { !Recall.tools.contains($0.name) }.map { "（动手：\($0.brief)）" }.joined()
        }
        // 一次装不下就分几段，一段一段并进提要（每段不超过这个模型装得下的三分之一）
        let room = max(8000, mind.window / 3)
        var chunks: [[String]] = [[]], used = 0
        for l in lines {
            if used + l.count > room, !chunks[chunks.count - 1].isEmpty { chunks.append([]); used = 0 }
            chunks[chunks.count - 1].append(String(l.prefix(room)))
            used += min(l.count, room)
        }
        var text = recap?.text ?? ""
        for c in chunks {
            var ask = "下面是你和对方早些时候的聊天，太长了，要压成一份前情提要，以后接着聊时给你自己看（这段原话以后就不带了）。"
                + "要留下：对方的情况、喜好和说过的要求，你们定下的事，做到一半的事，提到的人名、数字、日子，你们说话的语气和称呼。"
                + "按事情写，不要逐句复述，不加评论，2000 字以内。直接写提要。"
            if !text.isEmpty { ask += "\n\n之前的提要（要并进去）：\n" + text }
            ask += "\n\n聊天：\n" + c.joined(separator: "\n")
            var got = ""
            for try await news in client.reply([Turn(mine: true, text: ask)], model: mind.model, system: "你在帮自己整理聊天，只写提要本身。", hands: false) {
                if case .end(let said) = news { got = said.text; spend(said.usage, on: nil, model: mind.model, base: mind.base) }
            }
            got = got.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !got.isEmpty else { throw Trouble.other("压缩前面的聊天没成功，再试一次") }
            text = got
        }
        guard id == chat, !Task.isCancelled else { return false }      // 压的时候换了聊天、停了：不写
        recap = Recap(text: text, upTo: part[part.count - 1].id, masks: Home.print(masks, ids), at: forgets)
        prompt = nil
        save()
        return true
    }
}
