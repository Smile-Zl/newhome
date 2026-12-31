import SwiftUI
import CryptoKit

/// 一键备份：聊天、记忆库、小程序、样子，整个导成一个文件夹。接的哪家 AI、密钥都不进备份。
/// 换回来分两步：先把备份一个个文件核对、抄到一边；下次打开 app、什么都还没读的时候整个换上，原来的留一份。
/// 换的时候每一步都能接着做：中途被杀，下次打开要么接着换完，要么把原来的放回去，不会两头落空。
nonisolated enum Backup {
    static let kind = "newhome-backup"
    /// 导出时名字里的时间：2027-01-01 0010。日子和钟点都按手机这里的（以前日子是按伦敦的写，杭州早上八点前会写成昨天）
    static func stamp(_ d: Date) -> String {
        let f = Date.ISO8601FormatStyle(timeZone: .current).year().month().day().dateTimeSeparator(.space).time(includingFractionalSeconds: false).timeSeparator(.omitted)
        return String(d.formatted(f).prefix(15))
    }
    /// UserDefaults 里跟着走的：只有样子和开关。接了哪家（minds、using）不带：改过的备份能把这台手机的密钥引到别的地址去。
    /// 授权（grants）也不带：备份以后收回的，恢复时不能又打开，要用时重新问
    static let keys = ["looks", "worn", "off", "grips_off", "thing", "memoryBudget", "showUsage", "splitReplies", "split.mode", "reactions", "companions", "files.gone", "returnSends", "myName", "forgets", "memoEdits", "media.hidden", "themes",
                       "reach.waiting", "call.logs", "unseen"] + Backup.sift + Backup.home      // 后三样是替没打开的对话存着的：主动发来的话、通话记录、未读的点
    /// 自动整理记忆：开没开、每段理到哪了（12-24 起跟着走）
    static let sift = ["sift", "sift.marks", "sift.began"]
    /// 首页的板子和日期（12-22 起跟着走）：换机、恢复备份以后便签和摆法还在。以前的备份里没有它们：恢复时不清掉现在的
    static let cards = "widget.cards"      // 设置那份里带的桌面小组件（不是 UserDefaults 的键）
    static let home = ["home.board", "home.bare", "home.board.free", "home.date.format", "home.date.size", "home.date.font"]
    static let skip: Set<String> = ["memory.moved.json"]      // 搬进记忆库以后留着的旧文件：忘掉的东西可能还在里面

    struct Manifest: Codable, Sendable {
        var kind: String
        var schema: Int
        var made: Date
        var files: [String: String]      // 相对路径 → sha256
        var gaps: [String]? = nil      // 这台手机上本来就缺了一截、读不出来的对话（编号）。早先的备份没有这一项
    }

    enum Trouble: Error, Equatable {
        case notBackup, missing(String), broken(String), badPath(String), noVault
        var words: String {
            switch self {
            case .notBackup: String(localized: "此文件夹不是 Yowo 备份")
            case .missing(let f): String(localized: "备份中缺少 \(f)")
            case .broken(let f): String(localized: "\(f) 与备份时不一致，可能未完整传输或已损坏")
            case .badPath(let f): String(localized: "备份中的内容有误：\(f)")
            case .noVault: String(localized: "记忆库未打开，此时备份将缺少记忆，因此暂不备份")
            }
        }
    }

    /// 一块块读着算，不整个读进内存
    static func sha(_ file: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: file)
        defer { try? h.close() }
        var s = SHA256()
        while let d = try h.read(upToCount: 1 << 20), !d.isEmpty { s.update(data: d) }
        return s.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// 一个文件夹下所有文件，相对路径
    static func files(_ dir: URL) -> [String] {
        let fm = FileManager.default
        let base = dir.standardizedFileURL.path(percentEncoded: false)
        guard let e = fm.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        var out: [String] = []
        for case let u as URL in e where (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            let p = u.standardizedFileURL.path(percentEncoded: false)
            guard p.hasPrefix(base) else { continue }
            var r = String(p.dropFirst(base.count)); while r.hasPrefix("/") { r.removeFirst() }; out.append(r)
        }
        return out.sorted()
    }

    /// 只认往下走的相对路径
    static func safe(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return !path.isEmpty && !path.hasPrefix("/") && !path.contains("\\") && parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    /// 一路下去都是真文件夹、最后是普通文件：不顺着替身（符号链接）走到别处
    static func plain(_ root: URL, _ rel: String) -> Bool {
        let parts = rel.split(separator: "/")
        var u = root
        for (i, p) in parts.enumerated() {
            u = u.appending(path: String(p))
            guard let t = (try? FileManager.default.attributesOfItem(atPath: u.path(percentEncoded: false)))?[.type] as? FileAttributeType else { return false }
            guard t == (i == parts.count - 1 ? .typeRegular : .typeDirectory) else { return false }
        }
        return true
    }

    /// 在 out 里搭一个备份：chats/ 原样抄（记忆库用 SQLite 自己的办法抄一份干净的），settings.plist，最后写 manifest.json
    /// 回：哪几段对话在这台手机上就已经缺了一截（别的照样备份，但要说出来，也不能拿它顶掉上一份完整的）
    @discardableResult static func pack(chats: URL, vault: Vault?, settings: Data, to out: URL) async throws -> [String] {
        let fm = FileManager.default
        if vault == nil, files(chats).contains(where: { $0.hasPrefix("vault/") }) { throw Trouble.noVault }
        let into = out.appending(path: "chats"), index = chats.appending(path: "index.json")
        try fm.createDirectory(at: into, withIntermediateDirectories: true)
        if fm.fileExists(atPath: index.path(percentEncoded: false)) { try fm.copyItem(at: index, to: into.appending(path: "index.json")) }      // 目录先抄：抄到一半新开的聊天，目录里就不会有它
        let talks = Set(files(chats).compactMap { f in f.hasSuffix(".json") ? UUID(uuidString: String(f.dropLast(5)))?.uuidString : nil })      // 一段段聊天：连着它早的那几截一起抄
        for t in talks { try await copyTalk(t, from: chats, to: into) }
        /// 是一段聊天的（刚才抄过了；抄的这会儿新开的不要，目录里没有它）
        func talk(_ f: String) -> Bool { talks.contains(String(f.prefix { $0 != "." && $0 != "/" })) || f.hasSuffix(".json") && UUID(uuidString: String(f.dropLast(5))) != nil }
        // 图和别的附件等聊天抄完了再数：抄聊天的这会儿又来了一张图，也在里面
        for f in files(chats) where !f.hasPrefix("index.json") && !f.hasPrefix("vault/") && !f.hasPrefix("unsent/") && !f.hasPrefix("trash/") && !skip.contains(f) && !f.hasSuffix(".new") && !f.hasSuffix(".gone") && !talk(f) {
            let from = chats.appending(path: f), to = into.appending(path: f)
            try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            do { try fm.copyItem(at: from, to: to) } catch { if exists(from) { throw error } }      // 刚刚被删掉的：不用抄了
        }
        if !fm.fileExists(atPath: into.appending(path: "index.json").path(percentEncoded: false)) {      // 还没聊过：也写一张空目录，换回来时认得出
            try fm.createDirectory(at: into, withIntermediateDirectories: true)
            try Data("[]".utf8).write(to: into.appending(path: "index.json"))
        }
        if let vault {
            let to = into.appending(path: "vault/vault.sqlite")
            try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try await vault.backup(to: to)
        }
        try settings.write(to: out.appending(path: "settings.plist"))
        guard (try? JSONDecoder().decode([Entry].self, from: Data(contentsOf: into.appending(path: "index.json")))) != nil else { throw Trouble.broken("chats/index.json") }      // 目录坏着：这份换不回来，不能算备好了
        let gaps = holes(into)
        var sums: [String: String] = [:]
        for f in files(out) { sums[f] = try sha(out.appending(path: f)) }
        let m = Manifest(kind: kind, schema: 1, made: .now, files: sums, gaps: gaps)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        try e.encode(m).write(to: out.appending(path: "manifest.json"))
        return gaps
    }

    /// 目录里列着的、文件夹里有的每一段对话：主文件读得懂、点了名的几截都在、句数对得上。回对不上的
    static func holes(_ chats: URL) -> [String] {
        let listed = ((try? JSONDecoder().decode([Entry].self, from: Data(contentsOf: chats.appending(path: "index.json")))) ?? []).map(\.id.uuidString)
        let there = ((try? FileManager.default.contentsOfDirectory(atPath: chats.path(percentEncoded: false))) ?? []).compactMap { f in f.hasSuffix(".json") ? UUID(uuidString: String(f.dropLast(5)))?.uuidString : nil }
        return Set(listed + there).filter { n in
            guard let p = try? JSONDecoder().decode(Page.self, from: Data(contentsOf: chats.appending(path: n + ".json"))) else { return true }
            return !(p.parts ?? []).allSatisfy { part in
                (try? JSONDecoder().decode([Page.Line].self, from: Data(contentsOf: chats.appending(path: n).appending(path: part.name + ".json"))))?.count == part.count
            }
        }.sorted()
    }

    /// 一段聊天：主文件和它点了名的几截要是同一版的。抄的时候那边刚好重新分了，就重抄一遍
    private static func copyTalk(_ name: String, from chats: URL, to into: URL) async throws {
        let fm = FileManager.default, main = into.appending(path: name + ".json"), dir = into.appending(path: name)
        try fm.createDirectory(at: into, withIntermediateDirectories: true)
        for n in 1...5 {
            try? fm.removeItem(at: main)
            try? fm.removeItem(at: dir)
            try fm.copyItem(at: chats.appending(path: name + ".json"), to: main)
            let parts = (try? JSONDecoder().decode(Page.self, from: Data(contentsOf: main)))?.parts ?? []
            guard !parts.isEmpty else { return }
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            var whole = true
            for p in parts {
                let from = chats.appending(path: name).appending(path: p.name + ".json")
                do { try fm.copyItem(at: from, to: dir.appending(path: p.name + ".json")) } catch {
                    if n == 5, exists(from) { throw error }      // 明明在却抄不过来（没地方了、读不了）：这份备份不算成，不能缺着说成了
                    whole = false
                }
            }
            if whole || n == 5 { return }      // 试了几遍还缺：本来就坏了一截，别的照样备份
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    static func manifest(_ data: Data) throws -> Manifest {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        guard let m = try? d.decode(Manifest.self, from: data), m.kind == kind, m.schema == 1, m.files.count < 200_000,
              m.files["settings.plist"] != nil, m.files["chats/index.json"] != nil else { throw Trouble.notBackup }
        return m
    }

    /// 清单上的每个文件都在、是普通文件、对得上
    static func verify(_ dir: URL, _ m: Manifest) throws {
        for (f, sum) in m.files.sorted(by: { $0.key < $1.key }) {
            guard safe(f) else { throw Trouble.badPath(f) }
            let u = dir.appending(path: f)
            guard FileManager.default.fileExists(atPath: u.path(percentEncoded: false)) else { throw Trouble.missing(f) }
            guard plain(dir, f) else { throw Trouble.badPath(f) }
            guard try sha(u) == sum.lowercased() else { throw Trouble.broken(f) }
        }
    }

    @discardableResult static func check(_ dir: URL) throws -> Manifest {
        guard let data = try? Data(contentsOf: dir.appending(path: "manifest.json")) else { throw Trouble.notBackup }
        let m = try manifest(data)
        try verify(dir, m)
        return m
    }

    /// 里面的东西读得懂：聊天目录、设置、记忆库都打得开
    static func sane(_ dir: URL) throws {
        guard (try? JSONDecoder().decode([Entry].self, from: Data(contentsOf: dir.appending(path: "chats/index.json")))) != nil else { throw Trouble.broken("chats/index.json") }
        guard let p = try? Data(contentsOf: dir.appending(path: "settings.plist")),
              (try? PropertyListSerialization.propertyList(from: p, format: nil)) is [String: Any] else { throw Trouble.broken("settings.plist") }
        let db = dir.appending(path: "chats/vault/vault.sqlite")
        if FileManager.default.fileExists(atPath: db.path(percentEncoded: false)) {
            guard let d = try? Db(path: db.path(percentEncoded: false), protect: false) else { throw Trouble.broken("chats/vault/vault.sqlite") }
            defer { d.close() }
            guard (try? d.one("PRAGMA quick_check"))?["quick_check"].s == "ok" else { throw Trouble.broken("chats/vault/vault.sqlite") }
        }
        // 备份时说好了缺哪几段，别的都得是全的
        if let known = (try? Data(contentsOf: dir.appending(path: "manifest.json"))).flatMap({ try? manifest($0) })?.gaps, let bad = holes(dir.appending(path: "chats")).first(where: { !known.contains($0) }) {
            throw Trouble.missing("chats/" + bad)
        }
    }

    /// 核对过的备份抄进 root/restore-ready（只抄清单上的），抄完再核一遍、看看读不读得懂。下次打开时换上
    static func stage(_ dir: URL, root: URL) throws -> Manifest {
        let fm = FileManager.default
        guard let data = try? Data(contentsOf: dir.appending(path: "manifest.json")) else { throw Trouble.notBackup }
        let m = try manifest(data)      // 清单只读这一次，后面都照它
        try verify(dir, m)
        let tmp = root.appending(path: "restore-staging-" + UUID().uuidString), ready = root.appending(path: "restore-ready")
        do {
            for f in m.files.keys {
                let to = tmp.appending(path: f)
                try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: dir.appending(path: f), to: to)
            }
            try data.write(to: tmp.appending(path: "manifest.json"))
            try verify(tmp, m)
            try sane(tmp)
            try Data().write(to: tmp.appending(path: "staged"))
            if fm.fileExists(atPath: ready.path(percentEncoded: false)) { _ = try fm.replaceItemAt(ready, withItemAt: tmp) }      // 换不成就留着原来那份
            else { try fm.moveItem(at: tmp, to: ready) }
        } catch {
            try? fm.removeItem(at: tmp)
            throw error
        }
        return m
    }

    static func exists(_ u: URL) -> Bool { FileManager.default.fileExists(atPath: u.path(percentEncoded: false)) }

    static func pending(root: URL) -> Bool { exists(root.appending(path: "restore-ready/staged")) }

    static func cancel(root: URL) {
        let ready = root.appending(path: "restore-ready")
        guard !exists(ready.appending(path: "committing")) else { return }      // 已经在换了：只能换完
        try? FileManager.default.removeItem(at: ready)
    }

    /// 打开 app 时、读任何东西之前：有等着换的就换上。原来的 chats 挪到 before-restore（只留最近一份）。
    /// 每一步都能重来：committing 写下以后只往前走（接着换完），写下之前出了事就放回原样。
    @discardableResult static func apply(root: URL, defaults: UserDefaults = .standard) -> Bool {
        let fm = FileManager.default
        let ready = root.appending(path: "restore-ready"), chats = root.appending(path: "chats"), before = root.appending(path: "before-restore")
        let committing = ready.appending(path: "committing"), new = ready.appending(path: "chats"), sheet = ready.appending(path: "settings.plist")

        for f in (try? fm.contentsOfDirectory(atPath: root.path(percentEncoded: false))) ?? [] where f.hasPrefix("restore-staging-") { try? fm.removeItem(at: root.appending(path: f)) }      // 上回抄到一半被关掉的，一份跟整个备份一样大
        // 原来的被挪走了、新的却没在：上回换到一半
        if !exists(chats), exists(before), !(exists(committing) && exists(new)) {
            try? fm.moveItem(at: before, to: chats)      // 放回原来的
            try? fm.removeItem(at: ready)
            return false
        }
        guard exists(ready.appending(path: "staged")) else {
            if exists(ready), !exists(committing) { try? fm.removeItem(at: ready) }      // 没抄完的半份
            return false
        }
        let p = try? Data(contentsOf: sheet)
        if p == nil, exists(sheet), exists(chats), exists(new) { return false }      // 手机刚重启、还没解过锁，读不了：聊天还没动，什么都不做，下次打开再换
        if !exists(committing) {
            // 抄的时候核过一遍了，这里只看东西都在（手机锁着也能看），不再整份算校验和
            let list = ready.appending(path: "manifest.json")
            guard exists(list) else { try? fm.removeItem(at: ready); return false }
            guard let data = try? Data(contentsOf: list) else { return false }      // 也是读不了，下次再换
            guard let m = try? manifest(data) else { try? fm.removeItem(at: ready); return false }
            guard m.files.keys.allSatisfy({ exists(ready.appending(path: $0)) }) else { try? fm.removeItem(at: ready); return false }
            do {
                if exists(before) { try fm.removeItem(at: before) }
                try Data().write(to: committing)
            } catch { return false }      // 还没动原来的：下次再试
        }
        // 往前走：原来的挪开，新的放进来（两步各自都能重来）
        if exists(new) {
            if root == .applicationSupportDirectory {
                if Sync.on { Sync.reset(.restored) }      // 先关同步、清账，再换：不然旧备份里没有的话，会当成在这台删的，把别的设备上的也删了
                Companion.unchooseRestored()
            }
            do {
                if exists(chats) { try fm.moveItem(at: chats, to: before) }
                try fm.moveItem(at: new, to: chats)
            } catch {
                if !exists(chats), exists(before) { try? fm.moveItem(at: before, to: chats) }
                try? fm.removeItem(at: committing)
                return false
            }
            for n in portraits(defaults) {      // AI 的头像不在备份里，图却跟聊天的图放在一起：换的时候带过来
                let from = before.appending(path: "pictures/" + n), to = chats.appending(path: "pictures/" + n)
                guard exists(from), !exists(to) else { continue }
                try? fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.copyItem(at: from, to: to)
            }
            if root == .applicationSupportDirectory { Halfway.clear() }      // 编辑到一半没存的字是换之前那份里的
        }
        // 换上的小程序数据就是准的：不再去浏览器里搬（那里可能是这台手机以前别的小程序的）
        defaults.set(Date.distantPast, forKey: "stashSince")
        for k in ["removed.whole", "removed.chats", "removed.media", "vault.masked", "grants"] { defaults.removeObject(forKey: k) }      // 换之前删到一半的那段：恢复回来的不能照着再删一遍；有没有盖住的话、准谁看哪一份，也都重新认
        if defaults == .standard { Ferry.renew() }      // 在电脑上聊的那几句，重新收一遍
        // 样子和开关：先写，最后才删等着换的那份，被打断了下次还会再写一遍
        if p == nil, exists(sheet) { return true }      // 这会儿读不出来：聊天已经换上了，等着换的那份留着，下次打开接着换外观和开关
        if let p,
           let s = (try? PropertyListSerialization.propertyList(from: p, format: nil)) as? [String: Any] {
            let board = home.contains { s[$0] != nil }, tidy = sift.contains { s[$0] != nil }, stay = Set(home + sift + ["themes"])
            for k in keys where s[k] != nil || !stay.contains(k) || board && home.contains(k) || tidy && sift.contains(k) { defaults.removeObject(forKey: k) }      // 带着首页的备份照它来；没带的（12-22 以前做的）首页留着现在的，「我的主题」（12-23 起带）、自动整理记忆的开关（12-24 起带）也一样
            for (k, v) in s where keys.contains(k) { defaults.set(v, forKey: k) }
            if defaults == .standard, let c = s[Backup.cards] as? Data, let cards = try? JSONDecoder().decode([Card].self, from: c) { Board.save(cards) }      // 带着小组件的备份：换上它的小组件
            if defaults == .standard {      // 小应用放上去的那几条是换掉以前的数：摘掉，打开以后照换回来的重写（见 freshenPresets）
                var g = Board.glance
                (g.notes, g.replies) = ([:], [])      // 最近回复也是：可能是换掉以后就没有的那句
                Board.publish(g)
                defaults.set(true, forKey: redo)
            }
            defaults.set(s[Requeue.key] as? Data ?? Data(), forKey: Requeue.key)      // 打开以后重新排上（见 Requeue）；早先的备份没带，也要把换掉的聊天定的撤掉
            // 换回备份：聊天里贴过的记忆可能是那时的、可能已经过期，都不再贴
            defaults.set(Int.random(in: 1_000_000...9_000_000), forKey: "memoEdits")
            defaults.removeObject(forKey: "memoDay")
        }
        // 记忆库照原来的规矩：只在手机解锁时能读
        let vault = chats.appending(path: "vault")
        for f in files(vault) { try? fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: vault.appending(path: f).path(percentEncoded: false)) }
        try? fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: vault.path(percentEncoded: false))
        try? fm.removeItem(at: ready)
        return true
    }

    /// 现在接着的、断开了的几家 AI，头像用着哪几张图
    static func portraits(_ d: UserDefaults) -> [String] {
        let now = d.data(forKey: "minds").flatMap { try? JSONDecoder().decode([Mind].self, from: $0) } ?? [], past = d.data(forKey: "minds.past").flatMap { try? JSONDecoder().decode([String: Home.Parting].self, from: $0) } ?? [:]
        return (now.map(\.avatar) + past.values.map(\.avatar)).compactMap { $0 }.filter { $0.hasPrefix("pic:") }.map { String($0.dropFirst(4)) }.filter { $0.hasSuffix(".jpg") && Hold.ok(String($0.dropLast(4))) }
    }

    static func lack(_ n: Int) -> String { String(localized: "备份已完成。有 \(n) 段对话的部分内容在此设备上已损坏，未包含在备份中。") }

    /// 设置：只抄要跟着走的那几样
    static func settings(_ d: UserDefaults = .standard, queue: Data? = nil) -> Data {
        var out: [String: Any] = [:]
        if let queue { out[Requeue.key] = queue }      // 排着的提醒、闹钟
        for k in keys { if let v = d.object(forKey: k) { out[k] = v } }
        if out["home.board"] == nil { out["home.board"] = Data() }      // 没摆过也写上：恢复时认得出这是带着首页的备份（空的读出来就是没摆）
        if d == .standard, let c = try? JSONEncoder().encode(Board.cards) { out[Backup.cards] = c }      // 桌面小组件存在 App Group 里，不在 UserDefaults：单独带上（首页上的小组件块认它们）
        return (try? PropertyListSerialization.data(fromPropertyList: out, format: .binary, options: 0)) ?? Data()
    }

    static let redo = "glance.redo", redoRoots = "glance.redo.roots"

    /// 打开 app 时调用
    static func applyAtLaunch() {
        apply(root: .applicationSupportDirectory)
        stuck = pending(root: .applicationSupportDirectory)
    }
    nonisolated(unsafe) static var stuck = false      // 等着换的那份这回没换上（多半是手机满了）：下次打开再试，要说一声
}

