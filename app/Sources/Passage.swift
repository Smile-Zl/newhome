import SwiftUI

/// 长按消息 →「选择文字」：只复制其中几个字
struct Passage: Identifiable {
    let id = UUID()
    let text: String

    /// 自己说的原样；AI 说的跟看到的一样，星号、井号这些记号不露出来。hide：外观里选了不显示动作描写
    init(_ s: String, mine: Bool, hide: Bool) { text = mine ? s : Passage.bare(Home.plain(s), hide: hide) }

    nonisolated static func bare(_ s: String, hide: Bool = false) -> String {
        func line(_ t: String) -> String { String(Inline.text(t, flat: true).characters) }
        var out = "", wasItem = false
        for p in Piece.split(s) {
            var isItem = false
            let now: String
            switch p {
            case .text(let t), .quote(let t), .title(_, let t): now = line(t)
            case .act(let t):
                if hide { continue }
                now = t
            case .code(_, let t): now = t
            case .item(let mark, let t, let indent):
                now = String(repeating: "    ", count: indent) + mark + " " + line(t)
                isItem = true
            case .table(let rows): now = rows.map { $0.map(line).joined(separator: "\t") }.joined(separator: "\n")
            case .math(let t): now = Formula.flat(t)
            case .rule: continue
            }
            if !out.isEmpty { out += wasItem && isItem ? "\n" : "\n\n" }
            out += now
            wasItem = isItem
        }
        return out
    }
}

struct SelectSheet: View {
    @Environment(\.dismiss) private var dismiss
    let text: String

    var body: some View {
        NavigationStack {
            Selectable(text: text).ignoresSafeArea(.container, edges: .bottom)
                .navigationTitle("选择文字").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// 系统的文字框，只能选不能改。SwiftUI 的 textSelection 在 iPhone 上只能整段复制，选不了几个字
private struct Selectable: UIViewRepresentable {
    let text: String

    final class Last { var font: UIFont? }      // 上次用的字体：文字框里的中文会被系统换成苹方，不能拿它的来比
    func makeCoordinator() -> Last { Last() }

    func makeUIView(context: Context) -> UITextView {
        let v = UITextView()
        v.isEditable = false
        v.backgroundColor = .clear
        v.alwaysBounceVertical = true
        v.textContainerInset = UIEdgeInsets(top: 8, left: 16, bottom: 32, right: 16)
        v.accessibilityIdentifier = "选择文字.正文"
        return v
    }

    func updateUIView(_ v: UITextView, context: Context) {
        let size = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(context.environment.dynamicTypeSize))
        let face = FontFace.now.flatMap { UIFont(name: $0, size: 17) } ?? UIFont.systemFont(ofSize: 17)
        let font = UIFontMetrics(forTextStyle: .body).scaledFont(for: face, compatibleWith: size)
        guard context.coordinator.font != font else { return }      // 没换字号就不重排：重排会把正选着的那几个字丢掉
        context.coordinator.font = font
        let gap = NSMutableParagraphStyle()
        gap.lineSpacing = 5
        v.attributedText = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor.label, .paragraphStyle: gap])
    }
}
