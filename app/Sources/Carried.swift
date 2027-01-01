import SwiftUI
import UniformTypeIdentifiers

/// 带过来、还没地方放的：从别的 app 导出来的经期、记账这些，这边还没有对应的东西，就原样收着，一个字不改。
/// AI 看得到有哪些、读得了里面写了什么；做小程序时写 carry，小程序打开就能拿到原文，自己读进去。
/// 放在 chats/carried 下面，跟着备份走。
nonisolated struct Carried: Codable, Identifiable, Hashable, Sendable {
    var id: String          // 文件夹名
    var name: String        // 原来的文件名
    var about: String       // 是什么，包里写了就用包里的
    var from: String        // 从哪儿来：搬家包的来源名，或者「自己放的」
    var size: Int
    var text: Bool          // 是不是读得出字
    var lines: Int
    var at: Date
    var used: [String] = [] // 倒进了哪些小程序
    var called: String? = nil      // 从别的设备同步来的：在那台上叫什么（这台上重名的排了号）

    nonisolated enum Trouble: Error { case tooBig(String), unreadable(String) }
    static let most = 20 * 1024 * 1024
    static let inPage = 2 * 1024 * 1024      // 小程序一次拿得动的大小
}

nonisolated struct Hold: Sendable {
    let home: URL      // chats/carried
    var list: URL { home.appending(path: "carried.json") }
    /// 磁盘上一律叫 data，放在以编号命名的文件夹里：原来的文件名只当显示用，怪名字也走不出这个文件夹
    func file(_ c: Carried) -> URL? { Hold.ok(c.id) ? home.appending(path: c.id).appending(path: "data") : nil }
    static func ok(_ id: String) -> Bool { !id.isEmpty && id.count <= 40 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } }

    func all() -> [Carried] {
        ((try? JSONDecoder().decode([Carried].self, from: Data(contentsOf: list))) ?? []).filter { Hold.ok($0.id) }
    }

    private func keep(_ l: [Carried]) throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try JSONEncoder().encode(l).write(to: list, options: .atomic)
    }

    /// 最多读 most 个字节；更大的不收。不顺着替身（符号链接）走
    static func load(_ url: URL) throws -> Data {
        let name = url.lastPathComponent
        let v = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
        guard v?.isSymbolicLink != true, v?.isRegularFile == true, let h = try? FileHandle(forReadingFrom: url) else { throw Carried.Trouble.unreadable(name) }
        defer { try? h.close() }
        guard let d = try? h.read(upToCount: Carried.most + 1) ?? Data() else { throw Carried.Trouble.unreadable(name) }
        guard d.count <= Carried.most else { throw Carried.Trouble.tooBig(name) }
        return d
    }

    /// 切行：\n、\r\n、\r 都算
    static func rows(_ s: String) -> [Substring] { s.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) }

    /// 目录一次只让一处改：两头同时收文件，后写的会把先写的盖掉，还可能起了一样的名字
    private static let gate = NSLock()

    /// 收一个文件进来：原样抄一份。同名同内容的收过就不再收。原件写好了才记进目录，记不进就把原件删掉
    @discardableResult func take(_ url: URL, about: String? = nil, from: String) throws -> Carried {
        let fm = FileManager.default
        let d = try Hold.load(url)
        // 太长的截名字，后缀留着：没了后缀就认不出是 PDF 还是 Word
        let long = url.lastPathComponent, tail = url.pathExtension.isEmpty || url.pathExtension.count > 10 ? "" : "." + url.pathExtension
        let name = long.count <= 120 ? long : String(long.dropLast(tail.count).prefix(120 - tail.count)) + tail
        let sum = Move.sha(d)
        let dot = name.lastIndex(of: "."), stem = dot.map { String(name[..<$0]) } ?? name, ext = dot.map { String(name[$0...]) } ?? ""
        /// 同名同内容的收过没有（上回因为重名排了号的也认）
        func had(_ all: [Carried]) -> Carried? {
            let near = all.filter { c in
                guard c.size == d.count else { return false }
                if c.name == name { return true }
                return c.name.hasPrefix(stem + " ") && c.name.hasSuffix(ext) && c.name.dropFirst(stem.count + 1).dropLast(ext.count).allSatisfy(\.isNumber)
            }
            return near.first { c in file(c).flatMap { try? Data(contentsOf: $0) }.map(Move.sha) == sum }
        }
        if let one = had(all()) { return one }
        let (pulled, text, lines) = Hold.gist(d, name)
        return try Hold.gate.withLock {      // 取字可能要一会儿：这期间别处可能收了别的、删了别的，重新读一遍目录再起名、往里加
            var l = all()
            if let one = had(l) { return one }
            // 同名但不是同一份：名字后面排个号。消息里记的是名字，重名了旧消息会指到新文件上；删掉的名字也不再给别的文件用
            let own = free(name, l)
            let c = Carried(id: UUID().uuidString.lowercased(), name: own, about: String((about ?? own).prefix(80)), from: String(from.prefix(60)), size: d.count, text: text, lines: lines, at: .now)
            guard let f = file(c) else { throw Carried.Trouble.unreadable(own) }
            try fm.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
            try d.write(to: f, options: .atomic)
            if let pulled { try? Data(pulled.utf8).write(to: f.deletingLastPathComponent().appending(path: "text"), options: .atomic) }
            l.append(c)
            do { try keep(l) } catch { try? fm.removeItem(at: f.deletingLastPathComponent()); throw error }
            return c
        }
    }

    /// 不是纯文字的（PDF、Word、表格、图片…），还有网页、RTF：把里面的字取出来另存一份，AI 读的是这一份
    private static func gist(_ d: Data, _ name: String) -> (pulled: String?, text: Bool, lines: Int) {
        let raw = String(data: d, encoding: .utf8)
        let pulled = raw == nil || FileText.marked(name) ? FileText.text(d, name: name) : nil
        let s = pulled ?? raw
        return (pulled, s != nil, s.map { $0.split(whereSeparator: \.isNewline).count } ?? 0)
    }

    /// 没人用着、也没删过的名字
    private func free(_ name: String, _ l: [Carried]) -> String {
        let taken = Set(goneNames).union(l.map(\.name)), dot = name.lastIndex(of: "."), stem = dot.map { String(name[..<$0]) } ?? name, ext = dot.map { String(name[$0...]) } ?? ""
        var free = name, k = 2
        while taken.contains(free) { free = "\(stem) \(k)\(ext)"; k += 1 }
        return free
    }

    // MARK: 在设备间同步（SyncPapers.swift）

    /// 目录读出来是什么。有这个文件却读不出来的回 nil：不能当成一份都没有
    var sure: [Carried]? { Backup.exists(list) ? (try? JSONDecoder().decode([Carried].self, from: Data(contentsOf: list)))?.filter { Hold.ok($0.id) } : [] }
    /// 原件有多大。没有的回 nil
    func size(_ id: UUID) -> Int? { (try? FileManager.default.attributesOfItem(atPath: spot(id).path(percentEncoded: false)))?[.size] as? Int }
    func spot(_ id: UUID) -> URL { home.appending(path: id.uuidString.lowercased()).appending(path: "data") }

    /// 给别的设备看的那一份。原件不在了、缺了一截的回 nil
    func paper(_ c: Carried) -> Sync.Paper? {
        guard let id = UUID(uuidString: c.id), size(id) == c.size else { return nil }
        return Sync.Paper(id: id, name: c.called ?? c.name, about: c.about, from: c.from, size: c.size, at: c.at, words: c.text && FileText.media(c.name) != nil ? read(c) : nil)
    }

    /// 收来的一份记进目录：原件已经取到它的文件夹里了。名字跟这台上的重了就排个号
    func adopt(_ p: Sync.Paper) throws -> Carried {
        let key = p.id.uuidString.lowercased(), at = spot(p.id)
        if let c = all().first(where: { $0.id == key }) {
            if let w = p.words, read(c) != w { keepText(c, w) }
            return all().first { $0.id == key } ?? c
        }
        let d = try Hold.load(at)
        guard d.count == p.size else { clear(p.id); throw Carried.Trouble.unreadable(p.name) }      // 没下全：扔掉重取
        let got: (pulled: String?, text: Bool, lines: Int)
        if let w = p.words { got = (w, true, w.split(whereSeparator: \.isNewline).count) } else { got = Hold.gist(d, p.name) }
        if let pulled = got.pulled { try Data(pulled.utf8).write(to: at.deletingLastPathComponent().appending(path: "text"), options: .atomic) }
        return try Hold.gate.withLock {
            var l = all()
            if let c = l.first(where: { $0.id == key }) { return c }
            let c = Carried(id: key, name: free(p.name, l), about: p.about, from: p.from, size: p.size, text: got.text, lines: got.lines, at: p.at, called: p.name)
            l.insert(c, at: l.firstIndex { $0.at > c.at } ?? l.count)      // 照什么时候收的排：越往后越新
            try keep(l)
            return c
        }
    }

    /// 原件取来了，还没记进目录，别处又删了
    func clear(_ id: UUID) {
        guard sure?.contains(where: { $0.id == id.uuidString.lowercased() }) == false else { return }
        try? FileManager.default.removeItem(at: spot(id).deletingLastPathComponent())
    }

    /// 一个文件夹里的都收（搬家包自己的那几个除外），子文件夹里的也收
    func takeAll(_ dir: URL, abouts: [String: String] = [:], from: String, skip: Set<String> = []) -> (took: [Carried], missed: [String]) {
        var took: [Carried] = [], missed: [String] = []
        for rel in Backup.files(dir) where !skip.contains(rel) && !rel.split(separator: "/").contains(where: { $0.hasPrefix(".") }) {
            guard took.count + missed.count < 200 else { missed.append(String(localized: "其余文件")); break }
            guard Backup.safe(rel), Backup.plain(dir, rel) else { missed.append(rel); continue }
            do { took.append(try take(dir.appending(path: rel), about: abouts[rel], from: from)) } catch { missed.append(rel) }
        }
        return (took, missed)
    }

    /// 先认编号，再认名字、说明；同名的有好几份就挑最新的
    func find(_ key: String) -> Carried? {
        let l = all()
        return l.first { $0.id == key } ?? l.last { $0.name == key } ?? l.last { $0.about == key }
    }

    /// AI 照着对方说的来要：差了大小写、空格、后缀，只对得上一个名字的也算
    func near(_ key: String) -> Carried? {
        if let c = find(key) { return c }
        let l = all()
        func low(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        func bare(_ s: String) -> String { (low(s) as NSString).deletingPathExtension }
        func only(_ some: [Carried]) -> Carried? { Set(some.map(\.name)).count == 1 ? some.last : nil }
        let k = bare(key), end = (low(key) as NSString).pathExtension
        /// 要的是 PDF，手上只有 Word：不是那一份。doc 和 docx、写得像后缀其实不是的（v1.2）照旧
        func other(_ c: Carried) -> Bool {
            let own = (low(c.name) as NSString).pathExtension
            return !end.isEmpty && !own.isEmpty && end.count <= 5 && end.contains(where: \.isLetter) && !own.hasPrefix(end) && !end.hasPrefix(own)
        }
        return only(l.filter { low($0.name) == low(key) }) ?? (k.isEmpty ? nil : only(l.filter { (bare($0.name) == k || bare($0.about) == k) && !other($0) }))
    }

    /// 里面的字。纯文字原样；别的读收进来时取好的那份，以前收的没取过就现在取一次
    func read(_ c: Carried) -> String? {
        guard let f = file(c) else { return nil }
        let side = f.deletingLastPathComponent().appending(path: "text")
        if let t = try? String(contentsOf: side, encoding: .utf8) { return t }      // 取好的那份优先
        guard let d = try? Data(contentsOf: f) else { return nil }
        if !FileText.marked(c.name), let s = String(data: d, encoding: .utf8) { return s }
        guard let t = FileText.text(d, name: c.name) else { return nil }
        try? Data(t.utf8).write(to: side, options: .atomic)
        return t
    }

    /// 给一份文件补上取出来的字（录音转写好了、加密的输对密码了）
    func keepText(_ c: Carried, _ t: String) {
        guard let f = file(c), !t.isEmpty else { return }
        try? Data(Hold.cut(t, FileText.most).utf8).write(to: f.deletingLastPathComponent().appending(path: "text"), options: .atomic)
        Hold.gate.lock(); defer { Hold.gate.unlock() }
        var l = all()
        guard let i = l.firstIndex(where: { $0.id == c.id }) else { return }
        (l[i].text, l[i].lines) = (true, t.split(whereSeparator: \.isNewline).count)
        try? keep(l)
    }

    /// 按原来的名字抄一份到临时文件夹（存着的那份没有后缀名，系统的预览、取画面、转写都靠后缀认类型）
    func named(_ c: Carried) -> URL? {
        let fm = FileManager.default
        guard let from = file(c), fm.fileExists(atPath: from.path(percentEncoded: false)) else { return nil }      // 删掉了：以前预览抄的那份也不给
        let dir = fm.temporaryDirectory.appending(path: "preview").appending(path: c.id)
        let to = dir.appending(path: c.name.replacingOccurrences(of: "/", with: "_"))
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: to.path) { try? fm.copyItem(at: from, to: to) }
        return fm.fileExists(atPath: to.path) ? to : nil
    }

    func mark(_ c: Carried, used thing: String) {
        Hold.gate.lock(); defer { Hold.gate.unlock() }
        var l = all()
        guard let i = l.firstIndex(where: { $0.id == c.id }), !l[i].used.contains(thing) else { return }
        l[i].used.append(thing)
        try? keep(l)
    }

    /// 删掉：先把原件挪进 chats/trash（找得回来），挪成了再从目录里去掉。told：别的设备上删的
    func drop(_ c: Carried, told: Bool = false) throws {
        guard Hold.ok(c.id) else { return }
        let mark = told ? nil : UUID(uuidString: c.id)      // 先记下是对方删的再动手：做到一半被关掉，下一趟接着删，不会又从别处放回来
        if let mark { Sync.toss(.paper, [mark]) }
        do { try bin(c) } catch {
            if let mark { Sync.tossed.removeAll { $0 == Sync.Kind.paper.rawValue + mark.uuidString } }
            throw error
        }
    }
    private func bin(_ c: Carried) throws {
        Hold.gate.lock(); defer { Hold.gate.unlock() }
        let fm = FileManager.default
        try? fm.removeItem(at: fm.temporaryDirectory.appending(path: "preview").appending(path: c.id))      // 预览时抄的那份
        let trash = home.deletingLastPathComponent().appending(path: "trash/carried-\(c.id)")
        try fm.createDirectory(at: trash.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: home.appending(path: c.id).path(percentEncoded: false)) { try fm.moveItem(at: home.appending(path: c.id), to: trash) }
        var l = all()
        l.removeAll { $0.id == c.id }
        do { try keep(l) } catch { try? fm.moveItem(at: trash, to: home.appending(path: c.id)); throw error }      // 目录没写成：原件放回去，不留一条点不开的
        if !goneNames.contains(c.name) { try? JSONEncoder().encode(Array((goneNames + [c.name]).suffix(500))).write(to: goneList, options: .atomic) }
    }

    private var goneList: URL { home.appending(path: "gone.json") }
    /// 删掉过的文件叫什么
    private var goneNames: [String] { (try? JSONDecoder().decode([String].self, from: Data(contentsOf: goneList))) ?? [] }

    /// 按字节截，不把一个字截成两半
    static func cut(_ s: String, _ bytes: Int) -> String {
        guard s.utf8.count > bytes else { return s }
        var b = Array(s.utf8.prefix(bytes))
        while !b.isEmpty, String(bytes: b, encoding: .utf8) == nil { b.removeLast() }
        return String(decoding: b, as: UTF8.self)
    }

    /// 一行行切出来，给 AI 看一段（最多 400 行、30KB）。特别长的一行拆成几行算，不然后半截永远看不到
    static func slice(_ text: String, from: Int, count: Int) -> String {
        let rows = rows(text).flatMap { row -> [Substring] in
            guard row.utf8.count > 9000 else { return [row] }
            var rest = row, out: [Substring] = []
            while !rest.isEmpty { out.append(rest.prefix(2000)); rest = rest.dropFirst(2000) }
            return out
        }
        let a = from <= 1 ? 0 : min(from - 1, rows.count), n = min(max(1, count), 400)      // 先比再减，乱填的数不溢出
        guard a < rows.count else { return "（一共 \(rows.count) 行，已经到底了）" }
        let want = a + min(n, rows.count - a)
        var b = a, size = 0
        while b < want, b == a || size + rows[b].utf8.count < 30000 { size += rows[b].utf8.count + 1; b += 1 }      // 只给放得下的整行：写着读到第几行，就真读到那一行，接着读不会漏
        return "第 \(a + 1)–\(b) 行，一共 \(rows.count) 行" + (b < want ? "（一次放不下，后面的从第 \(b + 1) 行接着读）" : "") + "：\n" + cut(rows[a..<b].joined(separator: "\n"), 60000)
    }

    /// 回收站里放了一个月的清掉，不让它一直长
    static func prune(_ trash: URL, days: Int = 30) {
        let fm = FileManager.default, cutoff = Date.now.addingTimeInterval(-Double(days) * 86400)
        for n in (try? fm.contentsOfDirectory(atPath: trash.path(percentEncoded: false))) ?? [] {
            let u = trash.appending(path: n)
            if let d = (try? fm.attributesOfItem(atPath: u.path(percentEncoded: false)))?[.modificationDate] as? Date, d < cutoff { try? fm.removeItem(at: u) }
        }
    }
}

