import SwiftUI

/// 贴在一句话上的一个表情
nonisolated struct FaceMark: Codable, Equatable, Sendable {
    var face: String
    var by: String?      // 哪个 AI 贴的（只在画的时候用）；nil 是对方自己
    var part: Int?       // 分条的回复：贴在第几条上（按原文里的分条数，改了显示方式也不变）
    var key: String { (by ?? "") + "|\(part ?? 0)" }
}

/// 一版回复上的表情：对方贴给它的、它这版贴给对方的
nonisolated struct FaceSet: Codable, Equatable, Sendable {
    var marks: [FaceMark] = []
    var gave: FaceNote?
    var sources: [Source]?      // 那一版的网页出处，也跟着版本走
}

/// 给哪句贴了什么。两处用：AI 的回复带着它给对方那句贴的；对方的一句带着这之前给 AI 的话贴的（发出去时写给 AI 看）
nonisolated struct FaceNote: Codable, Equatable, Sendable {
    var to: UUID
    var face: String
    var part: Int?
    var words: String?      // 那句的开头几个字，发的时候就定下来：以后每次发都一样，缓存才接得上
    var who: String?        // 群聊里那句是谁说的
    var key: String { to.uuidString + "|\(part ?? 0)" }
}

/// 表情回应
nonisolated enum Reaction {
    /// 长按菜单最上面那一排
    static let quick = ["❤️", "👍", "😂", "🥺", "😮"]
    /// 「更多表情」里的
    static let more = ["❤️", "🧡", "💛", "💚", "💙", "💜", "🖤", "🤍", "💕", "💔",
                       "👍", "👎", "👏", "🙏", "🤝", "💪", "👌", "✌️", "🫶", "🤗",
                       "😂", "🤣", "😄", "😊", "🥰", "😍", "😘", "😋", "😎", "🤩",
                       "🥺", "😢", "😭", "😳", "😮", "🤯", "😱", "😅", "😏", "🙄",
                       "🤔", "🤨", "😴", "🥱", "😤", "😡", "😈", "🤡", "👻", "💩",
                       "🎉", "✨", "🔥", "💯", "⭐️", "🌹", "🌙", "☀️", "🍻", "☕️",
                       "🐶", "🐱", "🐷", "🐰", "👀", "✅", "❌", "❓", "❗️", "💤"]

    /// 菜单上这会儿排哪几个。贴的是别的：排上它，点一下能拿掉
    static func row(_ mine: String?) -> [String] {
        guard let m = mine, !quick.contains(m) else { return quick }
        return Array(quick.dropLast()) + [m]
    }

    /// 贴的那一条的开头几个字
    static func words(_ text: String, part: Int?) -> String {
        let all = text.split(separator: Home.split, omittingEmptySubsequences: false)
        let one = part.flatMap { all.indices.contains($0) ? String(all[$0]) : nil } ?? text
        let said = Home.plain(one).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        return said.count > 30 ? String(said.prefix(30)) + "…" : said
    }

    static var on: Bool { UserDefaults.standard.object(forKey: "reactions") as? Bool ?? true }

    static var brief: String {
        guard on else { return "" }
        return "对方给你的话贴了表情，会写在下一句前面的〔〕里，知道就好，不用特意提。你也可以给对方刚说的这句贴一个：在回复最开头写 \(open)😂\(close)，里面只放一个表情符号，对方会看到它贴在自己那句话上；只贴不说话也可以。真有感觉才贴，别每句都贴，办正事的时候不贴。"
    }

    static let open = "<react>", close = "</react>"
    static func tag(_ face: String) -> String { open + face + close }

    /// 开头那个字是表情就留下它，不是就不算（数字、井号在系统里也算「表情」，不认）
    static func face(_ s: String) -> String? {
        guard let c = s.trimmingCharacters(in: .whitespacesAndNewlines).first, let u = c.unicodeScalars.first, u.value > 0xFF, u.properties.isEmoji else { return nil }
        if c.unicodeScalars.count == 1, !u.properties.isEmojiPresentation { return String(c) + "\u{FE0F}" }      // ❤ 这种：不加这个会画成黑白的字
        return String(c)
    }

    /// 它的回复一段段来：只认最开头那一个 <react>😂</react>，挑出来，剩下的照常写。后面正文里再写到的是在讲代码，不动
    nonisolated struct Opening {
        let gate: Bool      // 群里补话的：头一行先写 SAY，标签可能跟在它后面
        private var held = "", open = true, trim = false
        init(gate: Bool = false) { self.gate = gate }

        mutating func feed(_ s: String, final: Bool = false) -> (text: String, face: String?) {
            guard open else {
                guard trim else { return (s, nil) }
                let t = String(s.drop { $0.isWhitespace })      // 表情后面那个换行不留
                if !t.isEmpty { trim = false }
                return (t, nil)
            }
            held += s
            var rest = held.drop { $0.isWhitespace }, head = ""
            if gate {
                let up = rest.uppercased()
                if !final, "SAY".hasPrefix(up) { return ("", nil) }
                if up.hasPrefix("SAY") { head = "SAY\n"; rest = rest.dropFirst(3).drop { " :：\n\r".contains($0) } }
            }
            let tag = Reaction.open
            if !final {      // 还看不出是不是：先等着
                if rest.isEmpty || tag.hasPrefix(rest) { return ("", nil) }
                if rest.hasPrefix(tag), rest.count < 40, rest.range(of: Reaction.close) == nil { return ("", nil) }
            }
            let whole = held
            (held, open) = ("", false)
            guard rest.hasPrefix(tag), let end = rest.range(of: Reaction.close) else { return (whole, nil) }
            let inside = String(rest[..<end.lowerBound].dropFirst(tag.count)).filter { !$0.isWhitespace }
            guard let f = Reaction.face(inside), inside.allSatisfy({ Reaction.face(String($0)) != nil }) else { return (whole, nil) }      // 里面不是表情：照原样写
            let after = String(rest[end.upperBound...].drop { $0.isWhitespace })
            trim = after.isEmpty
            return (head + after, f)
        }
    }

    /// 菜单里那一排只认图：把表情画成图
    @MainActor private static var drawn: [String: UIImage] = [:]
    @MainActor static func image(_ face: String) -> UIImage {
        if let i = drawn[face] { return i }
        let look: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 26)]
        let word = face as NSString
        let i = UIGraphicsImageRenderer(size: word.size(withAttributes: look)).image { _ in word.draw(at: .zero, withAttributes: look) }.withRenderingMode(.alwaysOriginal)
        drawn[face] = i
        return i
    }
}

