import SwiftUI

/// AI 的话拆成一段一段的：正在写的只有最后一段，前面的不用重排，长了也不卡
nonisolated enum Piece: Equatable {
    case text(String), title(String), item(String, String), code(String), quote(String)

    static func split(_ s: String) -> [Piece] {
        var out: [Piece] = [], para: [Substring] = [], code: [Substring]?, said: [Substring] = []
        func flush() {
            if !para.isEmpty { out.append(.text(para.joined(separator: "\n"))) }
            para = []
            if !said.isEmpty { out.append(.quote(said.joined(separator: "\n"))) }
            said = []
        }
        for line in s.split(separator: "\n", omittingEmptySubsequences: false) {
            let t = line.drop { $0 == " " }
            if t.hasPrefix("```") {
                if let c = code { out.append(.code(c.joined(separator: "\n"))); code = nil } else { flush(); code = [] }
            } else if code != nil {
                code?.append(line)
            } else if t.isEmpty || t == "---" {
                flush()
            } else if t.hasPrefix(">") {      // 「> 原话」：引一句再答
                if !para.isEmpty { let keep = said; said = []; flush(); said = keep }
                said.append(t.dropFirst().drop { $0 == " " })
            } else if let m = t.prefixMatch(of: /#{1,6} +/) {
                flush(); out.append(.title(String(t[m.range.upperBound...])))
            } else if let m = t.prefixMatch(of: /[-*] +/) {
                flush(); out.append(.item("•", String(t[m.range.upperBound...])))
            } else if let m = t.prefixMatch(of: /(\d{1,2}(?:[.)](?= )|、)) */) {
                flush(); out.append(.item(String(m.1), String(t[m.range.upperBound...])))
            } else {
                if !said.isEmpty { flush() }
                para.append(line)
            }
        }
        if let c = code { out.append(.code(c.joined(separator: "\n"))) }
        flush()
        return out
    }
}

struct Words: View {
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            ForEach(Array(Piece.split(text).enumerated()), id: \.offset) { PieceView(piece: $0.element) }
        }
    }
}

private struct PieceView: View {
    let piece: Piece

    var body: some View {
        switch piece {
        case .text(let s): line(s)
        case .title(let s): line(s).bold()
        case .item(let mark, let s):
            HStack(alignment: .firstTextBaseline, spacing: 8) { Text(mark).monospacedDigit().foregroundStyle(.secondary); line(s) }
        case .quote(let s):
            HStack(spacing: 10) {
                Capsule().fill(.tint.opacity(0.6)).frame(width: 3)
                line(s).font(.subheadline).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .code(let s):
            ScrollView(.horizontal) { Text(s).font(.callout.monospaced()).padding(14) }
                .scrollIndicators(.hidden)
                .background(.primary.opacity(0.06), in: .rect(cornerRadius: 16))
        }
    }

    private func line(_ s: String) -> some View {
        Text((try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s))
            .lineSpacing(5)
            .fixedSize(horizontal: false, vertical: true)
    }
}
