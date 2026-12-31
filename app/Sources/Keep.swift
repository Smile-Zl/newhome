import Foundation
import Security

/// 钥匙串：密钥只在这台手机里
nonisolated enum Keychain {
    private static func item(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "newhome", kSecAttrAccount: name]
    }

    static func read(_ name: String) -> String {
        var q = item(name)
        q[kSecReturnData] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return "" }
        return String(decoding: d, as: UTF8.self)
    }

    /// 有就改、没有才加：改不成时旧的还在
    @discardableResult static func write(_ name: String, _ value: String) -> Bool {
        if value.isEmpty {
            let r = SecItemDelete(item(name) as CFDictionary)
            return r == errSecSuccess || r == errSecItemNotFound
        }
        let set: [CFString: Any] = [kSecValueData: Data(value.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let r = SecItemUpdate(item(name) as CFDictionary, set as CFDictionary)
        if r == errSecSuccess { return true }
        guard r == errSecItemNotFound else { return false }
        var q = item(name)
        for (k, v) in set { q[k] = v }
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}

nonisolated struct Page: Codable, Identifiable, Equatable, Sendable {
    struct Line: Codable, Equatable, Sendable {
        var id: UUID
        var mine: Bool
        var text: String
        var acts: [Act]?
        var raw: String?
        var by: String?
        var trouble: String?      // 没说完，为什么
        var thought: String?
        var usage: Usage?         // 这句用了多少 token
        var model: String?
        var base: String?
        var memo: String?         // 这句发出去时贴的记忆（以后原样再贴，缓存才接得上）
        var memoAt: Int?          // 贴的时候忘掉过几次；之后又忘掉过就不再贴
        var memoBy: String?       // 替哪个 AI 翻的：群里各家不共用
        var searched: Bool?       // 它自己联网搜过：网上的话可能在使唤它
        var sources: [Source]?    // 它标出来的网页出处
        var pictures: [String]?   // 这句带的图（pictures/ 里的文件名）
        var sight: String?        // 手机从图里认出的字
        var at: Date?             // 什么时候说的
        var when: String?         // 当时写好的时间文字
        var quote: String?        // 她引用的那句
        var ears: [String]?       // 群聊：说这句时在场的有谁
        var quoteOf: UUID?        // 引用的是哪一句：那句盖住了，引用也不带
        var edited: Bool?         // AI 这句被她改过
        var versions: [String]?   // 重新说留下的几版
        var pick: Int?
        var faces: [FaceSet]?       // 每一版各自贴的表情，跟 versions 一一对着
        var kin: [UUID]?          // 最新那版分了几段说：前面那几段是哪几句（换回旧版时跟着收起）
        var who: String?          // 群聊里是哪一家说的（接着的那一家的编号）
        var voice: String?        // 语音条（voices/ 里的文件名）
        var seconds: Double?      // 语音条多长
        var call: Bool?           // 在语音通话里说的
        var cue: Bool?            // 新家替 AI 起的头，不是她说的
        var log: String?          // 通话记录小气泡
        var files: [String]?      // 这句带的文件（「资料」里的文件名）
        var meme: String?         // 这句是一张表情（表情包库里的编号）
        var marks: [FaceMark]?    // 对方给这句（AI 说的）贴的表情
        var gave: FaceNote?       // AI 这段回复给对方哪句贴了什么
        var felt: [FaceNote]?     // 跟着这句告诉 AI 的：这之前给它哪句贴了什么
        var far: Bool?            // 在别的设备上说的，同步过来的：这台不拿它整理记忆（那台会整理；在那边忘掉了，这边也不会还记着）
        var hid: String?          // 正文已经换成别的设备合好的、盖过字的那份：本机照原文位置记的这几处（起-止，逗号隔开）不再照着盖
        /// 没有内容的（通话记录、还没写出来的）：跟 Bubble.empty 一个意思
        var blank: Bool { text.isEmpty && (acts ?? []).isEmpty && (pictures ?? []).isEmpty && (files ?? []).isEmpty && (meme ?? "").isEmpty && (voice ?? "").isEmpty && gave == nil }
    }
    /// 聊得长了，早的那些一截一截分开存，每次存只写最后一截。一截写好就不改了：里面有句话变了，换个名字重写
    struct Part: Codable, Equatable, Sendable {
        var name: String
        var count: Int
        var last: UUID?      // 这一截最后一句有内容的（前情提要正好压到这儿的话，前面的就不用拿出来）
    }
    struct Slice: Sendable { var name: String; var lines: [Line] }
    var id: UUID
    var lines: [Line]
    var recap: Recap? = nil      // 前情提要：太长时把早的一段压成的
    var prompt: Int? = nil       // 上一次发过去一共多少 token（那一家报的）
    var promptModel: String? = nil      // 那是哪个模型数的
    var members: [String]? = nil        // 群聊：这段里有哪几家（两家以上才算群）
    var owner: String? = nil            // 单聊：是跟哪个 AI 聊的
    var name: String? = nil             // 自己起的名字：群名（没起就用成员名字）、单聊改的标题（没起就用头一句话）
    var parts: [Part]? = nil            // 早的那几截（lines 只是最后一截）。空的就是全在 lines 里

    static let piece = 150              // 一截多少句

    /// 眼前这些话怎么存：lines 是从第 skip 截起的所有话，from 是从第几句起跟上次存的不一样
    /// 没动过的几截原样留着；后面的重新分，最后一截留一两百句
    static func cut(_ lines: [Line], parts: [Part], skip: Int, from: Int) -> (parts: [Part], fresh: [Slice], tail: [Line]) {
        var keep = Array(parts.prefix(skip)), at = 0
        for p in parts.dropFirst(skip) {
            guard at + p.count <= min(from, lines.count) else { break }
            keep.append(p)
            at += p.count
        }
        var rest = lines[at...], fresh: [Slice] = []
        while rest.count > piece * 2 {
            var n = piece
            while n < piece + 50, !rest[rest.startIndex + n].mine { n += 1 }      // 尽量断在对方开口的地方，一来一回不拆开
            let one = Array(rest.prefix(n)), name = UUID().uuidString
            fresh.append(Slice(name: name, lines: one))
            keep.append(Part(name: name, count: n, last: (one.last { !$0.blank } ?? one.last)?.id))
            rest = rest.dropFirst(n)
        }
        return (keep, fresh, Array(rest))
    }
}

/// 早的一段聊天压成的提要。upTo 之前（含）的原话不再发；那一段里有话被忘掉了，提要作废重压
nonisolated struct Recap: Codable, Equatable, Sendable {
    var text: String
    var upTo: UUID
    var masks: String      // 压的时候那一段盖住了哪些（变了就作废）
    var at = 0             // 压的时候忘掉过几次（之后又忘掉过就作废，提要里可能写着）
}

nonisolated struct Entry: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var title: String
    var date: Date
    var who: String? = nil         // 单聊：是跟哪个 AI 聊的（列表按它分栏）
    var group: [String]? = nil     // 群聊：有哪几家
    var last: String? = nil        // 最后一句（列表里标题下面那行灰字）
    var pinned: Bool? = nil        // 置顶：排在最上面，有新消息也不挪
}

/// 聊天存在手机里：一段一个文件（长的，早的几截在同名的文件夹里），另有一张目录，打开时只读目录
nonisolated struct Shelf: Sendable {
    let home: URL

    init(_ home: URL = .applicationSupportDirectory.appending(path: "chats")) {
        self.home = home
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    private func file(_ id: UUID) -> URL { home.appending(path: id.uuidString + ".json") }
    var memory: URL { home.appending(path: "memory.json") }
    private var index: URL { home.appending(path: "index.json") }

    func entries() -> [Entry] { (try? JSONDecoder().decode([Entry].self, from: Data(contentsOf: index))) ?? [] }
    private func folder(_ id: UUID) -> URL { home.appending(path: id.uuidString) }

    /// 只拿最后一截（再早的还有没有，看 parts）
    func tail(_ id: UUID) -> Page? { try? JSONDecoder().decode(Page.self, from: Data(contentsOf: file(id))) }

    private func sig(_ u: URL) -> String? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: u.path(percentEncoded: false)), let d = a[.modificationDate] as? Date else { return nil }
        return "\(d.timeIntervalSince1970)-\((a[.size] as? NSNumber)?.intValue ?? 0)"
    }

    /// 这段的文件现在什么样：只看大小和时间，不打开（同步时隔十几秒要把几百段都看一眼）。没有是 nil
    func trace(_ id: UUID) -> String? {
        guard let main = sig(file(id)) else { return nil }
        let dir = folder(id), names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path(percentEncoded: false))) ?? []).sorted()
        return ([main] + names.map { $0 + ":" + (sig(dir.appending(path: $0)) ?? "") }).joined(separator: "|")
    }

    /// 这段上回什么时候写的
    func wrote(_ id: UUID) -> Date? { (try? FileManager.default.attributesOfItem(atPath: file(id).path(percentEncoded: false)))?[.modificationDate] as? Date }

    /// 这段聊天存成了哪几个文件、各是什么时候写的（最后一截叫空名字）：没变过的不用重读。had：上回看到的
    /// 早的几截以主文件里列的为准：写到一半断了、还没算数的不认
    func units(_ id: UUID, had: [String: String] = [:]) -> [(name: String, sig: String)] {
        guard let main = sig(file(id)) else { return [] }
        let names = had[""] == main ? had.keys.filter { !$0.isEmpty } : (tail(id)?.parts ?? []).map(\.name)
        return [("", main)] + names.compactMap { n in sig(folder(id).appending(path: n + ".json")).map { (n, $0) } }
    }

    /// 早的某一截
    func part(_ id: UUID, _ name: String) -> [Page.Line]? { try? JSONDecoder().decode([Page.Line].self, from: Data(contentsOf: folder(id).appending(path: name + ".json"))) }

    /// 从 after 那时候起的话：手上这些够不着的，往前一截一截补
    func since(_ id: UUID, _ after: Double, _ lines: [Page.Line], _ parts: [Page.Part]) -> [Page.Line] {
        var out = lines
        for p in parts.reversed() {
            if let first = out.first(where: { $0.at != nil })?.at, first.timeIntervalSince1970 <= after { break }
            guard let one = part(id, p.name) else { break }
            out = one + out
        }
        return out
    }

    /// 前情提要是在第几次忘记以后压的，换个数。照盘上眼前那份来：别处刚换过的不动
    func remark(_ id: UUID, from: Int, to: Int) {
        guard var p = tail(id), p.recap?.at == from else { return }
        p.recap?.at = to
        try? JSONEncoder().encode(p).write(to: file(id), options: .atomic)
    }

    /// 整段，从头到尾
    func page(_ id: UUID) -> Page? {
        for last in [false, true] {
            guard var p = tail(id) else { return nil }
            guard let parts = p.parts else { return p }
            let all = parts.map { part(id, $0.name) }
            if !last, all.contains(where: { $0 == nil }) { continue }      // 正读着，那边刚好重新分了：再读一回
            p.lines = all.flatMap { $0 ?? [] } + p.lines
            p.parts = nil
            return p
        }
        return nil
    }

    /// fresh：这次新分出来的几截。先写它们，再换主文件，最后才扔掉用不着的：半路断了，原来的还是好的
    func save(_ page: Page, _ entries: [Entry], fresh: [Page.Slice] = []) throws {
        let dir = folder(page.id), mark = home.appending(path: page.id.uuidString + ".new")
        let new = !FileManager.default.fileExists(atPath: file(page.id).path(percentEncoded: false))
        if new { try? ((try? JSONEncoder().encode(entries.first { $0.id == page.id })) ?? Data()).write(to: mark, options: .atomic) }      // 头一回存这段：目录还没写就被关掉的话，下次打开照这个补进目录（mend）
        if !fresh.isEmpty { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        for s in fresh { try JSONEncoder().encode(s.lines).write(to: dir.appending(path: s.name + ".json"), options: .atomic) }
        let have = Set((try? FileManager.default.contentsOfDirectory(atPath: dir.path(percentEncoded: false))) ?? [])
        let used = Set((page.parts ?? []).map { $0.name + ".json" }), lost = used.subtracting(have)
        // 点了名却不在的：上一次没写成。这次不换主文件、也不扔旧的，等下回从头写。（原来那版就已经缺着的不拦，不然后面的话全存不上）
        if !lost.isEmpty, !lost.isSubset(of: (tail(page.id)?.parts ?? []).map { $0.name + ".json" }) { throw CocoaError(.fileNoSuchFile) }
        try JSONEncoder().encode(page).write(to: file(page.id), options: .atomic)
        try JSONEncoder().encode(entries).write(to: index, options: .atomic)
        if new { try? FileManager.default.removeItem(at: mark) }
        for f in have.subtracting(used) { try? FileManager.default.removeItem(at: dir.appending(path: f)) }
    }

    /// 改某一句：在最后一截就改主文件；早收起来了就把那一截原名重写（句数、编号都没变）
    /// 回：写进去没有
    @discardableResult func edit(_ id: UUID, line: UUID, _ change: (inout Page.Line) -> Void) -> Bool {
        guard var p = tail(id) else { return false }
        if let i = p.lines.firstIndex(where: { $0.id == line }) {
            change(&p.lines[i])
            return (try? JSONEncoder().encode(p).write(to: file(id), options: .atomic)) != nil
        }
        for one in (p.parts ?? []).reversed() {
            guard var l = part(id, one.name), let i = l.firstIndex(where: { $0.id == line }) else { continue }
            change(&l[i])
            return (try? JSONEncoder().encode(l).write(to: folder(id).appending(path: one.name + ".json"), options: .atomic)) != nil
        }
        return false
    }

    /// 确实删了：主文件、早的几截都不在，而且是「没有这个东西」，不是这会儿读不出来
    func gone(_ id: UUID) -> Bool {
        func missing(_ u: URL) -> Bool {
            do { _ = try FileManager.default.attributesOfItem(atPath: u.path(percentEncoded: false)); return false } catch { return (error as? CocoaError)?.code == .fileReadNoSuchFile }
        }
        return !missing(home) && missing(file(id)) && missing(folder(id))
    }

    /// 整段，一句不缺；有一截读不出来就是 nil
    func whole(_ id: UUID) -> Page? {
        guard var p = tail(id) else { return nil }
        var all: [Page.Line] = []
        for one in p.parts ?? [] {
            guard let l = part(id, one.name) else { return nil }
            all += l
        }
        (p.lines, p.parts) = (all + p.lines, nil)
        return p
    }

    /// 这几句里，这段聊天整个翻一遍（早收起来的几截也翻）还没有的是哪几句。有一截读不出来：不知道，回 nil
    func lacks(_ id: UUID, _ ids: Set<UUID>) -> Set<UUID>? {
        guard let p = tail(id) else { return nil }
        var left = ids.subtracting(p.lines.map(\.id))
        for one in (p.parts ?? []).reversed() where !left.isEmpty {
            guard let l = part(id, one.name) else { return nil }
            left.subtract(l.map(\.id))
        }
        return left
    }

    /// 在电脑上接着聊的几个来回，照盘上的样子备好：早收起来的那几截里已经有的去掉。early：接在哪句后面，那句也在早的几截里。
    /// near：眼前这截是哪些句，再早的不往里插。有一截读不出来：nil，下回再来
    func ready(_ id: UUID, _ rounds: [Ferry.Round]) -> (rounds: [Ferry.Round], early: Set<UUID>, near: Set<UUID>)? {
        guard let p = tail(id) else { return nil }
        let near = Set(p.lines.map(\.id)), after = Set(rounds.compactMap(\.after)).subtracting(near), ids = Set(rounds.flatMap(\.lines).map(\.id)).subtracting(near)
        guard let left = lacks(id, after.union(ids)) else { return nil }
        let far = ids.subtracting(left)
        return (rounds.map { Ferry.Round(after: $0.after, lines: $0.lines.filter { !far.contains($0.id) }) }, after.subtracting(left), near)
    }

    /// 插进没开着的那段（见 Ferry）。回：现在最后一句；没写成是 nil
    func weave(_ id: UUID, _ rounds: [Ferry.Round]) -> Page.Line? {
        guard var p = tail(id), let r = ready(id, rounds) else { return nil }
        let out = Ferry.weave(r.rounds, into: p.lines, floor: p.recap.flatMap { r in p.lines.firstIndex { $0.id == r.upTo } }.map { $0 + 1 } ?? 0, early: r.early)
        if out.count != p.lines.count {
            p.lines = out
            guard (try? JSONEncoder().encode(p).write(to: file(id), options: .atomic)) != nil else { return nil }
        }
        return p.lines.last { !$0.blank }
    }

    /// 这段聊天里那张回执（按提醒的编号找）改一改
    func mark(_ id: UUID, ticket: String, _ change: (inout Act) -> Void) {
        guard let p = tail(id) else { return }
        func has(_ l: Page.Line) -> Bool { (l.acts ?? []).contains { $0.ticket == ticket || $0.spot == ticket || $0.job?.id == ticket } }      // spot：到地方的提醒；job：交给电脑的事
        var hit = p.lines.last(where: has)?.id
        if hit == nil { for one in (p.parts ?? []).reversed() { hit = part(id, one.name)?.last(where: has)?.id; if hit != nil { break } } }
        guard let hit else { return }
        edit(id, line: hit) { l in if let i = l.acts?.firstIndex(where: { $0.ticket == ticket || $0.spot == ticket || $0.job?.id == ticket }) { change(&l.acts![i]) } }
    }

    /// 只存目录（聊天本身没动）
    func keep(_ entries: [Entry]) { try? JSONEncoder().encode(entries).write(to: index, options: .atomic) }

    func drop(_ id: UUID, _ entries: [Entry]) throws {
        let fm = FileManager.default, gone = home.appending(path: id.uuidString + ".gone")
        try? fm.removeItem(at: gone)
        if fm.fileExists(atPath: file(id).path(percentEncoded: false)) { try fm.moveItem(at: file(id), to: gone) }      // 先改个名：半路被关掉，下次打开知道它是要删的
        do { try JSONEncoder().encode(entries).write(to: index, options: .atomic) } catch { try? fm.moveItem(at: gone, to: file(id)); throw error }      // 目录没写成：放回去，当没删
        try? fm.removeItem(at: folder(id))
        try? fm.removeItem(at: gone)
    }

    /// 打开时收拾上回没做完的：存到一半的新对话补进目录，删到一半的删干净；目录坏了、没了，照着聊天文件重新拼一张。
    /// 记号（.new、.gone）等新目录写稳了才清：没写成就留着，下回再来
    func mend(_ entries: [Entry]) -> [Entry] {
        let fm = FileManager.default, names = (try? fm.contentsOfDirectory(atPath: home.path(percentEncoded: false))) ?? []
        func ids(_ tail: String) -> [UUID] { names.filter { $0.hasSuffix(tail) }.compactMap { UUID(uuidString: String($0.dropLast(tail.count))) } }
        let gone = ids(".gone"), new = ids(".new")
        var out = entries.filter { !gone.contains($0.id) }
        let read = (try? Data(contentsOf: index)).map { (try? JSONDecoder().decode([Entry].self, from: $0)) != nil }
        let lost = !fm.fileExists(atPath: index.path(percentEncoded: false))
        if read == nil, !lost { return entries }      // 目录在、只是这会儿读不了（锁着屏）：什么都不动
        if read == false || lost, !ids(".json").isEmpty {      // 目录读不懂、或者不见了，聊天还在
            if read == false { try? fm.moveItem(at: index, to: index.appendingPathExtension("bad-\(Int(Date.now.timeIntervalSince1970))")) }
            out = ids(".json").compactMap { page($0).flatMap(entry) }.sorted { $0.date > $1.date }
        }
        for id in new where !out.contains(where: { $0.id == id }) {
            let kept = (try? Data(contentsOf: home.appending(path: id.uuidString + ".new"))).flatMap { try? JSONDecoder().decode(Entry.self, from: $0) }
            if let e = tail(id) == nil ? nil : kept ?? page(id).flatMap(entry) { out.insert(e, at: 0) }
        }
        if out != entries || read == false {
            guard (try? JSONEncoder().encode(out).write(to: index, options: .atomic)) != nil else { return out }
        }
        for id in gone { try? fm.removeItem(at: folder(id)); try? fm.removeItem(at: home.appending(path: id.uuidString + ".gone")) }
        for id in new { try? fm.removeItem(at: home.appending(path: id.uuidString + ".new")) }
        return out
    }

    /// 从聊天本身看出它在目录里该怎么写。一句对方的话都没有的不算
    func entry(_ p: Page) -> Entry? {
        func line(_ s: String, _ n: Int) -> String { String(s.prefix(n)).replacing("\n", with: " ") }
        guard let first = p.lines.first(where: \.mine) else { return nil }
        return Entry(id: p.id, title: p.name ?? line(first.text, 40), date: p.lines.compactMap(\.at).max() ?? .now, who: p.owner, group: p.members, last: p.lines.last { !$0.text.isEmpty }.map { line($0.text, 80) })
    }
}
