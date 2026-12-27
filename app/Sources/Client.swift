import Foundation
import os
import Network

nonisolated struct Turn: Equatable, Sendable {
    var mine: Bool
    var text: String
    var acts: [Act] = []
    var raw = ""      // 服务商当时发来的原样，动过手的话要原样还给它
    var memo = ""     // 这一回系统替它翻出来的记忆，贴在对方这句前面（不放进开头那段，开头才稳得住、缓存才命中）
    var pictures: [Data] = []      // 对方这句带的图（JPEG）
    var shots: [String: Data] = [:]      // 这一回截的屏：动手的编号 → 图
    var sight = ""                 // 手机从图里认出的字：看不了图的模型拿这个
}

nonisolated struct Said: Equatable, Sendable { var text = ""; var acts: [Act] = []; var raw = ""; var usage = Usage(); var blind = false; var unseen = false; var searched = false; var paused = false; var cut = false; var sources: [Source] = [] }      // cut：话太长，被那边截在半句      // searched：它这次在官方那边联网搜过      // blind：这个模型看不了图，这次换成认出的字发的      // unseen：图没给它看（连同只嫌某一张的）
/// AI 联网搜了以后，标出来的一个网页出处
nonisolated struct Source: Codable, Equatable, Hashable, Sendable {
    var title: String
    var url: String

    init?(title: String, url: String) {
        guard let u = URL(string: url), ["http", "https"].contains(u.scheme?.lowercased() ?? ""), u.host() != nil else { return nil }      // 别的不认：点开是要进浏览器的
        self.title = String(title.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(200))
        self.url = url
    }

    /// 给人看的网站名
    var host: String { let h = URL(string: url)?.host() ?? url; return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h }

    /// 同一个网页只留一回
    static func merge(_ all: [Source]) -> [Source] {
        var seen = Set<String>()
        return all.filter { seen.insert($0.url).inserted }
    }
}
nonisolated enum News: Sendable { case text(String), thought(String), doing(String, Int), used(Usage), end(Said) }      // doing：在动哪只手，写了多少字

/// 连家里的电脑、设备：没给「本地网络」权限时，系统报的是「没连网」，为什么写在里头
nonisolated enum Lan {
    static func shut(_ e: any Error) -> Bool { String(describing: (e as NSError).userInfo).localizedCaseInsensitiveContains("local network prohibited") }
    static var words: String { String(localized: "请允许 Yowo 访问本地网络，然后重试。可在「设置 → Yowo」中开启「本地网络」。") }
}

nonisolated enum Trouble: Error, Equatable {
    case key, money, busy, road, offline, address, other(String)

    var words: String {
        switch self {
        case .key: String(localized: "API 密钥不正确或已失效")
        case .money: String(localized: "账户余额不足，请检查服务商账户后重试")
        case .busy: String(localized: "服务繁忙，请稍后重试")
        case .road: String(localized: "当前网络无法连接此服务")
        case .offline: String(localized: "未连接网络，请检查网络后重试")
        case .address: String(localized: "地址无效")
        case .other(let s): Home.overflow(s) ? String(localized: "内容过长，超出了此模型能接收的长度上限。请分段发送，或更换其他模型") : s      // 压过了还是装不下：别把那家的英文原文甩出来
        }
    }

    init(status: Int, body: String) {
        let low = body.lowercased()
        func has(_ any: String...) -> Bool { any.contains { low.contains($0) } }
        let bare = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = JSON.read(body) ?? (bare.hasPrefix("[") ? JSON.read(String(bare.dropFirst().dropLast())) : nil), why = (all?["error"] as? [String: Any])?["message"] as? String ?? all?["message"] as? String ?? all?["error"] as? String      // 那边写的原因
        if has("location is not supported", "unsupported_country", "request not allowed") { self = .road; return }
        if Trouble.broke(low) { self = .money; return }
        // 模型下架了、这个账号没开、中转没有接它：换个模型就行，别写成地址不对、服务繁忙
        if Trouble.gone(why ?? "") || has("无可用渠道", "no available channel") { self = .other(Trouble.noModel); return }
        switch status {
        case 401: self = .key
        case 403 where why == nil && has("<html", "<!doctype"): self = .road      // 回的是一张拦截页：线路被挡了，不是密钥错
        case 403: self = why == nil || has("api key", "api_key", "apikey", "authenticat", "unauthorized", "invalid token", "密钥", "令牌") ? .key : .other(why ?? "")      // 没开通、没实名也是 403：照它说的写
        case 400 where has("valid api key", "api key not valid"): self = .key
        case 402: self = .money
        case 413: self = .other("prompt is too long (413)")      // 发的东西太大，被挡在门口：也当成装不下，压一次再发
        case 429 where has("quota") && has("perminute", "per minute", "perday", "per day", "retrydelay", "retry in"): self = .other(Trouble.limited)      // 免费额度这一分钟、这一天的用满了：不是没钱，等一等就有
        case 429: self = has("quota", "balance", "余额") ? .money : .busy
        case 404: self = .address
        case 500...: self = .busy
        default: self = .other(why ?? String(localized: "发生错误（\(status)）"))
        }
    }

    static var limited: String { String(localized: "已达到此服务的用量上限，请稍后重试") }
    static var noModel: String { String(localized: "此模型不可用，请更换其他模型") }
    /// 没钱了的各种说法（有的家用 400、403 说）
    private static func broke(_ low: String) -> Bool { ["credit balance", "insufficient balance", "insufficient_balance", "insufficient account balance", "insufficient_quota", "余额不足", "欠费", "arrearage"].contains { low.contains($0) } }
    /// 说的是没有这个模型
    static func gone(_ why: String) -> Bool {
        let w = why.lowercased()
        if w.hasPrefix("model:") { return true }      // Claude 的写法：model: claude-xxx
        return (w.contains("model") || w.contains("模型")) && ["not exist", "not found", "does not exist", "no such model", "decommissioned", "deprecated", "不存在", "已下线"].contains { w.contains($0) }
    }

    /// 回到一半，流里来的报错
    init(stream e: [String: Any]) {
        let why = e["message"] as? String ?? "", low = (why + " " + (e["type"] as? String ?? "") + " " + (e["code"] as? String ?? "")).lowercased()
        if Trouble.broke(low) { self = .money }
        else if ["overloaded_error", "rate_limit", "server_error", "server_is_overloaded"].contains(where: { low.contains($0) }) { self = .busy }
        else if Trouble.gone(why) { self = .other(Trouble.noModel) }
        else { self = .other(why.isEmpty ? String(localized: "发生错误") : why) }
    }

    init(_ e: any Error) {
        if let t = e as? Trouble { self = t; return }
        switch (e as? URLError)?.code {
        case .notConnectedToInternet?, .dataNotAllowed?: self = Lan.shut(e) ? .other(Lan.words) : .offline
        case .appTransportSecurityRequiresSecureConnection?: self = .other(String(localized: "此中转地址必须以 https:// 开头"))
        case .badURL?, .unsupportedURL?: self = .address
        case .some: self = .road
        case nil: self = .other(String(localized: "发生错误"))
        }
    }
}

