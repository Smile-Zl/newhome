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
            Tool(name: "undo_look", about: "把样子改回上一次的。", fields: ["original": ["type": "boolean", "description": "true 是改回最开始的样子"]]),
        ]
    }
}

extension Home {
    func act(_ one: Act, in b: Bubble) -> String {
        func now(_ did: String) -> String {
            let l = (try? JSONEncoder().encode(look)).map { String(decoding: $0, as: UTF8.self) } ?? ""
            return did + "现在是" + (look == Look() ? "最开始的样子" : l)
        }
        if JSON.read(one.input) == nil { return "没写完整，没动，再来一次" }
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
            if JSON.read(one.input)?["original"] as? Bool == true { wear(Look(), by: b.key(one)) } else { back() }
            return now("改回去了，")
        default:
            return "没有这个工具"
        }
    }
}
