import Foundation
import NaturalLanguage

/// 把一段话切成检索用的词。入库和查询走同一条路，什么语言都行。
/// words：分好的词；grams：汉字假名、韩文、泰文连着的两两一组，补词切得不一样时的漏；fold：去掉重音的拉丁词（ñ 留着）
nonisolated enum Cut {
    struct Terms: Sendable, Equatable { var words = ""; var grams = ""; var fold = "" }

    /// 检索用的副本：全角半角、兼容字形统一，大小写统一。原文不动。
    static func norm(_ s: String) -> String { s.precomposedStringWithCompatibilityMapping.lowercased() }

    enum Script: Equatable { case cjk, hangul, thai, other, none }      // cjk：汉字和假名连在一起算（日文混写）

    static func script(_ c: Character) -> Script {
        guard let u = c.unicodeScalars.first else { return .none }
        switch u.value {
        case 0x3040...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F,                     // 假名
             0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x3134F, 0x3005, 0x3006:      // 汉字
            return .cjk
        case 0xAC00...0xD7AF, 0x1100...0x11FF, 0x3130...0x318F: return .hangul
        case 0x0E00...0x0E7F: return .thai
        default: return c.isLetter || c.isNumber ? .other : .none
        }
    }

    /// 连着的同一类字
    static func runs(_ s: String) -> [(Script, [Character])] {
        var out: [(Script, [Character])] = []
        for c in s {
            let k = script(c)
            if let last = out.last, last.0 == k, k != .none { out[out.count - 1].1.append(c) } else { out.append((k, [c])) }
        }
        return out.filter { $0.0 != .none }
    }

    static func grams(_ run: [Character]) -> [String] { run.count < 2 ? [] : zip(run, run.dropFirst()).map { String([$0, $1]) } }

    /// 去重音，ñ 不动（año 和 ano 不是一个词）
    static func folded(_ w: String) -> String {
        guard w.unicodeScalars.contains(where: { !$0.isASCII }) else { return w }
        return w.split(separator: "ñ", omittingEmptySubsequences: false)
            .map { $0.folding(options: .diacriticInsensitive, locale: nil) }.joined(separator: "ñ")
    }

    /// 按文字定个分词的语言；拿不准就不定，切法不影响能不能搜到（还有字组兜着）
    static func hint(_ s: String, _ runs: [(Script, [Character])]) -> NLLanguage? {
        if s.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) { return .japanese }
        if runs.contains(where: { $0.0 == .hangul }) { return .korean }
        if runs.contains(where: { $0.0 == .thai }) { return .thai }
        if runs.contains(where: { $0.0 == .cjk }) { return .simplifiedChinese }
        let r = NLLanguageRecognizer()
        r.processString(s)
        return r.dominantLanguage
    }

    static func words(_ s: String, _ runs: [(Script, [Character])]) -> [String] {
        let t = NLTokenizer(unit: .word)
        t.string = s
        if let l = hint(s, runs) { t.setLanguage(l) }
        var out: [String] = []
        t.enumerateTokens(in: s.startIndex..<s.endIndex) { r, _ in
            let w = String(s[r])
            if w.contains(where: { $0.isLetter || $0.isNumber }) { out.append(w) }
            return true
        }
        return out
    }

    static func terms(_ text: String) -> Terms {
        let s = norm(text), rs = runs(s), ws = words(s, rs)
        let gs = rs.filter { $0.0 != .other }.flatMap { grams($0.1) }
        let fs = ws.map(folded).enumerated().filter { $0.element != ws[$0.offset] }.map(\.element)
        return Terms(words: ws.joined(separator: " "), grams: gs.joined(separator: " "), fold: fs.joined(separator: " "))
    }

    /// 太常见、单拿出来搜没意思的
    static let common: Set<String> = [
        "我们", "你们", "他们", "什么", "怎么", "然后", "一个", "这个", "那个", "就是", "没有", "可以", "现在", "知道", "还是", "因为", "所以", "但是", "这样", "那样",
        "the", "an", "and", "or", "to", "of", "in", "on", "is", "are", "was", "you", "it", "that", "this", "for", "with", "be", "do", "not", "have", "me", "my",
    ]

    /// 拼成 FTS 的查询。范围在这里就卡住，词都加引号；没什么能搜的就给 nil。
    static func match(_ query: String, scopes: [String], max: Int = 12) -> String? {
        guard !scopes.isEmpty else { return nil }
        func q(_ t: String) -> String { "\"" + t.replacing("\"", with: "\"\"") + "\"" }
        let s = norm(query)
        var seen = Set<String>(), parts: [String] = []
        for w in words(s, runs(s)) where seen.insert(w).inserted && !common.contains(w) {
            let r = runs(w), wide = r.contains { $0.0 != .other }
            if w.count < 2 { continue }      // 一个字的交给子串找
            var one = ["words:" + q(w)]
            let g = r.filter { $0.0 != .other }.flatMap { grams($0.1) }
            if !g.isEmpty { one.append("grams:(" + g.map(q).joined(separator: " AND ") + ")") }
            let f = folded(w)
            if !wide { one.append("fold:" + q(f)) }
            parts.append("(" + one.joined(separator: " OR ") + ")")
            if parts.count >= max { break }
        }
        guard !parts.isEmpty else { return nil }
        return "scope_key:(" + scopes.map(q).joined(separator: " OR ") + ") AND (" + parts.joined(separator: " OR ") + ")"
    }

    /// 没有全文检索时用：两个字两个字地对，对上越多越像
    static func alike(_ words: String, _ text: String) -> Double {
        func plain(_ s: String) -> [Character] { Array(folded(norm(s)).filter { $0.isLetter || $0.isNumber }) }
        let key = plain(words), body = plain(text)
        let w = Set(grams(key)), t = Set(grams(body))
        if w.isEmpty { return !key.isEmpty && String(body).contains(String(key)) ? 1 : 0 }
        return Double(w.intersection(t).count) / Double(w.count)
    }
}
