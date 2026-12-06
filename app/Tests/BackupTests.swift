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
        #expect(Backup.apply(root: new, defaults: d))
        #expect(!Backup.pending(root: new))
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
}