/// 上回打开时放在临时文件夹里的：预览抄的、分享打包的、备份做到一半被关掉的。系统不一定会清，下次打开自己清掉
nonisolated enum Crumbs {
    static func sweep(_ tmp: URL = .temporaryDirectory) {
        let fm = FileManager.default
        var old: [URL] = []
        for n in (try? fm.contentsOfDirectory(atPath: tmp.path(percentEncoded: false))) ?? [] {
            let u = tmp.appending(path: n)
            if n.hasPrefix("旧-") { old.append(u); continue }
            guard n == "preview" || n == "export" || n == "web" || n.hasPrefix("share-") || n.hasPrefix("备份-") || n.hasPrefix("film-") || UUID(uuidString: n) != nil else { continue }      // 只认自己放的。没发出去的录音（voice-drafts）不动
            let to = tmp.appending(path: "旧-" + UUID().uuidString)
            if (try? fm.moveItem(at: u, to: to)) != nil { old.append(to) }      // 先挪开再慢慢删：这一回新抄的不会被一起删掉
        }
        let gone = old
        if !gone.isEmpty { Task.detached(priority: .background) { for u in gone { try? FileManager.default.removeItem(at: u) } } }
    }
}

extension Home {
    var hold: Hold { Hold(home: shelf.home.appending(path: "carried")) }

