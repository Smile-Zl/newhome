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

    /// 没做成，别摆出来
    var refused: Bool { ["「", "没"].contains { result.hasPrefix($0) } }

    /// 做的东西叫什么
    var thing: String { (JSON.read(input)?["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    /// 整页的代码只带最近的，再往前要看就用 read_made
    var slim: Act {
        var a = self
        if name == "read_made" { a.result = "看过了" }
        if name == "make", var d = JSON.read(input), (d["html"] as? String ?? "").count > 1000 {
            d["html"] = "（在这里存着，要看用 read_made）"
            a.input = JSON.write(d)
        }
        return a
    }

    /// 记在思考过程里的一句
    var brief: String {
        let d = JSON.read(input) ?? [:]
        return switch name {
        case "make": "写代码：\(thing)" + (result.hasPrefix("做好了") ? "，跑起来没问题" : "，有错，再改")
        case "read_made": "看代码：\(thing)"
        case "change_look": looks.count > 1 ? "摆了 \(looks.count) 个样子" : "换样子"
        case "undo_look": "把样子改回去"
        case "remember": "记下：\(d["text"] as? String ?? "")"
        case "recall": "翻记忆：\(d["words"] as? String ?? d["project"] as? String ?? "日常")"
        case "forget": "删掉一条记忆"
        case "set_switch": (d["on"] as? Bool == true ? "打开" : "关掉") + (d["name"] as? String ?? "")
        default: name
        }
    }

    static func doing(_ name: String) -> String {
        ["make": "在写代码", "read_made": "在看代码", "change_look": "在换样子", "remember": "在记", "recall": "在翻记忆"][name] ?? ""
    }
}

nonisolated enum JSON {
    static func read(_ s: String) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any] }
    /// 每次写出来都一样，服务商那边才认得出前面没变
    static func write(_ d: [String: Any]) -> String { (try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? "{}" }
}

/// 能关的几样，默认都开着
nonisolated enum Part: String, CaseIterable, Sendable {
    case memory = "记忆", look = "换样子", make = "自己写东西", thought = "思考过程", motion = "背景会动"

    var icon: String {
        switch self { case .memory: "bookmark"; case .look: "paintpalette"; case .make: "hammer"; case .thought: "text.bubble"; case .motion: "snowflake" }
    }
}

/// AI 在这个 app 里能动的东西。多一样就加一项，再在 Home.act 里写怎么做。
nonisolated struct Tool {
    var part: Part?      // 归哪个开关管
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
            "scene": s("铺在后面会动的背景，写 make 做的名字，none 是撤掉"),
        ]
        return [
            Tool(part: .look, name: "change_look", about: "换这个 app 的样子，整个 app 一起变。给一个，就直接换上；对方没说定要什么样，就给四个差别大的，会摆成小图让对方点。只写要变的，没写的保持原样；写了 background 就是换一整套，会动的背景也要重新写上 scene。一个都不给，会告诉你现在是什么样。",
                 fields: ["looks": ["type": "array", "items": ["type": "object", "properties": look]]]),
            Tool(part: .make, name: "make", about: "自己写一个东西放进这个 app，app 里没有的都能这样做。background 是铺在聊天后面会动的背景；page 是点开就能用的小程序，记账、倒数日、小游戏都行。写成一个完整的网页，手机竖屏跑，宽 390 左右，标题和关闭按钮 app 会给。没有网，图和声音用代码画，没有 alert 和 prompt。颜色用 var(--ink) 字、var(--soft) 浅块、var(--accent) 按钮，字体用 var(--font)，底色不用写，都会跟着 app 的样子变。要留住的数据放 localStorage，各存各的，改了也还在。背景上面会盖着聊天的字，画得安静些，底子留透明，透出 app 的底色。做完会先跑一下，有错会告诉你。改做过的，写同样的名字。", fields: [
                "name": s("名字，短一点"),
                "kind": ["type": "string", "enum": ["background", "page"]],
                "html": s("完整的 HTML，样式和代码都写在里面"),
                "edits": ["type": "array", "items": ["type": "object", "properties": ["old": s("原来的一段，要正好只有一处"), "new": s("换成什么")]], "description": "只改几处的时候用，就不用再写 html"],
            ]),
            Tool(part: .make, name: "read_made", about: "看做过的东西现在的代码。", fields: ["name": s("名字")]),
            Tool(part: .memory, name: "remember", about: "记住一件事。关于这个人和平常日子的，不写 project；在做一件长期的事，写上项目名，新名字会自动开一份，定了什么、做到哪了、接下来做什么都记。一条只写一件事，写得以后单看也懂。", fields: [
                "text": s("要记的事"),
                "project": s("项目名，跟已有的是同一件事就用原来的名字"),
                "replaces": n("原来记的那条变了，写它的编号，旧的就换成这条"),
            ]),
            Tool(part: .memory, name: "recall", about: "翻记忆。写 project 就拿出那个项目记的全部；写 words 就在所有记忆和以前的聊天里找；都不写，拿出日常的全部。", fields: ["project": s("项目名"), "words": s("找什么，写关键的词")]),
            Tool(part: .memory, name: "forget", about: "把记的一条删掉。", fields: ["id": n("编号")]),
            Tool(part: .look, name: "undo_look", about: "把样子改回上一次的。", fields: ["original": ["type": "boolean", "description": "true 是改回最开始的样子"]]),
            Tool(name: "set_switch", about: "开关 app 里的功能。对方不想要哪样就关掉，想要了再打开。", fields: [
                "name": ["type": "string", "enum": Part.allCases.map(\.rawValue)],
                "on": ["type": "boolean"],
            ]),
        ]
    }
}

