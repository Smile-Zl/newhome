import Foundation
import Testing
@testable import Newhome

struct BackupTests {
    private func tmp() -> URL { URL.temporaryDirectory.appending(path: UUID().uuidString) }
    private let fm = FileManager.default

    /// 一部「旧手机」：两段聊天、一个小程序、记忆库里两条（一条还在 WAL 里没并进去），还有搬完留下的旧记忆文件
    private func phone() async throws -> (root: URL, vault: Vault) {
        let root = tmp(), chats = root.appending(path: "chats")
        let shelf = Shelf(chats)
        try shelf.save(Page(id: UUID(), lines: [.init(id: UUID(), mine: true, text: "第一段")]), [Entry(id: UUID(), title: "第一段", date: .now)])
        try fm.createDirectory(at: chats.appending(path: "things"), withIntermediateDirectories: true)
        try Data("<p>小程序</p>".utf8).write(to: chats.appending(path: "things/1.html"))
        try Data("忘掉过的旧记忆".utf8).write(to: chats.appending(path: "memory.moved.json"))
        let v = try Vault(at: chats.appending(path: "vault"), protect: false)
        _ = try await v.add(.init(text: "喜欢香菜"), ai: "main", project: nil, by: "ai")
        _ = try await v.add(.init(text: "首页用浅灰"), ai: "main", project: "陶瓷店网站", by: "ai")
        return (root, v)
    }

    private func settings() -> Data {
        try! PropertyListSerialization.data(fromPropertyList: ["worn": "a", "minds": Data("改过的地址".utf8)], format: .binary, options: 0)
    }

    private func defaults() -> UserDefaults {
        let d = UserDefaults(suiteName: UUID().uuidString)!
        d.set(Data("这台手机接的".utf8), forKey: "minds")
        d.set("b", forKey: "worn")
        return d
    }

    private func newPhone() throws -> URL {
        let new = tmp()
        try fm.createDirectory(at: new.appending(path: "chats"), withIntermediateDirectories: true)
        try Data("新手机上的".utf8).write(to: new.appending(path: "chats/B.json"))
        return new
    }

    private func backup() async throws -> URL {
        let (old, v) = try await phone()
        let out = tmp().appending(path: "新家备份 2026-12-06 1310")
        try await Backup.pack(chats: old.appending(path: "chats"), vault: v, settings: settings(), to: out)
        return out
    }

    private func text(_ u: URL) throws -> String { try String(contentsOf: u, encoding: .utf8) }

    @Test func 导出再换回来一样不少() async throws {
        let out = try await backup()
        let m = try Backup.check(out)
        #expect(m.files.keys.contains("chats/vault/vault.sqlite") && m.files.keys.contains("chats/things/1.html"))
        #expect(!m.files.keys.contains { $0.hasSuffix("-wal") || $0.hasSuffix("-shm") })      // 库是干净抄的一份
        #expect(!m.files.keys.contains("chats/memory.moved.json"))                             // 旧记忆文件不带走

        let new = try newPhone(), d = defaults()
        _ = try Backup.stage(out, root: new)
        #expect(Backup.pending(root: new))
        d.set("换之前删空的那段", forKey: "removed.whole")
        d.set(["那段", "a.jpg"], forKey: "removed.media")
        #expect(Backup.apply(root: new, defaults: d))
        #expect(!Backup.pending(root: new))
        #expect(d.object(forKey: "removed.whole") == nil && d.object(forKey: "removed.media") == nil)      // 不拿它再删恢复回来的
        #expect(d.string(forKey: "worn") == "a")
        #expect(d.data(forKey: "minds") == Data("这台手机接的".utf8))      // 接的哪家不跟着备份换
        #expect(Shelf(new.appending(path: "chats")).entries().map(\.title) == ["第一段"])
        #expect(try text(new.appending(path: "before-restore/B.json")) == "新手机上的")      // 原来的留着
        let back = try Vault(at: new.appending(path: "chats/vault"), protect: false)
        #expect(Set(try await back.all(nil).map(\.text)) == ["喜欢香菜"])
        #expect(try await back.all("陶瓷店网站").map(\.text) == ["首页用浅灰"])
    }

