import SwiftUI

/// 同步的第四步：每个 AI 的名字、头像、Prompt，和对方的昵称（规矩见 design/同步方案.md「第四步：资料」）。
/// 一样一条记录，后改的算。模型、思考强度、上下文、主动消息各台自己定，不同步；密钥不碰
nonisolated extension Sync {
    struct Face: Codable, Equatable, Sendable {
        enum Part: String, Codable, Sendable, CaseIterable { case name, mark, prompt }
        var ai: String      // 哪个 AI；空的是对方自己（昵称）
        var k: Part
        var v: String       // 头像：空的是默认，emoji，#RRGGBB，照片是「pic:」加整张图
        var id: UUID { Sync.derive(UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)), "face|\(ai)|\(k.rawValue)") }
    }
    static func face(_ s: String) -> Face? { try? JSONDecoder().decode(Face.self, from: Data(s.utf8)) }

    /// 见过哪些：每台设备写的，最晚见过哪一刻的，逗号隔开。资料的 born、mask 里放的是它
    static func known(_ all: String...) -> String {
        var top: [String: String] = [:]
        for s in all.joined(separator: ",").split(separator: ",").map(String.init) where s > top[author(s)] ?? "" { top[author(s)] = s }
        return top.values.sorted().joined(separator: ",")
    }
    /// 写 w 的那台，写的时候见没见过 l。同一台前后写的当然见过
    static func seen(_ w: Op, _ l: Op) -> Bool {
        let who = author(l.stamp)
        return author(w.stamp) == who || w.born.split(separator: ",").contains { author(String($0)) == who && $0 >= l.stamp }
    }
}

extension SyncBook {
    /// 两台没联网各写了一份 Prompt：后改的算（w），另一份（l）放进知识库、先停用着，不丢。编号是算出来的，几台各留一回也是同一条
    func sparePrompt(_ w: Sync.Op, _ l: Sync.Op) throws {
        guard let a = Sync.face(w.body), let f = Sync.face(l.body), f.k == .prompt, !Sync.seen(w, l) else { return }
        let t = f.v.trimmingCharacters(in: .whitespacesAndNewlines), id = Sync.derive(l.id, Sync.print(t))
        guard !t.isEmpty, t != a.v.trimmingCharacters(in: .whitespacesAndNewlines), try units(.lore).allSatisfy({ $0.op.id != id }) else { return }
        let name = try units(.face).compactMap { Sync.face($0.op.body) }.first(where: { $0.ai == f.ai && $0.k == .name })?.v ?? Mind.plain(f.ai, "") ?? "AI"
        let ms = max(1, Sync.ms(l.stamp)), tag = clock.tick()      // 说不准哪一刻写的也不写成 0：那种会当成又一份说不准的，再留一回
        let one = Lore(id: id, title: String(localized: "\(name) 的 Prompt（冲突副本）"), keys: ["Prompt"], text: t, on: false, at: Date(timeIntervalSince1970: Double(ms) / 1000))
        try write(Sync.Node(op: Sync.Op(kind: .lore, chat: id, id: id, tag: tag, stamp: Sync.Clock.pad(ms, 13) + "-00000-" + Sync.author(l.stamp), born: tag, body: Sync.write(one)), applied: false))
    }

    /// 这几样本机现在是默认的、对方又没动过（断开又接到别处了）：照账上的再放一遍，不当成对方改回了默认
    func reseat(_ ids: [UUID]) throws {
        guard !ids.isEmpty else { return }
        try tx {
            for var n in try units(.face) where ids.contains(n.op.id) && n.placed && !n.op.dead {      // 有新的等着放的也一样：不清掉的话，一直等着本机变回上回那样
                (n.applied, n.placed, n.face, n.mask) = (false, false, "", "")
                try write(n)
            }
        }
    }
}

nonisolated extension Mind {
    /// 刚接上时叫什么（对方没改过名字）
    static func plain(_ id: String, _ base: String) -> String? {
        guard let p = Provider.all.first(where: { $0.id == id.prefix { $0 != "-" } }) else { return nil }
        return p.own && !p.local ? URL(string: base)?.host() ?? p.name : p.name
    }
}

// MARK: 跟 App 接起来

extension Home {
    /// 一个 AI（接着的、断开了还留着样子的）现在什么样
    private struct Guise { var id: String, base: String, name: String, avatar: String?, prompt: String }
    private var everyone: [Guise] {
        let here = minds.map { m in Guise(id: m.id, base: m.base, name: m.name, avatar: m.avatar, prompt: Companion.of(m.id).prompt) }
        let known = Set(here.map(\.id)), left = Home.partings.filter { !known.contains($0.key) }.sorted { $0.key < $1.key }
        return here + left.map { one in Guise(id: one.key, base: one.value.base, name: one.value.name, avatar: one.value.avatar, prompt: one.value.me.prompt) }
    }
    /// 其中一样，是不是默认的
    private struct Bit { var face: Sync.Face, plain: Bool }
    private static var nickname: String { UserDefaults.standard.string(forKey: "myName") ?? "" }