extension Vault {
    /// 抄一份干净的库（WAL 里的也并进去）。to 不能已经有文件
    func backup(to file: URL) throws {
        try raw.run("VACUUM INTO ?", .text(file.path(percentEncoded: false)))      // 库只在这条队上用，手上的写不会插进来
    }
}

extension Home {
    /// 在临时目录搭好备份，回文件夹地址给人挑地方放
    func makeBackup() async -> (made: URL?, trouble: String?, gaps: Int) {
        // 早先做的小程序，数据还在浏览器里的先搬出来；搬不成、写不进去的，先不备份，免得备份里缺了还说成了
        let bad = await stash.settle(things)
        if !bad.isEmpty {
            let names = bad.compactMap { r in things.last { $0.root == r }?.name }
            let list = names.formatted(.list(type: .and))
            return (nil, String(localized: "「\(list)」中存储的数据暂未整理完成，因此暂不备份。请稍后重试"), 0)
        }
        flush()
        let out = URL.temporaryDirectory.appending(path: "备份-\(UUID().uuidString)").appending(path: String(localized: "Yowo 备份 \(Backup.stamp(.now))"))
        saveThemes()      // 一套都没有也写上空的：恢复时认得出「就是没有」，跟以前没带的分开
        let settings = Backup.settings(queue: await Home.packQueue())
        do {
            let gaps = try await Task.detached { [shelf, vault] in try await Backup.pack(chats: shelf.home, vault: vault, settings: settings, to: out) }.value
            return (out, nil, gaps.count)
        } catch {
            try? FileManager.default.removeItem(at: out.deletingLastPathComponent())
            return (nil, (error as? Backup.Trouble)?.words ?? String(localized: "备份失败：\(String(describing: error))"), 0)
        }
    }

