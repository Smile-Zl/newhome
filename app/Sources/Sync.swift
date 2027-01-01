import CryptoKit
import Foundation

/// 同一个人的几台设备，对话自己对上。走对方自己的 iCloud 私有库，不经过我们（方案和为什么这么定：design/同步方案.md）。
/// 这个文件是规矩和账本：不碰 iCloud、不碰界面，测试拿几台假设备随机折腾它（SyncTests）。
/// 连 iCloud 的在 SyncCloud.swift，跟聊天页接起来的在 SyncHome.swift。
nonisolated enum Sync {
    static let version = 3      // 传出去的样子变了就加一：旧版本收到会停下来，不拿自己看不懂的去盖。2：每句写着是哪个 AI 说的，群聊有成员、在场的有谁。3：视频、动态背景（只有这两样写 3，别的照写 2，见 Op.since）

    // MARK: 时钟

    /// 混合逻辑时钟，写成「毫秒-计数-设备号」，按字符串比大小。收到更大的，自己的跟着往前走；手机的钟往回拨，写出来的也只会变大
    struct Clock: Sendable, Equatable {
        var ms: Int64 = 0
        var n = 0
        let device: String      // 八位，没有「-」

        mutating func tick(_ now: Date = .now) -> String {
            let t = Int64(now.timeIntervalSince1970 * 1000)
            if t > ms { (ms, n) = (t, 0) } else if n < 99_999 { n += 1 } else { (ms, n) = (ms + 1, 0) }
            return Clock.pad(ms, 13) + "-" + Clock.pad(Int64(n), 5) + "-" + device
        }
        mutating func see(_ stamp: String) {
            let p = stamp.split(separator: "-")
            guard p.count == 3, let m = Int64(p[0]), let c = Int(p[1]), m > ms || m == ms && c > n else { return }
            (ms, n) = (m, c)
        }
        static func pad(_ v: Int64, _ w: Int) -> String { let s = String(v); return String(repeating: "0", count: max(0, w - s.count)) + s }
    }

    // MARK: 账上的一行

    enum Kind: String, Codable, Sendable { case line = "L", talk = "T", memo = "M", jot = "J", lore = "K", terms = "W", entry = "D", face = "P", work = "A", past = "B", paper = "C", film = "V" }      // 一句话；一整段（名字、跟谁聊、置顶）；一条记忆、手记、知识库、一个 AI 的记忆跟别家分不分（SyncUnits.swift）；自带应用里的一笔（SyncApps.swift）；一个 AI 的名字、头像、Prompt（SyncFaces.swift）；自己做的一个应用、这台见过的它的一版（只留在本机，SyncWorks.swift）；发送的一份文件（SyncPapers.swift）；AI 做的一段视频（SyncFilms.swift）

    /// 传出去的一条：某样东西现在是什么样。写好就不再改，变了就另写一条、把旧的那条删掉——两台永远不会抢着改同一条
    struct Op: Sendable, Equatable {
        var kind: Kind, chat: UUID, id: UUID
        var tag: String             // 这一条记录自己的编号（也是一个时间戳）：合并位置时会另写一条，编号变、内容的时间不变，不把旧内容抬成最新的
        var stamp: String           // 内容是哪一刻的
        var born: String            // 位置是哪一刻登记的
        var dead = false
        var veil = 0                // 忘掉过几回。盖过字的压过没盖的，不管谁晚：另一台没听说时又动了它，也不能把原话顶回来
        var parent: UUID? = nil     // 登记时前面是哪句
        var mid = false             // 登记时是插在中间的，不是接在最后的
        var body = ""               // 投影（JSON）；删了是空的
        var name: String { Op.name(kind, id, tag) }
        static func name(_ k: Kind, _ id: UUID, _ tag: String) -> String { k.rawValue + id.uuidString + "." + tag }
        /// 从第几版起看得懂：旧版本不认识的才让它停下来，别的照收
        var since: Int { kind == .film || kind == .work && body.contains("\"scene\":true") ? 3 : 2 }
    }

    struct Node: Sendable, Equatable {
        var op: Op
        var face = ""           // 上回看到时，本机那句的投影的指纹（空的：还没放进文件过）。本机改没改只跟它比，不跟收来的比
        var mask = ""           // 上回看到时，本机盖住了哪些字
        var hush = 0            // 放进文件的是第几回盖过的
        var sent = false        // iCloud 上已经有这一条了
        var out = false         // 以前传出去过（或者就是收来的）
        var applied = true      // 已经放进本机的文件了
        var placed = false      // 文件里有它
        var was: [String] = []  // 这一条传稳以后，iCloud 上该删掉的旧的那几条
    }

    static func print(_ s: String) -> String { SHA256.hash(data: Data(s.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined() }

    // MARK: 先后

    /// 整段是一棵树：深度优先走一遍就是顺序。同一句后面：插在中间的排前面、后插的更靠前；接在最后的排后面、先说的在前。
    /// 删掉的还占着位置，后面接着它的不会乱跑。两台同时接着同一句往下说，两串各自连着，不穿插
    static func order(_ nodes: [UUID: Node]) -> [UUID] {
        var kids: [UUID?: [Node]] = [:]
        for n in nodes.values { kids[n.op.parent.flatMap { nodes[$0] == nil ? nil : $0 }, default: []].append(n) }
        func sorted(_ p: UUID?) -> [UUID] {
            (kids[p] ?? []).sorted { a, b in
                if a.op.mid != b.op.mid { return a.op.mid }
                if a.op.born != b.op.born { return a.op.mid ? a.op.born > b.op.born : a.op.born < b.op.born }
                return a.op.id.uuidString < b.op.id.uuidString
            }.map(\.op.id)
        }
        var out: [UUID] = [], seen = Set<UUID>(), stack = Array(sorted(nil).reversed())
        while let k = stack.popLast() {
            guard seen.insert(k).inserted else { continue }
            out.append(k)
            stack += sorted(k).reversed()
        }
        if out.count < nodes.count { out += nodes.values.filter { !seen.contains($0.op.id) }.sorted { $0.op.born < $1.op.born }.map(\.op.id) }      // 绕成圈的（只有坏数据才会）：放最后，不丢
        return out
    }

    // MARK: 本机改了什么

    struct Row: Sendable, Equatable { var id: UUID; var body: String; var mask = "" }      // mask：本机盖住了哪些字
    enum Found: Sendable, Equatable { case same, changed, doubtful }

    /// 拿文件里现在的样子跟账比：多的登记，少的记成删了，变了的记新样子。rows 照文件里的先后
    /// sure：一次少了很多句的，隔一趟再读还是这样，才信
    static func scan(_ rows: [Row], _ nodes: inout [UUID: Node], chat: UUID, _ clock: inout Clock, sure: Bool = false) -> Found {
        let have = Set(rows.map(\.id)), there = nodes.values.filter { !$0.op.dead && $0.placed }, lost = there.filter { !have.contains($0.op.id) }
        if !sure, lost.count > 20, lost.count * 2 > there.count { return .doubtful }
        var changed = !lost.isEmpty
        for n in lost.sorted(by: { $0.op.born < $1.op.born }) { nodes[n.op.id] = bury(n, &clock) }
        var after = Array(repeating: false, count: rows.count + 1)      // 这句后面有没有登记过的
        for i in rows.indices.reversed() { after[i] = after[i + 1] || nodes[rows[i].id].map { !$0.op.dead } == true }
        for (i, r) in rows.enumerated() {
            guard var n = nodes[r.id] else {
                let t = clock.tick()
                nodes[r.id] = Node(op: Op(kind: .line, chat: chat, id: r.id, tag: t, stamp: t, born: t, veil: r.mask.isEmpty ? 0 : 1, parent: i > 0 ? rows[i - 1].id : nil, mid: after[i + 1], body: r.body), face: print(r.body), mask: r.mask, hush: r.mask.isEmpty ? 0 : 1, placed: true)
                changed = true
                continue
            }
            if n.op.dead { continue }      // 账上删了、文件里还有：等会儿放的时候处理（见 lay）
            let now = print(r.body)
            let hid = r.mask != n.mask && !r.mask.isEmpty      // 刚又忘掉了什么
            guard !n.placed || n.face != now || hid else { continue }
            // 本机改的。两样不算：从没放过、文件里却有的（两台从同一份备份来），不知道谁新，照账上的；别处忘掉了、还没放进来的，本机这份还是原话，不能拿它去盖
            if r.body != n.op.body, hid || n.face != now && (!n.face.isEmpty || n.applied) && (n.applied || n.op.veil <= n.hush) {
                var body = r.body
                if hid, !n.applied, n.op.veil > n.hush, let a = read(r.body), let b = read(n.op.body), !tucks(a.text, b.text) { body = wiped(a) }      // 别处刚忘掉的还没放进来，本机又忘掉了别的字：两边都得盖住
                if hid { n.op.veil += 1 }
                if n.applied { n.hush = n.op.veil }
                touch(&n, body, &clock)
            }
            n.mask = r.mask
            (n.face, n.placed) = (now, true)
            nodes[r.id] = n
            changed = true
        }
        return changed ? .changed : .same
    }

    /// 正要放进文件的一句，放好以后什么样。fresh：原来文件里没有它
    struct Laid: Codable, Sendable { var face: String, mask: String, hush: Int, fresh: Bool }
    /// 上回写进了文件、没来得及记账就被关掉：照当时记下的补上，再去扫。不补的话，对方接着删掉其中一句，会当成从没放过、又补回来
    /// 头一回放进去的在文件里见到了一句，才说明真写成了；没见到就只补对得上的那几句，别的不当成写过
    static func mend(_ rows: [Row], _ nodes: inout [UUID: Node], _ put: [UUID: Laid]) {
        let have = Dictionary(rows.filter { put[$0.id] != nil }.map { ($0.id, print($0.body)) }, uniquingKeysWith: { a, _ in a })
        let wrote = have.keys.contains { put[$0]?.fresh == true }
        for (id, p) in put {
            guard var n = nodes[id], wrote || have[id] == p.face else { continue }
            if !n.op.dead { (n.placed, n.face, n.mask, n.hush) = (true, p.face, p.mask, p.hush) }
            else if have[id] != nil, !n.placed { (n.placed, n.applied) = (true, false) }      // 这会儿别处又把它删了：等着从文件里拿掉
            nodes[id] = n
        }
    }

    /// 换成新样子
    static func touch(_ n: inout Node, _ body: String, _ clock: inout Clock) {
        n.was.append(n.op.tag)
        let t = clock.tick()
        (n.op.tag, n.op.stamp, n.op.body, n.sent) = (t, t, body, false)
    }

    /// 放好以后，本机这份的投影跟账上那条不一样（本机还盖着别的字、引用的那句在别处忘掉了）：账上也换成现在的，不让旧的那条传出去
    static func square(_ n: inout Node, _ r: Row, _ clock: inout Clock) {
        if r.body != n.op.body {
            if r.mask != n.mask, !r.mask.isEmpty { n.op.veil += 1 }
            touch(&n, r.body, &clock)
        }
        (n.face, n.mask, n.hush) = (print(r.body), r.mask, n.op.veil)
    }

    /// 记成删了：只剩编号和位置
    static func bury(_ n: Node, _ clock: inout Clock) -> Node {
        var n = n
        touch(&n, "", &clock)
        n.op.dead = true
        (n.face, n.applied, n.placed) = ("", true, false)
        return n
    }

    // MARK: 收到一条

    /// 删掉的永远赢；都没删，忘掉得多的赢，再看时间。位置照登记得早的那份（从同一份备份搬过来的两台，同一句会各登记一回）
    static func take(_ r: Op, _ nodes: inout [UUID: Node], _ clock: inout Clock) {
        clock.see(r.tag)
        clock.see(r.stamp)
        guard let o = nodes[r.id] else {
            nodes[r.id] = Node(op: r, sent: true, out: true, applied: false)      // 删了的也一样：账上没有，文件里可能有（从旧备份来的）
            return
        }
        var m = o
        m.out = true
        guard o.op.tag != r.tag else { m.sent = true; nodes[r.id] = m; return }
        let win = r.dead != o.op.dead ? r.dead : r.veil != o.op.veil ? r.veil > o.op.veil : r.stamp > o.op.stamp
        if win { (m.op.stamp, m.op.dead, m.op.veil, m.op.body) = (r.stamp, r.dead, r.veil, r.body) }
        if r.born < o.op.born { (m.op.born, m.op.parent, m.op.mid) = (r.born, r.parent, r.mid) }
        if !m.op.dead, r.veil > 0, o.op.veil > 0, let a = read(m.op.body), let b = read(win ? o.op.body : r.body), a.text != b.text, !tucks(a.text, b.text) {      // 两台各忘掉了这句里不一样的字：赢的那份还露着另一台忘掉的，整句盖住
            (m.op.body, m.op.veil) = (wiped(a), max(r.veil, o.op.veil) + 1)
        }
        func fits(_ x: Op) -> Bool { x.stamp == m.op.stamp && x.dead == m.op.dead && x.veil == m.op.veil && x.born == m.op.born && x.body == m.op.body }
        if fits(r), !fits(o.op) || r.tag > o.op.tag {      // 就是收来的那条
            m.was.append(o.op.tag)
            (m.op.tag, m.sent) = (r.tag, true)
        } else if fits(o.op) { m.was.append(r.tag) } else {      // 内容取一边、位置取另一边：哪边那条都不全，另写一条
            m.was += [o.op.tag, r.tag]
            (m.op.tag, m.sent) = (clock.tick(), false)
        }
        if m.op.dead != o.op.dead || m.op.body != o.op.body || m.op.born != o.op.born { m.applied = false }
        if m.op.dead, !m.placed, m.op.kind == .line { m.applied = true }
        nodes[r.id] = m
    }

    /// a 露出来的，b 里都露着：换成 a 不会漏出 b 盖住的字。开头、结尾要对得上位置；说不准的算不行
    static func tucks(_ a: String, _ b: String) -> Bool {
        let all = a.components(separatedBy: "…")
        guard all.count > 1 else { return a == b }
        guard let head = all.first, let tail = all.last, b.hasPrefix(head), b.hasSuffix(tail), b.count >= head.count + tail.count else { return false }
        var from = b.index(b.startIndex, offsetBy: head.count)
        let to = b.index(b.endIndex, offsetBy: -tail.count)
        for piece in all.dropFirst().dropLast() where !piece.isEmpty {
            guard let r = b.range(of: piece, range: from..<to) else { return false }
            from = r.upperBound
        }
        return true
    }
    /// 整句盖住，别处可能写着它的也去掉
    private static func wiped(_ l: Page.Line) -> String {
        var l = bare(l)
        l.text = "…"
        return write(l)
    }
    private static func bare(_ l: Page.Line) -> Page.Line {
        var f = l
        (f.versions, f.pick, f.faces, f.kin, f.sight, f.quote, f.sources, f.voice, f.seconds) = (nil, nil, nil, nil, nil, nil, nil, nil, nil)
        f.acts = f.acts.map { $0.map(hushed) }
        return f
    }

    // MARK: 合成一段

    /// 照账把一段重新摆好。old 是文件里现在的样子（扫过的）。没有内容、不传的那几句跟着它前面那句走
    /// 回：摆好的；账上哪几句已经在里面了（读不懂的不算，下回再来）；back：有换了编号留下的，账上还没有，得再扫一遍
    static func lay(_ nodes: [UUID: Node], over old: [Page.Line], masks: [String: [Range<Int>]] = [:]) -> (lines: [Page.Line], done: Set<UUID>, back: Bool) {
        let mine = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var extra: [UUID?: [Page.Line]] = [:], anchor: UUID?, back = false
        for l in old {
            guard let n = nodes[l.id] else { extra[anchor, default: []].append(l); continue }
            if !n.op.dead { anchor = l.id }
            else if n.applied, face(l, mask(l, masks)) != nil {      // 账上早就删了，文件里又冒出来（撤销得晚了）：删掉的编号回不来，换个编号留着，当新说的
                var g = covered(l, mask(l, masks))      // 盖住的字是按编号记的：换了编号就得真换掉
                g.id = derive(l.id, n.op.tag)
                back = true
                extra[anchor, default: []].append(g)
            }
        }
        var out = extra[nil] ?? [], done = Set<UUID>()
        for id in order(nodes) {
            guard let n = nodes[id] else { continue }
            guard !n.op.dead else { done.insert(id); continue }
            let was = mine[id]
            if n.applied, let was { out.append(was) } else if let b = read(n.op.body) { out.append(wear(b, over: was, was.map { mask($0, masks) } ?? [])) } else if let was { out.append(was); out += extra[id] ?? []; continue } else { continue }
            done.insert(id)
            out += extra[id] ?? []
        }
        let hid = veiled(nodes, masks)      // 在别的设备上忘掉的：这台上引用它的也去掉
        if !hid.isEmpty { for i in out.indices where out[i].quote != nil && out[i].quoteOf.map({ hid.contains($0) }) ?? true { out[i].quote = nil } }      // 早先的引用没记是哪句的：说不准，也去掉
        return (out, done, back)
    }
    /// 在别的设备上盖住过字的那几句（本机盖的不算：本机另有办法）
    static func veiled(_ nodes: [UUID: Node], _ masks: [String: [Range<Int>]]) -> Set<UUID> { Set(nodes.values.filter { $0.op.veil > 0 && !$0.op.dead && (masks[$0.op.id.uuidString] ?? []).isEmpty }.map(\.op.id)) }

    // MARK: 一句话传成什么样

    /// 这句现在该盖哪几处：正文已经换成盖过字的那份了，照原文位置记的就不作数；换了以后又忘掉的照样算
    static func mask(_ l: Page.Line, _ masks: [String: [Range<Int>]]) -> [Range<Int>] {
        let all = masks[l.id.uuidString] ?? []
        guard let hid = l.hid, !all.isEmpty else { return all }
        let old = Set(hid.split(separator: ",").map(String.init))
        return all.filter { !old.contains(span($0)) }
    }
    static func span(_ r: Range<Int>) -> String { "\(r.lowerBound)-\(r.upperBound)" }

    /// 盖住的字真换掉。谁说的、在场的有谁不动
    static func covered(_ l: Page.Line, _ mask: [Range<Int>]) -> Page.Line {
        guard !mask.isEmpty, var f = face(l, mask) else { return l }
        (f.who, f.ears) = (l.who, l.ears)
        return f
    }

    /// 投影：给别的设备看的那一份。忘掉的字换成「…」；贴过的记忆、原样的思考、本机排的提醒和任务编号都不带。
    /// 没有内容的回 nil（不传）
    static func face(_ l: Page.Line, _ mask: [Range<Int>]) -> Page.Line? {
        if l.blank, l.trouble == nil, (l.log ?? "").isEmpty { return nil }
        var f = l
        (f.raw, f.by, f.usage, f.thought) = (nil, nil, nil, nil)
        (f.memo, f.memoAt, f.memoBy, f.felt, f.ears, f.who, f.far, f.hid) = (nil, nil, nil, nil, nil, nil, nil, nil)
        f.acts = l.acts.map { all in all.map { a in
            var a = a
            (a.ticket, a.spot, a.rule, a.job, a.root, a.gone) = (nil, nil, nil, nil, nil, nil)
            return memory.contains(a.name) ? hushed(a) : a
        } }
        if !mask.isEmpty {      // 盖住过字的：别处也可能写着它，都不带
            f = bare(f)
            f.text = Vault.cover(l.text, mask)
        }
        return f
    }

    /// 记忆那几样工具：参数和结果里就是记忆本身，忘掉的时候不会跟着改，一律不带
    static let memory: Set<String> = ["remember", "note", "recall", "change_memory"]
    private static func hushed(_ a: Act) -> Act { var a = a; a.input = "{}"; if !a.result.isEmpty { a.result = "…" }; return a }

    private static func coder() -> JSONEncoder { let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]; return e }
    static func write<T: Encodable>(_ x: T) -> String { (try? coder().encode(x)).map { String(decoding: $0, as: UTF8.self) } ?? "" }
    static func read(_ s: String) -> Page.Line? { try? JSONDecoder().decode(Page.Line.self, from: Data(s.utf8)) }
    /// 引用的那句盖住了字、或者找不到了（改过字会换编号，盖住的字跟着新编号走）：引用也不带。here：这段里现在有哪几句；veiled：别处盖过字的
    static func row(_ l: Page.Line, _ masks: [String: [Range<Int>]], here: Set<UUID>, veiled: Set<UUID> = []) -> Row? {
        let mine = mask(l, masks)
        guard var f = face(l, mine) else { return nil }
        if l.mine { f.ears = (l.ears ?? []).count > 1 ? l.ears : nil } else { f.who = l.who }      // 单聊也写：以后拉了别人进来、换了成员，这句还是它说的
        var hid = mine.map(span).sorted()
        if f.quote != nil, !masks.isEmpty || !veiled.isEmpty, f.quoteOf.map({ !here.contains($0) || veiled.contains($0) || masks[$0.uuidString]?.isEmpty == false }) ?? true {
            f.quote = nil
            hid.append("q")      // 也算忘掉：要压过别处还带着引用的那条
        }
        return Row(id: l.id, body: write(f), mask: hid.joined(separator: ","))
    }
    static func rows(_ lines: [Page.Line], _ masks: [String: [Range<Int>]], veiled: Set<UUID> = []) -> [Row] {
        let here = Set(lines.map(\.id))
        return lines.compactMap { row($0, masks, here: here, veiled: veiled) }
    }

    /// 收来的样子盖到本机那句上：本机才有的（贴过的记忆、原样的思考、排着的提醒）留着；正文盖住以后跟收来的一样，就留本机的原文
    static func wear(_ b: Page.Line, over was: Page.Line?, _ mask: [Range<Int>]) -> Page.Line {
        guard let was, let seen = face(was, mask) else {
            var l = b
            l.far = true
            return l
        }
        var l = was
        func take<T: Equatable>(_ k: WritableKeyPath<Page.Line, T>) { if seen[keyPath: k] != b[keyPath: k] { l[keyPath: k] = b[keyPath: k] } }
        take(\.text); take(\.trouble); take(\.model); take(\.base); take(\.searched); take(\.sources); take(\.pictures); take(\.sight); take(\.at); take(\.when)
        take(\.quote); take(\.quoteOf); take(\.edited); take(\.versions); take(\.pick); take(\.faces); take(\.kin); take(\.voice); take(\.seconds); take(\.call)
        take(\.cue); take(\.log); take(\.files); take(\.fileIDs); take(\.meme); take(\.marks); take(\.gave)
        if let w = b.who { l.who = w }      // 没写的是那台也不知道：这台记着的不动
        if let e = b.ears { l.ears = e }
        if seen.text != b.text {      // 那些是照原来的字写的
            (l.raw, l.by, l.memo, l.memoAt, l.memoBy, l.thought) = (nil, nil, nil, nil, nil, nil)
            if !mask.isEmpty { l.hid = ((l.hid.map { [$0] } ?? []) + mask.map(span)).joined(separator: ",") }
        }
        if seen.acts != b.acts {
            let had = Dictionary((was.acts ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            l.acts = b.acts.map { all in all.map { a in
                guard let o = had[a.id] else { return a }
                var a = a
                (a.ticket, a.spot, a.rule, a.job, a.root, a.gone) = (o.ticket, o.spot, o.rule, o.job, o.root, o.gone)
                return a
            } }
        }
        return l
    }

    /// 这句带着哪几个文件：图、步骤里的图、语音、表情
    static func files(_ l: Page.Line) -> [String] { ((l.pictures ?? []) + (l.acts ?? []).compactMap(\.shot) + [l.voice, l.meme].compactMap { $0 } + (l.acts ?? []).compactMap(\.meme)).filter { !$0.isEmpty } }

    /// 文件放在哪。名字是别处来的：只认自己会起的那几种，别的不碰
    static func spot(_ name: String, _ home: URL) -> URL? {
        if name.hasSuffix(".jpg"), Hold.ok(String(name.dropLast(4))) { return home.appending(path: "pictures/" + name) }
        if name.hasSuffix(".m4a"), Hold.ok(String(name.dropLast(4))) { return home.appending(path: "voices/" + name) }
        if name.hasSuffix(".paper"), let id = UUID(uuidString: String(name.dropLast(6))) { return Hold(home: home.appending(path: "carried")).spot(id) }
        if name.hasSuffix(".film"), let id = UUID(uuidString: String(name.dropLast(5))) { return Reel.spot(id, home.appending(path: "files")) }
        return MemeBox.ok(name) ? home.appending(path: "memes/" + name) : nil
    }

    // MARK: 一整段

    /// 一段对话本身：自己起的名字、跟哪个 AI、置顶；群聊有哪几家
    struct Talk: Codable, Equatable, Sendable {
        var name: String?
        var who: String?
        var pinned: Bool?
        var members: [String]?
    }
    static func talk(_ s: String) -> Talk? { try? JSONDecoder().decode(Talk.self, from: Data(s.utf8)) }

    /// 是哪台设备写的
    static func author(_ stamp: String) -> String { stamp.split(separator: "-").last.map(String.init) ?? "" }

    /// 删整段时里面有哪几句，挤成一串：每句 22 个字
    static func pack(_ ids: some Sequence<UUID>) -> String {
        write(["seen": Set(ids).map(short).sorted().joined()])
    }
    static func seen(_ body: String) -> Set<String> {
        let s = Array(((try? JSONDecoder().decode([String: String].self, from: Data(body.utf8)))?["seen"] ?? ""))
        return Set(stride(from: 0, to: s.count - s.count % 22, by: 22).map { String(s[$0..<($0 + 22)]) })
    }
    static func short(_ id: UUID) -> String { String(withUnsafeBytes(of: id.uuid) { Data($0) }.base64EncodedString().prefix(22)) }
    /// 从一个编号算出另一个：同样的输入总得同样的编号，做到一半重来也不会多出一份
    static func derive(_ id: UUID, _ salt: String) -> UUID {
        var b = Array(SHA256.hash(data: Data((id.uuidString + salt).utf8)).prefix(16))
        (b[6], b[8]) = (b[6] & 0x0F | 0x50, b[8] & 0x3F | 0x80)
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}
