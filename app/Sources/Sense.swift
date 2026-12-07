import Accelerate
import Foundation
import NaturalLanguage

/// 意思相近也找得到：用手机自带的句向量（不联网、不用密钥）。没有这个语言的模型就不用，照旧按字找
nonisolated enum Sense {
    nonisolated(unsafe) private static var models: [String: NLEmbedding?] = [:]
    private static let lock = NSLock()

    /// 开没开：评测过了才默认开
    static var on: Bool { UserDefaults.standard.object(forKey: "semanticRecall") as? Bool ?? false }

    /// 有汉字就按简体中文算，别的交给系统认
    static func language(_ text: String) -> NLLanguage {
        if text.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) { return .simplifiedChinese }
        return NLLanguageRecognizer.dominantLanguage(for: text) ?? .english
    }

    /// 一句话的向量（单位长度），和是哪个模型算的（不同模型的不能比）
    static func vector(_ text: String) -> (model: String, vec: [Float])? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let lang = language(t)
        lock.lock()
        defer { lock.unlock() }
        let m: NLEmbedding?
        if let had = models[lang.rawValue] { m = had } else { m = NLEmbedding.sentenceEmbedding(for: lang); models[lang.rawValue] = m }
        guard let m, let v = m.vector(for: String(t.prefix(500))), !v.isEmpty else { return nil }
        let f = v.map(Float.init)
        var n: Float = 0
        vDSP_svesq(f, 1, &n, vDSP_Length(f.count))
        n = n.squareRoot()
        guard n > 0, n.isFinite else { return nil }
        return ("nl-\(lang.rawValue)-\(m.revision)", f.map { $0 / n })
    }

    /// 这台手机上有没有中文的句向量
    static var ready: String? { vector("今天天气很好")?.model }

    static func cos(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return -1 }
        var s: Float = 0
        vDSP_dotpr(a, 1, b, 1, &s, vDSP_Length(a.count))
        return s
    }

    static func pack(_ v: [Float]) -> String { v.withUnsafeBufferPointer { Data(buffer: $0) }.base64EncodedString() }
    static func unpack(_ s: String) -> [Float]? {
        guard let d = Data(base64Encoded: s), d.count % 4 == 0 else { return nil }
        return d.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }
}