    /// 头像传出去的样子。照片整张带上；读不出来的回 nil：不当成去掉了
    private func packed(_ a: String?) -> String? {
        guard let a, a.hasPrefix("pic:") else { return a ?? "" }
        let deck = SyncDeck.shared
        if let had = deck.marks[a] { return had }
        guard let d = picture(String(a.dropFirst(4))), !d.isEmpty, d.count < 3_000_000 else { return nil }
        let s = "pic:" + d.base64EncodedString()
        deck.marks[a] = s
        return s
    }
    /// 收来的头像在这台上写成什么。照片存一份，名字照内容算：再收一回也还是它。ok 是 false：没存成
    private func unpacked(_ v: String) -> (ok: Bool, mark: String?) {
        guard !v.isEmpty else { return (true, nil) }
        guard v.hasPrefix("pic:") else { return (true, v.hasPrefix("#") ? String(v.prefix(7)) : String(v.prefix(2))) }
        guard let d = Data(base64Encoded: String(v.dropFirst(4))), UIImage(data: d) != nil else { return (false, nil) }
        let name = Sync.derive(UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)), Sync.print(v)).uuidString + ".jpg", to = pictureDir.appending(path: name)
        if !Backup.exists(to) {
            try? FileManager.default.createDirectory(at: pictureDir, withIntermediateDirectories: true)
            guard (try? d.write(to: to, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil else { return (false, nil) }
        }
        return (true, "pic:" + name)
    }

    /// 这一样现在什么样、是不是默认的。读不出来回 nil
    private func bit(_ x: Guise, _ k: Sync.Face.Part) -> Bit? {
        switch k {
        case .name: Bit(face: Sync.Face(ai: x.id, k: k, v: x.name), plain: x.name == Mind.plain(x.id, x.base))
        case .mark: packed(x.avatar).map { Bit(face: Sync.Face(ai: x.id, k: k, v: $0), plain: $0.isEmpty) }
        case .prompt: Bit(face: Sync.Face(ai: x.id, k: k, v: x.prompt), plain: x.prompt.isEmpty)
        }
    }

    /// 本机改了什么，记进账。默认的、对方没动过的不记：刚接上的「DeepSeek」不能把别处起好的名字盖掉
    func noteFaces(_ book: SyncBook, _ off: () -> Bool) async throws {
        let deck = SyncDeck.shared, all = everyone, me = Home.nickname
        let trace = all.flatMap { [$0.id, $0.name, $0.avatar ?? "", $0.prompt] } + [me]
        guard !off(), deck.faces != trace else { return }
        let busy = UIApplication.shared.applicationState == .active ? tending : nil      // 正开着资料页在写的：写完再记，不把半份传出去。离开 App 时照记
        var some: [SyncBook.Sight] = [], back: [UUID] = []
        func add(_ b: Bit) {
            let at = Companion.chosen[b.face.ai + "|" + b.face.k.rawValue]
            if b.plain, at == nil { back.append(b.face.id) } else { some.append(.init(kind: .face, id: b.face.id, body: Sync.write(b.face), at: at.map { Date(timeIntervalSince1970: $0) })) }
        }
        for x in all where x.id != busy { for k in Sync.Face.Part.allCases { if let b = bit(x, k) { add(b) } } }
        add(Bit(face: Sync.Face(ai: "", k: .name, v: me), plain: me.isEmpty))
        try await book.note(some)
        try await book.reseat(back)
        if busy == nil { deck.faces = trace }
    }

    /// 收来的放进本机。这台没接过的那家也记着：名字写得出来，接上以后就是那个样子
    func placeFaces(_ book: SyncBook, _ loose: [Sync.Node], _ off: () -> Bool) async throws {
        for n in loose where n.op.kind == .face {
            guard !off() else { return }
            guard let f = Sync.face(n.op.body), let now = putOn(f, n) else { continue }
            SyncDeck.shared.faces = nil
            try await book.laid(.face, n.op.id, tag: n.op.tag, face: Sync.write(now))
        }
    }

    /// 回：放好以后这一样是什么样；nil 是这回不放
    private func putOn(_ f: Sync.Face, _ n: Sync.Node) -> Sync.Face? {
        let key = f.ai + "|" + f.k.rawValue, when = Date(timeIntervalSince1970: Double(Sync.ms(n.op.stamp)) / 1000)
        /// 跟上回看见的一样才动：这台刚又改了的，下一趟先记下来
        func still(_ now: Bit?) -> Bool {
            guard let now else { return true }      // 头像那张图丢了、读不出来：换上收来的
            return n.face.isEmpty ? now.plain && Companion.chosen[key] == nil || now.face == f : Sync.write(now.face) == n.face
        }
        if f.ai.isEmpty {
            guard f.k == .name else { return nil }
            let me = Home.nickname
            guard still(Bit(face: Sync.Face(ai: "", k: .name, v: me), plain: me.isEmpty)) else { return nil }
            UserDefaults.standard.set(f.v, forKey: "myName")
            Companion.choose(key, at: when)
            return f
        }
        guard tending != f.ai else { return nil }      // 正开着它的资料页在写：关了再放
        let had = everyone.first { $0.id == f.ai }
        guard had.map({ still(bit($0, f.k)) }) ?? true else { return nil }
        var mark: String?
        if f.k == .mark {
            let got = unpacked(f.v)
            guard got.ok else { return nil }
            mark = got.mark
        }
        if let one = minds.first(where: { $0.id == f.ai }) {
            switch f.k {
            case .name: rename(one, f.v, told: true)
            case .mark: if one.avatar != mark { setAvatar(one, mark, told: true) }
            case .prompt:
                var c = Companion.of(f.ai)
                c.prompt = String(f.v.prefix(Companion.promptMost))
                Companion.save(f.ai, c, told: true)
            }
        } else {
            var p = Home.partings[f.ai] ?? Parting(name: Mind.plain(f.ai, "") ?? "AI", avatar: nil, base: "", key: String(f.ai.prefix { $0 != "-" }), me: Companion.of(f.ai), model: nil)
            p.me.reach = .off
            switch f.k {
            case .name: p.name = String(f.v.prefix(20))
            case .mark: p.avatar = mark
            case .prompt: p.me.prompt = String(f.v.prefix(Companion.promptMost))
            }
            retitled { Home.partings[f.ai] = p }
        }
        Companion.choose(key, at: when)
        return everyone.first { $0.id == f.ai }.flatMap { bit($0, f.k) }?.face ?? f
    }
}