extension Home {
    /// 动过手以后，聊天里要不要留个痕迹
    func shows(_ a: Act, in b: Bubble) -> Bool { worn == b.key(a) || a.looks.count > 1 && !a.refused || a.id == b.acts.first { $0.name == "remember" && $0.result.hasPrefix("记下了") }?.id
        || a.name == "make" && a.result.hasPrefix("做好了") && made(a.thing)?.scene == false }

    func act(_ one: Act, in b: Bubble) async -> String {
        func now(_ did: String) -> String {
            var shown = look
            shown.scene = thing(look.scene)?.name
            let l = (try? JSONEncoder().encode(shown)).map { String(decoding: $0, as: UTF8.self) } ?? ""
            return did + "现在是" + (look == Look() ? "最开始的样子" : l)
        }
        guard let d = JSON.read(one.input) else { return "没写完整，没动，再来一次" }
        func all(_ project: String?) -> String { (project ?? "日常") + "：\n" + memory.of(project).map(\.line).joined(separator: "\n") }
        func number(_ k: String) -> Int? { (d[k] as? NSNumber)?.intValue ?? (d[k] as? String).flatMap { Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "# "))) } }
        if let p = Tool.all.first(where: { $0.name == one.name })?.part, off.contains(p) { return "「\(p.rawValue)」关着，没动。对方想要就先用 set_switch 打开" }
        switch one.name {
        case "set_switch":
            guard let p = (d["name"] as? String).flatMap(Part.init), let on = d["on"] as? Bool else { return "没写清楚开关哪样" }
            flip(p, on)
            return on ? "打开了，对方下一句话起能用" : "关掉了"
        case "change_look":
            let looks = one.looks
            guard let l = looks.first else { return now("") }
            if let s = looks.compactMap(\.scene).first(where: { $0 != "none" && made($0)?.scene != true }) { return "没有叫「\(s)」的背景，先用 make 做出来，样子没动" }
            if looks.count > 1 {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)      // 收起键盘，看得全
                return "摆出来了，等对方点一个"
            }
            let next = fixed(l).over(look)
            if next == look { return now("没有变化，") }
            wear(next, by: b.key(one))
            return now("换上了，")
        case "undo_look":
            if d["original"] as? Bool == true { wear(Look(), by: b.key(one)) } else { back() }
            return now("改回去了，")
        case "make":
            b.doing = "在试跑"
            return await make(d)
        case "read_made":
            guard let t = made(one.thing), let html = try? String(contentsOf: box.page(t.id), encoding: .utf8) else { return "没有叫这个的。" + madeBrief }
            return html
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
