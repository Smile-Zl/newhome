import SwiftUI
import CryptoKit

/// 一键备份：聊天、记忆库、小程序、设置，整个导成一个文件夹。密钥只在钥匙串里，不进备份。
/// 换回来分两步：先把备份一个个文件核对、抄到一边；下次打开 app、什么都还没读的时候整个换上，原来的留一份。
nonisolated enum Backup {
    static let kind = "newhome-backup"
    static let keys = ["minds", "using", "looks", "worn", "off", "thing"]      // UserDefaults 里要跟着走的

    struct Manifest: Codable, Sendable {
        var kind: String
        var schema: Int
        var made: Date
        var files: [String: String]      // 相对路径 → sha256
    }

    enum Trouble: Error, Equatable {
        case notBackup, missing(String), broken(String), badPath(String)
        var words: String {
            switch self {
            case .notBackup: "这个文件夹不是新家的备份"
            case .missing(let f): "备份里少了 \(f)"
            case .broken(let f): "\(f) 跟备份时不一样，可能没传完整或者坏了"
            case .badPath(let f): "备份里有个路径不对：\(f)"
            }
        }
    }

    static func sha(_ file: URL) throws -> String {
        let d = try Data(contentsOf: file, options: .mappedIfSafe)
        return SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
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

    /// 在 out 里搭一个备份：chats/ 原样抄（记忆库用 SQLite 自己的办法抄一份干净的），settings.plist，最后写 manifest.json
    static func pack(chats: URL, vault: Vault?, settings: Data, to out: URL) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        let into = out.appending(path: "chats")
        for f in files(chats) where !(vault != nil && f.hasPrefix("vault/")) {
            let to = into.appending(path: f)
            try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: chats.appending(path: f), to: to)
        }
        if let vault {
            let to = into.appending(path: "vault/vault.sqlite")
            try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try await vault.backup(to: to)
        }
        try settings.write(to: out.appending(path: "settings.plist"))
        var sums: [String: String] = [:]
        for f in files(out) { sums[f] = try sha(out.appending(path: f)) }
        let m = Manifest(kind: kind, schema: 1, made: .now, files: sums)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        try e.encode(m).write(to: out.appending(path: "manifest.json"))
    }

    static func manifest(_ dir: URL) throws -> Manifest {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: dir.appending(path: "manifest.json")),
              let m = try? d.decode(Manifest.self, from: data), m.kind == kind, m.schema == 1,
              m.files["settings.plist"] != nil else { throw Trouble.notBackup }
        return m
    }

    /// 每个文件都在、都对得上
    @discardableResult static func check(_ dir: URL) throws -> Manifest {
        let m = try manifest(dir)
        for (f, sum) in m.files.sorted(by: { $0.key < $1.key }) {
            guard safe(f) else { throw Trouble.badPath(f) }
            let u = dir.appending(path: f)
            guard FileManager.default.fileExists(atPath: u.path(percentEncoded: false)) else { throw Trouble.missing(f) }
            guard try sha(u) == sum.lowercased() else { throw Trouble.broken(f) }
        }
        return m
    }

    /// 核对过的备份抄进 root/restore-ready（只抄清单上的），抄完再核一遍。下次打开时换上
    static func stage(_ dir: URL, root: URL) throws -> Manifest {
        let fm = FileManager.default
        let m = try check(dir)
        let tmp = root.appending(path: "restore-staging"), ready = root.appending(path: "restore-ready")
        try? fm.removeItem(at: tmp)
        for f in m.files.keys {
            let to = tmp.appending(path: f)
            try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: dir.appending(path: f), to: to)
        }
        try fm.copyItem(at: dir.appending(path: "manifest.json"), to: tmp.appending(path: "manifest.json"))
        do { try check(tmp) } catch { try? fm.removeItem(at: tmp); throw error }
        try? fm.removeItem(at: ready)
        try fm.moveItem(at: tmp, to: ready)
        return m
    }

    static func pending(root: URL) -> Bool {
        FileManager.default.fileExists(atPath: root.appending(path: "restore-ready/manifest.json").path(percentEncoded: false))
    }

    static func cancel(root: URL) { try? FileManager.default.removeItem(at: root.appending(path: "restore-ready")) }

    /// 打开 app 时、读任何东西之前：有等着换的就换上。原来的 chats 挪到 before-restore（只留最近一份）。
    /// 换成了回设置（让调用的人写回 UserDefaults）；没成就把原来的放回去，什么都不动
    static func apply(root: URL) -> [String: Any]? {
        let fm = FileManager.default
        let ready = root.appending(path: "restore-ready"), chats = root.appending(path: "chats"), before = root.appending(path: "before-restore")
        guard pending(root: root) else { return nil }
        guard (try? check(ready)) != nil,
              let plist = try? Data(contentsOf: ready.appending(path: "settings.plist")),
              let settings = try? PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any] else {
            try? fm.removeItem(at: ready); return nil
        }
        let had = fm.fileExists(atPath: chats.path(percentEncoded: false))
        try? fm.removeItem(at: before)
        if had { guard (try? fm.moveItem(at: chats, to: before)) != nil else { return nil } }
        let new = ready.appending(path: "chats")
        do {
            if fm.fileExists(atPath: new.path(percentEncoded: false)) { try fm.moveItem(at: new, to: chats) }
            else { try fm.createDirectory(at: chats, withIntermediateDirectories: true) }
        } catch {
            try? fm.removeItem(at: chats)
            if had { try? fm.moveItem(at: before, to: chats) }
            return nil
        }
        // 记忆库照原来的规矩：只在手机解锁时能读
        let vault = chats.appending(path: "vault")
        for f in files(vault) { try? fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: vault.appending(path: f).path(percentEncoded: false)) }
        try? fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: vault.path(percentEncoded: false))
        try? fm.removeItem(at: ready)
        return settings.filter { keys.contains($0.key) }
    }

    /// 设置：只抄要跟着走的那几样
    static func settings(_ d: UserDefaults = .standard) -> Data {
        var out: [String: Any] = [:]
        for k in keys { if let v = d.object(forKey: k) { out[k] = v } }
        return (try? PropertyListSerialization.data(fromPropertyList: out, format: .binary, options: 0)) ?? Data()
    }

    /// 打开 app 时调用
    static func applyAtLaunch() {
        guard let s = apply(root: .applicationSupportDirectory) else { return }
        for k in keys { UserDefaults.standard.removeObject(forKey: k) }
        for (k, v) in s { UserDefaults.standard.set(v, forKey: k) }
    }
}

