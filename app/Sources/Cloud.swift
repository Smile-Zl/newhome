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

    /// 一份搭好的备份放进 root（iCloud 那边），按时间起名；只留最近 keep 份。
    /// 先拷到临时名字下，拷完整了再改成正式名字（半份不会被当成备份）；最近一份已经传上去的不删。
    /// 名字里写着是哪台的（12-20：手机和 iPad 都装着，原来合着只留三份，一台的会把另一台的挤掉）：各留各的
    static func store(_ made: URL, into root: URL, keep: Int = Cloud.keep, now: Date = .now, device: (kind: String, id: String) = Cloud.device, spare: String? = nil, gone: @Sendable () -> Bool = { false }) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        for n in (try? fm.contentsOfDirectory(atPath: root.path(percentEncoded: false))) ?? [] where n.hasPrefix(".正在备份 ") {      // 以前抄到一半被系统关掉的：隔了一天还在，就是没人要的（刚建的可能是另一台设备正在抄）
            let u = root.appending(path: n)
            if let d = (try? fm.attributesOfItem(atPath: u.path(percentEncoded: false)))?[.modificationDate] as? Date, now.timeIntervalSince(d) > 86400 { try? fm.removeItem(at: u) }
        }
        let tag = String(UUID().uuidString.prefix(4)).lowercased()      // 两台设备同一秒备份也不撞名
        let full = (try? Data(contentsOf: made.appending(path: "manifest.json"))).flatMap { try? Backup.manifest($0) }.map { ($0.gaps ?? []).isEmpty } ?? true
        let to = root.appending(path: "备份 " + stamp(now) + " " + device.kind + " " + device.id + tag + (full ? "" : " 缺"))
        let temp = root.appending(path: ".正在备份 " + tag)
        var failed: Error?, said: NSError?
        NSFileCoordinator().coordinate(writingItemAt: temp, options: .forReplacing, writingItemAt: to, options: .forReplacing, error: &said) { t, u in
            do {
                if fm.fileExists(atPath: t.path(percentEncoded: false)) { try fm.removeItem(at: t) }
                try fm.copyItem(at: made, to: t)
                guard !gone() else { throw CancellationError() }      // 后台时间到了：不发布半路的
                try fm.moveItem(at: t, to: u)
            } catch {
                failed = error
                try? fm.removeItem(at: t)
            }
        }
        if let said { throw said }
        if let failed { throw failed }
        guard fm.fileExists(atPath: to.appending(path: "manifest.json").path(percentEncoded: false)) else { throw CocoaError(.fileWriteUnknown) }
        guard !gone() else { return to }
        let all = list(root).filter { owner($0) == device.id }      // 只动自己的：别的设备的、早先没写是哪台的，都不删
        let safe = all.first { $0 != to && whole($0) && uploaded($0) }      // 新的这份还没传上去、或者缺了东西：留着上一份传好的、完整的
        for old in all.dropFirst(keep) where old != safe && old != to && old.lastPathComponent != spare {      // spare：对话删光以后，最后一份还有对话的
            NSFileCoordinator().coordinate(writingItemAt: old, options: .forDeleting, error: nil) { u in try? fm.removeItem(at: u) }
        }
        return to
    }

    /// 每个文件都传到 iCloud 上了没有（不在 iCloud 里的普通文件夹算传好了；读不到状态算没传好）
    static func uploaded(_ dir: URL) -> Bool {
        let files = Backup.files(dir)
        guard files.contains("manifest.json") else { return false }
        return files.allSatisfy { f in
            guard let v = try? dir.appending(path: f).resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemIsUploadedKey]) else { return false }
            return v.isUbiquitousItem != true || v.ubiquitousItemIsUploaded == true
        }
    }

    enum State: Sendable { case up, waiting, full }      // 传上去了、还在传、iCloud 满了传不上去
    /// 放进 iCloud 文件夹不等于传上去了：满了的话系统就一直搁着，不能跟人说备好了
    static func state(_ dir: URL) -> State {
        let full = Backup.files(dir).contains { f in
            var u = dir.appending(path: f)
            u.removeAllCachedResourceValues()
            let e = (try? u.resourceValues(forKeys: [.ubiquitousItemUploadingErrorKey]))?.ubiquitousItemUploadingError
            return e?.domain == NSCocoaErrorDomain && e?.code == NSUbiquitousFileNotUploadedDueToQuotaError
        }
        return full ? .full : uploaded(dir) && FileManager.default.isUbiquitousItem(at: dir.appending(path: "manifest.json")) ? .up : .waiting
    }
    static func latest() -> URL? { folder().flatMap { list($0).first { owner($0) == device.id } } }

    /// 这台设备：iPhone 还是 iPad，加八位编号（头一次用时定下，不跟着备份走）
    static var device: (kind: String, id: String) {
        let d = UserDefaults.standard, id = d.string(forKey: "cloud.device") ?? String(UUID().uuidString.prefix(8)).lowercased()
        d.set(id, forKey: "cloud.device")
        return (Report.device.hasPrefix("iPad") ? "iPad" : "iPhone", id)
    }

    /// 名字里写的，不用打开里面的文件看（那些可能不在手机上，一读就得现下载）：是哪台的、什么设备、有没有缺了一截的对话
    static func owner(_ u: URL) -> String? { let p = u.lastPathComponent.split(separator: " "); return p.count >= 4 ? String(p[3].dropLast(4)) : nil }
    static func kind(_ u: URL) -> String? { let p = u.lastPathComponent.split(separator: " "); return p.count >= 4 ? String(p[2]) : nil }
    static func offer(_ all: [URL]) -> [URL] {
        // 每台设备各给最近的一份：手机和 iPad 都备份过，不能只给最后备份的那台。最近那份缺了东西的，再给它最近一份完整的
        var out: [URL] = [], seen = Set<String>()
        for u in all where seen.insert(owner(u) ?? "").inserted { out.append(u) }
        out += out.filter { !whole($0) }.compactMap { u in all.first { owner($0) == owner(u) && whole($0) } }
        return Array(out.prefix(6))
    }
    /// 列出来写的那一行：哪台设备（两部都是 iPhone 时，眼前这部另外标上）、什么时候的，缺了对话的也标上
    static func label(_ u: URL) -> String {
        [kind(u), owner(u) == device.id ? String(localized: "此设备") : nil, when(u)?.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Locale.shown)), whole(u) ? nil : String(localized: "部分对话缺失")].compactMap { $0 }.joined(separator: " · ")
    }
    static func whole(_ u: URL) -> Bool { !u.lastPathComponent.hasSuffix(" 缺") }

    /// 名字里的时间：UTC，2026-12-07T153000Z
    nonisolated(unsafe) private static let format: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HHmmss'Z'"
        return f
    }()
    private static let formatLock = NSLock()
    /// 隔了一天以上；手机日期调快过又调回来的，上次那份在「以后」，也该再备一份
    static func due(_ last: Date?, now: Date = .now) -> Bool { last.map { now.timeIntervalSince($0) > every || $0 > now } ?? true }

    static func stamp(_ d: Date) -> String { formatLock.withLock { format.string(from: d) } }

    /// root 里的备份，新的在前（按名字里的时间排）
    static func list(_ root: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false))) ?? []
        return names.filter { $0.hasPrefix("备份 ") }.sorted(by: >).map { root.appending(path: $0) }
    }

    /// 名字里写着的时间
    static func when(_ backup: URL) -> Date? {
        let s = backup.lastPathComponent.dropFirst(3).prefix(18)
        if let d = formatLock.withLock({ format.date(from: String(s)) }) { return d }
        // 早先没写时区的名字：2026-12-07T153000，当 UTC 读
        return formatLock.withLock { format.date(from: String(s.prefix(17)) + "Z") }
    }

    /// 从 iCloud 拿下来：先下清单，再照清单把每个文件都下到手机上。还在一个个下来就一直等，连着 timeout 秒没有动静才算没下来
    static func download(_ dir: URL, timeout: TimeInterval = 180) async -> Bool {
        let fm = FileManager.default
        func ready(_ f: String) -> Bool {
            let u = dir.appending(path: f)
            guard fm.fileExists(atPath: u.path(percentEncoded: false)) else { return false }
            guard let v = try? u.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]) else { return false }
            return v.isUbiquitousItem != true || v.ubiquitousItemDownloadingStatus == .current
        }
        func pull(_ f: String) { try? fm.startDownloadingUbiquitousItem(at: dir.appending(path: f)) }
        pull("manifest.json")
        func going(_ f: String) -> Bool { (try? dir.appending(path: f).resourceValues(forKeys: [.ubiquitousItemIsDownloadingKey]))?.ubiquitousItemIsDownloading == true }
        var left: [String]?, quiet = 0
        while quiet < Int(timeout) || quiet < Int(timeout) * 4 && left?.contains(where: going) == true, !Task.isCancelled {      // 有一个大的还在下：多等一阵。数次数，不看钟：切走的那一阵不算
            quiet += 1
            if left == nil, ready("manifest.json"),
               let data = try? Data(contentsOf: dir.appending(path: "manifest.json")),
               let m = try? Backup.manifest(data) {
                left = m.files.keys.filter { !$0.split(separator: "/").contains("..") }
                left?.forEach(pull)
                quiet = 0
            }
            if let was = left {
                let now = was.filter { !ready($0) }
                if now.isEmpty { return true }
                if now.count < was.count { (left, quiet) = (now, 0) }
            } else { pull("manifest.json") }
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

    /// 退到后台时：开着、隔了一天以上、有东西可备份，就备份一份到 iCloud。
    func cloudAuto() {
        guard cloudOn, !cloudBusy, !restoring, Cloud.due(cloudAt), !entries.isEmpty || cloudAt != nil || !things.isEmpty || !hold.all().isEmpty || !files().isEmpty else { return }      // 对话删光了的也接着备份：不然换手机时，删掉的又回来了
        Task { _ = await cloudBackupNow() }
    }

    /// 开着的时候补一份：隔了两天以上的（很久没来，或者东西多，退到后台那点时间总不够）。平常还是退到后台时备
    func cloudLate() {
        let d = UserDefaults.standard, tried = d.object(forKey: "cloudLateAt") as? Date
        guard UIApplication.shared.applicationState == .active, !writing, cloudAt.map({ Date.now.timeIntervalSince($0) > 2 * Cloud.every }) ?? true,
              tried.map({ abs(Date.now.timeIntervalSince($0)) > 6 * 3600 }) ?? true else { return }      // 没备成的（iCloud 满了）：六小时里不再搭一份
        d.set(Date.now, forKey: "cloudLateAt")
        cloudAuto()
    }

    /// 现在就备份到 iCloud。回一句说明（成了是 nil）。
    /// 跟系统要一段后台时间：做到一半退到后台也能做完；时间到了还没做完就放弃这次，不硬撑
    func cloudBackupNow() async -> String? {
        guard !cloudBusy else { return String(localized: "正在备份") }
        cloudBusy = true
        let lease = Lease("iCloud 备份")
        defer { cloudBusy = false; lease.end() }
        guard let root = await Task.detached(operation: { Cloud.folder() }).value else { return String(localized: "iCloud 未开启，或此设备未登录 iCloud") }
        let empty = entries.isEmpty, last = UserDefaults.standard.string(forKey: "cloud.lastTalks")
        let r = await makeBackup()
        guard let made = r.made else { return r.trouble ?? String(localized: "备份失败") }
        let junk = made.deletingLastPathComponent()
        defer { Task.detached { try? FileManager.default.removeItem(at: junk) } }
        guard !lease.expired else { return String(localized: "后台时间不足，备份已取消，下次将自动重试") }
        let gone = lease.gone
        do {
            let (to, spare) = try await Task.detached { () throws -> (URL, String?) in      // 对话删光以后：留着最后一份还有对话的，万一是误删。没记过的（早先的版本备份的），就是这台最近那份。头一次备份就没有对话的，记个空的：以后不为它多留
                let spare = empty ? last ?? Cloud.list(root).first { Cloud.owner($0) == Cloud.device.id }?.lastPathComponent ?? "" : nil
                return (try Cloud.store(made, into: root, spare: spare, gone: { gone.value }), spare)
            }.value
            if let spare { UserDefaults.standard.set(spare, forKey: "cloud.lastTalks") }
            else if !empty { UserDefaults.standard.set(to.lastPathComponent, forKey: "cloud.lastTalks") }
            var s = Cloud.State.waiting
            for _ in 0..<8 where UIApplication.shared.applicationState == .active {      // 正看着的：等一小会儿，看传不传得上去
                s = await Task.detached { Cloud.state(to) }.value
                if s == .full { return String(localized: "iCloud 储存空间不足，备份未能上传。可清理 iCloud 空间，或使用「导出备份」保存到本机。") }
                if s == .up { break }
                try? await Task.sleep(for: .seconds(1))
            }
            guard !lease.expired else { return String(localized: "后台时间不足，备份已取消，下次将自动重试") }
            cloudAt = .now
            if r.gaps > 0 { return Backup.lack(r.gaps) }
            return s == .up ? nil : String(localized: "备份已创建，正在上传到 iCloud。")
        } catch { return String(localized: "未能保存到 iCloud：\(error.localizedDescription)") }
    }

    /// 打开时：这台手机还没聊过、iCloud 里有备份，回最新那份（问她要不要换上）
    /// 几台设备备份过就各给一份；哪份缺了一截对话，连着它最近一份完整的一起给，让人自己挑
    func cloudFound() async -> [URL] {
        guard entries.isEmpty, !Backup.pending(root: .applicationSupportDirectory) else { return [] }
        return await Task.detached { Cloud.folder().map { Cloud.offer(Cloud.list($0)) } ?? [] }.value
    }

    /// 设置里手动恢复：iCloud 里有的都列出来，最近的在前
    /// nil 是没登录、没开 iCloud，跟「一份都没有」分开
    func cloudAll() async -> [URL]? { await Task.detached { Cloud.folder().map { Array(Cloud.list($0).prefix(12)) } }.value }

    /// 从 iCloud 那份换回来：先下载，再照手动换回的路走（下次打开换上）
    /// over：对方点过头，换掉之前选好的那份（下好、核对过了才换，没成就还是原来那份）
    func cloudRestore(_ dir: URL, over: Bool = false) async -> String {
        guard !restoring else { return String(localized: "正在恢复备份…") }
        restoring = true
        defer { restoring = false }
        guard await Cloud.download(dir) else { return String(localized: "备份尚未从 iCloud 下载完成，请稍后重试") }
        // 下载的时候在设置里手动选了别的备份：以那份为准，不覆盖
        guard over || !Backup.pending(root: .applicationSupportDirectory) else { return String(localized: "已有一份待恢复的备份。如需改用 iCloud 中的备份，请先在设置中取消恢复") }
        return await stageCopy(dir)
    }
}

/// 跟系统要的一段后台时间：用完一定还；系统说时间到了，就记下 expired 并马上还
final class Lease {
    private var id = UIBackgroundTaskIdentifier.invalid
    /// 别的线程上也看得到的「时间到了」
    nonisolated final class Gone: @unchecked Sendable {
        private let lock = NSLock()
        private var on = false
        var value: Bool { lock.withLock { on } }
        func set() { lock.withLock { on = true } }
    }
    let gone = Gone()
    var expired: Bool { gone.value }
    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.gone.set(); self?.end() }
        }
    }
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
