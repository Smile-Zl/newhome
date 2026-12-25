import SwiftUI

/// 一行字里的 **粗** *斜* `代码` [链接]() ~~删~~，交给系统认。
/// 系统照英文的规矩来，中文里有三样会认错，自己来：
/// 星号挨着标点、另一边又是字，它不当记号（「**注意：**请先」「他说**“好”**的」会把星号原样露出来）；
/// 「100*3，200*2」里的乘号被当成斜体吃掉；「周一~周五，9点~18点」里的波浪号可能被当成删除线
nonisolated enum Inline {
    /// flat：只要字（选文字用），公式的上下标换成真的小字「²」，不靠抬高放低
    static func text(_ raw: String, flat: Bool = false) -> AttributedString {
        let s = fenced(uncited(raw))      // 先圈好网址再认星号：「**https://a.com**然后」的收尾才对得上
        guard s.contains(where: { "*~$\\".contains($0) }) else { return plain(s) }
        let c = Array(s)
        var out = AttributedString(), buf = "", i = 0, drop = -1, shut = -1      // 要去掉的、系统认得的那一对，收尾在哪
        while i < c.count {
            let x = c[i], n = "*~`".contains(x) ? run(c, i) : 1      // 别的字不数：几万个一样的字连着，每个都从头数一遍会卡死
            if i == drop { i += n; continue }
            if x == "$" || x == "\\", !link(c, i), let m = math(c, i), !linked(buf, c, m.end) { out += plain(buf) + (flat ? AttributedString(Formula.flat(m.text)) : Formula.text(m.text)); (buf, i) = ("", m.end); continue }
            if x == "\\", i + 1 < c.count { buf += String(c[i...(i + 1)]); i += 2; continue }
            if x == "`" { let end = code(c, i, n); buf += String(c[i..<end]); i = end; continue }      // 代码里的不算
            if x == "~" { buf += n == 1 && !link(c, i) ? "\\~" : String(repeating: "~", count: n); i += n; continue }
            guard x == "*" else { buf.append(x); i += 1; continue }
            if times(c, i, n) { buf += link(c, i) ? "*" : "\\*"; i += 1; continue }
            if i <= shut { buf += String(repeating: "*", count: n); i += n; continue }      // 在系统认得的那一对里头（连同收尾）：原样
            guard n <= 3, !gap(c, i + n), let end = close(c, i + n, n) else { buf += String(repeating: "*", count: n); i += n; continue }
            // 里头夹着公式的不能留给系统：公式要单独排，一拆开两头的星号就露出来了（「**答案是 $x=2$**」）
            if !sums(c, i + n, end), seen(c[i + n], gap(c, i - 1) ? nil : c[i - 1]), seen(c[end - 1], gap(c, end + n) ? nil : c[end + n]) { buf += String(c[i..<(i + n)]); (shut, i) = (end, i + n); continue }      // 系统认得的留给它
            if linked(buf, c, end) { drop = end; i += n; continue }      // 在 [链接]() 的字里：拆开链接就断了，只去掉星号
            out += plain(buf) + strong(text(String(c[(i + n)..<end]), flat: flat), n)
            (buf, i) = ("", end + n)
        }
        return out + plain(buf)
    }

    /// 智谱自己联网搜的，话里夹着「[来源：ref_1]」「[ref_2]」，点不开也看不出是哪儿：去掉
    static func uncited(_ s: String) -> String {
        guard s.contains("ref_") else { return s }
        return beside(s) { $0.replacing(/[ ]?[\[【](?:来源[:：][ ]?)?ref_\d+(?:[,，、; ]+ref_\d+)*[\]】](?!\()/, with: "") }      // 后面跟着 (网址) 的是链接，留着
    }

    /// 只动代码外面的字：`<br>` 这样写在代码里的是在讲它，原样留着
    static func beside(_ s: String, _ change: (String) -> String) -> String {
        guard s.contains("`") else { return change(s) }
        let c = Array(s)
        var out = "", buf = "", i = 0
        while i < c.count {
            guard c[i] == "`" else { buf.append(c[i]); i += 1; continue }
            let end = code(c, i, run(c, i))
            out += change(buf) + String(c[i..<end])
            (buf, i) = ("", end)
        }
        return out + change(buf)
    }

    /// 自己发的话：记号原样留着，只让网址点得开
    static func own(_ s: String) -> AttributedString {
        guard s.contains("://") else { return AttributedString(s) }
        let c = Array(s)
        var out = AttributedString(), buf = "", i = 0
        while i < c.count {
            guard let end = url(c, i), let u = URL(string: String(c[i..<end])) else { buf.append(c[i]); i += 1; continue }
            var a = AttributedString(String(c[i..<end]))
            a.link = u
            a.underlineStyle = Text.LineStyle.single
            out += AttributedString(buf) + a
            (buf, i) = ("", end)
        }
        return out + AttributedString(buf)
    }

    /// 网址换成别的话（念的时候用）：只换网址那一截，后面紧跟着的中文留着
    static func unlinked(_ s: String, _ word: String) -> String {
        guard s.contains("://") else { return s }
        let c = Array(s)
        var out = "", i = 0
        while i < c.count { if let end = url(c, i) { out += word; i = end } else { out.append(c[i]); i += 1 } }
        return out
    }

    /// 裸网址用 <> 圈起来。系统一直认到空格为止：「https://a.com，里面有」会把后面的话也当成网址，点了打不开
    private static func fenced(_ s: String) -> String {
        guard s.contains("://") else { return s }
        let c = Array(s)
        var out = "", i = 0
        while i < c.count {
            if c[i] == "`" { let end = code(c, i, run(c, i)); out += String(c[i..<end]); i = end; continue }      // 代码里的不动
            guard let end = url(c, i) else { out.append(c[i]); i += 1; continue }
            let one = String(c[i..<end])
            // 已经是链接的不动：[字](网址)、<网址>、网页写法里引号括着的，还有 [ ] 里头的字
            let made = out.hasSuffix("](") || out.hasSuffix("<") || out.hasSuffix("=\"") || linked(out, c, end)
            out += made ? one : "<" + one + ">"
            i = end
        }
        return out
    }

    /// 从 i 开始是不是一个网址，到哪为止。遇到中文就停；紧跟在 / = # 后面的中文算网址里的（百科的词条、搜索的词），词条后面的「_(单位)」也算；é、я 这些字母一直算
    private static func url(_ c: [Character], _ i: Int) -> Int? {
        guard c[i] == "h" || c[i] == "H" else { return nil }
        if i > 0, c[i - 1].isASCII, c[i - 1].isLetter || c[i - 1].isNumber { return nil }
        let head = String(c[i..<min(i + 8, c.count)]).lowercased()
        let from = head.hasPrefix("https://") ? i + 8 : head.hasPrefix("http://") ? i + 7 : -1
        guard from > 0 else { return nil }
        var j = from, han = false      // han：网址里已经有中文了
        while j < c.count {
            let x = c[j]
            if x.isASCII {
                if x.isWhitespace || "<>`\"".contains(x) { break }
                if x == "," || x == ";" {      // 两个网址用逗号连着写
                    let next = String(c[(j + 1)..<min(j + 9, c.count)]).lowercased()
                    if next.hasPrefix("http://") || next.hasPrefix("https://") { break }
                }
                if x == "]", j + 1 < c.count, c[j + 1] == "(" { break }      // [网址](网址)：方括号里的到这儿为止
            } else {
                if !x.isLetter, !x.isNumber { break }
                let letter = x.isLetter && (x.unicodeScalars.first?.value ?? 0) < 0x530, was = c[j - 1]
                if !letter {
                    let host = was == "." && han && !c[from..<j].contains("/")      // https://例子.中国：中文域名点后面的也算
                    if was.isASCII, !host, !"/=#".contains(was), !(han && (was == "_" || was == "(" && c[j - 2] == "_")) { break }
                    han = true
                }
            }
            j += 1
        }
        let led = c[..<i].suffix(6).reversed().prefix { "*_~".contains($0) }      // 前面有 _ 或 ~ 的，收尾那个才是记号；没有的是网址自己的（?token=abc_）
        while j > from {      // 收尾的标点不算；多出来的右括号、只剩一半的左括号也不算（「https://a.com/b(这个)」）
            let x = c[j - 1]
            if "?!.,:;*'|\\([".contains(x) || "_~".contains(x) && led.contains(x) || unpaired(c[i..<j], x) { j -= 1 } else { break }
        }
        return j > from ? j : nil
    }

    /// 最后这个右括号，前面没有跟它一对的
    private static func unpaired(_ c: ArraySlice<Character>, _ x: Character) -> Bool {
        let open: Character
        switch x { case ")": open = "("; case "]": open = "["; default: return false }
        return c.filter { $0 == x }.count > c.filter { $0 == open }.count
    }

    /// 公式换成排好的字，别的不动
    static func spoken(_ s: String) -> String {
        let c = Array(s)
        var out = "", i = 0
        while i < c.count { if c[i] == "$" || c[i] == "\\", !link(c, i), let m = math(c, i) { out += Formula.flat(m.text); i = m.end } else { out.append(c[i]); i += 1 } }
        return out
    }

    /// 从 i 开始是不是一段公式：\( \)、\[ \]、$$ $$、$ $
    static func math(_ c: [Character], _ i: Int) -> (text: String, end: Int)? {
        let n = c.count
        guard i + 2 < n else { return nil }
        let close: [Character]
        if c[i] == "\\", c[i + 1] == "(" { close = ["\\", ")"] }
        else if c[i] == "\\", c[i + 1] == "[" { close = ["\\", "]"] }
        else if c[i] == "$", i == 0 || c[i - 1] != "\\" { close = c[i + 1] == "$" ? ["$", "$"] : ["$"] }
        else { return nil }
        let from = i + close.count
        var j = from
        let most = from + (close.count == 1 ? 400 : 3000)      // 没收尾的别每次都找到底
        while j < n, j < most, !c[j...].starts(with: close) { j += c[j] == "\\" ? 2 : 1 }
        guard j > from, j < n, j < most else { return nil }
        let end = j + close.count, one = close == ["$"], t = String(c[from..<j])
        guard Formula.looks(t, dollar: one), !one || end >= n || !(c[end].isASCII && (c[end].isLetter || c[end].isNumber)) else { return nil }
        return (t, end)
    }

    /// 这一截里有没有公式（代码里的不算）
    private static func sums(_ c: [Character], _ from: Int, _ to: Int) -> Bool {
        var i = from
        while i < to {
            if c[i] == "`" { i = code(c, i, run(c, i)); continue }
            if c[i] == "$" || c[i] == "\\", !link(c, i), math(c, i) != nil { return true }
            i += 1
        }
        return false
    }

    /// 从 i 起连着几个一样的
    private static func run(_ c: [Character], _ i: Int) -> Int { c[i...].prefix { $0 == c[i] }.count }

    /// 从 i 开始的 `代码` 到哪为止（收尾要一样多的反引号；没收尾的只算这几个记号）
    private static func code(_ c: [Character], _ i: Int, _ n: Int) -> Int {
        var j = i + n
        while j < c.count {
            let m = run(c, j)
            if c[j] == "`", m == n { return j + n }
            j += m
        }
        return i + n
    }

    /// 跟它一对的那几个星号在哪：一样多、前面不是空格，跳过代码和转义
    private static func close(_ c: [Character], _ start: Int, _ n: Int) -> Int? {
        var i = start
        while i < c.count {
            let k = run(c, i)
            if c[i] == "\\" { i += 2; continue }
            if c[i] == "`" { i = code(c, i, k); continue }
            if c[i] == "*", k == n, i > start, !c[i - 1].isWhitespace, !times(c, i, k) { return i }
            i += k
        }
        return nil
    }

    /// 乘号：单独一个，两边都是数字、字母
    private static func times(_ c: [Character], _ i: Int, _ n: Int) -> Bool {
        func part(_ x: Character, _ also: Character) -> Bool { x.isASCII && (x.isLetter || x.isNumber) || x == also }
        return n == 1 && i > 0 && i + 1 < c.count && part(c[i - 1], ")") && part(c[i + 1], "(")
    }

    /// 在 [链接](网址) 的字里：中间拆开，链接就断了
    private static func linked(_ buf: String, _ c: [Character], _ end: Int) -> Bool {
        guard let k = buf.lastIndex(of: "["), !buf[k...].contains("]") else { return false }
        return String(c[end...].prefix(300)).contains("](")
    }

    /// 在一个网址里头：动了就点不开了
    private static func link(_ c: [Character], _ i: Int) -> Bool {
        var j = i
        while j > 0, c[j - 1].isASCII, !c[j - 1].isWhitespace { j -= 1 }
        return String(c[j..<i]).contains("://")
    }

    private static func gap(_ c: [Character], _ i: Int) -> Bool { i < 0 || i >= c.count || c[i].isWhitespace }
    private static func mark(_ x: Character) -> Bool { x.isPunctuation || x.isSymbol }
    /// 系统认不认：里面挨着星号的是标点时，外面得是空的或者也是标点
    private static func seen(_ inner: Character, _ outer: Character?) -> Bool { !mark(inner) || outer.map(mark) ?? true }

    private static func strong(_ s: AttributedString, _ n: Int) -> AttributedString {
        var s = s
        let add: InlinePresentationIntent = n == 1 ? .emphasized : n == 2 ? .stronglyEmphasized : [.emphasized, .stronglyEmphasized]
        let parts = s.runs.map { ($0.range, $0.inlinePresentationIntent) }
        for (range, had) in parts { s[range].inlinePresentationIntent = (had ?? []).union(add) }
        return s
    }

    /// 夹在话里的几样网页写法：<br> 换行（表格里只能这么写），H<sub>2</sub>O、m<sup>2</sup> 换成小字，<u>下划线</u>、<kbd>按键</kbd> 这些只留字
    static func tags(_ s: String) -> String {
        guard s.contains("<") else { return s }
        return s.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacing(/<(sub|sup)>([^<>]{1,20})<\/\1>/) { m -> String in
                let t = String(m.2)
                return Formula.small(t.replacingOccurrences(of: "-", with: "−"), up: m.1 == "sup") ?? t
            }
            .replacing(/<(u|b|i|em|strong|kbd|mark|small|center)>([^<>]{1,300})<\/\1>/) { String($0.2) }
    }

    /// 同上，写在 `代码` 里的不动
    static func untagged(_ s: String) -> String { s.contains("<") ? beside(s, tags) : s }

    /// [官网](www.example.com)：没写 https:// 的点了打不开，补上
    static func schemed(_ s: String) -> String {
        guard s.range(of: "](www.", options: .caseInsensitive) != nil else { return s }
        return beside(s) { $0.replacingOccurrences(of: "](www.", with: "](https://www.", options: .caseInsensitive) }
    }

    private static func plain(_ s: String) -> AttributedString {
        guard !s.isEmpty else { return AttributedString() }
        let t = schemed(untagged(s))
        return (try? AttributedString(markdown: t, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(t)
    }
}