    /// 挑好的备份文件夹：核对、抄到一边，下次打开换上
    func stageRestore(_ dir: URL) async -> String {
        guard !restoring else { return String(localized: "正在恢复备份…") }      // 跟从 iCloud 恢复的共一把锁
        restoring = true
        defer { restoring = false }
        return await stageCopy(dir)
    }

    func stageCopy(_ dir: URL) async -> String {
        let open = dir.startAccessingSecurityScopedResource()
        defer { if open { dir.stopAccessingSecurityScopedResource() } }
        do {
            let m = try await Task.detached { try Backup.stage(dir, root: .applicationSupportDirectory) }.value
            return String(localized: "校验完成：共 \(m.files.count) 个文件，备份于 \(m.made.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Locale.shown)))。\n完全退出并重新打开 App 后将替换当前数据；如需保留，请先导出备份。\nAI 服务和密钥不受影响。")
        } catch let t as Backup.Trouble {
            return t.words
        } catch {
            return String(localized: "校验失败：\(String(describing: error))")
        }
    }
}

/// 开关页底下的备份那一块
struct BackupSection: View {
    @Environment(Home.self) private var home
    @State private var made: URL?
    @State private var lacking = 0      // 刚导出的那份里，有几段对话本来就缺了
    @State private var moving = false
    @State private var picking = false
    @State private var busy = false
    @State private var said: String?
    @State private var pending = Backup.pending(root: .applicationSupportDirectory)

