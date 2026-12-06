import Foundation

/// 上下文：每家装得下的有上限。快满了，把早的一半压成「前情提要」，最近的原话留着
extension Home {
    /// 那一家说「装不下了」的各种说法
    static func overflow(_ why: String) -> Bool {
        let w = why.lowercased()
        return ["prompt is too long", "context length", "context_length", "maximum context", "context window", "too many tokens", "input is too long", "reduce the length", "超出最大", "上下文长度", "超过最大", "上下文过长"].contains { w.contains($0) }
    }

    /// 还要原样发的那些：提要盖过的不算
    func live() -> [Bubble] {
        let shown = bubbles.filter { !$0.empty }
        guard let r = recap else { return shown }
        guard let at = shown.firstIndex(where: { $0.id == r.upTo }) else { recap = nil; return shown }      // 那句没了：提要作废
        return Array(shown[(at + 1)...])
    }

    private static func size(_ b: Bubble) -> Int { b.text.count + b.acts.reduce(0) { $0 + $1.input.count + $1.result.count } }

    /// 发过去大概多少 token：上一次那一家报的数，没有就按字数估（中文差不多一字一个，再加开头那段）
    func estimate() -> Int { prompt ?? live().reduce(6000) { $0 + Home.size($1) } + (recap?.text.count ?? 0) }

    /// 提要盖住的那段里，被忘掉的话变了没有：变了提要作废（提要里可能还写着）
    func checkRecap() async {
        guard let r = recap else { return }
        let shown = bubbles.filter { !$0.empty }
        guard let at = shown.firstIndex(where: { $0.id == r.upTo }) else { recap = nil; return }
        let ids = shown[...at].map(\.id.uuidString)
        guard let masks = try? await vault?.chatMasks(ids) else { return }
        if Home.print(masks, ids) != r.masks { recap = nil; prompt = nil; save() }
    }

    private static func print(_ masks: [String: [Range<Int>]], _ ids: [String]) -> String {
        ids.compactMap { id in masks[id].map { id + ":" + $0.map { "\($0.lowerBound)-\($0.upperBound)" }.joined(separator: ",") } }.joined(separator: ";")
    }

    /// 压一次：这一回她说的话之前、还原样发着的那些，早的一半写成提要。head：这一回从哪句开始（不压）
    func squeeze(_ client: Client, model: String, before head: UUID?) async throws {
        let all = live()
        let end = head.flatMap { h in all.firstIndex { $0.id == h } } ?? all.count
        let total = all[..<end].reduce(0) { $0 + Home.size($1) }
        var cut = 0, sum = 0
        while cut < end, sum < total / 2 { sum += Home.size(all[cut]); cut += 1 }
        while cut < end, !all[cut].mine { cut += 1 }      // 切在一来一回之后，接着的是她说的
        guard cut > 0 else { throw Trouble.other("这一回说的话本身就太长了，装不下，删短一点再发") }
        let part = Array(all[..<cut])
        let shown = bubbles.filter { !$0.empty }
        guard let at = shown.firstIndex(where: { $0.id == part.last?.id }) else { return }
        let ids = shown[...at].map(\.id.uuidString)
        let masks = try await vault?.chatMasks(ids) ?? [:]      // 忘掉的话不进提要
        let lines = part.map { b in
            (b.mine ? "对方：" : "你：") + Vault.cover(b.text, masks[b.id.uuidString] ?? []) + b.acts.map { "（动手：\($0.brief)）" }.joined()
        }
        var ask = "下面是你和对方早些时候的聊天，太长了，要压成一份前情提要，以后接着聊时给你自己看（这段原话以后就不带了）。"
            + "要留下：对方的情况、喜好和说过的要求，你们定下的事，做到一半的事，提到的人名、数字、日子，你们说话的语气和称呼。"
            + "按事情写，不要逐句复述，不加评论，2000 字以内。直接写提要。"
        if let old = recap?.text { ask += "\n\n更早的提要（要并进去）：\n" + old }
        ask += "\n\n聊天：\n" + lines.joined(separator: "\n")
        var text = ""
        for try await news in client.reply([Turn(mine: true, text: ask)], model: model, system: "你在帮自己整理聊天，只写提要本身。", hands: false) {
            if case .end(let said) = news { text = said.text; spend(said.usage, on: nil, model: model, base: client.base) }
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Trouble.other("压缩前面的聊天没成功，再试一次") }
        recap = Recap(text: text, upTo: part[part.count - 1].id, masks: Home.print(masks, ids))
        prompt = nil
        save()
    }
}
