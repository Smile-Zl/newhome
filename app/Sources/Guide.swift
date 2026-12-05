import Foundation

/// 还没接 AI 时的小帮手：自己从零训的一个小模型，听懂这句问的是说明书哪一条，就说那一条。
/// 不联网、不要钱，所有手机都能跑。模型从 brain/训练.py 练出来，存在 guide.bin。
nonisolated struct Guide: Sendable {
    let buckets: Int
    let dim: Int
    let floor: Float                 // 最像的那条也没这么像，就当没听懂
    let scale: [Float]
    let table: [Int8]
    let out: [Float]
    let bias: [Float]
    let cards: [(title: String, answer: String)]

    static let shared: Guide? = Bundle.main.url(forResource: "guide", withExtension: "bin").flatMap { try? Data(contentsOf: $0) }.flatMap(Guide.init)

    init?(_ d: Data) {
        var at = 0
        func take(_ n: Int) -> Data? { guard at + n <= d.count else { return nil }; defer { at += n }; return d.subdata(in: (d.startIndex + at)..<(d.startIndex + at + n)) }
        func u32() -> Int? { take(4).map { Int(UInt32(littleEndian: $0.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })) } }
        func floats(_ n: Int) -> [Float]? { take(n * 4).map { $0.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) } } }
        guard take(4) == Data("GUID".utf8), let b = u32(), let dm = u32(), let n = u32(), let th = floats(1)?.first,
              let sc = floats(b), let tb = take(b * dm).map({ $0.withUnsafeBytes { Array($0.bindMemory(to: Int8.self)) } }),
              let o = floats(n * dm), let bs = floats(n), let len = u32(), let names = take(len),
              let list = try? JSONSerialization.jsonObject(with: names) as? [[String]], list.count == n else { return nil }
        buckets = b; dim = dm; floor = th
        scale = sc; table = tb; out = o; bias = bs
        cards = list.map { ($0.first ?? "", $0.count > 1 ? $0[1] : "") }
    }

    /// 跟训练时一样：NFKC、小写、空白并成一个，前后加记号，取 1~3 个字的片段
    static func pieces(_ s: String, _ buckets: Int) -> [Int] {
        let t = "^" + s.precomposedStringWithCompatibilityMapping.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ") + "$"
        let c = t.unicodeScalars.map { String($0) }      // Python 按码点数，这里也按码点
        var out: [Int] = []
        for n in 1...3 where c.count >= n {
            for i in 0...(c.count - n) { out.append(Int(fnv(c[i..<(i + n)].joined()) % UInt32(buckets))) }
        }
        return out
    }

    static func fnv(_ s: String) -> UInt32 {
        var h: UInt32 = 0x811C9DC5
        for b in s.utf8 { h = (h ^ UInt32(b)) &* 0x01000193 }
        return h
    }

    /// 是哪一条；没听懂，或者是闲聊，就是 nil
    func ask(_ q: String) -> (title: String, answer: String, sure: Float)? {
        let g = Guide.pieces(q, buckets)
        guard !g.isEmpty else { return nil }
        var v = [Float](repeating: 0, count: dim)
        for k in g { for j in 0..<dim { v[j] += Float(table[k * dim + j]) * scale[k] } }
        for j in 0..<dim { v[j] /= Float(g.count) }
        var z = (0..<cards.count).map { c in (0..<dim).reduce(bias[c]) { $0 + out[c * dim + $1] * v[$1] } }
        let top = z.max() ?? 0
        z = z.map { exp($0 - top) }
        let sum = z.reduce(0, +)
        guard let best = z.indices.max(by: { z[$0] < z[$1] }) else { return nil }
        let p = z[best] / sum
        guard p >= floor, best < cards.count - 1, !cards[best].answer.isEmpty else { return nil }      // 最后一类是「其他」
        return (cards[best].title, cards[best].answer, p)
    }
}
