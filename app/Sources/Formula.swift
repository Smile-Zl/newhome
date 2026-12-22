import SwiftUI

/// AI 写的数学公式（LaTeX）排成看得懂的字：分数写成 a/b，上下标抬高放低，希腊字母、符号换成真的。
/// 不求印刷的样子，只求不露一堆 \frac{}{}；不认得的命令原样留名字
nonisolated struct Formula {
    /// 一小截：抬高（1）、放低（-1）还是平着；是不是变量（斜着写）
    struct Run: Equatable { var s: String; var lift = 0; var lean = false }

    static func runs(_ s: String) -> [Run] {
        var f = Formula(c: Array(s.trimmingCharacters(in: .whitespacesAndNewlines)))
        return f.parse(nil)
    }

    static func text(_ s: String) -> AttributedString {
        var out = AttributedString()
        for r in runs(s) {
            var a = AttributedString(r.s)
            if r.lean { a.inlinePresentationIntent = .emphasized }
            if r.lift != 0 {
                a.swiftUI.font = .caption
                a.swiftUI.baselineOffset = r.lift > 0 ? 6 : -4
            }
            out += a
        }
        return out
    }

    /// 只要字（念出来、预览用）：上下标能换成小字的换，换不了的写 ^( )
    static func flat(_ s: String) -> String {
        var out = "", i = 0
        let all = runs(s)
        while i < all.count {
            let lift = all[i].lift
            var t = ""
            while i < all.count, all[i].lift == lift { t += all[i].s; i += 1 }
            if lift == 0 { out += t; continue }
            let book = lift > 0 ? ups : downs, small = t.compactMap { book[$0] }
            if small.count == t.count { out += String(small); continue }
            out += lift > 0 ? "^" : "_"
            out += t.count == 1 ? t : "(\(t))"
        }
        return out
    }

    /// 像不像公式：$ 号中间夹着的可能只是两个价钱
    static func looks(_ s: String, dollar: Bool) -> Bool {
        guard let a = s.first, let z = s.last, !s.contains("\n\n") else { return false }
        let bare = s.replacing(/\\(text|mathrm|mbox|textbf)\s*\{[^}]*\}/, with: "\\"), han = bare.unicodeScalars.contains { (0x2E80...0x9FFF).contains($0.value) || (0xFF00...0xFFEF).contains($0.value) }
        if han { return !dollar && bare.contains(where: { "\\^_=".contains($0) }) }
        guard dollar else { return true }
        guard !a.isWhitespace, !z.isWhitespace, s.count <= 400 else { return false }
        return s.contains(where: { $0.isLetter || $0 == "\\" })
    }

    // MARK: 认

    private var c: [Character], i = 0
    private init(c: [Character]) { self.c = c }

    private mutating func parse(_ stop: Character?) -> [Run] {
        var out: [Run] = []
        while i < c.count {
            let x = c[i]
            if x == stop { i += 1; return out }
            switch x {
            case "{": i += 1; out += parse("}")
            case "}", "$": i += 1
            case "^", "_":
                i += 1
                let a = atom(), t = a.map(\.s).joined()
                if x == "^", t == "∘" || t == "°" { out.append(Run(s: "°")) } else if x == "^", !t.isEmpty, t.allSatisfy({ $0 == "′" }) { out.append(Run(s: t)) }
                else { out += a.map { Run(s: $0.s.trimmingCharacters(in: .whitespaces), lift: x == "^" ? 1 : -1, lean: $0.lean) } }
            case "'": i += 1; out.append(Run(s: "′"))
            case "&": i += 1; out.append(Run(s: "  "))
            case "~": i += 1; out.append(Run(s: " "))
            case "\\": out += command(after: out)
            case "=", "+", "<", ">": i += 1; Formula.join(&out, String(x))
            case "-": i += 1; Formula.join(&out, "−")
            case ",": i += 1; out.append(Run(s: ", "))
            default:
                i += 1
                if x.isWhitespace { continue }
                out.append(Run(s: String(x), lean: x.isASCII && x.isLetter))
            }
        }
        return out
    }

    /// 上下标、命令后面跟着的那一样：花括号里的一组，或者单独一个
    private mutating func atom() -> [Run] {
        while i < c.count, c[i].isWhitespace { i += 1 }
        guard i < c.count else { return [] }
        if c[i] == "{" { i += 1; return parse("}") }
        if c[i] == "\\" { return command(after: []) }
        let x = c[i]
        i += 1
        return x == "'" ? [Run(s: "′")] : [Run(s: x == "-" ? "−" : String(x), lean: x.isASCII && x.isLetter)]
    }

    /// 紧后面还跟着字母、数字、求和号这些：分数后面空一格，1/n∑ 不会看成 n∑ 分之一
    private var rubs: Bool {
        var k = i
        while k < c.count, c[k].isWhitespace { k += 1 }
        guard k < c.count else { return false }
        if c[k] != "\\" { return c[k].isLetter || c[k].isNumber }
        let name = String(c[(k + 1)...].prefix { $0.isASCII && $0.isLetter })
        return !name.isEmpty && Formula.links[name] == nil && !["right", "end", "quad", "qquad", "cdot", "tag", "bigr", "Bigr", "biggr", "Biggr"].contains(name)
    }

    /// 花括号里原样的字（\text{……}）
    private mutating func raw() -> String {
        while i < c.count, c[i].isWhitespace { i += 1 }
        guard i < c.count, c[i] == "{" else { return "" }
        var depth = 0, t = ""
        while i < c.count {
            let x = c[i]
            i += 1
            if x == "{" { depth += 1; if depth == 1 { continue } }
            if x == "}" { depth -= 1; if depth == 0 { break } }
            t.append(x)
        }
        return t
    }

    /// 等号、加号两边空一格；开头的、括号后面的负号贴着写
    private static func join(_ out: inout [Run], _ op: String) {
        guard let last = out.last(where: { !$0.s.isEmpty })?.s.last, !"([{ \n=<>+−×÷·≤≥≠≈".contains(last) else { out.append(Run(s: op == "−" || op == "+" ? op : op + " ")); return }
        out.append(Run(s: " " + op + " "))
    }

    /// 分子分母、根号里：不止一样东西的加上括号，免得看错先后
    private static func wrap(_ a: [Run]) -> [Run] {
        let t = a.filter { $0.lift == 0 }.map(\.s).joined()
        guard t.count > 1, !t.allSatisfy({ $0.isNumber || $0 == "." }), !t.allSatisfy(\.isLetter) || t.count > 3 else { return a }
        if t.first == "(", t.last == ")", !t.dropFirst().dropLast().contains(where: { "()".contains($0) }) { return a }
        return [Run(s: "(")] + a + [Run(s: ")")]
    }

    private mutating func command(after out: [Run]) -> [Run] {
        i += 1
        guard i < c.count else { return [] }
        let x = c[i]
        guard x.isASCII, x.isLetter else {
            i += 1
            switch x {
            case "\\":
                if i < c.count, c[i] == "[", let end = c[i...].firstIndex(of: "]"), end - i < 8 { i = end + 1 }      // \\[4pt]：换行顺便写的行距
                return [Run(s: "\n")]
            case ",", ";", ":", " ", ">": return [Run(s: " ")]
            case "!", "(", ")", "[", "]": return []
            case "|": return [Run(s: "‖")]
            default: return [Run(s: String(x))]
            }
        }
        var name = ""
        while i < c.count, c[i].isASCII, c[i].isLetter { name.append(c[i]); i += 1 }
        if i < c.count, c[i] == "*" { i += 1 }
        switch name {
        case "frac", "dfrac", "tfrac", "cfrac":
            let a = atom(), b = atom()
            var r = Formula.wrap(a)
            r.append(Run(s: "/"))
            r += Formula.wrap(b)
            if rubs { r.append(Run(s: " ")) }
            return r
        case "binom", "dbinom", "tbinom":
            let a = atom(), b = atom()
            var r = [Run(s: "C(")]
            r += a
            r.append(Run(s: ", "))
            r += b
            r.append(Run(s: ")"))
            return r
        case "sqrt":
            var n: [Run] = []
            if i < c.count, c[i] == "[" { i += 1; n = parse("]").map { Run(s: $0.s, lift: 1, lean: $0.lean) } }
            n.append(Run(s: "√"))
            return n + Formula.wrap(atom())
        case "text", "mbox", "textrm", "textbf", "textit", "textsf", "texttt": return [Run(s: raw())]
        case "mathrm", "operatorname", "mathbf", "boldsymbol", "bm", "mathcal", "mathscr", "mathfrak", "mathsf", "mathtt", "mathit", "ce":
            return atom().map { Run(s: $0.s, lift: $0.lift) }
        case "mathbb": return atom().map { Run(s: String($0.s.map { Formula.sets[$0] ?? $0 }), lift: $0.lift) }
        case "left", "right", "middle", "big", "Big", "bigg", "Bigg", "bigl", "bigr", "Bigl", "Bigr", "biggl", "biggr", "Biggl", "Biggr":
            if i < c.count, c[i] == "." { i += 1 }
            return []
        case "bar", "overline", "hat", "widehat", "vec", "overrightarrow", "dot", "ddot", "tilde", "widetilde", "underline":
            return Formula.crown(atom(), name)
        case "tag": return [Run(s: "  (" + raw() + ")")]
        case "label", "color", "hspace", "vspace", "phantom": _ = raw(); return []
        case "textcolor": _ = raw(); return atom()
        case "begin": return table(raw())
        case "end": _ = raw(); return []
        case "displaystyle", "textstyle", "scriptstyle", "limits", "nolimits", "boxed", "underbrace", "overbrace", "hline", "nonumber", "notag", "rm", "bf", "it": return []
        case "quad", "qquad": return [Run(s: "  ")]
        case "not":
            let a = atom()
            return a.map(\.s).joined().trimmingCharacters(in: .whitespaces) == "=" ? [Run(s: " ≠ ")] : a + [Run(s: "\u{338}")]
        default:
            if let s = Formula.links[name] {
                var last = Array(out.suffix(1))
                let n = last.count
                Formula.join(&last, s)
                return Array(last.dropFirst(n))
            }
            if let s = Formula.signs[name] { return [Run(s: s)] }
            // sin、log 这些，和不认得的：正着写，跟前后的字母隔开
            let tight = out.last.map { $0.lift == 0 && ($0.s.last.map { $0.isLetter || $0.isNumber } ?? false) } ?? false
            var k = i
            while k < c.count, c[k].isWhitespace { k += 1 }
            let open = k < c.count && (c[k].isLetter || c[k].isNumber || c[k] == "\\")
            if tight { name = " " + name }
            if open { name += " " }
            return [Run(s: name)]
        }
    }

    /// 矩阵、方程组、对齐的几行：一行一行写，两边补上括号
    private mutating func table(_ kind: String) -> [Run] {
        let env = kind.replacingOccurrences(of: "*", with: "")
        if ["array", "tabular"].contains(env) { _ = raw() }
        let mark = Array("\\end{" + kind + "}")
        var end = i
        while end < c.count, !c[end...].starts(with: mark) { end += 1 }
        var body = Array(c[i..<end])
        if !["array", "tabular", "cases"].contains(env), !env.hasSuffix("matrix") { body = body.enumerated().filter { $0.element != "&" || $0.offset > 0 && body[$0.offset - 1] == "\\" }.map(\.element) }      // 只为对齐写的 &：不留空
        var f = Formula(c: body)
        i = min(c.count, end + mark.count)
        var rows: [[Run]] = [[]]
        for r in f.parse(nil) { if r.s == "\n" { rows.append([]) } else { rows[rows.count - 1].append(r) } }
        rows.removeAll { $0.allSatisfy { $0.s.allSatisfy(\.isWhitespace) } }
        let (a, z): (String, String) = switch env {
        case "pmatrix": ("( ", " )")
        case "bmatrix", "Bmatrix": ("[ ", " ]")
        case "vmatrix", "Vmatrix": ("| ", " |")
        default: ("", "")
        }
        var out: [Run] = []
        for (n, r) in rows.enumerated() {
            if n > 0 { out.append(Run(s: "\n")) }
            out.append(Run(s: env == "cases" ? (n == 0 ? "{ " : "   ") : a))
            out += r
            out.append(Run(s: z))
        }
        return out.filter { !$0.s.isEmpty }
    }

    /// 头上的横线、箭头、点：横线每个字都有，别的只在最后一个字上
    private static func crown(_ a: [Run], _ name: String) -> [Run] {
        let m = ["bar": "\u{304}", "overline": "\u{305}", "hat": "\u{302}", "widehat": "\u{302}", "vec": "\u{20D7}", "overrightarrow": "\u{20D7}", "dot": "\u{307}", "ddot": "\u{308}", "tilde": "\u{303}", "widetilde": "\u{303}", "underline": "\u{332}"][name] ?? ""
        if ["overline", "underline"].contains(name) { return a.map { Run(s: $0.s.map { String($0) + m }.joined(), lift: $0.lift, lean: $0.lean) } }
        var a = a
        if let k = a.indices.last { a[k].s += m }
        return a
    }

    private static let sets: [Character: Character] = ["R": "ℝ", "N": "ℕ", "Z": "ℤ", "Q": "ℚ", "C": "ℂ", "P": "ℙ", "E": "𝔼", "H": "ℍ"]
    /// 两边要空一格的
    private static let links: [String: String] = [
        "times": "×", "div": "÷", "pm": "±", "mp": "∓", "leq": "≤", "le": "≤", "leqslant": "≤", "geq": "≥", "ge": "≥", "geqslant": "≥", "neq": "≠", "ne": "≠", "approx": "≈", "equiv": "≡", "sim": "∼", "simeq": "≃", "cong": "≅", "propto": "∝",
        "ll": "≪", "gg": "≫", "to": "→", "rightarrow": "→", "longrightarrow": "→", "leftarrow": "←", "leftrightarrow": "↔", "Rightarrow": "⇒", "implies": "⇒", "Longrightarrow": "⇒", "Leftarrow": "⇐", "iff": "⇔", "Leftrightarrow": "⇔", "mapsto": "↦",
        "in": "∈", "notin": "∉", "ni": "∋", "subset": "⊂", "subseteq": "⊆", "supset": "⊃", "supseteq": "⊇", "cup": "∪", "cap": "∩", "land": "∧", "wedge": "∧", "lor": "∨", "vee": "∨", "oplus": "⊕", "otimes": "⊗", "perp": "⊥", "parallel": "∥", "mid": "|", "setminus": "∖", "lt": "<", "gt": ">",
    ]
    private static let signs: [String: String] = [
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ε", "varepsilon": "ε", "zeta": "ζ", "eta": "η", "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ", "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ", "pi": "π", "varpi": "ϖ", "rho": "ρ", "sigma": "σ", "varsigma": "ς", "tau": "τ", "upsilon": "υ", "phi": "φ", "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω",
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ", "Pi": "Π", "Sigma": "Σ", "Upsilon": "Υ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        "cdot": "·", "sum": "∑", "prod": "∏", "int": "∫", "iint": "∬", "iiint": "∭", "oint": "∮", "partial": "∂", "nabla": "∇", "infty": "∞", "forall": "∀", "exists": "∃", "nexists": "∄", "emptyset": "∅", "varnothing": "∅", "angle": "∠", "triangle": "△", "degree": "°", "circ": "∘", "prime": "′", "because": "∵", "therefore": "∴",
        "ldots": "…", "dots": "…", "cdots": "⋯", "vdots": "⋮", "ddots": "⋱", "langle": "⟨", "rangle": "⟩", "lfloor": "⌊", "rfloor": "⌋", "lceil": "⌈", "rceil": "⌉", "lvert": "|", "rvert": "|", "vert": "|", "lVert": "‖", "rVert": "‖", "Vert": "‖", "lbrace": "{", "rbrace": "}",
        "ell": "ℓ", "hbar": "ℏ", "Re": "ℜ", "Im": "ℑ", "aleph": "ℵ", "neg": "¬", "lnot": "¬", "star": "⋆", "ast": "∗", "bullet": "•", "dagger": "†", "uparrow": "↑", "downarrow": "↓", "checkmark": "✓", "square": "□", "blacksquare": "■", "bmod": " mod ", "backslash": "\\",
    ]
    private static let ups: [Character: Character] = ["0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹", "+": "⁺", "−": "⁻", "n": "ⁿ", "i": "ⁱ"]
    private static let downs: [Character: Character] = ["0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄", "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉", "+": "₊", "−": "₋", "n": "ₙ", "i": "ᵢ", "x": "ₓ"]
}
