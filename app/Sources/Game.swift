import SwiftUI
import UIKit

/// 和 AI 一起玩：小程序里调 newhome.ai.turn({state, actions, note})，这边问现在接着的那个 AI 选哪一步，
/// 回 {action, say}。action 是从给的 actions 里挑的一个（原样还回去），say 是它想对你说的一句话
extension Home {
    func gameTurn(root: Int, game: String, state: String, actions: String, note: String) async -> [String: Any] {
        guard let mind else { return ["error": "还没接 AI"] }
        // 授权认的是真正要发去的这一家（群里正在说话的那家不算），问完回来它还得是这一家
        let to = mind.id + "|" + Home.mark(mind.base)
        // 第一次：游戏要把局面发给这家 AI，先问她；允许过就记住（设置 → 工具权限里能撤回）
        if !grants.contains(where: { $0.kind == "play2" && $0.id == "\(root)" && $0.ai == to }) {
            guard await sure(Home.playAsk(game, mind.name)) else { return ["error": "对方没有允许"] }
            guard let now = self.mind, now.id + "|" + Home.mark(now.base) == to else { return ["error": "AI 换了，再试一次"] }
            grant("play2", "\(root)", name: game + " · 一起玩", to: to)      // play2：早先的 play 可能记错了是给哪家的，要重新问
        }
        guard let list = (try? JSONSerialization.jsonObject(with: Data(actions.utf8), options: [.fragmentsAllowed])) as? [Any], !list.isEmpty else { return ["error": "actions 要是一串可选的动作"] }
        let options = Array(list.prefix(200))
        let shownState = state.count > 8000 ? String(state.prefix(8000)) + "…" : state
        let menu = options.enumerated().map { "\($0.offset + 1). " + JSON.text($0.element) }.joined(separator: "\n")
        let system = "你在这里叫「\(mind.name)」，正在和对方一起玩「\(game)」，轮到你了。"
            + "看局面，从可选动作里挑一个，像平常一样有自己的性格和打法，可以跟对方斗嘴、逗对方。"
            + "只回一行 JSON：{\"pick\": 动作编号, \"say\": \"想对对方说的一句话，不想说就空着\"}，别的什么都不写。"
        let ask = "局面：\n\(shownState)\n\n可选动作：\n\(menu)" + (note.isEmpty ? "" : "\n\n补充：\(String(note.prefix(1000)))")
        let client = Client(base: mind.base, style: mind.style, key: Keychain.read(mind.id), proxy: Keychain.read(mind.id + ".proxy"))
        var got = ""
        do {
            for try await news in client.reply([Turn(mine: true, text: ask)], model: mind.model, system: system, hands: false) {
                if case .end(let said) = news { spend(said.usage, on: nil, model: mind.model, base: mind.base); got = said.text }
            }
        } catch { return ["error": "AI 没回上：" + Trouble(error).words] }
        let picked = Home.readTurn(got, count: options.count)
        return ["action": options[(picked.pick ?? 1) - 1], "say": picked.say]
    }

    static func playAsk(_ game: String, _ ai: String) -> String {
        "「\(game)」想和 \(ai) 一起玩，会把游戏里的局面发送给 \(ai)。允许后不再询问，可在「设置 → 工具权限」中撤回。"
    }

    /// 从它回的话里找 {"pick": n, "say": "..."}；找不到编号就当选了第一个
    nonisolated static func readTurn(_ text: String, count: Int) -> (pick: Int?, say: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let a = t.firstIndex(of: "{"), let b = t.lastIndex(of: "}"), a < b, let d = JSON.read(String(t[a...b])) {
            let n = (d["pick"] as? Int) ?? (d["pick"] as? String).flatMap { Int($0) }
            let say = String((d["say"] as? String ?? "").prefix(200))
            return (n.flatMap { (1...count).contains($0) ? $0 : nil }, say)
        }
        if let m = t.firstMatch(of: /\d+/), let n = Int(m.0), (1...count).contains(n) { return (n, "") }
        return (nil, String(t.prefix(200)))
    }

    /// 震一下：light、medium、heavy、soft、rigid、success、warning、error、select
    static func buzz(_ kind: String) {
        switch kind {
        case "success": UINotificationFeedbackGenerator().notificationOccurred(.success)
        case "warning": UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case "error": UINotificationFeedbackGenerator().notificationOccurred(.error)
        case "select": UISelectionFeedbackGenerator().selectionChanged()
        case "medium": UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case "heavy": UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        case "soft": UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        case "rigid": UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        default: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }
}