/// 把流里一小截一小截的东西拼回一整句话
nonisolated struct Reader {
    let style: Provider.Style
    private var text = "", thought = ""
    private var calls: [[String: Any]] = []         // openai 那种
    private var blocks: [[String: Any]] = []        // claude 那种
    private var half: [Int: String] = [:], at: [Int: Int] = [:], slot = 0
    private var why: String?      // 为什么停的；没有就是断在半截
    private var usage = Usage()   // 这一次用了多少 token
    private var searched = false  // 那边自己联网搜过（千问在用量里说）
    private var items: [Int: [String: Any]] = [:], newer = false      // OpenAI 新接口：第几条 → 它发来的原样
    private var spoke = -1, mused = false      // 上一截字是第几条的；已经想过一段了
    private var cited: [Source] = []      // 它标出来的网页出处
    /// 各家给的样子不一样：Claude 说一处标一处，OpenAI 叫 url_citation，智谱、Perplexity 给一串搜到的网页
    private mutating func cite(_ all: Any?) {
        for x in all as? [Any] ?? [] {
            let d = x as? [String: Any], e = d?["url_citation"] as? [String: Any] ?? d
            guard let u = e?["url"] as? String ?? e?["link"] as? String ?? x as? String, let one = Source(title: e?["title"] as? String ?? "", url: u) else { continue }
            if cited.count < 30, !cited.contains(where: { $0.url == u }) { cited.append(one) }
        }
    }
    /// OpenAI 新接口：说的话里带的
    private mutating func cite(item: [String: Any]?) {
        for c in item?["content"] as? [[String: Any]] ?? [] { cite(c["annotations"]) }
    }

    mutating func surelySearched() { searched = true }

    // 有的模型把想的夹在正文开头：<think>……</think>（MiniMax、本地跑的 R1、不少中转）。挑出来算思考，不混在话里
    private var head: String? = ""      // 开头还没看清是不是这种；看清了是 nil
    private var musing = false, fresh = false, tail = "", whole = "", tagged = false
    private var spare: [News] = []      // 一小截里又有思考又有话：先交一样，剩下的在这儿

    /// 正文来了一小截：分成想的和说的
    private mutating func sift(_ s: String) -> [News] {
        whole += s
        return part(s)
    }
    private mutating func part(_ s: String) -> [News] {
        let tags = ["<think>", "<thinking>"]
        if let h = head {
            let all = h + s, t = String(all.drop { $0.isWhitespace })
            if let tag = tags.first(where: { t.hasPrefix($0) }) {
                (head, musing, tagged) = (nil, true, true)
                return part(String(t.dropFirst(tag.count)))
            }
            if t.isEmpty || tags.contains(where: { $0.hasPrefix(t) }) { head = all; return [] }
            head = nil
            return [.text(all)]
        }
        if musing {
            tail += s
            if let r = tail.range(of: "</think(ing)?>", options: .regularExpression) {
                let idea = String(tail[..<r.lowerBound]), rest = String(tail[r.upperBound...])
                (musing, fresh, tail) = (false, true, "")
                var got: [News] = idea.isEmpty ? [] : [.thought(idea)]
                got += part(rest)
                return got
            }
            let out = String(tail.dropLast(11))      // 收尾的标签可能断在两截里：最后几个字先扣着
            tail = String(tail.suffix(11))
            return out.isEmpty ? [] : [.thought(out)]
        }
        guard fresh else { return s.isEmpty ? [] : [.text(s)] }
        let t = String(s.drop { $0.isWhitespace })      // 想完以后空的那几行不要
        guard !t.isEmpty else { return [] }
        fresh = false
        return [.text(t)]
    }
    /// Claude 一开头就报读进去多少：先记下，断在半路也算得清（只报一次）
    private var told = false
    mutating func bill() -> Usage? {
        guard style == .claude, !told, !usage.isEmpty else { return nil }
        told = true
        return usage
    }
    /// 还没交出去的
    mutating func more() -> News? {
        guard !spare.isEmpty else { return nil }
        let n = spare.removeFirst()
        if case .text(let s) = n { text += s }
        return n
    }
    /// 流完了：扣着没交的都交出来
    mutating func flush() {
        if musing, !tail.isEmpty { spare.append(.thought(tail)) }
        if let h = head, h.contains(where: { !$0.isWhitespace }) { spare.append(.text(h)) }
        (head, tail) = (nil, "")
    }
    /// 去掉开头想的那一段（以前回合的不再发回去）
    static func bare(_ s: String) -> String { s.replacingOccurrences(of: "^\\s*<think(ing)?>[\\s\\S]*?(</think(ing)?>|$)\\s*", with: "", options: .regularExpression) }

    /// 那边说过「说完了」没有
    var ended: Bool { why != nil }

    init(_ style: Provider.Style, newer: Bool = false) { (self.style, self.newer) = (style, newer) }

    private var heard = false, loose = ""      // 收到过一截没有；不是一截一截来的那些
    private(set) var closed = false      // 那边交代完了：后面不会再有

    /// MiniMax 这种：回的是 200，成没成写在 base_resp 里
    private static func base(_ d: [String: Any]) -> Trouble? {
        guard let b = d["base_resp"] as? [String: Any], let n = b["status_code"] as? Int, n != 0, n != 200, (d["choices"] as? [Any] ?? []).isEmpty else { return nil }
        switch n {
        case 1004, 2049: return .key
        case 1008: return .money
        case 1002, 1039: return .busy
        default: return Trouble(stream: ["message": b["status_msg"] as? String ?? ""])
        }
    }

    /// 整句就是一段调用工具的写法：有的模型不会真的调用，把它当话说了出来
    static func fumbled(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let end = t.last, ">]}".contains(end) else { return false }      // 后面还有讲解的，是在举例子
        return ["<tool_call", "<|tool_call", "<｜tool", "<function_calls>", "<function=", "<invoke ", "[TOOL_CALLS]", "<|python_tag|>"].contains { t.hasPrefix($0) }
    }

    /// 喂一行，有新的就吐出来
    mutating func take(_ line: String) throws -> News? {
        guard line.hasPrefix("data:") else {
            if !heard, loose.utf8.count < 2_000_000, !["event:", "id:", "retry:", ":"].contains(where: line.hasPrefix) { loose += line + "\n" }
            return nil
        }
        heard = true
        if line.trimmingCharacters(in: .whitespaces).hasSuffix("[DONE]"), !newer { (why, closed) = (why ?? "done", true) }      // 新接口另有说完了的那一句
        guard let d = JSON.read(String(line.dropFirst(5))) else { return nil }
        if let e = d["error"] as? [String: Any] { throw Trouble(stream: e) }
        if let e = d["error"] as? String, !e.isEmpty { throw Trouble(stream: ["message": e]) }
        if let t = Reader.base(d) { throw t }
        let kind = d["type"] as? String ?? ""
        if kind == "message_stop" { (why, closed) = (why ?? "end_turn", true) }
        let news = style == .claude ? try claude(d) : kind == "error" || kind.hasPrefix("response.") ? try piece(kind, d) : openai(d)
        if case .text(let s) = news { text += s }
        return news
    }

    /// 一截都没来，整段回了一份（有的中转不认 stream），或者只回了一句报错：照样认，不当成空的
    mutating func lump() throws -> News? {
        guard !heard else { return nil }
        let body = loose.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasPrefix("<") { throw Trouble.address }      // 回的是一张网页
        guard let d = JSON.read(body) else {
            if !body.isEmpty, body.count < 500, !"{[".contains(body.first ?? "{") { throw Trouble(stream: ["message": body]) }      // 只有一句话：「余额不足」
            return nil
        }
        if let e = d["error"] as? [String: Any] { throw Trouble(stream: e) }
        if let t = Reader.base(d) { throw t }
        if newer { return nil }
        var news: News?
        if style == .openai, var choice = (d["choices"] as? [[String: Any]])?.first, let said = choice["message"] as? [String: Any] {
            choice["delta"] = said
            if !(choice["finish_reason"] is String) { choice["finish_reason"] = "stop" }
            var one = d
            one["choices"] = [choice]
            news = openai(one)
        } else if style == .claude, let all = d["content"] as? [[String: Any]] {
            if let u = d["usage"] as? [String: Any] { usage.claude(u) }
            (blocks, why) = (all, d["stop_reason"] as? String ?? "end_turn")
            for b in all { cite(b["citations"]) }
            for (i, b) in all.enumerated() { if let x = b["input"] as? [String: Any] { half[i] = JSON.write(x) } }
            let words = all.compactMap { $0["text"] as? String }.joined(separator: "\n\n")
            news = words.isEmpty ? nil : .text(words)
        } else if let why = d["error"] as? String ?? d["message"] as? String ?? d["msg"] as? String { throw Trouble(stream: ["message": why]) }
        if case .text(let s) = news { text += s }
        return news
    }

    private mutating func claude(_ d: [String: Any]) throws -> News? {
        if let u = (d["message"] as? [String: Any])?["usage"] as? [String: Any] { usage.claude(u) }      // message_start
        if let u = d["usage"] as? [String: Any] { usage.claude(u) }                                        // message_delta
        let i = d["index"] as? Int ?? 0, delta = d["delta"] as? [String: Any] ?? [:]
        if let r = delta["stop_reason"] as? String { why = r }
        if why == "refusal" { throw Trouble.other(String(localized: "AI 拒绝了此请求")) }
        if let b = d["content_block"] as? [String: Any] {
            if i == blocks.count { blocks.append(b) }
            switch b["type"] as? String {
            case "tool_use": return .doing(b["name"] as? String ?? "", 0)
            case "server_tool_use": return .doing("web_search", 0)      // 它自己在官方那边搜
            default: return nil
            }
        }
        guard blocks.indices.contains(i) else { return nil }
        if let c = delta["citation"] { cite([c]); return nil }
        for k in ["text", "thinking", "signature"] { if let s = delta[k] as? String { blocks[i][k] = (blocks[i][k] as? String ?? "") + s } }
        if let s = delta["partial_json"] as? String {
            half[i, default: ""] += s
            return .doing(blocks[i]["name"] as? String ?? "", half[i]?.utf8.count ?? 0)
        }
        if let s = delta["thinking"] as? String { return .thought(s) }
        return (delta["text"] as? String).map { .text($0) }
    }

    private mutating func openai(_ d: [String: Any]) -> News? {
        if let u = d["usage"] as? [String: Any] {      // 最后一块带着用量
            usage.openai(u)
            if let s = (u["x_tools"] as? [String: Any])?["search"] as? [String: Any], ((s["count"] as? Int) ?? 0) > 0 { searched = true }      // 千问说它这次联网搜了
        }
        if d["web_search"] != nil { searched = true }      // 智谱把搜到的网页带在回复里
        for k in ["web_search", "search_results", "citations"] { cite(d[k]) }
        guard let choice = (d["choices"] as? [[String: Any]])?.first else { return nil }
        if let r = choice["finish_reason"] as? String { why = r }
        guard let delta = choice["delta"] as? [String: Any] else { return nil }
        if (delta["annotations"] as? [Any])?.isEmpty == false { searched = true }      // OpenRouter、OpenAI 搜过会标出处
        cite(delta["annotations"])
        let idea = delta["reasoning_content"] as? String ?? ""
        thought += idea
        var doing: News?
        for c in delta["tool_calls"] as? [[String: Any]] ?? [] {
            let id = c["id"] as? String ?? "", n = c["index"] as? Int ?? slot
            slot = n
            // 有的服务商每个都说自己是第一个，换了编号就当新的一个
            // 编号、第几个都没写，前一个又已经是完整的：也是新的一个，不接在前一个后面
            func another(_ i: Int) -> Bool {
                let f = c["function"] as? [String: Any], old = calls[i]["function"] as? [String: Any], had = old?["arguments"], name = f?["name"] as? String ?? ""
                guard c["index"] == nil, !name.isEmpty else { return false }
                if had as? String == "{}", name == old?["name"] as? String { return false }      // 先占个位、接着才给参数的：还是这一个
                return had is [String: Any] || JSON.read(had as? String ?? "") != nil
            }
            guard let i = at[n], id.isEmpty ? !another(i) : id == calls[i]["id"] as? String else {
                at[n] = calls.count
                calls.append(c.filter { $0.key != "index" })
                doing = .doing((c["function"] as? [String: Any])?["name"] as? String ?? "", 0)
                continue
            }
            var f = calls[i]["function"] as? [String: Any] ?? [:]
            let more = (c["function"] as? [String: Any])?["arguments"] as? String ?? "", had = f["arguments"] as? String ?? ""
            f["arguments"] = had == "{}" && !more.isEmpty ? more : had + more      // 先占了个空的，真的来了就换掉
            calls[i]["function"] = f
            doing = .doing(f["name"] as? String ?? "", (f["arguments"] as? String ?? "").utf8.count)
        }
        let aloud = idea.isEmpty ? delta["reasoning"] as? String ?? "" : idea
        var all: [News] = aloud.isEmpty ? [] : [.thought(aloud)]      // 一小截里又有想的、又有说的、又在动手：一样都不丢
        if let s = delta["content"] as? String, !s.isEmpty { all += sift(s) }
        if let doing { all.append(doing) }
        spare += all.dropFirst()
        return all.first
    }

    /// OpenAI 新接口：每一截都写着是哪种、第几条
    private mutating func piece(_ kind: String, _ d: [String: Any]) throws -> News? {
        newer = true
        let n = d["output_index"] as? Int ?? 0, item = d["item"] as? [String: Any], reply = d["response"] as? [String: Any], bit = d["delta"] as? String ?? ""
        switch kind {
        case "error": throw Trouble(stream: d)
        case "response.failed": throw Trouble(stream: reply?["error"] as? [String: Any] ?? [:])
        case "response.output_item.added":
            items[n] = item
            switch item?["type"] as? String {
            case "function_call": return .doing(item?["name"] as? String ?? "", 0)
            case "web_search_call":
                searched = true
                return .doing("web_search", 0)
            default: return nil
            }
        case "response.output_item.done":
            if let item { items[n] = item; cite(item: item) }
            return nil
        case "response.output_text.annotation.added":
            if let a = d["annotation"] { cite([a]) }
            return nil
        case "response.function_call_arguments.delta":
            half[n, default: ""] += bit
            return .doing(items[n]?["name"] as? String ?? "", half[n]?.utf8.count ?? 0)
        case "response.output_text.delta", "response.refusal.delta":
            if bit.isEmpty { return nil }
            let gap = !text.isEmpty && spoke != n      // 动手前先说一句、后来再正式答：分开两段
            spoke = n
            return .text(gap ? "\n\n" + bit : bit)
        case "response.reasoning_summary_text.delta", "response.reasoning_text.delta":
            if bit.isEmpty { return nil }
            mused = true
            return .thought(bit)
        case "response.reasoning_summary_part.added": return mused ? .thought("\n\n") : nil      // 想的一小节一小节来
        case "response.completed", "response.incomplete":
            if let u = reply?["usage"] as? [String: Any] { usage.modern(u) }
            for (i, x) in (reply?["output"] as? [[String: Any]] ?? []).enumerated() where items[i] == nil || x["type"] as? String == "message" && (items[i]?["content"] as? [Any] ?? []).isEmpty { items[i] = x; cite(item: x) }      // 先占了位、一直没给内容的也补上
            closed = true
            why = kind == "response.completed" ? "done" : (reply?["incomplete_details"] as? [String: Any])?["reason"] as? String ?? "length"
            if text.isEmpty {      // 有的中转不一截一截给，说完了才把整段放在这里
                let all = items.keys.sorted().flatMap { items[$0]?["content"] as? [[String: Any]] ?? [] }.compactMap { $0["type"] as? String == "output_text" ? $0["text"] as? String : nil }.joined(separator: "\n\n")
                if !all.isEmpty { return .text(all) }
            }
            return nil
        default: return nil
        }
    }

    private func pieces() throws -> Said {
        var acts: [Act] = [], out: [[String: Any]] = []
        if why == nil { throw Trouble.other(String(localized: "回复中断")) }      // 新接口说完了一定会说一声：没说就是断在半截
        for n in items.keys.sorted() {
            var x = items[n] ?? [:]
            if x["type"] as? String == "function_call" {
                if why != "done" { throw Reader.short(why) }      // 参数写到一半就断了，不能照着做
                var got = x["arguments"] as? String ?? ""
                if got.isEmpty { got = half[n] ?? "" }
                got = got.isEmpty ? "{}" : JSON.args(got)
                x["arguments"] = JSON.read(got) == nil ? "{}" : got      // 没写对的不还回去
                let id = x["call_id"] as? String ?? "call_\(n)"
                x["call_id"] = id
                acts.append(Act(id: id, name: x["name"] as? String ?? "", input: got))
            }
            out.append(x)
        }
        if why == "content_filter", text.isEmpty, acts.isEmpty { throw Trouble.other(String(localized: "AI 拒绝了此请求")) }
        return Said(text: text, acts: acts, raw: JSON.write(["role": "assistant", "output": out]), usage: usage, searched: searched, cut: Reader.over.contains(why), sources: cited)
    }

    /// 动手动到一半停了：写得太长被那边截住的，直说（原样再来一次还是会截住）
    private static func short(_ why: String?) -> Trouble {
        over.contains(why) ? long : .other(String(localized: "回复中断"))
    }
    private static let over: Set<String?> = ["length", "max_tokens", "max_output_tokens"]
    static var long: Trouble { .other(String(localized: "内容过长，超出了此模型单次回复的长度上限")) }

    func end() throws -> Said {
        if newer { return try pieces() }
        if why == "model_context_window_exceeded" { throw Trouble.other("prompt is too long (model_context_window_exceeded)") }      // 装满了：当成装不下，压一次重来
        if ["content_filter", "sensitive"].contains(why), text.isEmpty || !calls.isEmpty { throw Trouble.other(String(localized: "AI 拒绝了此请求")) }
        if why == nil || Reader.over.contains(why), !calls.isEmpty || blocks.contains(where: { $0["type"] as? String == "tool_use" }) { throw Reader.short(why) }
        var acts: [Act] = []
        if style == .claude {
            var all = blocks
            for i in all.indices where all[i]["type"] as? String == "tool_use" {
                let got = half[i].flatMap { $0.isEmpty ? nil : JSON.args($0) } ?? "{}"
                all[i]["input"] = JSON.read(got) ?? [:]
                acts.append(Act(id: all[i]["id"] as? String ?? "", name: all[i]["name"] as? String ?? "", input: got))
            }
            // 官方那边自己搜的那一下：搜了什么也要原样还回去（不用我们动手）
            for i in all.indices where all[i]["type"] as? String == "server_tool_use" {
                if let got = half[i], let d = JSON.read(got) { all[i]["input"] = d }
            }
            all.removeAll { $0.isEmpty || ($0["type"] as? String == "text" && ($0["text"] as? String ?? "").isEmpty) }
            return Said(text: text, acts: acts, raw: JSON.write(["role": "assistant", "content": all]), usage: usage, searched: all.contains { $0["type"] as? String == "web_search_tool_result" }, paused: why == "pause_turn", cut: Reader.over.contains(why), sources: cited)
        }
        var all = calls, ids = Set<String>()
        for i in all.indices {
            var f = all[i]["function"] as? [String: Any] ?? [:]
            let raw = (f["arguments"] as? [String: Any]).map(JSON.write) ?? f["arguments"] as? String ?? ""      // 有的中转直接给一个对象，不是写成一段文字
            let got = raw.isEmpty ? "{}" : JSON.args(raw)
            f["arguments"] = JSON.read(got) == nil ? "{}" : got      // 没写对的不还回去
            if (all[i]["id"] as? String ?? "").isEmpty { all[i]["id"] = "call_\(i)" }
            if !ids.insert(all[i]["id"] as? String ?? "").inserted { all[i]["id"] = "call_\(i)_" + UUID().uuidString.prefix(8) }      // 几步用了同一个编号：分开，不然结果对不上
            all[i]["type"] = "function"
            all[i]["function"] = f
            acts.append(Act(id: all[i]["id"] as? String ?? "", name: f["name"] as? String ?? "", input: got))
        }
        var m: [String: Any] = ["role": "assistant", "content": tagged ? whole : text]      // 夹着想的那种：连着动手时要原样还回去
        if !thought.isEmpty { m["reasoning_content"] = thought }
        if !all.isEmpty { m["tool_calls"] = all }
        return Said(text: text, acts: acts, raw: JSON.write(m), usage: usage, searched: searched || !cited.isEmpty, cut: Reader.over.contains(why), sources: cited)
    }
}