    @Test func 换到一半被打断() async throws {
        let out = try await backup()

        // 1. 原来的挪走了、新的还没放进来：接着换完
        var root = try newPhone()
        _ = try Backup.stage(out, root: root)
        try Data().write(to: root.appending(path: "restore-ready/committing"))
        try fm.moveItem(at: root.appending(path: "chats"), to: root.appending(path: "before-restore"))
        #expect(Backup.apply(root: root, defaults: defaults()))
        #expect(Shelf(root.appending(path: "chats")).entries().map(\.title) == ["第一段"])
        #expect(try text(root.appending(path: "before-restore/B.json")) == "新手机上的")

        // 2. 写下要换了，还没动：接着换
        root = try newPhone()
        _ = try Backup.stage(out, root: root)
        try Data().write(to: root.appending(path: "restore-ready/committing"))
        #expect(Backup.apply(root: root, defaults: defaults()))
        #expect(try text(root.appending(path: "before-restore/B.json")) == "新手机上的")

        // 3. 新的放进来了，样子还没写：再写一遍，收尾
        root = try newPhone()
        _ = try Backup.stage(out, root: root)
        try Data().write(to: root.appending(path: "restore-ready/committing"))
        try fm.moveItem(at: root.appending(path: "chats"), to: root.appending(path: "before-restore"))
        try fm.moveItem(at: root.appending(path: "restore-ready/chats"), to: root.appending(path: "chats"))
        let d = defaults()
        #expect(Backup.apply(root: root, defaults: d))
        #expect(d.string(forKey: "worn") == "a" && !Backup.pending(root: root))

        // 4. 原来的被挪走、要换的那份却没了：放回原来的，一样不丢
        root = try newPhone()
        try fm.moveItem(at: root.appending(path: "chats"), to: root.appending(path: "before-restore"))
        #expect(!Backup.apply(root: root, defaults: defaults()))
        #expect(try text(root.appending(path: "chats/B.json")) == "新手机上的")

        // 5. 已经换完的上一次留下的 before-restore，下次换时才清；没东西要换时不动
        #expect(!Backup.apply(root: root, defaults: defaults()))
        #expect(try text(root.appending(path: "chats/B.json")) == "新手机上的")
    }

    /// 「我的主题」跟着走；以前的备份里没有它，恢复时留着现在的
    @Test func 我的主题跟着备份() throws {
        let d = UserDefaults(suiteName: UUID().uuidString)!
        d.set(Data("主题".utf8), forKey: "themes")
        let made = try #require(try PropertyListSerialization.propertyList(from: Backup.settings(d), format: nil) as? [String: Any])
        #expect(made["themes"] as? Data == Data("主题".utf8))
    }

    @Test func 坏了少了不对的不换() async throws {
        let out = try await backup()
        let page = try #require(Backup.files(out).first { $0.hasPrefix("chats/") && $0.hasSuffix(".json") && !$0.hasSuffix("index.json") })

        let keep = try Data(contentsOf: out.appending(path: page))
        try Data("被改了".utf8).write(to: out.appending(path: page))
        #expect(throws: Backup.Trouble.broken(page)) { try Backup.check(out) }
        try keep.write(to: out.appending(path: page))
        try Backup.check(out)

        let html = out.appending(path: "chats/things/1.html")
        try fm.removeItem(at: html)
        #expect(throws: Backup.Trouble.missing("chats/things/1.html")) { try Backup.check(out) }

        // 换成指到别处的替身：不认
        let outside = tmp()
        try Data("<p>小程序</p>".utf8).write(to: outside)
        try fm.createSymbolicLink(at: html, withDestinationURL: outside)
        #expect(throws: Backup.Trouble.badPath("chats/things/1.html")) { try Backup.check(out) }

        #expect(throws: Backup.Trouble.notBackup) { try Backup.check(tmp()) }
        #expect(!Backup.safe("../x") && !Backup.safe("/etc/x") && !Backup.safe("a//b") && Backup.safe("chats/A.json"))

        // 等着换的那份没抄完（没有 staged）：不换，原来的不动
        let root = try newPhone()
        try fm.createDirectory(at: root.appending(path: "restore-ready/chats"), withIntermediateDirectories: true)
        #expect(!Backup.apply(root: root, defaults: defaults()))
        #expect(try text(root.appending(path: "chats/B.json")) == "新手机上的")
        #expect(!Backup.pending(root: root))
    }

