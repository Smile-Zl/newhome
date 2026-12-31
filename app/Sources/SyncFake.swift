#if DEBUG
import Foundation

/// 假的 iCloud：在内存里，跟真的一样按记录名查重、只给上回以后变了的、能把一批拆开给、能断在半路。只有测试用
actor SyncFake: SyncWire {
    private(set) var ops: [String: Sync.Op] = [:]
    private var files: [String: Data] = [:]
    private var log: [(n: Int, name: String)] = [], n = 0, age = 0
    private var dice: UInt64
    var me = "me", down: Sync.Snag?
    /// 几成的可能断在半路；一批最多给几条
    var flaky = 0.0, chunk = 400

    init(seed: UInt64 = 1) { dice = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }

    // MARK: 模拟点屏幕用的：里面已经有另一台 iPad 说过的一段，看了几眼以后 iPad 那头又说一句

    static let demo: SyncFake = { let f = SyncFake(); Task { await f.play() }; return f }()
    /// 另一台上记着的一件事
    static let mind: SyncFake = { let f = SyncFake(); Task { await f.fill() }; return f }()
    private func fill() {
        n = Int(Date.now.timeIntervalSince1970)
        var v = Sync.Slip.Rev(action: "create", status: "active", by: "ai", at: Date.now.timeIntervalSince1970 - 3600, text: "对方出门喜欢住在车站附近", subject: "user", kind: "preference", mode: "real", lasting: "ongoing", proof: "self_said", review: "accepted", proactive: true, pinned: false)
        v.tick = Sync.tick(SyncFake.memo.uuidString.lowercased(), 1, v, after: 0)
        let s = Sync.Slip(made: v.at, place: .init(ai: "deepseek", heard: []), revs: [v], cites: [])
        let o = Sync.Op(kind: .memo, chat: SyncFake.memo, id: SyncFake.memo, tag: SyncFake.tick(0), stamp: SyncFake.tick(0), born: SyncFake.tick(0), body: Sync.write(s))
        ops[o.name] = o
        note(o.name)
    }
    static let memo = UUID(uuidString: "5E7C0000-0000-4000-8000-0000000000BB")!
    private var acting = false, looks = 0
    static let talk = UUID(uuidString: "5E7C0000-0000-4000-8000-0000000000AA")!
    private func play() {
        acting = true
        n = Int(Date.now.timeIntervalSince1970)      // 每次打开都从头放一遍：编号得比上回给出去的大
        let o = Sync.Op(kind: .talk, chat: SyncFake.talk, id: SyncFake.talk, tag: SyncFake.tick(0), stamp: SyncFake.tick(0), born: SyncFake.tick(0), body: Sync.write(Sync.Talk(who: "deepseek")))
        ops[o.name] = o
        note(o.name)
        for (i, t) in ["周末想去京都，住哪儿方便", "住四条附近，去哪儿都顺路。"].enumerated() { say(i + 1, t) }
    }
    private static func tick(_ i: Int) -> String { "0001798600000-0000\(i)-cafecafe" }
    private static func id(_ i: Int) -> UUID { UUID(uuidString: "5E7C0000-0000-4000-8000-00000000000\(i)")! }
    private func say(_ i: Int, _ text: String) {
        var l = Page.Line(id: SyncFake.id(i), mine: i % 2 == 1, text: text)
        l.at = Date.now.addingTimeInterval(Double(i) - 60)      // 刚说的：列表照时间排，得在最上面
        let o = Sync.Op(kind: .line, chat: SyncFake.talk, id: l.id, tag: SyncFake.tick(i), stamp: SyncFake.tick(i), born: SyncFake.tick(i), parent: i > 1 ? SyncFake.id(i - 1) : nil, body: Sync.write(l))
        guard ops[o.name] == nil else { return }
        ops[o.name] = o
        note(o.name)
    }
    func set(flaky f: Double, chunk c: Int = 400) { (flaky, chunk) = (f, c) }
    func set(down d: Sync.Snag?) { down = d }
    func set(me m: String) { me = m }
    /// 以前给出去的记号都不认了
    func expire() { age += 1 }
    func wipe() { (ops, files, log) = ([:], [:], []); down = .gone }
    var names: [String] { ops.keys.sorted() }
    var fileNames: [String] { files.keys.sorted() }

    private func roll() -> Double {
        dice ^= dice << 13; dice ^= dice >> 7; dice ^= dice << 17
        return Double(dice % 10_000) / 10_000
    }
    private func trip() throws {
        if let down { throw down }
        if roll() < flaky { throw Sync.Snag.offline }
    }
    private func note(_ name: String) { n += 1; log.append((n, name)) }

    func ready(fresh: Bool) async throws -> String { try trip(); return me }

    func changes(since token: Data?) async throws -> (ops: [Sync.Op], token: Data?, more: Bool) {
        try trip()
        if acting { looks += 1; if looks == 3 { say(3, "那就订四条"); say(4, "好，订好了告诉我入住时间。") } }
        let old = token.map { String(decoding: $0, as: UTF8.self).split(separator: ":").compactMap { Int($0) } } ?? [age, 0]      // 第几茬的记号、到第几条
        guard old.count == 2, old[0] == age else { throw Sync.Snag.stale }
        let from = old[1]
        var last: [String: Int] = [:]
        for l in log where l.n > from { last[l.name] = l.n }
        let all = last.sorted { $0.value < $1.value }, some = all.prefix(chunk), more = all.count > chunk
        return (some.compactMap { ops[$0.key] }.sorted { _, _ in roll() < 0.5 }, Data("\(age):\(more ? some.last!.value : n)".utf8), more)
    }

    func put(_ all: [Sync.Op]) async throws -> Set<String> {
        try trip()
        var kept = Set<String>()
        for o in all {
            if roll() < flaky / 4 { if roll() < 0.5 { return kept }; throw Sync.Snag.offline }      // 前面几条成了、后面没成；或者成了几条却没听见回话
            if let was = ops[o.name] { precondition(was == o, "同一个名字，两样内容：\(o.name)") } else { ops[o.name] = o; note(o.name) }
            kept.insert(o.name)
        }
        return kept
    }

    func drop(_ names: [String]) async throws -> Set<String> {
        try trip()
        for x in names { if x.hasPrefix("F") { files[String(x.dropFirst())] = nil } else if ops.removeValue(forKey: x) != nil { note(x) } }
        return Set(names)
    }

    func rise(_ all: [String: URL]) async throws -> Set<String> {
        try trip()
        var kept = Set<String>()
        for (name, file) in all where roll() >= flaky / 4 {
            if files[name] == nil { files[name] = try Data(contentsOf: file) }
            kept.insert(name)
        }
        return kept
    }
    func fetch(_ names: [String]) async throws -> [String: URL] {
        try trip()
        var out: [String: URL] = [:]
        for name in names {
            guard let d = files[name] else { continue }
            let u = FileManager.default.temporaryDirectory.appending(path: "fake-" + UUID().uuidString)
            try d.write(to: u)
            out[name] = u
        }
        return out
    }
}
#endif
