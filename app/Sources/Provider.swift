import Foundation

/// 能接的服务商。加一家就加一行。
nonisolated struct Provider: Identifiable, Hashable, Sendable {
    enum Style: String, Codable, Sendable { case openai, claude }

    let id: String
    let name: String
    let base: String
    var style = Style.openai
    var keys = ""              // 去哪儿拿密钥
    var abroad = false         // 在国内连它要换条路
    var likes: [String] = []   // 默认用哪个模型，按顺序挑名单里第一个对得上的
    var words: [String] = []   // 人会怎么叫它
    var pay = String(localized: "确保账户中有余额")      // 接入页步骤里说钱的那一句
    var plan = false           // 能用订阅（经电脑上的原版程序）
    var local = false          // 自己电脑上跑的模型（Ollama、LM Studio 这些）：填地址，密钥可以空着

    var own: Bool { base.isEmpty }
    /// 国内、国际各有一个站，密钥不通用；上面写的是国内站
    var twin: Bool { ["kimi", "qwen", "glm", "minimax", "silicon"].contains(id) }

    /// 地址在自己家的网里（本机、局域网、.local），不出门
    static func inside(_ base: String) -> Bool {
        guard let h = URL(string: base)?.host()?.lowercased() else { return false }
        if h == "localhost" || h.hasSuffix(".local") || h == "::1" || h.hasPrefix("fe80:") || h.hasPrefix("fd") && h.contains(":") { return true }
        let n = h.split(separator: ".").compactMap { Int($0) }
        guard n.count == 4, h.split(separator: ".").count == 4 else { return false }
        return n[0] == 10 || n[0] == 127 || n[0] == 192 && n[1] == 168 || n[0] == 172 && (16...31).contains(n[1]) || n[0] == 169 && n[1] == 254
    }

    /// 本地模型的地址：没写开头的当 http（家里电脑一般没有证书）
    static func lan(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty || t.contains("://") ? t : "http://" + t
    }

    static let all = [
        Provider(id: "deepseek", name: "DeepSeek", base: "https://api.deepseek.com/v1", keys: "https://platform.deepseek.com/api_keys", likes: ["deepseek-flash", "deepseek"], words: ["deepseek", "深度求索"]),
        Provider(id: "claude", name: "Claude", base: "https://api.anthropic.com/v1", style: .claude, keys: "https://platform.claude.com/settings/keys", abroad: true, likes: ["claude-opus", "claude-sonnet"], words: ["claude", "克劳德"], plan: true),
        Provider(id: "openai", name: "GPT", base: "https://api.openai.com/v1", keys: "https://platform.openai.com/api-keys", abroad: true, likes: ["gpt-"], words: ["gpt", "openai"]),
        Provider(id: "gemini", name: "Gemini", base: "https://generativelanguage.googleapis.com/v1beta/openai", keys: "https://aistudio.google.com/apikey", abroad: true, likes: ["models/gemini-pro-latest", "models/gemini-flash-latest", "models/gemini"], words: ["gemini", "谷歌"], pay: "有免费额度"),
        Provider(id: "kimi", name: "Kimi", base: "https://api.moonshot.cn/v1", keys: "https://platform.moonshot.cn/console/api-keys", likes: ["kimi-latest", "kimi"], words: ["kimi", "月之暗面"]),
        Provider(id: "qwen", name: "Qwen", base: "https://dashscope.aliyuncs.com/compatible-mode/v1", keys: "https://bailian.console.aliyun.com/?tab=model#/api-key", likes: ["qwen-max-latest", "qwen-max", "qwen-plus"], words: ["qwen", "千问", "通义"]),
        Provider(id: "glm", name: "GLM", base: "https://open.bigmodel.cn/api/paas/v4", keys: "https://open.bigmodel.cn/usercenter/apikeys", likes: ["glm"], words: ["glm", "智谱"], pay: String(localized: "提供免费模型")),
        Provider(id: "minimax", name: "MiniMax", base: "https://api.minimaxi.com/v1", keys: "https://platform.minimaxi.com/user-center/basic-information/interface-key", likes: ["MiniMax"], words: ["minimax"]),
        Provider(id: "silicon", name: "SiliconFlow", base: "https://api.siliconflow.cn/v1", keys: "https://cloud.siliconflow.cn/account/ak", likes: ["deepseek-ai/"], words: ["硅基", "silicon"]),
        Provider(id: "local", name: String(localized: "本地模型"), base: "", words: ["本地模型", "本地部署", "ollama", "lm studio", "lmstudio"], pay: "", local: true),
    ]

    static func named(in text: String) -> Provider? {
        let t = text.lowercased()
        return all.first { $0.words.contains { t.contains($0) } }
    }

    /// 名单里混着画图、听写这些不能聊天的，先挑掉
    static func talking(_ models: [String]) -> [String] {
        let not = ["embed", "whisper", "tts", "audio", "realtime", "-live", "image", "dall-e", "moderation", "transcribe", "rerank", "ocr", "imagen", "veo", "asr", "speech", "video", "sora", "bge-", "cosyvoice", "-instruct-0914", "babbage", "davinci", "aqa"]
        return models.filter { m in !not.contains { m.lowercased().contains($0) } }
    }

    /// 名单里能实时通话的：聊天那份名单里不摆，另外记着，通话时从这里挑
    static func speaking(_ models: [String]) -> [String] {
        models.filter { m in ["realtime", "-live", "native-audio"].contains { m.lowercased().contains($0) } }
    }

    func pick(_ models: [String]) -> String? {
        // 名单是新的在前：同一系列里先不挑小号的、专门写代码搜网页的（最新出的常常是 mini）
        var side = ["mini", "nano", "lite", "codex", "search", "instruct", "oss"]
        if id == "openai" { side += ["astra", "pro", "luna", "cyber", "rosalind", "chat"] }      // 平常聊天用中间那档（Sol）：Astra、Pro 贵好几倍，Luna 是小号
        for l in likes {
            let all = models.filter { $0.hasPrefix(l) }
            if let m = models.first(where: { $0 == l }) ?? all.first(where: { m in !side.contains { m.dropFirst(l.count).lowercased().contains($0) } }) ?? all.first { return m }
        }
        // 走中转的（名字前面常常带着家名：openai/gpt-…）、自己填地址的：最新的那个常常很偏（专查漏洞的、贵好几倍的）。先找这一家平常聊天的，再找别家的
        let known = ["claude", "gpt", "gemini", "deepseek", "qwen", "kimi", "glm", "grok", "doubao", "minimax", "llama", "mistral"]
        let odd = ["-mini", "-nano", "-lite", "codex", "search", "instruct", "-oss", "cyber", "astra", "-pro", "luna", "guard", "coder", "rosalind", "math", ":batch"]
        func plain(_ names: [String]) -> String? {
            models.first { m in
                let l = m.lowercased()
                return names.contains { l.contains($0) } && !odd.contains { l.contains($0) }
            }
        }
        return plain(words) ?? plain(known) ?? models.first
    }
}