    /// 带过来、还没地方放的，告诉 AI 一声
    var carriedBrief: String {
        let l = hold.all()
        if l.isEmpty { return "现在没有带过来的数据" }
        return "带过来的数据：" + l.suffix(12).map { c in
            "\(c.name)（\(c.about == c.name ? "" : c.about + "，")\(c.text ? "\(c.lines) 行" : "不是文字")\(c.used.isEmpty ? "，还没地方放" : "，倒进了「" + c.used.joined(separator: "」「") + "」")）"
        }.joined(separator: "、") + (l.count > 12 ? "。更早的：" + l.dropLast(12).suffix(60).map(\.name).joined(separator: "、") : "")
    }

    /// 整个 app 现在什么样，给 AI 看
    func around() async -> String {
        var out: [String] = []
        var shown = look
        shown.scene = thing(look.scene)?.name
        out.append("样子：" + (look == Look() ? "最开始的样子" : ((try? JSONEncoder().encode(shown)).map { String(decoding: $0, as: UTF8.self) } ?? "")))
        if !fonts.isEmpty { out.append("对方导入的字体：" + fonts.joined(separator: "、")) }
        out.append("开关：" + Part.allCases.map { "\($0.rawValue)\(off.contains($0) ? "关" : "开")" }.joined(separator: "、"))
        var seen = Set<String>(), made: [String] = []
        for t in things.reversed() where seen.insert(t.name).inserted {
            let s = stash.state(t.root)
            let versions = things.filter { $0.root == t.root }.count
            made.append("\(t.name)（\(t.scene ? "背景" : "小程序")，改过 \(versions - 1) 次，存了 \(s.count) 项\(t.carry != nil ? "，倒进过带过来的数据" : "")）")
        }
        out.append(made.isEmpty ? "还没做过东西" : "做过的：" + made.joined(separator: "、"))
        out.append(carriedBrief)
        if let vault, let n = try? await vault.counts() {
            out.append("项目里记着的：" + n.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value) 条" }.joined(separator: "、"))
        }
        out.append("聊天：\(entries.count) 段")
        out.append("接着的：" + minds.map { "\($0.name)（\($0.model)）" }.joined(separator: "、"))
        return out.joined(separator: "\n")
    }