nonisolated struct Client: Sendable {
    var base: String
    var style: Provider.Style
    var key: String
    var proxy = ""
    var effort = ""      // 思考强度：发给这一家的原样的值（low、high…）；空的是用它自己的默认
    var odd = false      // 这一回是嫌某一张图，不是整个看不了图：别记下来

    func models() async throws -> [String] { try await catalog().map(\.id) }

    /// 名单，连同每个模型装得下多少（Claude 给 max_input_tokens，有的中转给 context_length）
    func catalog() async throws -> [(id: String, window: Int?)] {
        struct List: Decodable { struct One: Decodable { var id: String; var created: Double?; var max_input_tokens: Int?; var context_length: Int? }; var data: [One] }
        let (session, request) = try open(style == .claude ? "models?limit=100" : "models", wait: 12)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request, delegate: Near())
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw hidden(Trouble(status: status, body: String(decoding: data, as: UTF8.self))) }
        guard let list = try? JSONDecoder().decode(List.self, from: data).data else { throw Trouble.address }
        return list.enumerated().sorted { ($0.element.created ?? 0, -$0.offset) > ($1.element.created ?? 0, -$1.offset) }.map { ($0.element.id, $0.element.max_input_tokens ?? $0.element.context_length) }      // 新的在前
    }

    func reply(_ turns: [Turn], model: String, system: String, off: Set<Part> = [], blocked: Set<String> = [], later: Set<String> = [], hands: Bool = true, blind: Bool = false) -> AsyncThrowingStream<News, any Error> {
        AsyncThrowingStream { out in
            let work = Task {
                do {
                    try await talk(blind ? await Client.letters(turns) : turns, model: model, system: system, off: off, blocked: blocked, later: later, hands: hands, blind: blind, search: hands && !off.contains(.make) && !blocked.contains("web_search"), out)
                    out.finish()
                } catch { out.finish(throwing: hidden(error)) }
            }
            out.onTermination = { _ in work.cancel() }
        }
    }

    /// 那边写的原因要摆给对方看、还会存下来：里面夹着密钥的遮掉，整页整页的只留开头
    func hidden(_ e: any Error) -> any Error {
        guard let t = e as? Trouble, case .other(let why) = t else { return e }
        let clean = key.count < 8 ? why : why.replacingOccurrences(of: key, with: "••••")
        return Trouble.other(clean.count > 600 ? String(clean.prefix(600)) + "…" : clean)
    }

    private static let read = OSAllocatedUnfairLock<[String: String]>(initialState: [:])
    /// 看不了图的：截的屏、翻到的那一页，换成手机认出的字（结果里原来写着「图就在这次结果里」，不说清楚它会当自己看过）
    private static func letters(_ turns: [Turn]) async -> [Turn] {
        var out = turns
        for i in out.indices where !out[i].pictures.isEmpty && out[i].sight.isEmpty {      // 以为它看得了、没等手机认就发了：现在认
            var got: [String] = []
            for (n, d) in out[i].pictures.enumerated() {
                let t = await Task.detached { Home.letters(d) }.value
                got.append(out[i].pictures.count > 1 ? "第\(n + 1)张：" + (t.isEmpty ? "（没看出什么）" : t) : t)
            }
            out[i].sight = got.joined(separator: "\n")
        }
        for i in out.indices where !out[i].shots.isEmpty {
            for j in out[i].acts.indices {
                guard let d = out[i].shots[out[i].acts[j].id], !out[i].acts[j].result.contains("手机替你") else { continue }
                let key = Move.sha(d)      // 这一回合后面几步还会带着它：认过的不再认
                let words: String
                if let had = read.withLock({ $0[key] }) { words = had } else {
                    words = await Task.detached { Home.letters(d) }.value
                    read.withLock { if $0.count > 20 { $0 = [:] }; $0[key] = words }
                }
                out[i].acts[j].result += "\n（你看不了图，这张没给你，别说看过。手机替你认出画面里的字：" + (words.isEmpty ? "没有认出字" : words) + "）"
            }
            out[i].shots = [:]
        }
        return out
    }

    /// 那边退回来了，看是嫌哪一样
    private enum Fix { case search, eyes(Bool), brief, stale, strict, calm, effort, hands, count, tool(String) }

    /// status 是空的：先回了 200、在流里才说不行。回 nil 是换什么都没用
    private func fix(_ why: String, _ status: Int?, turns: [Turn], tools: [String], model: String, search: Bool, hands: Bool, blind: Bool, count: Bool) -> Fix? {
        func at(_ all: Int...) -> Bool { status.map { all.contains($0) } ?? true }
        func has(_ all: String...) -> Bool { all.contains { why.localizedCaseInsensitiveContains($0) } }
        let new = modern(model)
        if hands, at(400, 422), let bad = Client.culprit(why, tools), !Client.noSearch(toolSpot(model, bad)) { return .tool(bad) }      // 只嫌其中一样工具：拿掉那一样（名字里可能带 search，排在最前面）
        if status != nil {
            if search, at(400, 403, 404, 422), has("web_search", "enable_search", "search") { return .search }      // 这个账号、这个模型不让联网搜
        } else if search, has("web_search", "enable_search") { return .search }
        if !blind, at(400, 404, 415, 422), turns.contains(where: { !$0.pictures.isEmpty || !$0.shots.isEmpty }), Client.sightless(why) { return .eyes(Client.oddPicture(why)) }      // 看不了图（有的中转先回 200，在流里才说）
        guard at(400, 404, 422) else { return nil }
        if new, Client.briefless(why), !Client.noSearch(Client.briefSpot(base, model)) { return .brief }
        if new, Client.stale(why), turns.contains(where: { !$0.raw.isEmpty }) { return .stale }
        if hands, !new, style == .openai {
            // 带着工具时，每一句回复都要有「想过的」那一栏（DeepSeek、Kimi 的规矩，中转上的也是）
            if has("reasoning_content") {
                if !strict(model) { return .strict }
                if deep, !calm(model) { return .calm }
            }
            // GPT 新型号走老接口：想和用工具只能选一样。留住工具
            if !calm(model), has("/v1/responses") || has("reasoning_effort") && has("function tools") { return .calm }
        }
        if !effort.isEmpty, status != 404, Client.effortless(why) { return .effort }      // 不认思考强度（要排在下面那条前面，不然会被当成「不会用工具」）
        if hands, new ? has("tool") && has("not support", "unsupported") : Client.clumsy(why) { return .hands }
        if status != nil, count, at(400, 422), why.contains("stream_options") { return .count }      // 有的服务商不认「顺便报用量」
        return nil
    }

    private func talk(_ turns: [Turn], model: String, system: String, off: Set<Part>, blocked: Set<String> = [], later: Set<String> = [], hands: Bool, count: Bool = true, blind: Bool = false, search searching: Bool = false, tries: Int = 0, _ out: AsyncThrowingStream<News, any Error>.Continuation) async throws {
        let new = modern(model)
        var (session, request) = try open(style == .claude ? "messages" : new ? "responses" : "chat/completions", wait: 300)
        defer { session.finishTasksAndInvalidate() }
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if backup(model) { request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta") }
        var asked = body(turns, model: model, system: system, off: off, blocked: blocked, later: later, hands: hands, blind: blind)
        let spot = base + "|" + model, search = searching && !Client.noSearch(spot)      // 这家这个模型说过不让搜：这次打开 app 里不再试
        if search { asked = Client.withSearch(asked, style: style, base: base, model: model) }      // 能自己联网搜的那几家：打开
        if style == .openai, count, !new { asked["stream_options"] = ["include_usage": true] }      // 让它最后报一下用了多少
        request.httpBody = Data(JSON.write(asked).utf8)

        func again(_ by: Client? = nil, turns other: [Turn]? = nil, hands h: Bool? = nil, count c: Bool? = nil, blind b: Bool? = nil, search s: Bool? = nil, tries n: Int = 0) async throws {
            try await (by ?? self).talk(other ?? turns, model: model, system: system, off: off, blocked: blocked, later: later, hands: h ?? hands, count: c ?? count, blind: b ?? blind, search: s ?? search, tries: n, out)
        }
        /// 去掉它嫌的那一样，再发一次。试出来的都记住：后面几步、下一句不用再撞一回
        func mend(_ f: Fix) async throws {
            switch f {
            case .search:
                Client.refuse(spot)
                try await again(search: false)
            case .eyes(let only):      // 图换成手机认出的字
                var c = self
                c.odd = only
                try await again(c, turns: await Client.letters(turns), blind: true)
            case .brief:
                Client.refuse(Client.briefSpot(base, model))
                try await again()
            case .stale: try await again(turns: turns.map { t in var x = t; x.raw = ""; return x })
            case .strict:
                Client.refuse(strictSpot(model))
                try await again()
            case .calm:
                Client.refuse(calmSpot(model))
                try await again()
            case .effort:
                Client.refuse(Client.effortSpot(base, model, effort))      // 菜单里那一栏也收起
                var plain = self
                plain.effort = ""
                try await again(plain)
            case .tool(let name):
                Client.refuse(toolSpot(model, name))
                try await again()
            case .hands: try await again(hands: false, search: false)
            case .count: try await again(count: false)
            }
        }

        let names = (asked["tools"] as? [[String: Any]] ?? []).map { $0["name"] as? String ?? ($0["function"] as? [String: Any])?["name"] as? String ?? "" }
        let bytes: URLSession.AsyncBytes, response: URLResponse
        do { (bytes, response) = try await session.bytes(for: request, delegate: Near()) }
        catch let e as URLError where e.code == .networkConnectionLost && tries < 2 {      // 换了网（Wi-Fi 到流量）：什么都还没收到，自己再发一次
            try await Task.sleep(for: .seconds(Client.pause(tries, nil)))
            return try await again(tries: tries + 1)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status != 200 {
            var text = ""
            for try await line in bytes.lines { text += line }
            if let f = fix(text, status, turns: turns, tools: names, model: model, search: search, hands: hands, blind: blind, count: count) { return try await mend(f) }
            let bad = Trouble(status: status, body: text)
            if bad == .busy, tries < 2 {      // 那边一时忙不过来：自己等一下再试两次，不用人来点
                try await Task.sleep(for: .seconds(Client.pause(tries, (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "retry-after"))))
                return try await again(tries: tries + 1)
            }
            throw bad
        }
        var reader = Reader(style, newer: new)
        // 千问开着搜索就当它搜过（它不一定说）：之后动东西先问
        if search, Client.native(style: style, base: base, model: model) == .qwen { reader.surelySearched() }
        var began = false, stirred = false      // 说出字了没有；有没有任何动静（想了一段、在那边搜过，重来就会重复）
        do {
            for try await line in bytes.lines {
                let first = try reader.take(line)
                if let u = reader.bill() { out.yield(.used(u)) }
                if let n = first {
                    stirred = true
                    if case .text(let s) = n, !s.isEmpty { began = true }
                    out.yield(n)
                    while let m = reader.more() { if case .text = m { began = true }; out.yield(m) }
                }
                if reader.closed { bytes.task.cancel(); break }      // 说完了就收：有的中转说完了还一直挂着
            }
            if !stirred, let n = try reader.lump() {
                (stirred, began) = (true, true)
                out.yield(n)
            }
            reader.flush()
            while let m = reader.more() { if case .text = m { began = true }; out.yield(m) }
        } catch Trouble.busy where !stirred && tries < 2 {      // 先回了 200，流里才说忙不过来
            try await Task.sleep(for: .seconds(Client.pause(tries, nil)))
            return try await again(tries: tries + 1)
        } catch let e as URLError where e.code == .networkConnectionLost && !stirred && tries < 2 {      // 接通了，一个字还没来就换了网
            try await Task.sleep(for: .seconds(Client.pause(tries, nil)))
            return try await again(tries: tries + 1)
        } catch let e as URLError where stirred && (e.code == .networkConnectionLost || e.code == .timedOut) {      // 回到一半断的（多半是锁屏、切走久了）：不说成「当前网络无法连接此服务」
            throw Trouble.other(String(localized: "回复中断"))
        } catch Trouble.other(let why) where !stirred {      // 有的中转先回 200、在流里才说不认（已经想出来一段的不重来，会重复）
            guard let f = fix(why, nil, turns: turns, tools: names, model: model, search: search, hands: hands, blind: blind, count: count) else { throw Trouble.other(why) }
            return try await mend(f)
        }
        var said = try reader.end()
        // 断在半截（中转把断掉的流当说完了收尾）：只有这家以前好好说过「说完了」的才这么算，有的中转从来不说
        if reader.ended { Client.noteEnds(spot) } else if began, Client.ends(spot) { throw Trouble.other(String(localized: "回复中断")) }
        (said.blind, said.unseen) = (blind && !odd, blind)
        out.yield(.end(said))
    }

    /// 再试以前等几秒：那边说了等多久就照它的（最多八秒）
    static func pause(_ tries: Int, _ said: String?) -> Double { min(max(said.flatMap(Double.init) ?? (tries == 0 ? 1.5 : 4), 0.5), 8) }

    static func ends(_ spot: String) -> Bool { (UserDefaults.standard.stringArray(forKey: "stream.ends") ?? []).contains(spot) }
    static func noteEnds(_ spot: String) {
        let all = UserDefaults.standard.stringArray(forKey: "stream.ends") ?? []
        if !all.contains(spot) { UserDefaults.standard.set(Array((all + [spot]).suffix(100)), forKey: "stream.ends") }
    }

    nonisolated(unsafe) private static var refused: Set<String> = []
    private static let refusedLock = NSLock()
    static func noSearch(_ spot: String) -> Bool { refusedLock.withLock { refused.contains(spot) } }
    static func refuse(_ spot: String) { refusedLock.withLock { _ = refused.insert(spot) } }
    /// 思考强度：哪个地址的哪个模型试过不认
    static func effortSpot(_ base: String, _ model: String, _ level: String) -> String { "effort|" + base + "|" + model + "|" + level }
    static func refusedEffort(_ base: String, _ model: String, _ level: String) -> Bool { noSearch(effortSpot(base, model, level)) }
    /// 这句报错说的是不认思考强度
    static func effortless(_ why: String) -> Bool { ["reasoning_effort", "effort", "output_config"].contains { why.localizedCaseInsensitiveContains($0) } }
    /// Claude 新一代：会把想的写出来，也认思考强度
    static func aloud(_ base: String, _ model: String) -> Bool { base.hasPrefix("https://api.anthropic.com") && model.firstMatch(of: /^claude-(opus|sonnet|haiku|fable)-5/) != nil }

    /// 哪几家自己能联网搜
    enum Native: Equatable { case claude, qwen, glm, kimi, openai }      // openai：新接口里的 web_search，或者专门搜网页的那种型号
    static func native(style: Provider.Style, base: String, model: String) -> Native? {
        let host = URL(string: base)?.host()?.lowercased() ?? ""
        if style == .claude { return host == "api.anthropic.com" ? .claude : nil }
        if host.hasSuffix(".aliyuncs.com"), host.contains("dashscope") || host.contains("maas") { return .qwen }
        if host == "open.bigmodel.cn" { return .glm }
        // Kimi 的老式内置搜索只认 K2 及以前的；新模型照常用 app 里的搜索
        if host == "api.moonshot.cn" || host == "api.moonshot.ai", !model.lowercased().contains("k3") { return .kimi }
        // OpenRouter 的搜索插件每句都会搜（话会发给第三方搜索）：不开，用 app 里的
        if host == "api.openai.com" { return .openai }
        return nil
    }

    /// 能自己联网搜的几家打开搜索（在它们那边搜，搜完接着答）；这时就不再给它 app 里的 web_search，免得重名
    static func withSearch(_ asked: [String: Any], style: Provider.Style, base: String, model: String) -> [String: Any] {
        guard let n = native(style: style, base: base, model: model) else { return asked }
        var a = asked
        var tools = (a["tools"] as? [[String: Any]] ?? []).filter { t in
            (t["name"] as? String ?? (t["function"] as? [String: Any])?["name"] as? String) != "web_search"
        }
        switch n {
        case .claude:
            let fresh = model.firstMatch(of: /^claude-(opus-(5|4-[678])|sonnet-(5|4-6)|fable|mythos)/) != nil
            tools.append(["type": fresh ? "web_search_20260209" : "web_search_20250305", "name": "web_search", "max_uses": 5])
        case .qwen: a["enable_search"] = true
        case .glm: tools.append(["type": "web_search", "web_search": ["enable": true, "search_engine": "search_std", "search_result": true]])
        case .kimi: tools.append(["type": "builtin_function", "function": ["name": "$web_search"]])
        case .openai: if modern(style: style, base: base, model: model) { tools.append(["type": "web_search"]) } else { a["web_search_options"] = [String: Any]() }
        }
        if tools.isEmpty { a["tools"] = nil } else { a["tools"] = tools }
        return a
    }

    /// 看不了图的各种说法
    nonisolated static func sightless(_ why: String) -> Bool {
        let w = why.lowercased()
        return ["image_url", "image input", "image content", "images are not", "does not support image", "not support image", "vision", "multimodal", "multi-modal", "unknown variant `image", "不支持图片", "不支持图像", "不支持多模态"].contains { w.contains($0) }
    }

    /// 嫌的是这一张（太大、格式不认、坏了），不是这个模型看不了图：这回换成字，别记下来，下回的图照样发
    nonisolated static func oddPicture(_ why: String) -> Bool {
        let w = why.lowercased()
        if ["not support image", "not support vision", "images are not", "unknown variant", "multimodal", "multi-modal", "expected `text`", "不支持图片", "不支持图像"].contains(where: w.contains) { return false }
        return ["too large", "too big", "exceed", "maximum", "dimension", "pixels", "resolution", "image format", "decode", "corrupt", "process image", "download", "base64", "太大", "过大", "超过", "尺寸", "图片格式", "损坏"].contains(where: w.contains)
    }

    /// 对方这一句发过去的样子：记忆、时间、图、字
    func mineContent(_ t: Turn, blind: Bool) -> Any {
        var words = t.text
        if !t.pictures.isEmpty, blind {
            words = "〔对方发了 \(t.pictures.count) 张图，你这个模型看不了图。\(t.sight.hasPrefix("（") && t.sight.contains("帮忙看的）") ? "" : "手机自己看了一眼：")\(t.sight.isEmpty ? "（没看出什么）" : t.sight)〕" + (words.isEmpty ? "" : "\n" + words)
        }
        let images = blind ? [] : t.pictures.map { $0.base64EncodedString() }
        if style == .claude {
            var blocks: [[String: Any]] = t.memo.isEmpty ? [] : [["type": "text", "text": t.memo]]
            blocks += images.map { ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": $0]] as [String: Any] }
            blocks.append(["type": "text", "text": words.isEmpty ? (images.isEmpty ? "…" : "（图）") : words])
            return blocks.count == 1 ? (words.isEmpty ? "…" : words) as Any : blocks as Any
        }
        let text = t.memo.isEmpty ? words : t.memo + "\n\n" + words
        guard !images.isEmpty else { return text }
        return ([["type": "text", "text": text.isEmpty ? "（图）" : text]] as [[String: Any]]) + images.map { ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + $0]] as [String: Any] }
    }

    /// 嫌的是哪一样工具（多半是外接的，参数说明写得不合它的规矩）：OpenAI 写名字，Claude 写第几个
    static func culprit(_ why: String, _ tools: [String]) -> String? {
        let ours = ["", "web_search", "$web_search", "load_tools"]      // 这几样不归这儿拿
        if let m = why.firstMatch(of: /function '([^']+)'/), tools.contains(String(m.1)), !ours.contains(String(m.1)) { return String(m.1) }
        if let m = why.firstMatch(of: /function_declarations\[([0-9]+)/), let n = Int(m.1), tools.indices.contains(n) { return ours.contains(tools[n]) ? nil : tools[n] }      // Gemini 的写法：前面还有个 tools[0]，不算
        if let m = why.firstMatch(of: /tools[.\[]([0-9]+)/), let n = Int(m.1), tools.indices.contains(n), !ours.contains(tools[n]) { return tools[n] }
        return nil
    }

    /// 有的模型不会动手，就只聊天
    private static func clumsy(_ why: String) -> Bool { ["tool", "function", "reasoning"].contains { why.localizedCaseInsensitiveContains($0) } }

    /// later：这一轮先不带完整说明的本事，只在 load_tools 的目录里留一行
    func body(_ turns: [Turn], model: String, system: String, off: Set<Part> = [], blocked: Set<String> = [], later: Set<String> = [], hands: Bool = true, blind: Bool = false) -> [String: Any] {
        let usable = Tool.all.filter { ($0.part.map { !off.contains($0) } ?? true) && !blocked.contains($0.name) && !Client.noSearch(toolSpot(model, $0.name)) }
        let waiting = usable.filter { later.contains($0.name) }
        let tools = usable.filter { !later.contains($0.name) } + (waiting.isEmpty ? [] : [Tool.loader(waiting)])
        if modern(model) { return modernBody(turns, model: model, system: system, tools: tools, hands: hands, blind: blind) }
        // 带着工具、又开着思考的 DeepSeek、Kimi：每一句回复都要有「想过的」那一栏，少一个它就报错
        let rest = hands && calm(model) || deep && effort == "none", back = hands && !rest && strict(model)
        var all: [String: Any] = ["model": model, "stream": true]
        var said: [[String: Any]] = style == .openai ? [["role": "system", "content": system]] : []
        let last = turns.lastIndex(where: \.mine) ?? 0
        let near = turns[..<last].lastIndex(where: \.mine) ?? 0
        for (i, t) in turns.enumerated() {
            let acts = !hands ? [] : (i < near) ? t.acts.map(\.slim) : t.acts
            if t.mine, !t.memo.isEmpty || !t.pictures.isEmpty {
                said.append(["role": "user", "content": mineContent(t, blind: blind)])
                continue
            }
            if t.mine || acts.isEmpty && t.raw.isEmpty {
                if !t.text.isEmpty { said.append(["role": t.mine ? "user" : "assistant", "content": t.text]) }
                continue
            }
            // 原样还回去；Claude 想过的东西只在这一轮里有用，以前的不带
            var raw = hands && (style == .openai || i > last) ? JSON.read(t.raw) : nil
            // 它想过的那一大段（DeepSeek 这类会把整份代码在思考里打一遍草稿）：只在这一回合里连着动手时要原样还回去，
            // 对方说了下一句以后就不再带。不然以后每一句都把那一大段重发一遍，白花钱，里头还可能有后来忘掉的事
            if i < last {
                raw?["reasoning_content"] = nil; raw?["reasoning"] = nil
                if let c = raw?["content"] as? String, c.contains("<think") { raw?["content"] = Reader.bare(c) }
            }
            if i < near, acts != t.acts, var calls = raw?["tool_calls"] as? [[String: Any]], calls.count == acts.count {
                for j in calls.indices where acts[j].input != t.acts[j].input {
                    var f = calls[j]["function"] as? [String: Any] ?? [:]
                    f["arguments"] = acts[j].input
                    calls[j]["function"] = f
                }
                raw?["tool_calls"] = calls
            }
            let ids = acts.indices.map { raw == nil ? "a\(i)_\($0)" : acts[$0].id }
            switch style {
            case .claude:
                var blocks: [[String: Any]] = t.text.isEmpty ? [] : [["type": "text", "text": t.text]]
                for (id, a) in zip(ids, acts) { blocks.append(["type": "tool_use", "id": id, "name": a.name, "input": JSON.read(a.input) ?? [:]]) }
                if raw != nil || !blocks.isEmpty { said.append(raw ?? ["role": "assistant", "content": blocks]) }
                if !acts.isEmpty {
                    said.append(["role": "user", "content": zip(ids, acts).map { id, a -> [String: Any] in
                        guard !blind, let d = t.shots[a.id] else { return ["type": "tool_result", "tool_use_id": id, "content": a.result] }
                        return ["type": "tool_result", "tool_use_id": id, "content": [["type": "text", "text": a.result], ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": d.base64EncodedString()]]] as [[String: Any]]]
                    }])
                }
            case .openai:
                var m: [String: Any] = ["role": "assistant", "content": t.text]
                if !acts.isEmpty {
                    var calls = zip(ids, acts).map { ["id": $0, "type": "function", "function": ["name": $1.name, "arguments": JSON.read($1.input) == nil ? "{}" : $1.input]] as [String: Any] }
                    // Gemini：这一回合里动手的那步要带着它给的签名，原样丢了的，照它文档说的写这一句（不写就整个退回来）
                    if i > last, base.contains("googleapis.com") { calls[0]["extra_content"] = ["google": ["thought_signature": "skip_thought_signature_validator"]] }
                    m["tool_calls"] = calls
                }
                if raw != nil || !acts.isEmpty || !t.text.isEmpty { said.append(raw ?? m) }
                for (id, a) in zip(ids, acts) { said.append(["role": "tool", "tool_call_id": id, "content": a.result]) }
                let seen = blind ? [] : acts.compactMap { t.shots[$0.id] }      // 截的屏：工具结果里放不了图，跟一句「这是截图」
                if !seen.isEmpty { said.append(["role": "user", "content": ([["type": "text", "text": "（刚才截的屏）"]] as [[String: Any]]) + seen.map { ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + $0.base64EncodedString()]] as [String: Any] }]) }
            }
        }
        if back {
            for i in said.indices where said[i]["role"] as? String == "assistant" && (said[i]["reasoning_content"] as? String ?? "").isEmpty { said[i]["reasoning_content"] = " " }      // 不带的也得占个位：它们至少要一个空格
        }
        if style == .openai {
            if deep, rest || model.contains("chat") { all["max_tokens"] = 64_000 }      // 不思考时它默认只写 8 千：做个大点的小应用写到一半就断
            if rest, deep { all["thinking"] = ["type": "disabled"] }      // DeepSeek 关掉思考是这么写的
            else if rest { all["reasoning_effort"] = "none" }
            else if !effort.isEmpty, !Client.refusedEffort(base, model, effort) { all["reasoning_effort"] = effort }
        }
        all["messages"] = said
        switch style {
        case .claude:
            // 开头那段单独设一个断点：后面聊天怎么变，它都命中
            all["system"] = [["type": "text", "text": system, "cache_control": base.hasPrefix("https://api.anthropic.com") ? ["type": "ephemeral", "ttl": "1h"] : ["type": "ephemeral"]] as [String: Any]]
            all["max_tokens"] = aloud(model) ? 64000 : 32000
            if aloud(model) { all["thinking"] = ["type": "adaptive", "display": "summarized"] }
            if aloud(model), !effort.isEmpty, !Client.refusedEffort(base, model, effort) { all["output_config"] = ["effort": effort] }      // 想多深、做多细      // 不专门要，它不把想的写出来
            all["cache_control"] = base.hasPrefix("https://api.anthropic.com") ? ["type": "ephemeral", "ttl": "1h"] : ["type": "ephemeral"]      // 官方的存一小时（隔一会儿再聊还命中）；中转不一定认 ttl
            if hands { all["tools"] = tools.map { (["name": $0.name, "description": $0.about, "input_schema": $0.schema] as [String: Any]).merging(aloud(model) ? ["eager_input_streaming": true] : [:]) { $1 } } }
            if backup(model) { all["fallbacks"] = "default" }
        case .openai:
            if hands { all["tools"] = tools.map { ["type": "function", "function": ["name": $0.name, "description": $0.about, "parameters": $0.schema] as [String: Any]] as [String: Any] } }
        }
        return all
    }

    /// 接的是 DeepSeek 官方
    private var deep: Bool { URL(string: base)?.host()?.lowercased() == "api.deepseek.com" }
    /// 带着工具时，每一句回复都要有「想过的」那一栏：DeepSeek、Kimi 官方写明了的；别处的试出来一次就记住
    func strict(_ model: String) -> Bool {
        guard style == .openai else { return false }
        return deep || ["api.moonshot.cn", "api.moonshot.ai"].contains(URL(string: base)?.host()?.lowercased() ?? "") || Client.noSearch(strictSpot(model))
    }
    private func strictSpot(_ model: String) -> String { "strict|" + base + "|" + model }
    /// 想和用工具只能选一样的：不让它想，留住工具
    private func calm(_ model: String) -> Bool { Client.noSearch(calmSpot(model)) }
    /// 它不收哪一样工具：只在这一家这个型号上拿掉
    private func toolSpot(_ model: String, _ name: String) -> String { "tool|\(base)|\(model)|\(name)" }
    private func calmSpot(_ model: String) -> String { "calm|" + base + "|" + model }

    /// 官方的新模型不肯接一句话时，能让服务器换个模型接着答
    private func backup(_ model: String) -> Bool {
        base.hasPrefix("https://api.anthropic.com") && ["claude-opus-5", "claude-sonnet-5-5", "claude-sonnet-5-6", "claude-fable-5-1", "claude-fable-5-2"].contains { model.hasPrefix($0) }
    }

    /// 官方的新模型能把想的写出来
    private func aloud(_ model: String) -> Bool { Client.aloud(base, model) }

    /// 跳转只跟到同一台服务器：聊天内容和密钥不能被带去没同意过的地方
    nonisolated final class Near: NSObject, URLSessionTaskDelegate, Sendable {
        static func ok(_ from: URL?, _ to: URL?) -> Bool {
            guard let a = from, let b = to, let h = a.host()?.lowercased(), h == b.host()?.lowercased() else { return false }
            return a.scheme == b.scheme && a.port == b.port || a.scheme == "http" && b.scheme == "https" && [nil, 80].contains(a.port) && [nil, 443].contains(b.port)      // 换了端口就可能是另一个服务
        }
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(Near.ok(task.originalRequest?.url, request.url) ? request : nil)
        }
    }

    func open(_ path: String, wait: TimeInterval) throws -> (URLSession, URLRequest) {
        guard let url = URL(string: base + "/" + path), url.host() != nil else { throw Trouble.address }
        var request = URLRequest(url: url, timeoutInterval: wait)
        if style == .claude {
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        } else {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        let config = URLSessionConfiguration.ephemeral
        if !proxy.isEmpty {
            guard let p = Client.road(proxy) else { throw Trouble.address }
            config.proxyConfigurations = [p]
        }
        return (URLSession(configuration: config), request)
    }

    /// 人贴进来的地址什么样都有，补成能用的
    static func tidy(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty, !t.contains("://") { t = "https://" + t }
        while t.hasSuffix("/") { t.removeLast() }
        for tail in ["/chat/completions", "/messages", "/models", "/responses"] where t.hasSuffix(tail) { t.removeLast(tail.count) }
        if let u = URL(string: t), u.host() != nil, u.path().isEmpty { t += "/v1" }
        return t
    }

    /// socks5://主机:端口 或 http://名字:密码@主机:端口，不写开头当 socks5
    static func road(_ s: String) -> ProxyConfiguration? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URLComponents(string: t.contains("://") ? t : "socks5://" + t), let scheme = u.scheme, ["socks5", "socks", "http"].contains(scheme),
              let host = u.host, !host.isEmpty, let n = u.port, n > 0, let raw = UInt16(exactly: n), let port = NWEndpoint.Port(rawValue: raw),
              u.path.isEmpty || u.path == "/", u.query == nil, u.fragment == nil else { return nil }      // 后面多写的会被悄悄丢掉，不如直接说不对
        let end = NWEndpoint.hostPort(host: .init(host), port: port)
        var p = scheme.hasPrefix("http") ? ProxyConfiguration(httpCONNECTProxy: end) : ProxyConfiguration(socksv5Proxy: end)
        if let name = u.user { p.applyCredential(username: name, password: u.password ?? "") }
        return p
    }
}
