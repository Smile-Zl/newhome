import Foundation

/// 天气工具：AI 查天气（Sky 在 Shared 里，小组件也用）
extension Home {
    func weather(_ d: [String: Any]) async -> String {
        let name = (d["place"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return "没写哪里。不知道对方在哪就先问一句" }
        let days = min(max((d["days"] as? Int) ?? 3, 1), 7)
        // 读过网页以后：地名也是往外发的字，先问
        if tainted { guard await sure("读过网页后，AI 要查询天气：「\(String(name.prefix(40)))」") else { return "对方没让查" } }
        do {
            let all = try await Sky.find(name)
            guard let p = all.first else { return "没找到「\(name)」这个地方，换个写法试试（比如写城市名）" }
            let others = all.dropFirst().map(\.name).filter { $0 != p.name }
            let note = others.isEmpty ? "" : "\n（同名的还有：\(others.joined(separator: "；"))。不是对方说的那个，就问清楚，地名写全再查）"
            return Sky.text(p, try await Sky.forecast(p, days: days)) + note
        } catch { return "天气没查到，网络可能不通" }
    }
}
