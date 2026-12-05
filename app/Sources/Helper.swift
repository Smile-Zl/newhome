import SwiftUI

/// 小千问：还没接 AI 时陪着新用户的引导员。装在 app 里的小模型（千问 0.6B，自己教过），不联网、不要钱。
/// 它会说话，也会动手：打开接入页、在小浏览器里打开官网、替人填代理、替人接上。
/// 模型文件在 GuideModel 文件夹里；没有这个文件夹（或在模拟器上）就不出现，退回原来那样点着接。
nonisolated enum Helping {
    /// 它能动的手，名字和参数要跟 brain/教小千问.py 里教的一样
    static let ids: [String: String] = ["deepseek": "deepseek", "claude": "claude", "openai": "openai", "gemini": "gemini", "kimi": "kimi",
                                        "qwen": "qwen", "glm": "glm", "minimax": "minimax", "silicon": "silicon", "own": "own"]
}

extension Home {
    /// 这一刻的情况，每句话前面带给它
    func helperNote() -> String {
        let page = connecting.map { "在 \($0.name) 接入页" } ?? (choosing ? "在「接哪一家」列表" : "在聊天页")
        let linked = minds.isEmpty ? "还没接任何 AI" : "已接 " + minds.map(\.name).joined(separator: "、")
        let clip = UIPasteboard.general.hasStrings ? "有东西" : "空"      // 只问有没有，不读内容，手机不会弹提示
        return "现在：\(page)；\(linked)；上次报错：\(helperTrouble ?? "无")；剪贴板：\(clip)"
    }

    /// 它动的手
    func helperAct(_ name: String, _ args: [String: String]) async -> String {
        let p = args["provider"].flatMap { id in Provider.all.first { $0.id == id } }
        switch name {
        case "list_providers":
            connecting = nil
            choosing = true
            return "打开了「接哪一家」的列表"
        case "open_connect":
            guard let p else { return "没说是哪一家" }
            choosing = false
            connecting = p
            return "打开了 \(p.name) 的接入页"
        case "open_key_site":
            guard let p, !p.keys.isEmpty else { return "这一家没有官网可开" }
            choosing = false
            if connecting?.id != p.id { connecting = p }
            site = p
            return "在 app 的小浏览器里打开了 \(p.name) 的官网"
        case "set_proxy":
            guard let p else { return "没说给哪一家填" }
            guard let a = args["address"], Client.road(a) != nil else { return "代理地址不对，要 socks5:// 或 http:// 开头，带端口" }
            guard Keychain.write(p.id + ".proxy", a) else { return "没存住，再试一次" }
            return "填好了，找 \(p.name) 和打开它的官网都走这条路"
        case "connect":
            guard let p else { return "没说接哪一家" }
            // 地址只用对方自己在接入页填的，不用模型说的：密钥不能发去它编的地方
            if p.own { return "自己填地址的，要对方在接入页自己填好、自己点「接上」" }
            guard let key = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else { return "对方没让粘贴，或者剪贴板是空的" }
            let proxy = Keychain.read(p.id + ".proxy")
            do {
                try await connect(p, key: key, address: "", proxy: proxy)
                helperTrouble = nil
                connecting = nil
                choosing = false
                return "接上了"
            } catch {
                let t = Trouble(error).words
                helperTrouble = t
                return t
            }
        default:
            return "没有这个"
        }
    }
}

#if canImport(MLXLLM)      // 模拟器上也编译，只是不跑（模拟器没有能跑它的显卡）
import MLX
import MLXLLM
import MLXLMCommon
import Tokenizers

/// 模型只在这里动，一次一个
actor Helper {
    static let shared = Helper()
    private var container: ModelContainer?
    private var session: ChatSession?
    private var tools: [ToolSpec] = []

    /// 模型文件夹里真有模型才算（平时只有一张说明）
    nonisolated static var folder: URL? {
        Bundle.main.url(forResource: "GuideModel", withExtension: nil).flatMap { FileManager.default.fileExists(atPath: $0.appending(path: "config.json").path(percentEncoded: false)) ? $0 : nil }
    }

    /// 新开一段：清掉前面说的
    func reset() { session = nil }

    private func ready() async throws -> ChatSession {
        if let session { return session }
        guard let dir = Helper.folder else { throw Trouble.other("小帮手不在") }
        if container == nil {
            MLX.Memory.cacheLimit = 32 * 1024 * 1024      // 手机内存紧，少留缓存
            container = try await LLMModelFactory.shared.loadContainer(from: dir, using: LocalTokenizers())
        }
        let g = (try? JSONSerialization.jsonObject(with: Data(contentsOf: dir.appending(path: "guide.json")))) as? [String: Any] ?? [:]
        tools = ((g["tools"] as? [[String: Any]]) ?? []).map { Helper.sendable($0) as? ToolSpec ?? [:] }
        let s = ChatSession(container!, instructions: g["system"] as? String, generateParameters: GenerateParameters(maxTokens: 200, temperature: 0.3, topP: 0.9),
                            additionalContext: ["enable_thinking": false], tools: tools)
        session = s
        return s
    }

    /// 跨过来的只是字，Chat.Message 在这里面才拼
    enum Said: Sendable { case user(String), tool(String, id: String?, name: String) }

    func say(_ said: [Said]) async throws -> AsyncThrowingStream<Generation, Error> {
        let messages: [Chat.Message] = said.map {
            switch $0 {
            case .user(let t): .user(t)
            case .tool(let r, let id, let name): .tool(r, id: id, name: name)
            }
        }
        return try await ready().streamDetails(to: messages)
    }

    /// JSON 读出来的东西转成能跨线程的
    private static func sendable(_ v: Any) -> any Sendable {
        switch v {
        case let d as [String: Any]: return d.mapValues(sendable) as [String: any Sendable]
        case let a as [Any]: return a.map(sendable) as [any Sendable]
        case let s as String: return s
        case let n as NSNumber: return CFGetTypeID(n) == CFBooleanGetTypeID() ? n.boolValue as any Sendable : n.doubleValue as any Sendable
        default: return ""
        }
    }
}