    /// 自己挑的文件放进来
    func carry(_ urls: [URL]) async -> String {
        let (took, missed) = await carryFiles(urls)
        let sep = String(localized: "、"), added = took.joined(separator: sep), lost = missed.joined(separator: sep)
        return (took.isEmpty ? "" : String(localized: "已添加：\(added)。可以让 AI 将其做成应用。"))
            + (missed.isEmpty ? "" : (took.isEmpty ? "" : "\n") + String(localized: "未添加：\(lost)"))
    }

    /// 收进「资料」，回来的是收进去的文件名和没收进去的（带原因）
    func carryFiles(_ urls: [URL]) async -> (took: [String], missed: [String]) {
        let hold = hold
        let (took, missed) = await Task.detached { () -> ([String], [String]) in      // 读写都在后台，界面不卡
            var took: [String] = [], missed: [String] = []
            for u in urls.prefix(50) {
                let open = u.startAccessingSecurityScopedResource()
                defer { if open { u.stopAccessingSecurityScopedResource() } }
                do { took.append(try hold.take(u, from: "自己放的").name) }
                catch Carried.Trouble.tooBig(let n) { missed.append(String(localized: "\(n)（文件过大，超过 20 MB）")) }
                catch { missed.append(String(localized: "\(u.lastPathComponent)（无法读取）")) }
            }
            if urls.count > 50 { missed.append(String(localized: "其余 \(urls.count - 50) 个文件（一次最多添加 50 个）")) }
            return (took, missed)
        }.value
        // 录音、视频：把里面说的话转成字（全在手机上认），AI 读的是这一份
        for name in took {
            guard let c = hold.find(name), !c.text, let kind = FileText.media(name), let f = hold.named(c) else { continue }
            let audio = kind == .video ? await FileText.sound(of: f) : f
            // 只在手机上认：还没点发送的东西，不往苹果的服务器传
            guard let audio, await Listener.allowed(), let l = await Analyze.locale() else { continue }
            let said = await Analyze.file(audio, l) ?? ""
            if !said.isEmpty { hold.keepText(c, (kind == .video ? "（视频里说的话。画面用 look_at_file 按秒看）\n" : "（录音里说的话）\n") + said) }
        }
        bump()
        return (took, missed)
    }

