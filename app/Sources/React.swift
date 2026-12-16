import SwiftUI

/// 贴在一句话上的一个表情
nonisolated struct FaceMark: Codable, Equatable, Sendable {
    var face: String
    var by: String?      // 哪个 AI 贴的；nil 是对方自己
    var part: Int?       // 分条的回复：贴在第几条上
    var told: Bool?      // 已经跟着哪句话告诉过 AI 了
    var key: String { (by ?? "") + "|\(part ?? 0)" }
}

/// 跟着对方下一句告诉 AI 的：给哪句贴了什么。只记编号，那句的字发的时候现取（忘掉、盖住的字不会从这儿漏出去）
nonisolated struct FaceNote: Codable, Equatable, Sendable {
    var to: UUID
    var face: String
    var part: Int?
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

    /// 它写出来的字一段段来，把 <react>😂</react> 挑出来，剩下的照常写。标签只来了半截的先留在 held 里，等后面的
    static func sift(_ held: inout String, _ s: String, final: Bool = false) -> (text: String, faces: [String]) {
        var left = held + s, out = "", faces: [String] = []
        held = ""
        while let a = left.range(of: open) {
            let after = left[a.upperBound...]
            if let b = after.range(of: close) {
                let inside = String(after[..<b.lowerBound])
                out += left[..<a.lowerBound]
                if let f = face(inside) { faces.append(f) } else if !inside.isEmpty { out += open + inside + close }      // 里面不是表情（多半是在讲代码）：照原样写
                left = String(after[b.upperBound...])
            } else if !final, after.count < 24 {
                out += left[..<a.lowerBound]
                held = String(left[a.lowerBound...])
                return (out, faces)
            } else {      // 一直没收尾：当平常的字
                out += left[..<a.upperBound]
                left = String(after)
            }
        }
        if !final, let k = (1..<open.count).reversed().first(where: { left.hasSuffix(String(open.prefix($0))) }) {      // 末尾是半个标签
            held = String(left.suffix(k))
            left = String(left.dropLast(k))
        }
        return (out + left, faces)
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
    /// 对方给一句话贴表情。同一个再点一下是拿掉，换一个就换掉
    func react(_ b: Bubble, _ face: String, part: Int?) {
        let had = b.marks.first { $0.by == nil && $0.part == part }?.face
        withAnimation(Motion.pick(Motion.layout)) {
            b.marks.removeAll { $0.by == nil && $0.part == part }
            if had != face { b.marks.append(FaceMark(face: face, part: part)) }
        }
        save()
    }

    /// 它给对方刚说的那句贴了一个：贴在它这段回复前面最近的那句上，一家一句只留一个
    func pinned(_ face: String, from b: Bubble) {
        guard Reaction.on, !calling, let i = bubbles.firstIndex(where: { $0 === b }), let m = bubbles[..<i].last(where: \.mine), !m.cue else { return }
        withAnimation(Motion.pick(Motion.layout)) {
            m.marks.removeAll { $0.by == b.who }
            m.marks.append(FaceMark(face: face, by: b.who))
        }
    }

    /// 对方贴了、还没告诉 AI 的：跟着这一句带过去
    func untold() -> [FaceNote] {
        var out: [FaceNote] = []
        for b in bubbles where !b.mine {
            for i in b.marks.indices where b.marks[i].by == nil && b.marks[i].told != true {
                out.append(FaceNote(to: b.id, face: b.marks[i].face, part: b.marks[i].part))
                b.marks[i].told = true
            }
        }
        return out
    }

    /// 写给 AI 看的：「对方给你说的“……”贴了 ❤️」
    func felt(_ b: Bubble, in shown: [Bubble], masks: [String: [Range<Int>]], speaker: String?) -> String {
        b.felt.map { f in
            guard let t = shown.first(where: { $0.id == f.to }) else { return "〔对方给前面的一句话贴了 \(f.face)〕\n" }
            let who = speaker.map { s in Crowd.author(t, members: members) == s ? "你" : Crowd.name(Crowd.author(t, members: members), minds: minds) } ?? "你"
            let all = Talk.pieces(Vault.cover(t.text, masks[t.id.uuidString] ?? []), hideActs: look.act == "hide")
            let said = all[min(max(0, f.part ?? 0), all.count - 1)].split(whereSeparator: \.isNewline).joined(separator: " ")
            let words = said.isEmpty ? "的那句" : "说的“" + (said.count > 30 ? String(said.prefix(30)) + "…" : said) + "”"
            return "〔对方给\(who)\(words)贴了 \(f.face)〕\n"
        }.joined()
    }
}

/// 长按菜单最上面那一排
struct FaceMenu: View {
    let home: Home      // 菜单是另一层，环境里的不一定带得过去
    let bubble: Bubble
    let part: Int
    let more: () -> Void

    var body: some View {
        let mine = bubble.marks.first { $0.by == nil && $0.part == part }?.face
        ControlGroup {
            ForEach(Reaction.row(mine), id: \.self) { f in
                Toggle(isOn: Binding { mine == f } set: { _ in home.react(bubble, f, part: part) }) {
                    Label { Text(f) } icon: { Image(uiImage: Reaction.image(f)) }
                }
            }
            Button("更多表情", systemImage: "plus", action: more)
        }
        .controlGroupStyle(.palette)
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
                Button { if m.by == nil { home.react(bubble, m.face, part: m.part) } } label: {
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
        guard let id = m.by else { return "你贴了" + m.face }
        return (home.minds.first { $0.id == id }?.name ?? "AI") + "贴了" + m.face
    }
}

/// 「更多表情」
struct FaceSheet: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    let bubble: Bubble
    let part: Int

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 48), spacing: 6)], spacing: 6) {
                    ForEach(Reaction.more, id: \.self) { f in
                        Button {
                            home.react(bubble, f, part: part)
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