extension Home {
    /// 对方给 AI 的一句话贴表情。同一个再点一下是拿掉，换一个就换掉。old：这会儿显示在这一条上的（合并显示时，以前贴在别条上的也在这儿）
    func react(_ b: Bubble, _ face: String, part: Int, old: [FaceMark]) {
        let gone = Set(old.map(\.key)).union([FaceMark(face: "", part: part).key]), same = old.contains { $0.by == nil && $0.face == face }
        withAnimation(Motion.pick(Motion.layout)) {
            b.marks.removeAll { $0.by == nil && gone.contains($0.key) }
            if !same { b.marks.append(FaceMark(face: face, part: part)) }
        }
        save()
    }

    /// 这会儿发给 AI 的话里，对方说的最后一句
    var lastHeard: UUID? { live().last(where: { $0.mine && !$0.cue })?.id }

    /// 对方贴了、还没告诉 AI 的：跟着这一句带过去。告诉过没有，看后面的话带没带着它（带着的那句删了，就还算没告诉）
    func untold() -> [FaceNote] {
        guard Reaction.on, !calling else { return [] }
        var last: [String: String] = [:]
        for b in bubbles where b.mine { for f in b.felt { last[f.key] = f.face } }
        var out: [FaceNote] = []
        for b in bubbles where !b.mine {
            for m in b.marks where m.by == nil {
                var n = FaceNote(to: b.id, face: m.face, part: m.part)
                guard last[n.key] != m.face else { continue }
                n.words = Reaction.words(b.text, part: m.part)
                if isGroup { n.who = Crowd.author(b, members: members) }
                out.append(n)
            }
        }
        return out
    }