    /// 从「文件」里挑的：图片当图片发（AI 亲眼看），别的收进资料
    func sortPicked(_ urls: [URL]) async -> (pictures: [Data], took: [String], missed: [String]) {
        let images = urls.filter { FileText.isImage($0.lastPathComponent) }
        let (pictures, lost) = await Task.detached { () -> ([Data], [String]) in
            var ok: [Data] = [], lost: [String] = []
            for (i, u) in images.enumerated() {
                guard i < 9 else { lost.append(String(localized: "\(u.lastPathComponent)（一次最多添加 9 张图片）")); continue }
                let open = u.startAccessingSecurityScopedResource()
                defer { if open { u.stopAccessingSecurityScopedResource() } }
                if let small = (try? Data(contentsOf: u)).flatMap({ Home.slim($0) }) { ok.append(small) } else { lost.append(String(localized: "\(u.lastPathComponent)（无法读取）")) }
            }
            return (ok, lost)
        }.value
        let rest = urls.filter { !FileText.isImage($0.lastPathComponent) }
        let got: (took: [String], missed: [String]) = rest.isEmpty ? ([], []) : await carryFiles(rest)
        return (pictures, got.took, got.missed + lost)
    }

    /// 加了密的 PDF：密码对了就把字取出来存下，AI 之后能读。密码不存。回来的是密码对不对
    func unlock(_ c: Carried, password: String) async -> Bool {
        let hold = hold
        let ok = await Task.detached { () -> Bool in
            guard let f = hold.file(c), let d = try? Data(contentsOf: f), FileText.opens(d, password: password) else { return false }
            hold.keepText(c, FileText.pdf(d, password: password) ?? "（这份 PDF 里没有认出字）")      // 密码对了但里面没有字：也算解开了，不再一直要密码
            return true
        }.value
        if ok { bump() }
        return ok
    }
}

