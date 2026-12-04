import SwiftUI

/// AI 动的一次手
nonisolated struct Act: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var input: String
    var result = ""

    var looks: [Look] {
        guard name == "change_look", let d = JSON.read(input) else { return [] }
        let given: [[String: Any]] = switch d["looks"] {
        case let many as [[String: Any]]: many
        case let one as [String: Any]: [one]
        case let s as String: ((try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [[String: Any]]) ?? []
        default: [d]
        }
        return given.map { Look($0) }.filter { var l = $0; l.name = nil; return l != Look() }
    }
}

nonisolated enum JSON {
    static func read(_ s: String) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any] }
    /// 每次写出来都一样，服务商那边才认得出前面没变
    static func write(_ d: [String: Any]) -> String { (try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? "{}" }
}

/// AI 在这个 app 里能动的东西。多一样就加一项，再在 Home.act 里写怎么做。
nonisolated struct Tool {
    let name: String
    let about: String
    let fields: [String: Any]

    var schema: [String: Any] { ["type": "object", "properties": fields] }

    static var all: [Tool] {
        func s(_ about: String) -> [String: Any] { ["type": "string", "description": about] }
        func n(_ about: String) -> [String: Any] { ["type": "integer", "description": about] }
        let look: [String: Any] = [
            "name": s("给这个样子起的短名字"),
            "background": ["type": "array", "items": ["type": "string"], "description": "底色，#RRGGBB，从上到下一到三个"],
            "text": s("字的颜色，放在哪儿看不清会自动调"),
            "my_bubble": s("对方说的话的气泡颜色"),
            "ai_bubble": s("你说的话的气泡颜色，none 是不要气泡"),
            "accent": s("按钮的颜色，上面的图标自动配"),
            "font": ["type": "string", "enum": ["plain", "round", "serif", "mono"], "description": "字体：平常、圆、宋体那种、等宽"],
            "text_size": n("字号，-2 到 4，0 是平常，一格差一点点"),
            "corner": n("气泡的圆角，0 到 28，平常是 22"),
        ]
        return [
            Tool(name: "change_look", about: "换这个 app 的样子，整个 app 一起变。给一个，就直接换上；对方没说定要什么样，就给四个差别大的，会摆成小图让对方点。只写要变的，没写的保持原样；写了 background 就是换一整套颜色。一个都不给，会告诉你现在是什么样。",
                 fields: ["looks": ["type": "array", "items": ["type": "object", "properties": look]]]),
            Tool(name: "remember", about: "记住一件事。关于这个人和平常日子的，不写 project；在做一件长期的事，写上项目名，新名字会自动开一份，定了什么、做到哪了、接下来做什么都记。一条只写一件事，写得以后单看也懂。", fields: [
                "text": s("要记的事"),
                "project": s("项目名，跟已有的是同一件事就用原来的名字"),
                "replaces": n("原来记的那条变了，写它的编号，旧的就换成这条"),
            ]),
            Tool(name: "recall", about: "翻记忆。写 project 就拿出那个项目记的全部；写 words 就在所有记忆和以前的聊天里找；都不写，拿出日常的全部。", fields: ["project": s("项目名"), "words": s("找什么，写关键的词")]),
            Tool(name: "forget", about: "把记的一条删掉。", fields: ["id": n("编号")]),
            Tool(name: "undo_look", about: "把样子改回上一次的。", fields: ["original": ["type": "boolean", "description": "true 是改回最开始的样子"]]),
        ]
    }
}

extension Home {
    /// 动过手以后，聊天里要不要留个痕迹
    func shows(_ a: Act, in b: Bubble) -> Bool { worn == b.key(a) || a.looks.count > 1 || a.id == b.acts.first { $0.name == "remember" && $0.result.hasPrefix("记下了") }?.id }

    func act(_ one: Act, in b: Bubble) async -> String {
        func now(_ did: String) -> String {
            let l = (try? JSONEncoder().encode(look)).map { String(decoding: $0, as: UTF8.self) } ?? ""
            return did + "现在是" + (look == Look() ? "最开始的样子" : l)
        }
        guard let d = JSON.read(one.input) else { return "没写完整，没动，再来一次" }
        func all(_ project: String?) -> String { (project ?? "日常") + "：\n" + memory.of(project).map(\.line).joined(separator: "\n") }
        func number(_ k: String) -> Int? { (d[k] as? NSNumber)?.intValue ?? (d[k] as? String).flatMap { Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "# "))) } }
        switch one.name {
        case "change_look":
            let looks = one.looks
            guard let l = looks.first else { return now("") }
            if looks.count > 1 {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)      // 收起键盘，看得全
                return "摆出来了，等对方点一个"
            }
            let next = l.over(look)
            if next == look { return now("没有变化，") }
            wear(next, by: b.key(one))
            return now("换上了，")
        case "undo_look":
            if d["original"] as? Bool == true { wear(Look(), by: b.key(one)) } else { back() }
            return now("改回去了，")
        case "remember":
            guard let text = d["text"] as? String, !text.isEmpty else { return "没写要记什么" }
            if text.count > 500 { return "太长了，没记，拆成几条再来" }
            return "记下了，" + note { $0.keep(text, project: d["project"] as? String, replaces: number("replaces")) }.line
        case "recall":
            if let p = d["project"] as? String, !p.isEmpty {
                if let name = memory.projects.first(where: { $0.localizedCaseInsensitiveCompare(p) == .orderedSame }) { return all(name) }
                return "没有叫这个的。" + (memory.projects.isEmpty ? "还没有项目" : "有：" + memory.projects.joined(separator: "、"))
            }
            if let w = d["words"] as? String, !w.isEmpty { return await find(w) }
            return all(nil)
        case "forget":
            return number("id").map { id in note { $0.drop(id) } } == true ? "删掉了" : "没有这个编号"
        default:
            return "没有这个工具"
        }
    }
}
