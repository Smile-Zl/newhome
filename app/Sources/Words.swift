import SwiftUI

/// AI 的话拆成一段一段的：正在写的只有最后一段，前面的不用重排，长了也不卡
/// 认得的写法：段落、# 标题（分大小）、- 和 1. 列表（能缩进）、- [ ] 勾选清单、> 引用、``` 代码块、| 表格 |、--- 分隔线；行里的 **粗** *斜* `代码` [链接]() ~~删~~
nonisolated enum Piece: Equatable {
    case text(String), title(Int, String), item(String, String, Int), code(String, String), quote(String), table([[String]]), rule, act(String), math(String)

    /// 这一行是不是动作、神态：（揉了揉眼睛）、(低头笑)。括号里至少两个汉字，(｀・ω・´) 这种颜文字不算
    static func isAct(_ t: Substring) -> Bool {
        let s = t.trimmingCharacters(in: .whitespaces)
        guard s.count >= 4, let a = s.first, let z = s.last, "（(".contains(a), "）)".contains(z) else { return false }
        let inner = s.dropFirst().dropLast()
        guard !inner.contains(where: { "（()）".contains($0) }) else { return false }
        return inner.filter { $0.unicodeScalars.allSatisfy { (0x4E00...0x9FFF).contains($0.value) } }.count >= 2 || acting(inner)
    }

    /// 英文里常写成动作、神态的动词
    private static let moves: Set<String> = ["smile", "laugh", "nod", "sigh", "grin", "chuckle", "giggle", "smirk", "wink", "blush", "blink", "frown", "pout", "yawn", "shrug", "whisper", "murmur", "mumble", "hum", "gasp", "sniff", "sob", "cry", "pause", "hesitate", "lean", "tilt", "turn", "look", "glance", "gaze", "stare", "peek", "hug", "kiss", "pat", "stroke", "caress", "cuddle", "snuggle", "nuzzle", "squeeze", "rub", "poke", "pinch", "tickle", "tap", "ruffle", "tuck", "wrap", "hold", "reach", "pull", "touch", "brush", "wave", "clap", "stretch", "sit", "stand", "walk", "crouch", "kneel", "shake", "raise", "bow", "wipe", "scratch", "exhale", "inhale"]

    /// 英文写的动作：(smiles)、(leans a little closer)。几个词、只有字母，头两个词里有一个是上面那些动词；(optional)、(shipping included) 这种说明不算
    private static func acting(_ s: Substring) -> Bool {
        let words = s.split(separator: " ")
        guard (1...8).contains(words.count), s.allSatisfy({ $0.isASCII && $0.isLetter || " ,'’.…-".contains($0) }) else { return false }
        if words[0].lowercased().hasPrefix("clear"), words.last?.lowercased() == "throat" { return true }      // (clears throat)
        return words.prefix(2).contains { w in
            let x = w.lowercased().trimmingCharacters(in: .punctuationCharacters)
            if x == "cries" || x == "crying" { return true }
            for tail in ["s", "es", "ing"] where x.hasSuffix(tail) {      // smiles、blushes、smiling、nodding
                let root = String(x.dropLast(tail.count))
                if moves.contains(root) || tail == "ing" && (moves.contains(root + "e") || root.last == root.dropLast().last && moves.contains(String(root.dropLast()))) { return true }
            }
            return false
        }
    }

    /// 这一行是代码块的开头或收尾。「```npm i```」整句写在一行里的不是，后面的话还是话
    static func fenced(_ t: some StringProtocol) -> Bool { t.hasPrefix("```") && !t.drop(while: { $0 == "`" }).contains(where: { $0 == "`" }) }

    private static func formula(_ s: String) -> Piece { .math(s.trimmingCharacters(in: .whitespacesAndNewlines)) }

    /// 用 Tab 缩进的：一个算四格
    private static func tabs(_ s: Substring) -> Substring {
        let n = s.prefix { $0 == "\t" }.count
        return Substring(String(repeating: " ", count: n * 4) + s.dropFirst(n))
    }

    static func split(_ s: String) -> [Piece] {
        var out: [Piece] = [], para: [Substring] = [], code: [Substring]?, lang = "", fence = 3, pad = 0, math: (close: String, got: [Substring])?, said: [Substring] = [], rows: [[String]] = []
        var raw: [Substring] = [], ruled = false      // 表格的原样几行；有没有 | --- | 那行（没有就不是表格）
        var hang = 0      // 最近那条列表缩了几格
        /// 好几行的公式写到收尾没有：收尾后面多个句号不算什么，跟着的话交回去照平常的排
        func shut(_ line: String, _ close: String, _ got: [Substring]) -> Bool {
            let env = close.count > 2      // \\end{…} 要留着
            guard let r = line.hasSuffix(close) ? line.range(of: close, options: .backwards) : line.range(of: close) else { return false }
            let rest = line[r.upperBound...].drop { " 。.，,;；".contains($0) }
            if env, rest.contains("\\") || "+-=".contains(rest.last ?? " ") && !rest.contains(where: { $0 >= "\u{2E80}" }) { return false }      // 后面还接着写公式：两个矩阵相乘；行尾一个加号，下一行接着
            out.append(.formula((got + [Substring(line[..<(env ? r.upperBound : r.lowerBound)])]).joined(separator: "\n")))
            if !rest.isEmpty { para.append(Substring(rest)) }
            return true
        }
        func flush() {
            if !para.isEmpty { out.append(.text(para.joined(separator: "\n"))) }
            para = []
            if !said.isEmpty { out.append(.quote(said.joined(separator: "\n"))) }
            said = []
            if !raw.isEmpty { out.append(ruled ? .table(rows) : .text(raw.joined(separator: "\n"))) }
            (rows, raw, ruled) = ([], [], false)
        }
        for whole in Hold.rows(s) {
            let line = code == nil && whole.first == "\t" ? tabs(whole) : whole
            let t = line.drop { $0 == " " }
            let lead = line.count - t.count, indent = min(lead / 2, 3)
            let ticks = t.prefix { $0 == "`" }.count
            if let (close, got) = math {      // 公式好几行：到收尾为止都是它的
                if shut(t.trimmingCharacters(in: .whitespaces), close, got) { math = nil } else { math = (close, got + [line]) }
                continue
            }
            if code == nil, let m = t.prefixMatch(of: /\\begin\{((?:align|aligned|alignat|equation|gather|gathered|split|cases|array|[pbvBV]?matrix)\*?)\}/) {      // 没用 $$ 包着、直接 \begin{align} 的
                let close = "\\end{" + String(m.1) + "}", all = t.trimmingCharacters(in: .whitespaces)
                flush()
                if !shut(all, close, []) { math = (close, [t]) }
                continue
            }
            let mark: String? = t.hasPrefix("$$") ? "$$" : t.hasPrefix("\\[") ? "\\]" : nil
            if code == nil, let close = mark {
                let rest = t.dropFirst(2).trimmingCharacters(in: .whitespaces)
                if let r = rest.range(of: close) {
                    if rest[r.upperBound...].allSatisfy({ "。.，, ".contains($0) }), Formula.looks(String(rest[..<r.lowerBound]), dollar: false) { flush(); out.append(.formula(String(rest[..<r.lowerBound]))); continue }
                } else if rest.isEmpty || Formula.looks(rest, dollar: false) && rest.contains(where: { "\\^_=".contains($0) }) { flush(); math = (close, rest.isEmpty ? [] : [Substring(rest)]); continue }
            }
            if let c = code {
                // 收尾要跟开头一样多（或更多）的反引号、后面不跟别的：四个包着三个的示例不会提前断
                if ticks >= fence, t.trimmingCharacters(in: .whitespaces).allSatisfy({ $0 == "`" }) { out.append(.code(lang, c.joined(separator: "\n"))); code = nil }
                else { code?.append(line.dropFirst(min(pad, lead))) }      // 列表里的代码块整块缩着：缩的那几格不算代码
            } else if fenced(t) {
                flush(); code = []; fence = ticks; pad = lead; lang = String(t.dropFirst(ticks)).trimmingCharacters(in: .whitespaces)
            } else if t.hasPrefix("|"), t.trimmingCharacters(in: .whitespaces).hasSuffix("|"), t.filter({ $0 == "|" }).count >= 2 {      // 表格：两头都是 |，第二行是 | --- | 才算
                if !para.isEmpty || !said.isEmpty { let keep = (rows, raw, ruled); (rows, raw, ruled) = ([], [], false); flush(); (rows, raw, ruled) = keep }
                let row = t.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\|", with: "\u{1}")      // 格子里写 \| 是真的竖线
                let cells = row.dropFirst().split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\u{1}", with: "|") }
                let body = cells.last?.isEmpty == true ? Array(cells.dropLast()) : cells
                let rule = body.allSatisfy { $0.contains("-") && $0.allSatisfy { "-: ".contains($0) } }
                if rule, raw.count == 1 { ruled = true } else if !rule { rows.append(body) }
                raw.append(line)
            } else if t.isEmpty {
                flush()
            } else if let x = t.first, "-*_".contains(x), t.allSatisfy({ $0 == x || $0 == " " }), t.filter({ $0 == x }).count >= 3 {      // 「---」「* * *」，后面多个空格也算
                flush(); out.append(.rule)
            } else if t.hasPrefix(">") {      // 「> 原话」：引一句再答
                if !para.isEmpty || !raw.isEmpty { let keep = said; said = []; flush(); said = keep }
                let s = t.dropFirst().drop { $0 == " " }      // 引用里的标题、小点：记号不露出来
                if let m = s.prefixMatch(of: /#{1,6} +/) { said.append(s[m.range.upperBound...]) }
                else if let m = s.prefixMatch(of: /[-*+] +/) { said.append(Substring("• " + String(s[m.range.upperBound...]))) }
                else { said.append(s) }
            } else if let m = t.prefixMatch(of: /#{1,6} +|#{2,6}(?=[^# ])/) {      // 「##标题」没空格的也认；单个 # 紧跟着字的是话题，不算
                flush()
                let words = String(t[m.range.upperBound...]).replacing(/[ ]+#+ *$/, with: "")      // 「## 标题 ##」后面那串不要
                out.append(.title(t.prefix { $0 == "#" }.count, words))
            } else if let m = t.prefixMatch(of: /[-*+] +\[( |x|X)\] +/) {
                flush(); hang = lead; out.append(.item(m.1 == " " ? "☐" : "☑", String(t[m.range.upperBound...]), indent))
            } else if let m = t.prefixMatch(of: /[-*+] +/) {
                flush(); hang = lead; out.append(.item(indent == 0 ? "•" : "◦", String(t[m.range.upperBound...]), indent))
            } else if let m = t.prefixMatch(of: /(\d{1,3}(?:[.)](?= )|、)) */) {
                flush(); hang = lead; out.append(.item(String(m.1), String(t[m.range.upperBound...]), indent))
            } else if Piece.isAct(t) {      // 动作、神态单独一行：按外观里定的样子显示
                flush(); out.append(.act(t.trimmingCharacters(in: .whitespaces)))
            } else if para.isEmpty, said.isEmpty, raw.isEmpty, lead >= hang + 2, case .item(let mark, let had, let n)? = out.last {      // 列表里换行接着写的：跟着那一条缩进
                out[out.count - 1] = .item(mark, had.isEmpty ? String(t) : had + "\n" + String(t), n)
            } else {
                if !said.isEmpty || !raw.isEmpty { flush() }
                // 列表里代码块、表格后面接着的话：缩的那几格不要，不然开头空一截
                let inside = lead > 1 && out.suffix(4).contains { if case .item = $0 { true } else { false } }
                para.append(inside ? t : line)
            }
        }
        if let c = code { out.append(.code(lang, c.joined(separator: "\n"))) }
        if let (close, got) = math, !got.isEmpty {      // 没等到收尾：还在写，或者那两个 $ 根本不是公式
            let s = got.joined(separator: "\n")
            if Formula.looks(s, dollar: false) { out.append(.formula(s)) }
            else if close.count > 2 { out.append(.text(String(got[0]))); out += split(got.dropFirst().joined(separator: "\n")) }      // 只是提到这几个字：那一行原样，后面照常
            else { out.append(.text(close == "$$" ? "$$" : "[")); out += split(s) }
        }
        flush()
        return out
    }
}

/// 特别长的一段（贴进来的一篇文章、写了一整章，中间只有单个换行）：在换行处切成几截，一截截排，看着还是一段。
/// 整段当一个 Text 的话，几万字要排好几秒，写的时候每多几个字又从头排一遍
nonisolated enum Stretches {
    static func cut(_ s: String, size: Int = 1800) -> [String] {      // size 按字节数：六百来个汉字
        guard s.utf8.count > size * 3 / 2 else { return [s] }
        var out: [String] = [], now: [Substring] = [], n = 0, open = (stars: 0, ticks: 0, sums: 0)
        for line in Hold.rows(s) {
            now.append(line)
            n += line.utf8.count + 1
            var last: UInt8 = 0
            for b in line.utf8 {      // ** 、`、\( 开了还没收：往后找到收了的那一行再切，不然两头的记号都露出来
                switch (last, b) {
                case (0x2A, 0x2A): open.stars += 1; last = 0
                case (0x5C, 0x28): open.sums += 1; last = 0
                case (0x5C, 0x29): open.sums -= 1; last = 0
                case (0x5C, _): last = 0
                default: if b == 0x60 { open.ticks += 1 }; last = b
                }
            }
            let shut = open.stars % 2 == 0 && open.ticks % 2 == 0 && open.sums == 0
            if n >= size, !line.isEmpty, shut || n >= size * 4 { out.append(now.joined(separator: "\n")); (now, n, open) = ([], 0, (0, 0, 0)) }      // 不在空行后面切：空行留给下一截开头，那一行的高才不会丢
        }
        if now.contains(where: { !$0.isEmpty }) || out.isEmpty { out.append(now.joined(separator: "\n")) } else if !now.isEmpty { out[out.count - 1] += "\n" + now.joined(separator: "\n") }
        return out
    }
}

/// 自己发的话
struct Mine: View {
    let text: String
    @Environment(\.paint) private var paint
    var body: some View {
        let parts = Stretches.cut(text)
        if parts.count == 1 { Text(Inline.own(text)).lineSpacing(paint.line) } else {
            VStack(alignment: .leading, spacing: paint.line) { ForEach(Array(parts.enumerated()), id: \.offset) { Stretch(text: $0.element, own: true) } }
                .accessibilityElement(children: .combine)
        }
    }
}

private struct Stretch: View {
    let text: String
    var own = false
    @Environment(\.paint) private var paint
    var body: some View {
        Text(own ? Inline.own(text) : Inline.text(text))
            .lineSpacing(paint.line + (own ? 0 : 1))
            .fixedSize(horizontal: false, vertical: true)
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

/// 写到一半的长代码：四十行一截，写好的那几截不再重排（一千行整段排一次要半秒）。写完了还是一整块，长按能整块选
struct Sheets: View {
    let text: String
    nonisolated static let long = 2400      // 按字节数：短的不切
    nonisolated static func cut(_ s: String) -> [String] {
        let rows = s.split(separator: "\n", omittingEmptySubsequences: false)
        return stride(from: 0, to: rows.count, by: 40).map { rows[$0..<min($0 + 40, rows.count)].joined(separator: "\n") }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { ForEach(Array(Sheets.cut(text).enumerated()), id: \.offset) { Sheet(text: $0.element) } }
    }
    private struct Sheet: View {
        let text: String
        var body: some View { Text(text).font(.ui(.callout).monospaced()) }
    }
}

private struct PieceView: View {
    let piece: Piece
    @Environment(\.paint) private var paint
    @Environment(\.flowing) private var flowing
    @State private var copied = false

    var body: some View {
        switch piece {
        case .text(let s):
            let parts = Stretches.cut(s)
            if parts.count == 1 { line(s) } else {
                VStack(alignment: .leading, spacing: paint.line + 1) { ForEach(Array(parts.enumerated()), id: \.offset) { Stretch(text: $0.element) } }
                    .accessibilityElement(children: .combine)
            }
        case .act(let s):
            let bare = String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)      // 小字、斜体已经看得出是动作：括号不要了
            switch paint.act {
            case "plain": line(s)      // 跟正文一样：留着括号，不然分不出
            case "italic": line(bare).modifier(Oblique()).foregroundStyle(.secondary)
            case "smallItalic": line(bare).modifier(Oblique(style: .footnote)).foregroundStyle(.secondary)
            case "hide": EmptyView()
            default: line(bare).font(.ui(.footnote)).foregroundStyle(.secondary)
            }
        case .title(let level, let s): line(s).font(level == 1 ? Font.ui(.title3).bold() : level == 2 ? Font.ui(.headline) : Font.ui(.body).bold()).padding(.top, level <= 2 ? 4 : 0)
        case .item(let mark, let s, let indent):
            HStack(alignment: .firstTextBaseline, spacing: 8) { Text(mark).monospacedDigit().foregroundStyle(.secondary); line(s) }
                .padding(.leading, CGFloat(indent) * 18)
        case .quote(let s):
            HStack(spacing: 10) {
                Capsule().fill(.tint.opacity(0.6)).frame(width: 3)
                line(s).font(.ui(.subheadline)).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .math(let s):      // 单独占一行的公式：太长就横着滑
            ScrollView(.horizontal) { Text(Formula.text(s)).lineSpacing(6).fixedSize().padding(.vertical, 4) }
                .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        case .rule:
            Divider().padding(.vertical, 4)
        case .table(let rows):
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                        GridRow { ForEach(Array(r.enumerated()), id: \.offset) { _, c in line(c).font(i == 0 ? Font.ui(.subheadline).bold() : Font.ui(.subheadline)) } }
                        if i == 0, rows.count > 1 { Divider().gridCellUnsizedAxes(.horizontal) }
                    }
                }
                .padding(14)
            }
            .scrollIndicators(.hidden)
            .card()
        case .code(let lang, let s):
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    if !lang.isEmpty { Text(lang).font(.ui(.caption).monospaced()).foregroundStyle(.secondary) }
                    Spacer()
                    Button { UIPasteboard.general.string = s; copied = true } label: {
                        Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc").font(.ui(.caption))
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .task(id: copied) { if copied { try? await Task.sleep(for: .seconds(2)); copied = false } }
                }
                .padding(.horizontal, 14).padding(.top, 10)
                ScrollView(.horizontal) {
                    if flowing, s.utf8.count > Sheets.long { Sheets(text: s).padding(14) } else { Text(s).font(.ui(.callout).monospaced()).textSelection(.enabled).padding(14) }
                }
                    .scrollIndicators(.hidden)
            }
            .card(strong: true)
        }
    }

    private func line(_ s: String) -> some View {
        Text(Inline.text(s))
            .lineSpacing(paint.line + 1)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// 斜体：中文字体本来就没有斜体，.italic() 对中文不起作用。自己把字形斜过来（12°），跟着字号缩放
struct Oblique: ViewModifier {
    @Environment(\.dynamicTypeSize) private var size
    var style: UIFont.TextStyle = .body

    func body(content: Content) -> some View {
        let pt = UIFontMetrics(forTextStyle: style).scaledValue(for: UIFont.preferredFont(forTextStyle: style, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)).pointSize, compatibleWith: UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size)))
        let base = UIFont(name: "PingFangSC-Regular", size: pt) ?? .systemFont(ofSize: pt)      // 系统字体里没有汉字（是借苹方显示的），斜不过去：直接用苹方
        let slant = base.fontDescriptor.withMatrix(CGAffineTransform(a: 1, b: 0, c: 0.21, d: 1, tx: 0, ty: 0))
        content.font(Font(UIFont(descriptor: slant, size: pt)))
    }
}
