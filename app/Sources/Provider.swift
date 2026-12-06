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
    var pay = "账户里要有余额，没有就先充一点；新号有的会送一点"      // 接入页步骤里说钱的那一句
    var plan = false           // 能用订阅（经电脑上的原版程序）

    var own: Bool { base.isEmpty }

    static let all = [
        Provider(id: "deepseek", name: "DeepSeek", base: "https://api.deepseek.com/v1", keys: "https://platform.deepseek.com/api_keys", likes: ["deepseek-chat"], words: ["deepseek", "深度求索"]),
        Provider(id: "claude", name: "Claude", base: "https://api.anthropic.com/v1", style: .claude, keys: "https://platform.claude.com/settings/keys", abroad: true, likes: ["claude-opus-5-5", "claude-opus", "claude-sonnet"], words: ["claude", "克劳德"], plan: true),
        Provider(id: "openai", name: "GPT", base: "https://api.openai.com/v1", keys: "https://platform.openai.com/api-keys", abroad: true, likes: ["gpt-"], words: ["gpt", "openai"]),
        Provider(id: "gemini", name: "Gemini", base: "https://generativelanguage.googleapis.com/v1beta/openai", keys: "https://aistudio.google.com/apikey", abroad: true, likes: ["models/gemini-pro-latest", "models/gemini-flash-latest", "models/gemini"], words: ["gemini", "谷歌"], pay: "有免费额度，先用着就行"),
        Provider(id: "kimi", name: "Kimi", base: "https://api.moonshot.cn/v1", keys: "https://platform.moonshot.cn/console/api-keys", likes: ["kimi-latest", "kimi"], words: ["kimi", "月之暗面"]),
        Provider(id: "qwen", name: "通义千问", base: "https://dashscope.aliyuncs.com/compatible-mode/v1", keys: "https://bailian.console.aliyun.com/?tab=model#/api-key", likes: ["qwen-max-latest", "qwen-max", "qwen-plus"], words: ["qwen", "千问", "通义"]),
        Provider(id: "glm", name: "智谱", base: "https://open.bigmodel.cn/api/paas/v4", keys: "https://open.bigmodel.cn/usercenter/apikeys", likes: ["glm"], words: ["glm", "智谱"], pay: "里面的 glm-4.7-flash 免费；别的模型要账户里有余额"),
        Provider(id: "minimax", name: "MiniMax", base: "https://api.minimaxi.com/v1", keys: "https://platform.minimaxi.com/user-center/basic-information/interface-key", likes: ["MiniMax"], words: ["minimax"]),
        Provider(id: "silicon", name: "硅基流动", base: "https://api.siliconflow.cn/v1", keys: "https://cloud.siliconflow.cn/account/ak", likes: ["deepseek-ai/"], words: ["硅基", "silicon"]),
        Provider(id: "own", name: "中转站", base: "", words: ["中转"]),
    ]

    static func named(in text: String) -> Provider? {
        let t = text.lowercased()
        return all.first { $0.words.contains { t.contains($0) } }
    }

    /// 名单里混着画图、听写这些不能聊天的，先挑掉
    static func talking(_ models: [String]) -> [String] {
        let not = ["embed", "whisper", "tts", "audio", "realtime", "image", "dall-e", "moderation", "transcribe", "rerank", "ocr", "imagen", "veo", "asr", "speech", "video", "sora", "bge-", "cosyvoice", "-instruct-0914", "babbage", "davinci", "aqa"]
        return models.filter { m in !not.contains { m.lowercased().contains($0) } }
    }

    func pick(_ models: [String]) -> String? {
        for l in likes { if let m = models.first(where: { $0 == l }) ?? models.first(where: { $0.hasPrefix(l) }) { return m } }
        return models.first
    }
}

/// 已经接好的一个。密钥不在这里，在钥匙串。
nonisolated struct Mind: Codable, Identifiable, Equatable, Sendable {
    let id: String
    var name: String
    var base: String
    var style: Provider.Style
    var models: [String]
    var model: String
}