    /// 写给 AI 看的：「对方给你说的“……”贴了 ❤️」。那句删了、改得没有这几个字了、有忘掉盖住的字：只说贴了，不带字
    func felt(_ b: Bubble, masks: [String: [Range<Int>]], speaker: String?) -> String {
        b.felt.map { f in
            let mine = f.who == nil || f.who == speaker ?? mind?.id      // 群聊退成单聊以后，别家说的还是别家说的
            let who = mine ? "你" : Crowd.name(f.who ?? "", minds: minds)
            var words = f.words ?? ""
            if masks[f.to.uuidString] != nil || bubbles.first(where: { $0.id == f.to }).map({ Reaction.words($0.text, part: f.part) }) != words { words = "" }
            return "〔对方给\(who)" + (words.isEmpty ? "的一句话" : "说的“" + words + "”") + "贴了 \(f.face)〕\n"
        }.joined()
    }
}

/// 长按菜单最上面那一排
struct FaceMenu: View {
    let home: Home      // 菜单是另一层，环境里的不一定带得过去
    let bubble: Bubble
    let part: Int
    let stuck: [FaceMark]      // 这一条上已经贴着的
    let more: () -> Void

    var body: some View {
        let mine = stuck.first?.face
        ControlGroup {
            ForEach(Reaction.row(mine), id: \.self) { f in
                Toggle(isOn: Binding { mine == f } set: { _ in home.react(bubble, f, part: part, old: stuck) }) {
                    Label { Text(f) } icon: { Image(uiImage: Reaction.image(f)) }
                }
            }
            Button("更多表情", systemImage: "plus", action: more)
        }
        .controlGroupStyle(.palette)
        .menuActionDismissBehavior(.enabled)      // 点了就收：开关式的那种，系统平常会让菜单留着
    }
}

/// 贴着的表情：一个小圆片，挂在那句话的下沿
struct FaceChips: View {
    @Environment(Home.self) private var home
    let bubble: Bubble
    let marks: [FaceMark]      // 分条的回复：只给贴在这一条上的

    var body: some View {
        HStack(spacing: 4) {
            ForEach(marks, id: \.key) { m in
                Button { if m.by == nil { home.react(bubble, m.face, part: m.part ?? 0, old: [m]) } } label: {
                    HStack(spacing: 3) {
                        if home.isGroup, let a = home.minds.first(where: { $0.id == m.by }) { Avatar(mind: a, side: 14) }
                        Text(m.face).font(.system(size: 15))
                    }
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(.regularMaterial, in: .capsule)
                    .overlay { Capsule().strokeBorder(.primary.opacity(0.08)) }
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(label(m))
                .accessibilityHint(m.by == nil ? "轻点两下移除" : "")
            }
        }
        .allowsHitTesting(!home.editingChat)
        .transition(.scale(scale: 0.4).combined(with: .opacity))
    }

    private func label(_ m: FaceMark) -> String {
        guard let id = m.by else { return String(localized: "你贴了\(m.face)") }
        let name = home.minds.first { $0.id == id }?.name ?? "AI"
        return String(localized: "\(name)贴了\(m.face)")
    }
}

/// 「更多表情」
struct FaceSheet: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    let bubble: Bubble
    let part: Int
    let stuck: [FaceMark]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 48), spacing: 6)], spacing: 6) {
                    ForEach(Reaction.more, id: \.self) { f in
                        Button {
                            if stuck.first?.face != f { home.react(bubble, f, part: part, old: stuck) }      // 挑的还是原来那个：不动
                            dismiss()
                        } label: { Text(f).font(.system(size: 30)).frame(width: 48, height: 48).contentShape(.rect) }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .navigationTitle("表情回应").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
