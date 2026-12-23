import Foundation

/// OpenAI 官方的新接口（Responses）。GPT-5.4 以后的型号，边想边用工具只能走它；中转和别家还是老的那套（chat/completions）。
/// 写法 12-24 照官方文档对的：responses/create、streaming-events、prompt-caching、reasoning
nonisolated extension Client {
    /// 走不走新接口：只认官方那台。专门搜网页的（gpt-5-search-api）只有老接口
    static func modern(style: Provider.Style, base: String, model: String) -> Bool {
        style == .openai && URL(string: base)?.host()?.lowercased() == "api.openai.com" && !model.localizedCaseInsensitiveContains("search")
    }
    func modern(_ model: String) -> Bool { Client.modern(style: style, base: base, model: model) }

    /// 会先想再说的型号：带上思考那一栏。别的型号带了会被退回来
    static func thinks(_ model: String) -> Bool {
        let m = model.lowercased()
        return m.firstMatch(of: /^(gpt-([5-9]|[1-9][0-9])|o[1-9])/) != nil && !m.contains("chat")
    }

    /// 想的那些的摘要，没验证过的账号不给看：试过一次就记住，这次打开 app 里不再要
    static func briefSpot(_ base: String, _ model: String) -> String { "brief|" + base + "|" + model }
    static func briefless(_ why: String) -> Bool { why.localizedCaseInsensitiveContains("reasoning.summary") || why.localizedCaseInsensitiveContains("reasoning summar") }
    /// 还回去的那段想法它不认（换过账号、换过型号）：丢掉再发
    static func stale(_ why: String) -> Bool { ["encrypted_content", "encrypted content", "without its required"].contains { why.localizedCaseInsensitiveContains($0) } }

    func modernBody(_ turns: [Turn], model: String, system: String, tools: [Tool], hands: Bool, blind: Bool) -> [String: Any] {
        // 开头那段放在对话最前面：官方说放进 instructions 的每一句都按全价算，放在这儿缓存才接得上
        var input: [[String: Any]] = [["role": "developer", "content": system]]
        let last = turns.lastIndex(where: \.mine) ?? 0
        let near = turns[..<last].lastIndex(where: \.mine) ?? 0
        for (i, t) in turns.enumerated() {
            if t.mine {
                if t.text.isEmpty, t.memo.isEmpty, t.pictures.isEmpty { continue }
                input.append(["role": "user", "content": Client.parts(mineContent(t, blind: blind))])
                continue
            }
            let acts = !hands ? [] : (i < near) ? t.acts.map(\.slim) : t.acts
            var ids = acts.map(\.id)
            if hands, let kept = Client.kept(t.raw, acts: acts, fresh: i > last) {
                input += kept
            } else {
                ids = acts.indices.map { "a\(i)_\($0)" }
                if !t.text.isEmpty { input.append(["role": "assistant", "content": t.text]) }
                for (id, a) in zip(ids, acts) {
                    input.append(["type": "function_call", "call_id": id, "name": a.name, "arguments": JSON.read(a.input) == nil ? "{}" : a.input])
                }
            }
            for (id, a) in zip(ids, acts) {
                var out: Any = a.result
                if !blind, let d = t.shots[a.id] {      // 截的屏：图直接放在结果里
                    out = [["type": "input_text", "text": a.result], Client.picture(d.base64EncodedString())] as [[String: Any]]
                }
                input.append(["type": "function_call_output", "call_id": id, "output": out])
            }
        }
        var all: [String: Any] = ["model": model, "stream": true, "store": false, "input": input]      // 不让它替我们留着
        if Client.thinks(model) {
            var idea: [String: Any] = [:]
            if !Client.noSearch(Client.briefSpot(base, model)) { idea["summary"] = "auto" }
            if !effort.isEmpty, !Client.refusedEffort(base, model, effort) { idea["effort"] = effort }
            if !idea.isEmpty { all["reasoning"] = idea }
            all["include"] = ["reasoning.encrypted_content"]      // 它那边不留，想的那段加了密交给我们，下一步原样还回去
        }
        if hands { all["tools"] = tools.map { ["type": "function", "name": $0.name, "description": $0.about, "parameters": $0.schema, "strict": false] as [String: Any] } }
        return all
    }

    private static func picture(_ b64: String) -> [String: Any] { ["type": "input_image", "image_url": "data:image/jpeg;base64," + b64, "detail": "auto"] }

    /// 老写法的一句（字、图）换成新接口的写法
    static func parts(_ content: Any) -> Any {
        guard let all = content as? [[String: Any]] else { return content }
        return all.map { p -> [String: Any] in
            if let u = (p["image_url"] as? [String: Any])?["url"] as? String { return ["type": "input_image", "image_url": u, "detail": "auto"] }
            return ["type": "input_text", "text": p["text"] as? String ?? ""]
        }
    }

    /// 它那一步的原样（想的、说的、要用的工具），一条一条还回去；对不上就回 nil，照字重写。
    /// fresh：还在这一回合里，一个字都不动。以前回合的：想的、搜的不再带，编号也去掉（编号是跟想的那条配着的，少一半会被退回）
    static func kept(_ raw: String, acts: [Act], fresh: Bool) -> [[String: Any]]? {
        guard var items = JSON.read(raw)?["output"] as? [[String: Any]], !items.isEmpty else { return nil }
        func kind(_ x: [String: Any]) -> String { x["type"] as? String ?? "" }
        let calls = items.filter { kind($0) == "function_call" }.map { $0["call_id"] as? String ?? "" }
        guard calls == acts.map(\.id) else { return nil }
        if fresh { return items }
        items.removeAll { !["message", "function_call"].contains(kind($0)) }
        for i in items.indices {
            items[i]["id"] = nil
            items[i]["status"] = nil
            if let said = items[i]["content"] as? [[String: Any]] {      // 说的话只留字（出处那些不用再带）
                items[i]["content"] = said.map { ["type": "output_text", "text": $0["text"] as? String ?? $0["refusal"] as? String ?? ""] as [String: Any] }
            }
            guard kind(items[i]) == "function_call", let a = acts.first(where: { $0.id == items[i]["call_id"] as? String }) else { continue }
            items[i]["arguments"] = JSON.read(a.input) == nil ? "{}" : a.input      // 写过的整份代码，隔了几句只留个头
        }
        return items.isEmpty ? nil : items
    }
}

nonisolated extension Usage {
    /// 新接口的：input_tokens 里包含读缓存、写缓存的那部分，要减出来
    mutating func modern(_ u: [String: Any]) {
        let all = u["input_tokens"] as? Int ?? 0, more = u["input_tokens_details"] as? [String: Any] ?? [:]
        cacheRead = more["cached_tokens"] as? Int ?? 0
        cacheWrite = more["cache_write_tokens"] as? Int ?? 0
        input = max(0, all - cacheRead - cacheWrite)
        output = u["output_tokens"] as? Int ?? 0
    }
}
