import Foundation
import Testing
@testable import Newhome

struct BackupTests {
    private func tmp() -> URL { URL.temporaryDirectory.appending(path: UUID().uuidString) }

    /// 一部「旧手机」：两段聊天、一个小程序、记忆库里两条（一条还在 WAL 里没并进去）
    private func phone() async throws -> (root: URL, vault: Vault) {
        let root = tmp(), chats = root.appending(path: "chats")
        try FileManager.default.createDirectory(at: chats.appending(path: "things"), withIntermediateDirectories: true)
        try Data("[{\"id\":1}]".utf8).write(to: chats.appending(path: "index.json"))
        try Data("第一段".utf8).write(to: chats.appending(path: "A.json"))
        try Data("<p>小程序</p>".utf8).write(to: chats.appending(path: "things/1.html"))
        let v = try Vault(at: chats.appending(path: "vault"), protect: false)
        _ = try await v.add(.init(text: "喜欢香菜"), ai: "main", project: nil, by: "ai")
        _ = try await v.add(.init(text: "首页用浅灰"), ai: "main", project: "陶瓷店网站", by: "ai")
        return (root, v)
    }

    private func settings() -> Data {
        try! PropertyListSerialization.data(fromPropertyList: ["using": "deepseek", "worn": "a", "secret": "不该带走"], format: .binary, options: 0)
    }

    @Test func 导出再换回来一样不少() async throws {
        let (old, v) = try await phone()
        let out = tmp().appending(path: "新家备份 2026-12-06 1310")
        try await Backup.pack(chats: old.appending(path: "chats"), vault: v, settings: settings(), to: out)
        let m = try Backup.check(out)
        #expect(m.files.keys.contains("chats/vault/vault.sqlite") && m.files.keys.contains("chats/things/1.html"))
        #expect(!m.files.keys.contains { $0.hasSuffix("-wal") || $0.hasSuffix("-shm") })      // 库是干净抄的一份

        // 新手机：原来有一段别的聊天
        let new = tmp()
        try FileManager.default.createDirectory(at: new.appending(path: "chats"), withIntermediateDirectories: true)
        try Data("新手机上的".utf8).write(to: new.appending(path: "chats/B.json"))
        _ = try Backup.stage(out, root: new)
        #expect(Backup.pending(root: new))
        let s = try #require(Backup.apply(root: new))
        #expect(s["using"] as? String == "deepseek" && s["secret"] == nil)
        #expect(!Backup.pending(root: new))
        #expect(try String(contentsOf: new.appending(path: "chats/A.json"), encoding: .utf8) == "第一段")
        #expect(FileManager.default.fileExists(atPath: new.appending(path: "before-restore/B.json").path(percentEncoded: false)))      // 原来的留着
        let back = try Vault(at: new.appending(path: "chats/vault"), protect: false)
        #expect(Set(try await back.all(nil).map(\.text)) == ["喜欢香菜"])
        #expect(try await back.all("陶瓷店网站").map(\.text) == ["首页用浅灰"])
    }

    @Test func 坏了少了不对的不换() async throws {
        let (old, v) = try await phone()
        let out = tmp()
        try await Backup.pack(chats: old.appending(path: "chats"), vault: v, settings: settings(), to: out)

        try Data("被改了".utf8).write(to: out.appending(path: "chats/A.json"))
        #expect(throws: Backup.Trouble.broken("chats/A.json")) { try Backup.check(out) }
        try Data("第一段".utf8).write(to: out.appending(path: "chats/A.json"))
        try Backup.check(out)

        try FileManager.default.removeItem(at: out.appending(path: "chats/things/1.html"))
        #expect(throws: Backup.Trouble.missing("chats/things/1.html")) { try Backup.check(out) }

        #expect(throws: Backup.Trouble.notBackup) { try Backup.check(tmp()) }
        #expect(!Backup.safe("../x") && !Backup.safe("/etc/x") && !Backup.safe("a//b") && Backup.safe("chats/A.json"))

        // 等着换的那份路上坏了：不换，原来的不动
        let root = tmp()
        try FileManager.default.createDirectory(at: root.appending(path: "chats"), withIntermediateDirectories: true)
        try Data("原来的".utf8).write(to: root.appending(path: "chats/B.json"))
        let good = tmp()
        try await Backup.pack(chats: old.appending(path: "chats"), vault: v, settings: settings(), to: good)
        _ = try Backup.stage(good, root: root)
        try Data("坏".utf8).write(to: root.appending(path: "restore-ready/chats/A.json"))
        #expect(Backup.apply(root: root) == nil)
        #expect(try String(contentsOf: root.appending(path: "chats/B.json"), encoding: .utf8) == "原来的")
        #expect(!Backup.pending(root: root))
    }
}
