import Foundation

/// 说明书：一个功能一条（在哪、怎么用，界面上的正式叫法），写在 app/Manual/manual.md，改完跑 tools/manual_check.py 对叫法。
/// 平时只把标题目录放在 read_guide 的说明里；AI 要用时按需查，只拿回最相关的一两条，不整篇读。
/// 每加一个功能，顺手在 manual.md 里补一条。
nonisolated enum Manual {
    struct Entry: Sendable, Equatable {
        let title: String
        let body: String
    }

    static let all: [Entry] = Bundle.main.url(forResource: "manual", withExtension: "md", subdirectory: "Manual")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }.map(parse) ?? []

    /// 「## 标题」开一条，下面到下一个「## 」之前都是正文
    static func parse(_ text: String) -> [Entry] {
        var out: [Entry] = [], title: String? = nil, body: [String] = []
        func close() {
            if let t = title, !t.isEmpty { out.append(Entry(title: t, body: body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))) }
        }
        for line in text.components(separatedBy: .newlines) {
            if line.hasPrefix("## ") {
                close()
                title = line.dropFirst(3).trimmingCharacters(in: .whitespaces); body = []
            } else if title != nil { body.append(line) }
        }
        close()
        return out
    }

    /// 标题目录，放进 read_guide 的说明里
    static var index: String { all.map(\.title).joined(separator: "／") }

    /// 一句话拆成用来比的小块：汉字两个一组（单个字的词也算），英文和数字按词
    static func grams(_ s: String) -> Set<String> {
        var out = Set<String>()
        var han: [Character] = [], word = ""
        func flushHan() {
            if han.count == 1 { out.insert(String(han)) }
            for i in han.indices.dropLast() { out.insert(String(han[i...(i + 1)])) }
            han = []
        }
        func flushWord() { if word.count > 1 { out.insert(word) }; word = "" }
        for c in s.lowercased() {
            if c.unicodeScalars.allSatisfy({ (0x4E00...0x9FFF).contains($0.value) }) { flushWord(); han.append(c) }
            else if c.isLetter || c.isNumber { flushHan(); word.append(c) }
            else { flushHan(); flushWord() }
        }
        flushHan(); flushWord()
        return out
    }

    /// 每条多像（0 到 3）：对上的小块越少见越算数（「设置」到处都有，几乎不算），标题里对上的算三倍
    static func scores(_ want: Set<String>, _ list: [Entry]) -> [Double] {
        let cut = list.map { (t: grams($0.title), b: grams($0.body)) }
        let weight = want.map { w in (w, log(1 + Double(list.count) / Double(1 + cut.count { $0.t.contains(w) || $0.b.contains(w) }))) }
        let all = weight.reduce(0) { $0 + $1.1 }
        guard all > 0 else { return list.map { _ in 0 } }
        return cut.map { c in weight.reduce(0.0) { $0 + $1.1 * (c.t.contains($1.0) ? 3 : c.b.contains($1.0) ? 1 : 0) } / all }
    }

    /// 最相关的几条，和是不是真对上了。字面上对得不牢的，有系统的多语言模型就把按意思最像的那条放前面
    static func search(_ q: String, in list: [Entry] = all, top: Int = 2) -> (hits: [Entry], sure: Bool) {
        let want = grams(q)
        guard !want.isEmpty, !list.isEmpty else { return ([], false) }
        let s = scores(want, list)
        let order = list.indices.filter { s[$0] > 0 }.sorted { s[$0] > s[$1] }
        if let best = order.first, s[best] >= 0.5 { return (order.prefix(top).filter { s[$0] >= s[best] * 0.5 }.map { list[$0] }, true) }      // 第二条差一截就不带
        var pick = Array(order.prefix(1))
        if let qv = Sense.vector(q) {
            let vs = list.map { Sense.vector($0.title + "：" + $0.body) }
            if vs.allSatisfy({ $0?.model == qv.model }) {
                let r = Sense.rank(qv, vs.compactMap { $0?.vec })
                if let near = list.indices.max(by: { r[$0] < r[$1] }), !pick.contains(near) { pick.insert(near, at: 0) }
            }
        }
        return (pick.map { list[$0] }, false)
    }

    static func find(_ q: String, in list: [Entry] = all) -> [Entry] { search(q, in: list).hits }

    /// 给 AI 看的一条。界面是英文时，「」里的叫法后面补上英文界面上的叫法，AI 才能照着告诉对方
    static func shown(_ e: Entry, english: Bool = Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true) -> String {
        let text = "【\(e.title)】\n\(e.body)"
        guard english else { return text }
        return text.replacing(/「([^「」]+)」/) { m in
            let zh = String(m.output.1)
            let en = String(localized: String.LocalizationValue(zh))
            return en == zh ? "「\(zh)」" : "「\(zh)」(\(en))"
        }
    }

    /// read_guide 的回话
    static func answer(_ words: String) -> String {
        guard !all.isEmpty else { return "说明书没装上。照你知道的说，拿不准就直说。" }
        let (hits, sure) = search(words)
        guard !hits.isEmpty else { return "说明书里没查到「\(words)」。照目录里相近的标题再查一次；还是没有就直说不清楚，不要猜。" }
        let english = Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true
        return (sure ? "" : "（没有完全对上的，下面是最接近的。不相干就照目录里的标题再查，或者直说说明书里没有）\n\n")
            + hits.map { shown($0, english: english) }.joined(separator: "\n\n")
            + (english ? "\n\n（对方的界面是英文：告诉对方时用括号里的英文叫法。）" : "")
    }
}
