#if DEBUG
import Foundation

/// 假的 iCloud：在内存里，跟真的一样按记录名查重、只给上回以后变了的、能把一批拆开给、能断在半路。只有测试用
actor SyncFake: SyncWire {
    private(set) var ops: [String: Sync.Op] = [:]
    private var files: [String: Data] = [:]
    private var log: [(n: Int, name: String)] = [], n = 0, floor = 0
    private var dice: UInt64
    var me = "me", down: Sync.Snag?
    /// 几成的可能断在半路；一批最多给几条
    var flaky = 0.0, chunk = 400

    init(seed: UInt64 = 1) { dice = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
    func set(flaky f: Double, chunk c: Int = 400) { (flaky, chunk) = (f, c) }
    func set(down d: Sync.Snag?) { down = d }
    func set(me m: String) { me = m }
    /// 以前给出去的记号都不认了
    func expire() { floor = n + 1; n += 1 }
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
        let from = token.flatMap { Int(String(decoding: $0, as: UTF8.self)) } ?? 0
        if from > 0, from < floor { throw Sync.Snag.stale }
        var last: [String: Int] = [:]
        for l in log where l.n > from { last[l.name] = l.n }
        let all = last.sorted { $0.value < $1.value }, some = all.prefix(chunk), more = all.count > chunk
        return (some.compactMap { ops[$0.key] }.sorted { _, _ in roll() < 0.5 }, Data(String(more ? some.last!.value : n).utf8), more)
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

    func rise(_ name: String, _ file: URL) async throws { try trip(); if files[name] == nil { files[name] = try Data(contentsOf: file) } }
    func fetch(_ name: String) async throws -> URL? {
        try trip()
        guard let d = files[name] else { return nil }
        let u = FileManager.default.temporaryDirectory.appending(path: "fake-" + UUID().uuidString)
        try d.write(to: u)
        return u
    }
}
#endif