/// 记忆页里「带过来的」那一节
struct CarriedSection: View {
    @Environment(Home.self) private var home
    let items: [Carried]
    let changed: () -> Void
    @State private var erasing: Carried?      // 要删的那份：先问一声

    var body: some View {
        if !items.isEmpty {
            Section {
                ForEach(items) { c in
                    let used = c.used.map { String(localized: "「\($0)」") }.formatted(.list(type: .and))      // 倒进了哪些应用
                    VStack(alignment: .leading, spacing: 4) {
                        Text(c.about)
                        Text([c.about == c.name ? nil : c.name, c.text ? String(localized: "\(c.lines) 行") : String(localized: "非文本文件"), c.from == "自己放的" ? String(localized: "手动添加") : c.from,
                              c.used.isEmpty ? String(localized: "尚未使用") : String(localized: "已导入\(used)")].compactMap { $0 }.joined(separator: " · "))
                            .font(.ui(.caption)).foregroundStyle(.secondary)
                    }
                    .contextMenu {
                        Button("删除", systemImage: "trash", role: .destructive) { erasing = c }
                    }
                }
            } header: { Group {
                Text("资料") }.head() } footer: { Group {
                Text("AI 先看到标题，打开内容前会征得你的同意。也可以让 AI 将文件做成应用。") }.foot() }
            .askDelete($erasing, title: { String(localized: "删除「\($0.about)」？") }, message: DeleteNote.paper) { c in
                do { try home.hold.drop(c) } catch { home.flash(String(localized: "未能删除，请检查存储空间")) }
                changed()
            }
        }
    }
}