/// 已经接好的一个。密钥不在这里，在钥匙串。
nonisolated struct Mind: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    var base: String
    var style: Provider.Style
    var models: [String]
    var model: String
    var windows: [String: Int]? = nil      // 那一家说的每个模型装得下多少 token
    var live: [String]? = nil              // 那一家能实时通话的模型
    var limit: Int? = nil                  // 对方自己调的上下文（没调就是 usual）
    var blind: Bool? = nil                 // 这个模型试过看不了图：以后直接发认出的字
    var avatar: String? = nil              // 头像：pic:文件名（照片抠的）、一个 emoji、或者 #RRGGBB 纯色（灵动岛、锁屏、通知、小组件上用）
    var link: String? = nil                // 现在用哪家服务商的连接（密钥存在那里）。没写就是自己那家（最早接上时的）

    var spares: [Spare]? = nil             // 换大脑以前用的那家的连接，没有别的 AI 在用它时留在这儿，好换回去

    struct Spare: Codable, Equatable, Sendable { var key: String; var base: String; var style: Provider.Style; var models: [String]; var windows: [String: Int]?; var live: [String]?; var model: String }
    /// 留着的那几家，写成能挑模型的样子
    var stored: [Mind] { (spares ?? []).map { s in Mind(id: s.key, name: Provider.all.first { $0.id == s.key }?.name ?? URL(string: s.base)?.host() ?? s.key, base: s.base, style: s.style, models: s.models, model: s.model, windows: s.windows, live: s.live) } }

    /// 用的是哪家的连接：密钥、中转地址按这个存
    var keyID: String { link ?? id }
    /// 跟这家说话用的
    /// 明知道只收文字的：它们收到图不报错、只当「不支持」略过，试不出来，要先知道
    /// DeepSeek 官方只有 v4-pro 不收图，Flash 能看（照它文档的 Vision 一栏）
    var textOnly: Bool { onDeepSeek && model.lowercased().contains("v4-pro") }
    /// 接的是 DeepSeek 官方（认主机名，别家的中转、测试里的假 AI 不算）
    var onDeepSeek: Bool { URL(string: base)?.host()?.lowercased() == "api.deepseek.com" }

    /// 这一家能调的思考强度：发给它的原样的值、界面上的叫法（各家的档不一样，照它们文档来）。空的是调不了
    var efforts: [(value: String, title: String)] {
        let all: [(value: String, title: String)]
        if style == .claude { all = Client.aloud(base, model) ? [("low", String(localized: "低")), ("medium", String(localized: "中")), ("high", String(localized: "高")), ("xhigh", String(localized: "超高")), ("max", String(localized: "最高"))] : [] }      // 跟请求里真带上的对上
        else if onDeepSeek { all = [("none", String(localized: "关闭")), ("low", String(localized: "低")), ("high", String(localized: "高")), ("max", String(localized: "最高"))] }
        else if three { all = [("low", String(localized: "低")), ("high", String(localized: "高")), ("max", String(localized: "最高"))] }
        else if URL(string: base)?.host()?.lowercased() == "generativelanguage.googleapis.com" { all = [("low", String(localized: "低")), ("medium", String(localized: "中")), ("high", String(localized: "高"))] }
        else if URL(string: base)?.host()?.lowercased() == "api.openai.com", Client.thinks(model) {
            var some: [(value: String, title: String)] = [("low", String(localized: "低")), ("medium", String(localized: "中")), ("high", String(localized: "高"))]
            if model.lowercased().firstMatch(of: /^gpt-([6-9]|[1-9][0-9])/) != nil { some += [("xhigh", String(localized: "超高")), ("max", String(localized: "最高"))] }      // GPT-6 起多两档
            all = some
        }
        else { all = [] }
        return all.filter { !Client.refusedEffort(base, model, $0.value) }      // 试过不认的那一档不摆
    }

    /// 只有低、高、最高三档的：Kimi K3 起（不调就是最高，又慢又贵）、GLM 5.2 起。只认官方那几台
    private var three: Bool {
        let h = URL(string: base)?.host()?.lowercased() ?? "", m = model.lowercased()
        if ["api.moonshot.cn", "api.moonshot.ai"].contains(h) { return m.contains("kimi-k3") }
        return ["open.bigmodel.cn", "api.z.ai"].contains(h) && m.firstMatch(of: /^glm-(5\.[2-9]|[6-9])/) != nil
    }

    /// 对方给它选的那一档（这一家不认的值不带）
    var effort: String {
        let v = Companion.of(id).effort
        return efforts.contains { $0.value == v } ? v : ""
    }

    var client: Client { Client(base: base, style: style, key: Keychain.read(keyID), proxy: Keychain.read(keyID + ".proxy"), effort: effort) }

    /// 这个模型最多装多少：那一家说了的按它，没说的按常见的
    var window: Int {
        if let w = windows?[model], w > 0 { return min(w, 10_000_000) }      // 有的中转乱报：太大的拿去乘会溢出
        let m = model.lowercased()
        if m.contains("claude") {      // 老的 Claude 是 20 万，4.6 以后 100 万
            if ["-4-6", "-4-7", "-4-8", "fable", "mythos", "opus-5", "sonnet-5", "haiku-5"].contains(where: { m.contains($0) }) { return 1_000_000 }
            return m.contains("claude-3") || m.contains("-4") ? 200_000 : 1_000_000
        }
        if m.contains("gemini") || m.hasPrefix("gpt-4.1") { return 1_000_000 }
        if m.hasPrefix("gpt-6") { return 1_050_000 }
        if m.hasPrefix("gpt-5") { return 400_000 }
        if onDeepSeek || ["kimi-k3", "glm-5.3", "glm-5.4"].contains(where: { m.contains($0) }) { return 1_000_000 }
        if m.contains("glm-5") || m.contains("glm-4.7") { return 200_000 }
        if m.contains("kimi") || m.contains("minimax") { return 256_000 }
        return style == .claude ? 1_000_000 : 128_000
    }
    /// 没调过的用多少：一段一直聊下去，每句都带几十万 token 的原话又慢又贵，早的压成提要、要用再翻
    static let usual = 100_000
    /// 实际用多少：调过按调的
    var context: Int { min(limit ?? Mind.usual, window) }
}
