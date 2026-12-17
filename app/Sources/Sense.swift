import Accelerate
import Foundation
import NaturalLanguage

/// 按意思找：用系统自带的多语言模型（NLContextualEmbedding），在手机上算，不联网、不用密钥。
/// 模型文件由系统下载（头一次几秒到几分钟），没下好、没有这个语言的，照旧按字和联想词找。
/// 12-17 量过（tools/sense.swift，74 处该想起来的，前十条里找到几处）：只按意思 58，按字加联想词 68，合起来 72
nonisolated enum Sense {
    /// 装好了的模型，按语言放着。系统的类不保证能几处一起用：一把锁管着
    private final class Shelf: @unchecked Sendable {
        let lock = NSLock()
        var models: [String: NLContextualEmbedding] = [:]
        var usual: [String: (ask: [Float], note: [Float])] = [:]      // 平常话的样子，按模型
    }
    private static let shelf = Shelf()

    static var on: Bool { UserDefaults.standard.object(forKey: "semanticRecall") as? Bool ?? true }

    /// 看字定语言：汉字当中文，假名日文，谚文韩文，别的交给系统认
    static func language(_ text: String) -> NLLanguage {
        let u = text.unicodeScalars
        if u.contains(where: { (0x3040...0x30FF).contains($0.value) }) { return .japanese }
        if u.contains(where: { (0xAC00...0xD7AF).contains($0.value) }) { return .korean }
        if u.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) { return .simplifiedChinese }
        return NLLanguageRecognizer.dominantLanguage(for: text) ?? .english
    }

    private static func name(_ e: NLContextualEmbedding) -> String { "ctx-\(e.modelIdentifier)-\(e.revision)" }

    /// 一句话的向量（没归一、没减共同的部分），和是哪个模型算的（不同模型的不能比）。模型没装好回 nil
    static func vector(_ text: String) -> (model: String, vec: [Float])? {
        let t = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(400))
        guard !t.isEmpty else { return nil }
        let lang = language(t)
        return shelf.lock.withLock {
            guard let e = shelf.models[lang.rawValue] else { return nil }
            return pool(e, t, lang).map { (name(e), $0) }
        }
    }

    /// 一个个词的向量平均一下
    private static func pool(_ e: NLContextualEmbedding, _ t: String, _ lang: NLLanguage) -> [Float]? {
        guard let r = try? e.embeddingResult(for: t, language: lang) else { return nil }
        var sum = [Double](repeating: 0, count: e.dimension), n = 0.0
        r.enumerateTokenVectors(in: t.startIndex..<t.endIndex) { v, _ in
            if v.count == sum.count { sum = vDSP.add(sum, v); n += 1 }
            return true
        }
        guard n > 0 else { return nil }
        let out = sum.map { Float($0 / n) }
        return out.allSatisfy(\.isFinite) ? out : nil
    }

    /// 把这几种语言的模型备好：手机上没有就请系统去下，下好装上。在后台做，聊天不等它
    @concurrent static func prepare(_ langs: [NLLanguage]) async {
        for lang in langs where shelf.lock.withLock({ shelf.models[lang.rawValue] == nil }) {
            guard let e = NLContextualEmbedding(language: lang) else { continue }
            if !e.hasAvailableAssets { guard let r = try? await e.requestAssets(), r == .available else { continue } }
            guard (try? e.load()) != nil else { continue }
            // 平常话算个平均：这个模型算出来的每一句都带着一大块共同的东西，不减掉，谁跟谁都像
            let words = usual(lang)
            let ask = mean(words.ask.compactMap { pool(e, $0, lang) }), note = mean(words.note.compactMap { pool(e, $0, lang) })
            let id = name(e)
            shelf.lock.withLock {
                for l in Set(e.languages + [lang]) { shelf.models[l.rawValue] = e }      // 一个模型管好几种语言：都登记上
                if !ask.isEmpty, !note.isEmpty { shelf.usual[id] = (ask, note) }
            }
        }
    }

    /// 备哪几种语言的：手机设置里排在前面的几种
    static var wanted: [NLLanguage] {
        var out: [NLLanguage] = []
        for l in Locale.preferredLanguages.prefix(3) {
            let n: NLLanguage = l.hasPrefix("zh") ? .simplifiedChinese : NLLanguage(rawValue: String(l.prefix { $0 != "-" }))
            if !out.contains(n) { out.append(n) }
        }
        return out.isEmpty ? [.simplifiedChinese] : out
    }

    /// 装好了的是哪几个
    static var names: [String] { shelf.lock.withLock { Array(Set(shelf.models.values.map(name))) } }

    /// 有没有一个装好了的
    static var any: Bool { shelf.lock.withLock { !shelf.models.isEmpty } }

    /// 现在能不能按意思找中文
    static var ready: String? { vector("今天天气很好")?.model }

    static func mean(_ all: [[Float]]) -> [Float] {
        guard let first = all.first else { return [] }
        var s = [Float](repeating: 0, count: first.count)
        for v in all where v.count == s.count { s = vDSP.add(s, v) }
        return vDSP.divide(s, Float(all.count))
    }

    /// 减掉共同的部分，再变成单位长度
    static func bare(_ v: [Float], _ common: [Float]) -> [Float] {
        guard v.count == common.count else { return v }
        let d = vDSP.subtract(v, common), n = vDSP.sumOfSquares(d).squareRoot()
        return n > 0 && n.isFinite ? vDSP.divide(d, n) : d
    }

    /// 这句话跟这些记忆各有多像。记忆够多就减它们自己的平均，不够就减平常话的
    static func rank(_ q: (model: String, vec: [Float]), _ notes: [[Float]]) -> [Float] {
        let base = shelf.lock.withLock { shelf.usual[q.model] }
        let common = notes.count >= 30 ? mean(notes) : base?.note ?? [Float](repeating: 0, count: q.vec.count)
        let ask = bare(q.vec, base?.ask ?? common)
        return notes.map { cos(ask, bare($0, common)) }
    }

    static func cos(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return -1 }
        return vDSP.dot(a, b)
    }

    static func pack(_ v: [Float]) -> String { v.withUnsafeBufferPointer { Data(buffer: $0) }.base64EncodedString() }
    /// 原话多，存成半精度省一半地方
    static func pack16(_ v: [Float]) -> String { v.map { Float16($0) }.withUnsafeBufferPointer { Data(buffer: $0) }.base64EncodedString() }
    static func unpack16(_ s: String) -> [Float]? {
        guard let d = Data(base64Encoded: s), d.count % 2 == 0 else { return nil }
        return d.withUnsafeBytes { $0.bindMemory(to: Float16.self).map { Float($0) } }
    }

    static func unpack(_ s: String) -> [Float]? {
        guard let d = Data(base64Encoded: s), d.count % 4 == 0 else { return nil }
        return d.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    /// 平常话：ask 像人在聊天里说的，note 像记下来的
    static func usual(_ lang: NLLanguage) -> (ask: [String], note: [String]) {
        switch lang {
        case .simplifiedChinese, .traditionalChinese, .japanese, .korean:
            (["今天晚上吃什么好", "帮我看看这个怎么弄", "明天要带什么东西", "我有点累了", "你还记得我说过的那件事吗", "周末想出去走走", "这个多少钱合适", "帮我写一段话发给同事", "最近总是睡不好", "孩子明天上学要准备什么", "我妈刚打电话来", "这件衣服好看吗",
              "下班路上堵车了", "要不要买这个", "你觉得呢", "帮我想个办法", "他怎么还不回消息", "今天天气不错", "我想换个工作", "身体有点不舒服", "刚看完一部电影", "家里东西坏了找谁修", "下个月有什么安排", "给朋友挑个礼物"],
             ["住在南方的一个城市", "在一家公司上班", "喜欢安静的地方", "每天早上七点起床", "有一个妹妹在读书", "最近在学做饭", "周末常去公园散步", "不喜欢别人迟到", "去年换了新手机", "答应月底前交报告", "家里养了植物", "每周三要开会",
              "习惯睡前看书", "上个月去医院检查过", "计划明年去旅行", "喝咖啡不加糖", "和同事一起租房", "小时候在乡下长大", "开车上下班", "晚上不接工作电话", "手机放在客厅充电", "生日在秋天", "正在攒钱买房", "每个月给爸妈寄东西"])
        case .english, .french, .german, .spanish, .italian, .portuguese, .dutch, .vietnamese, .indonesian, .turkish, .polish:
            (["what should I eat tonight", "can you help me with this", "I'm a bit tired", "do you remember what I told you", "I want to go out this weekend", "how much should this cost", "write a message to my coworker", "I haven't been sleeping well",
              "my mom just called", "does this look good", "stuck in traffic again", "what do you think", "the weather is nice today", "I want to change jobs", "I just watched a movie", "what's planned for next month"],
             ["lives in a city in the south", "works at a company", "likes quiet places", "gets up at seven every morning", "has a younger sister in school", "is learning to cook", "walks in the park on weekends", "dislikes people being late",
              "bought a new phone last year", "promised to hand in the report by the end of the month", "has a meeting every Wednesday", "reads before bed", "saw a doctor last month", "plans to travel next year", "takes coffee without sugar", "drives to work"])
        default: ([], [])
        }
    }
}
