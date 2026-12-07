import SwiftUI

/// iCloud 自动备份：退到后台时，隔一天以上就打一份备份放进她自己的 iCloud（留最近 3 份）。
/// 换了新手机，打开发现 iCloud 里有备份、这台手机还没聊过，就问要不要换上。
/// 要在开发者账号里给 app 开通 iCloud（容器 iCloud.app.newhome）才用得上；没开通、没登录 iCloud 就什么都不做
nonisolated enum Cloud {
    static let id = "iCloud.app.newhome"
    static let keep = 3
    static let every: TimeInterval = 24 * 3600

    /// iCloud 里放备份的地方；没开通、没登录就是 nil。会卡一下，别在主线程上叫
    static func folder() -> URL? {
        guard let c = FileManager.default.url(forUbiquityContainerIdentifier: id) else { return nil }
        return c.appending(path: "Documents/Backups")
    }

    /// 一份搭好的备份放进 root（iCloud 那边），按时间起名；只留最近 keep 份
    static func store(_ made: URL, into root: URL, keep: Int = Cloud.keep, now: Date = .now) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let name = "备份 " + now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)).replacing(":", with: "")
        let to = root.appending(path: name)
        var failed: Error?
        NSFileCoordinator().coordinate(writingItemAt: to, options: .forReplacing, error: nil) { u in
            do {
                if fm.fileExists(atPath: u.path(percentEncoded: false)) { try fm.removeItem(at: u) }
                try fm.copyItem(at: made, to: u)
            } catch { failed = error }
        }
        if let failed { throw failed }
        for old in list(root).dropFirst(keep) {
            NSFileCoordinator().coordinate(writingItemAt: old, options: .forDeleting, error: nil) { u in try? fm.removeItem(at: u) }
        }
        return to
    }

    /// root 里的备份，新的在前（按名字里的时间排）
    static func list(_ root: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false))) ?? []
        return names.filter { $0.hasPrefix("备份 ") }.sorted(by: >).map { root.appending(path: $0) }
    }

    /// 名字里写着的时间
    static func when(_ backup: URL) -> Date? {
        let s = String(backup.lastPathComponent.dropFirst(3))
        guard s.count >= 15 else { return nil }
        var t = s
        // 2026-12-07T153000Z → 2026-12-07T15:30:00Z
        let i = t.index(t.startIndex, offsetBy: 13), j = t.index(t.startIndex, offsetBy: 15)
        t.insert(":", at: j); t.insert(":", at: i)
        return try? Date.ISO8601FormatStyle().parse(t)
    }

    /// 从 iCloud 拿下来：每个文件都要下载到手机上才读得到，最多等 timeout 秒
    static func download(_ dir: URL, timeout: TimeInterval = 120) async -> Bool {
        let fm = FileManager.default
        let all = Backup.files(dir)
        for f in all { try? fm.startDownloadingUbiquitousItem(at: dir.appending(path: f)) }
        let until = Date.now.addingTimeInterval(timeout)
        while Date.now < until {
            let done = all.allSatisfy { f in
                let v = try? dir.appending(path: f).resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
                return v?.ubiquitousItemDownloadingStatus == nil || v?.ubiquitousItemDownloadingStatus == .current
            }
            if done, fm.fileExists(atPath: dir.appending(path: "manifest.json").path(percentEncoded: false)) { return true }
            try? await Task.sleep(for: .seconds(1))
        }
        return false
    }
}

extension Home {
    var cloudOn: Bool {
        get { UserDefaults.standard.object(forKey: "cloudBackup") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "cloudBackup") }
    }
    var cloudAt: Date? {
        get { UserDefaults.standard.object(forKey: "cloudBackupAt") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "cloudBackupAt") }
    }

    /// 退到后台时：开着、隔了一天以上、有东西可备份，就备份一份到 iCloud
    func cloudAuto() {
        guard cloudOn, !entries.isEmpty, Date.now.timeIntervalSince(cloudAt ?? .distantPast) > Cloud.every, !cloudBusy else { return }
        let ask = UIApplication.shared.beginBackgroundTask(withName: "iCloud 备份")      // 退到后台还要一会儿：跟系统要点时间
        Task {
            _ = await cloudBackupNow()
            if ask != .invalid { UIApplication.shared.endBackgroundTask(ask) }
        }
    }

    /// 现在就备份到 iCloud。回一句说明（成了是 nil）
    func cloudBackupNow() async -> String? {
        guard !cloudBusy else { return "正在备份" }
        cloudBusy = true
        defer { cloudBusy = false }
        guard let root = await Task.detached(operation: { Cloud.folder() }).value else { return "iCloud 未开通，或者这台设备没有登录 iCloud" }
        let r = await makeBackup()
        guard let made = r.made else { return r.trouble ?? "备份失败" }
        defer { try? FileManager.default.removeItem(at: made.deletingLastPathComponent()) }
        do {
            _ = try await Task.detached { try Cloud.store(made, into: root) }.value
            cloudAt = .now
            return nil
        } catch { return "没能存进 iCloud：\(error.localizedDescription)" }
    }

    /// 打开时：这台手机还没聊过、iCloud 里有备份，回最新那份（问她要不要换上）
    func cloudFound() async -> URL? {
        guard entries.isEmpty, !Backup.pending(root: .applicationSupportDirectory) else { return nil }
        return await Task.detached { Cloud.folder().flatMap { Cloud.list($0).first } }.value
    }

    /// 从 iCloud 那份换回来：先下载，再照手动换回的路走（下次打开换上）
    func cloudRestore(_ dir: URL) async -> String {
        guard await Cloud.download(dir) else { return "还没从 iCloud 下载完，过一会儿再试" }
        return await stageRestore(dir)
    }
}
