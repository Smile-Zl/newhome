import SwiftUI

/// 找帮手：现在这个 AI 叫接着的另一家来帮忙（挑毛病、出主意、便宜的先写贵的把关）。
/// 别家第一次用先问对方，允许过就记住；本地模型在对方自己电脑上，不用问
extension Home {
    /// 能叫来帮忙的：接着的别家
    var others: [Mind] { minds.filter { $0.id != mind?.id } }

    /// 允许过帮忙的（认「哪一家 + 哪个地址」：换了中转要重新问）
    var helpers: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "helpers") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "helpers") }
    }

    /// 开头那段里的一句：有谁能叫
    var teamBrief: String {
        let o = others
        guard !o.isEmpty else { return "" }
        return "\n\n能叫来帮忙的 AI（用 ask_ai）：" + o.map { "\($0.name)（\(Home.short($0.model))）" }.joined(separator: "、")
            + "。做完小程序、文件这种要交给对方的成品，先叫一个帮手挑毛病，有问题改好再交（最多来回两次，对方说不用就别叫）。拿不准想听第二个意见、或者对方想听听别家怎么说，也问它们。它们看不到这里的聊天，问的时候把要看的东西写全。"
    }

    func askAI(_ d: [String: Any], in b: Bubble) async -> String {
        let who = (d["who"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let ask = (d["ask"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ask.isEmpty else { return "没写要问什么" }
        let o = others
        // 先按编号认，再按名字认；名字重了不猜
        let named = o.filter { $0.name.lowercased() == who }
        guard let to = o.first(where: { $0.id == who }) ?? (named.count == 1 ? named.first : nil) ?? (who.isEmpty && o.count == 1 ? o.first : nil) else {
            if named.count > 1 { return "叫这个名字的不止一个，写编号：" + named.map(\.id).joined(separator: "、") }
            return o.isEmpty ? "没接着别的 AI，问不了" : "没有叫这个的，能叫的：" + o.map { "\($0.name)（\($0.id)）" }.joined(separator: "、")
        }
        guard ask.count <= 20_000 else { return "太长了，挑要紧的再问" }
        let model = (d["model"] as? String).flatMap { m in to.models.contains(m) ? m : nil } ?? to.model
        // 不用问的只有：本地模型、地址在家里的网里、用的不是它转到云上的模型
        let indoors = Provider.all.first { $0.id == to.id }?.local == true && Provider.inside(to.base) && !model.lowercased().contains("cloud")
        if !indoors, !helpers.contains(Home.eye(to)) {
            if helpDeclined.contains(Home.eye(to)) { return "对方这次不让问 \(to.name)，别再问了" }
            guard helpAnswer == nil else { return "正在问对方让不让问别家，等对方点了再说" }
            if Task.isCancelled { return "停下了，没问" }
            let yes = await withCheckedContinuation { c in helpAnswer = c; helpAsk = HelpAsk(to: to, words: ask.count) }
            if Task.isCancelled { return "停下了，没问" }
            guard yes else { helpDeclined.insert(Home.eye(to)); return "对方不让把这段发给 \(to.name)，没问" }
        }
        b.doing = "在问 \(to.name)"
        let client = Client(base: to.base, style: to.style, key: Keychain.read(to.id), proxy: Keychain.read(to.id + ".proxy"))
        let system = "你是「\(to.name)」。另一个 AI「\(mind?.name ?? "它")」在帮一个人做事，来问你。你看不到他们的聊天，只看得到下面这段。"
            + "直接给你的看法或者做好的东西；挑毛病就具体说哪里不对、怎么改；没问题就说没问题。不寒暄、不客套，用它问你的语言回答。"
        var got = ""
        do {
            for try await news in client.reply([Turn(mine: true, text: ask)], model: model, system: system, hands: false) {
                if case .end(let said) = news {
                    spend(said.usage, on: nil, model: model, base: to.base)
                    got = said.text
                }
            }
        } catch {
            if Task.isCancelled { return "停下了" }
            return "\(to.name) 没回上：" + Trouble(error).words
        }
        if Task.isCancelled { return "停下了" }
        let t = got.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return "\(to.name) 什么也没说" }
        return "\(to.name) 说：\n" + (t.count > 8000 ? String(t.prefix(8000)) + "…（后面截了）" : t)
    }

    func answerHelp(_ yes: Bool) {
        if yes, let a = helpAsk { helpers.insert(Home.eye(a.to)) }
        helpAsk = nil
        helpAnswer?.resume(returning: yes)
        helpAnswer = nil
    }
}

/// 正在问对方：让不让把这段发给哪一家
struct HelpAsk: Equatable {
    var to: Mind
    var words: Int
    /// 弹窗里写清是哪家、发到哪（名字能改，光看名字会认错）
    var whereTo: String {
        let maker = Provider.all.first { $0.id == to.id }?.name ?? to.id
        let u = URL(string: to.base)
        let host = u.flatMap { u in u.host().map { $0 + (u.port.map { ":\($0)" } ?? "") } } ?? to.base
        return maker == to.name ? host : "\(maker)，\(host)"
    }
}