    /// 一段长到要分几截的对话
    private func long(_ chats: URL) throws -> (id: UUID, parts: [String]) {
        let shelf = Shelf(chats), id = UUID(), lines = (0..<700).map { Page.Line(id: UUID(), mine: $0 % 2 == 0, text: "第 \($0) 句") }
        let cut = Page.cut(lines, parts: [], skip: 0, from: 0)
        try shelf.save(Page(id: id, lines: cut.tail, parts: cut.parts), [Entry(id: id, title: "长的", date: .now)], fresh: cut.fresh)
        return (id, cut.parts.map(\.name))
    }

    @Test func 缺了一截的对话说得出来也不顶掉完整的() async throws {
        let chats = tmp().appending(path: "chats"), (id, parts) = try long(chats), whole = tmp().appending(path: "全的"), torn = tmp().appending(path: "缺的")
        #expect(parts.count > 1)
        #expect(try await Backup.pack(chats: chats, vault: nil, settings: settings(), to: whole).isEmpty)
        _ = try Backup.stage(whole, root: tmp())

        // 手机上本来就丢了一截：照样备份，但说得出是哪段；换回来也认
        try fm.removeItem(at: chats.appending(path: id.uuidString).appending(path: parts[0] + ".json"))
        #expect(try await Backup.pack(chats: chats, vault: nil, settings: settings(), to: torn) == [id.uuidString])
        _ = try Backup.stage(torn, root: tmp())

        // 清单说是全的，里头却少一截（清单上也没列它）：不换
        let m = whole.appending(path: "manifest.json"), gone = "chats/\(id.uuidString)/\(parts[0]).json"
        var o = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: m)) as? [String: Any]), files = try #require(o["files"] as? [String: String])
        files[gone] = nil
        o["files"] = files
        try JSONSerialization.data(withJSONObject: o).write(to: m)
        try fm.removeItem(at: whole.appending(path: gone))
        #expect(throws: Backup.Trouble.missing("chats/" + id.uuidString)) { try Backup.stage(whole, root: tmp()) }
    }

    @Test func iCloud里后来几份都缺也留着最后一份完整的() async throws {
        let chats = tmp().appending(path: "chats"), (id, parts) = try long(chats), root = tmp(), whole = tmp().appending(path: "a"), torn = tmp().appending(path: "b")
        try await Backup.pack(chats: chats, vault: nil, settings: settings(), to: whole)
        try fm.removeItem(at: chats.appending(path: id.uuidString).appending(path: parts[0] + ".json"))
        try await Backup.pack(chats: chats, vault: nil, settings: settings(), to: torn)
        let first = try Cloud.store(whole, into: root, now: Date(timeIntervalSince1970: 1_797_000_000))
        for d in 1...5 { _ = try Cloud.store(torn, into: root, now: Date(timeIntervalSince1970: 1_797_000_000 + Double(d) * 86400)) }
        let left = Cloud.list(root)
        #expect(left.count == 4 && left.contains { $0.lastPathComponent == first.lastPathComponent })
        #expect(Cloud.whole(first) && !Cloud.whole(left[0]))
    }

    @Test func 两台设备的备份各留各的() throws {
        let root = tmp(), made = tmp()
        try fm.createDirectory(at: made, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: made.appending(path: "manifest.json"))
        func day(_ n: Int) -> Date { Date(timeIntervalSince1970: 1_797_000_000 + Double(n) * 86400) }
        for d in 1...2 { _ = try Cloud.store(made, into: root, now: day(d), device: ("iPhone", "aaaaaaaa")) }
        for d in 3...9 { _ = try Cloud.store(made, into: root, now: day(d), device: ("iPad", "bbbbbbbb")) }
        let left = Cloud.list(root)
        #expect(left.filter { Cloud.owner($0) == "aaaaaaaa" }.count == 2 && left.filter { Cloud.owner($0) == "bbbbbbbb" }.count == 3)      // iPad 备份得再多，手机的两份还在
        let kept = left.last { Cloud.owner($0) == "bbbbbbbb" }!.lastPathComponent
        for d in 10...14 { _ = try Cloud.store(made, into: root, now: day(d), device: ("iPad", "bbbbbbbb"), spare: kept) }
        #expect(Cloud.list(root).contains { $0.lastPathComponent == kept })      // 对话删光以后接着备份：最后一份还有对话的留着
        #expect(Cloud.kind(left[0]) == "iPad" && Cloud.when(left[0]).map { abs($0.timeIntervalSince(day(9))) < 1 } == true)
        let torn = URL(filePath: "/x/备份 2026-12-09T153000Z iPhone aaaaaaaa1234 缺"), good = URL(filePath: "/x/备份 2026-12-08T153000Z iPhone aaaaaaaa5678")
        #expect(Cloud.offer([torn, good]) == [torn, good] && Cloud.offer([good, torn]) == [good] && Cloud.offer([torn]) == [torn] && Cloud.offer([]).isEmpty)
        let pad = URL(filePath: "/x/备份 2026-12-10T153000Z iPad bbbbbbbb1234")
        #expect(Cloud.offer([pad, good]) == [pad, good] && Cloud.offer([pad, torn, good]) == [pad, torn, good])      // iPad 后备份的：手机那份也要给
        let old = URL(filePath: "/x/备份 2026-12-07T153000Z ab12")      // 早先的名字
        #expect(Cloud.owner(old) == nil && Cloud.kind(old) == nil && Cloud.whole(old))
        #expect(Cloud.device.id == Cloud.device.id && Cloud.device.id.count == 8)
    }

    @Test func 存到一半删到一半下次打开收拾好() async throws {
        let home = tmp(), shelf = Shelf(home), old = Entry(id: UUID(), title: "早先的", date: .now), new = UUID()
        try shelf.save(Page(id: old.id, lines: [.init(id: UUID(), mine: true, text: "早先的")]), [old])
        // 新对话：内容写好了，目录还没写就被关掉
        try shelf.save(Page(id: new, lines: [.init(id: UUID(), mine: true, text: "新的\n第二行"), .init(id: UUID(), mine: false, text: "好")], owner: "deepseek"), [old, Entry(id: new, title: "新的", date: .now)])
        shelf.keep([old])
        #expect(shelf.mend(shelf.entries()) == [old])      // 没有记号的不补：那是自己不想列出来的
        try Data().write(to: home.appending(path: new.uuidString + ".new"))
        let back = shelf.mend(shelf.entries())
        #expect(back.map(\.id) == [new, old.id] && back[0].title == "新的 第二行" && back[0].who == "deepseek" && back[0].last == "好")
        #expect(shelf.entries() == back && !fm.fileExists(atPath: home.appending(path: new.uuidString + ".new").path(percentEncoded: false)))
        // 删：改了名、目录还没写就被关掉
        try fm.moveItem(at: home.appending(path: new.uuidString + ".json"), to: home.appending(path: new.uuidString + ".gone"))
        #expect(shelf.mend(shelf.entries()) == [old] && shelf.entries() == [old])
        #expect(!fm.fileExists(atPath: home.appending(path: new.uuidString + ".gone").path(percentEncoded: false)))
        // 目录坏了：照着聊天文件拼回来，坏的那张留着；坏着的时候备份不算成
        try Data("乱的".utf8).write(to: home.appending(path: "index.json"))
        await #expect(throws: Backup.Trouble.broken("chats/index.json")) { try await Backup.pack(chats: home, vault: nil, settings: settings(), to: tmp()) }
        let again = shelf.mend(shelf.entries())
        #expect(again.map(\.id) == [old.id] && again[0].title == "早先的" && shelf.entries() == again)
        #expect(try fm.contentsOfDirectory(atPath: home.path(percentEncoded: false)).contains { $0.hasPrefix("index.json.bad-") })
        // 平常的删
        try shelf.drop(old.id, [])
        #expect(shelf.entries().isEmpty && shelf.page(old.id) == nil && shelf.mend([]).isEmpty)
    }
}