extension Vault {
    /// 抄一份干净的库（WAL 里的也并进去）。to 不能已经有文件
    func backup(to file: URL) throws {
        try raw.run("VACUUM INTO ?", .text(file.path(percentEncoded: false)))      // 库只在这条队上用，手上的写不会插进来
    }
}

extension Home {
    /// 在临时目录搭好备份，回文件夹地址给人挑地方放
    func makeBackup() async -> Result<URL, String> {
        flush()
        let stamp = Date.now.formatted(.iso8601.year().month().day()) + " " + Date.now.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        let out = URL.temporaryDirectory.appending(path: "备份-\(UUID().uuidString)").appending(path: "新家备份 " + stamp.replacing(":", with: ""))
        let settings = Backup.settings()
        do {
            try await Backup.pack(chats: shelf.home, vault: vault, settings: settings, to: out)
            return .success(out)
        } catch {
            return .failure("没备份成：\(error)")
        }
    }

    /// 挑好的备份文件夹：核对、抄到一边，下次打开换上
    func stageRestore(_ dir: URL) async -> String {
        let open = dir.startAccessingSecurityScopedResource()
        defer { if open { dir.stopAccessingSecurityScopedResource() } }
        do {
            let m = try await Task.detached { try Backup.stage(dir, root: .applicationSupportDirectory) }.value
            return "核对过了：\(m.files.count) 个文件，备份于 \(m.made.formatted(date: .abbreviated, time: .shortened))。\n把 app 彻底关掉再打开，就整个换成这份；现在这些会留一份在手机里。\n密钥不在备份里，换好后要重新填。"
        } catch let t as Backup.Trouble {
            return t.words
        } catch {
            return "没核对成：\(error)"
        }
    }
}

/// 开关页底下的备份那一块
struct BackupSection: View {
    @Environment(Home.self) private var home
    @State private var made: URL?
    @State private var moving = false
    @State private var picking = false
    @State private var busy = false
    @State private var said: String?
    @State private var pending = Backup.pending(root: .applicationSupportDirectory)

    var body: some View {
        Section {
            Button("导出备份", systemImage: "square.and.arrow.up") {
                busy = true
                Task {
                    switch await home.makeBackup() {
                    case .success(let u): made = u; moving = true
                    case .failure(let w): said = w
                    }
                    busy = false
                }
            }
            Button("从备份换回来", systemImage: "arrow.counterclockwise") { picking = true }
            if pending {
                Button("不换了", systemImage: "xmark", role: .destructive) {
                    Backup.cancel(root: .applicationSupportDirectory)
                    pending = false
                }
            }
        } header: {
            Text("备份")
        } footer: {
            Text(pending ? "有一份备份等着换上：把 app 彻底关掉再打开就换。" : "聊天、记忆、小程序和设置都在里面；密钥不在。")
        }
        .disabled(busy)
        .fileMover(isPresented: $moving, file: made) { r in
            if case .failure(let e) = r { said = "没放好：\(e.localizedDescription)" }
            if let made { try? FileManager.default.removeItem(at: made.deletingLastPathComponent()) }
            made = nil
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { r in
            guard case .success(let dir) = r else { return }
            busy = true
            Task {
                said = await home.stageRestore(dir)
                pending = Backup.pending(root: .applicationSupportDirectory)
                busy = false
            }
        }
        .alert("备份", isPresented: Binding { said != nil } set: { if !$0 { said = nil } }) { Button("好") {} } message: { Text(said ?? "") }
    }
}