/// 读模型文件夹里的切字表（swift-transformers），转成 MLX 要的样子
nonisolated struct LocalTokenizers: MLXLMCommon.TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        Bridge(try await Tokenizers.AutoTokenizer.from(modelFolder: directory))
    }

    nonisolated struct Bridge: MLXLMCommon.Tokenizer {
        let upstream: any Tokenizers.Tokenizer
        init(_ u: any Tokenizers.Tokenizer) { upstream = u }
        func encode(text: String, addSpecialTokens: Bool) -> [Int] { upstream.encode(text: text, addSpecialTokens: addSpecialTokens) }
        func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String { upstream.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens) }
        func convertTokenToId(_ token: String) -> Int? { upstream.convertTokenToId(token) }
        func convertIdToToken(_ id: Int) -> String? { upstream.convertIdToToken(id) }
        var bosToken: String? { upstream.bosToken }
        var eosToken: String? { upstream.eosToken }
        var unknownToken: String? { upstream.unknownToken }
        func applyChatTemplate(messages: [[String: any Sendable]], tools: [[String: any Sendable]]?, additionalContext: [String: any Sendable]?) throws -> [Int] {
            do { return try upstream.applyChatTemplate(messages: messages, tools: tools, additionalContext: additionalContext) }
            catch Tokenizers.TokenizerError.missingChatTemplate { throw MLXLMCommon.TokenizerError.missingChatTemplate }
        }
    }
}

extension Home {
    var helperReady: Bool {
        #if targetEnvironment(simulator)
        false
        #else
        Helper.folder != nil
        #endif
    }

    func helperReset() { Task { await Helper.shared.reset() } }

    /// 对小帮手说一句：它边想边说，要动手就动，动完接着说
    func helperSay(_ text: String) {
        append(Bubble(mine: true, text: text))
        let b = Bubble(mine: false)
        b.by = "guide"
        append(b)
        helping = true
        let first: [Helper.Said] = [.user("〔\(helperNote())〕\n" + text)]
        Task {
            var next = first
            do {
                for _ in 0..<6 {
                    var calls: [ToolCall] = []
                    for try await g in try await Helper.shared.say(next) {
                        switch g {
                        case .chunk(let s): b.text += s
                        case .toolCall(let c): calls.append(c)
                        default: break
                        }
                    }
                    guard !calls.isEmpty else { break }
                    next = []
                    for c in calls {
                        // 参数转成字符串：先编成 JSON 再读回来，不管它里面怎么表示
                        var args: [String: String] = [:]
                        if let d = try? JSONEncoder().encode(c.function.arguments), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
                            for (k, v) in o { args[k] = (v as? String) ?? "\(v)" }
                        }
                        let r = await helperAct(c.function.name, args)
                        next.append(.tool(r, id: c.id, name: c.function.name))
                    }
                    if !b.text.isEmpty, !b.text.hasSuffix("\n") { b.text += "\n" }
                }
            } catch {
                if b.text.isEmpty { b.text = "我这边卡了一下。你可以点「接上」自己选一家。" }
            }
            b.text = b.text.trimmingCharacters(in: .whitespacesAndNewlines)
            helping = false
            save()
        }
    }
}
#else
extension Home {
    var helperReady: Bool { false }
    func helperReset() {}
    func helperSay(_ text: String) {}
}
#endif

/// 接入页、列表页底下的一条：还没接 AI 时能接着跟小帮手说
struct HelperBar: View {
    @Environment(Home.self) private var home
    @State private var text = ""

    var body: some View {
        if home.helperReady, home.mind == nil {
            VStack(alignment: .leading, spacing: 8) {
                if let last = home.bubbles.last(where: { !$0.mine }), !last.text.isEmpty {
                    Text(last.text).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading).lineLimit(4)
                }
                HStack {
                    TextField("问小帮手", text: $text).submitLabel(.send).onSubmit(send)
                    if home.helping { ProgressView() }
                }
            }
            .padding(12)
            .glassEffect(in: .rect(cornerRadius: 18))
            .padding(.horizontal, 12)
        }
    }

    private func send() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !home.helping else { return }
        text = ""
        home.helperSay(t)
    }
}