    @State private var cloudOn = UserDefaults.standard.object(forKey: "cloudBackup") as? Bool ?? true
    @State private var cloudSaid: String?
    @State private var state: Cloud.State?      // 最近那份传上去了没有
    @State private var chosen: URL?      // 选好的备份：先确认再换
    @State private var inCloud: [URL] = []      // iCloud 里有哪几份
    @State private var choosing = false
    @State private var looking = false

    var body: some View {
        Section {
            Toggle("自动备份到 iCloud", isOn: $cloudOn).onChange(of: cloudOn) { _, v in home.cloudOn = v }
            Button(home.cloudBusy ? "正在备份到 iCloud…" : "立即备份到 iCloud", systemImage: "icloud.and.arrow.up") {
                Task { cloudSaid = await home.cloudBackupNow() ?? String(localized: "已备份到 iCloud") }
            }
            .disabled(home.cloudBusy)
            Button(home.restoring ? "正在恢复备份…" : "从 iCloud 恢复", systemImage: "icloud.and.arrow.down") {
                looking = true
                Task {
                    let got = await home.cloudAll()
                    inCloud = got ?? []
                    looking = false
                    guard inCloud.isEmpty else { choosing = true; return }
                    cloudSaid = got == nil ? String(localized: "iCloud 未开启，或此设备未登录 iCloud") : String(localized: "iCloud 中没有可恢复的备份")
                }
            }
            .disabled(home.cloudBusy || looking || busy || home.restoring)
            .confirmationDialog("选择备份", isPresented: $choosing, titleVisibility: .visible) {
                ForEach(inCloud, id: \.self) { u in Button(Cloud.label(u)) { chosen = u } }
            }
        } header: { Group {
            Text("iCloud") }.head() } footer: { Group {
            Text((home.cloudAt.map { String(localized: "上次备份：\($0.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Locale.shown)))。") } ?? "") + (state == .full ? String(localized: "iCloud 储存空间不足，最近的备份尚未上传。") : state == .waiting ? String(localized: "最近的备份正在上传。") : "") + String(localized: "自动备份每天最多一次，每台设备保留最近 3 份，存储在你自己的 iCloud 中，不包含 AI 的密钥。换新手机后，首次打开 Yowo 时可以恢复。")) }.foot() }
        .task(id: home.cloudBusy) {      // 开着这一页时一直看着：传好了、满了，字跟着变
            while !Task.isCancelled {
                state = await Task.detached { Cloud.latest().map(Cloud.state) }.value
                guard state == .waiting else { return }
                try? await Task.sleep(for: .seconds(10))
            }
        }
        .alert("iCloud 备份", isPresented: Binding { cloudSaid != nil } set: { if !$0 { cloudSaid = nil } }) { Button("确定") {} } message: { Text(cloudSaid ?? "") }
        Section {
            Button("导出备份", systemImage: "square.and.arrow.up") {
                busy = true
                Task {
                    let r = await home.makeBackup()
                    if let u = r.made { made = u; lacking = r.gaps; moving = true } else { said = r.trouble }
                    busy = false
                }
            }
            Button("从备份恢复", systemImage: "arrow.counterclockwise") { picking = true }
            if pending {
                Button("取消恢复", systemImage: "xmark", role: .destructive) {
                    Backup.cancel(root: .applicationSupportDirectory)
                    pending = false
                }
            }
        } header: { Group {
            Text("备份") }.head() } footer: { Group {
            Text(pending ? "已选择要恢复的备份，完全退出并重新打开 App 后生效。" : "备份包含对话、记忆、应用及其数据和外观设置，不包含已连接的 AI 服务和密钥。") }.foot() }
        .disabled(busy || home.restoring)
        .fileMover(isPresented: $moving, file: made) { r in
            if case .failure(let e) = r { said = String(localized: "未能存储：\(e.localizedDescription)") } else if lacking > 0 { said = Backup.lack(lacking) }
            tidy()
        } onCancellation: { tidy() }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { r in
            guard case .success(let dir) = r else { said = String(localized: "未能读取所选文件，请重试"); return }
            chosen = dir
        }
        .alert("恢复此备份？", isPresented: Binding { chosen != nil } set: { if !$0 { chosen = nil } }) {
            Button("恢复备份", role: .destructive) {
                guard let dir = chosen else { return }
                chosen = nil
                busy = true
                Task {
                    let words = inCloud.contains(dir) ? await home.cloudRestore(dir, over: true) : await home.stageRestore(dir)
                    said = words
                    pending = Backup.pending(root: .applicationSupportDirectory)
                    busy = false
                    if home.layers.isEmpty { home.flash(words) }      // 等的时候关掉了设置：成没成在外面说一声
                }
            }
            Button("取消", role: .cancel) { chosen = nil }
        } message: { Text((chosen.flatMap { inCloud.contains($0) ? String(localized: "来自 \(Cloud.label($0))。") : nil } ?? "") + (pending ? String(localized: "之前选择的待恢复备份将被此备份替换。") : "") + String(localized: "当前的对话、记忆、应用和外观将被此备份替换，完全退出并重新打开 App 后生效。AI 服务和密钥不受影响。")) }
        .alert("备份", isPresented: Binding { said != nil } set: { if !$0 { said = nil } }) { Button("确定") {} } message: { Text(said ?? "") }
    }

    /// 临时搭的那份：放好了、没放都清掉
    private func tidy() {
        if let made { try? FileManager.default.removeItem(at: made.deletingLastPathComponent()) }
        made = nil
    }
}
