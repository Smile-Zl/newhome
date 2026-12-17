import Foundation

/// 在别的 App 里点「分享」交给 Yowo 的东西：分享页放进 App Group 里，App 一打开就来取。App 和分享页两边都编这个文件
nonisolated struct Parcel: Codable, Equatable, Sendable {
    var id = UUID().uuidString
    var note = ""                // 对方写的话：写了就直接发，没写就放进输入框等着
    var text = ""                // 分享过来的文字、链接
    var files: [String] = []     // 图和文件，跟单子放在同一个文件夹里
    var fresh = false            // 开一段新对话
    var ai: String? = nil        // 新对话跟哪家聊
    var at = Date.now
}

nonisolated enum Inbox {
    static var home: URL { Board.folder.appending(path: "inbox") }
    static func folder(_ id: String, in home: URL = Inbox.home) -> URL { home.appending(path: id) }

    /// 东西都放好了，最后才写这张单子：App 只认有单子的
    static func post(_ p: Parcel, in home: URL = Inbox.home) throws {
        let dir = folder(p.id, in: home)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode(p).write(to: dir.appending(path: "parcel.json"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// 还没取的，先来的在前。没写单子又放了一天的，是半路关掉的，清掉
    static func waiting(in home: URL = Inbox.home) -> [Parcel] {
        let fm = FileManager.default
        var out: [Parcel] = []
        for dir in (try? fm.contentsOfDirectory(at: home, includingPropertiesForKeys: [.creationDateKey])) ?? [] {
            if let d = try? Data(contentsOf: dir.appending(path: "parcel.json")), let p = try? JSONDecoder().decode(Parcel.self, from: d), p.id == dir.lastPathComponent { out.append(p) }
            else if let born = (try? dir.resourceValues(forKeys: [.creationDateKey]))?.creationDate, Date.now.timeIntervalSince(born) > 86_400 { try? fm.removeItem(at: dir) }
        }
        return out.sorted { $0.at < $1.at }
    }

    static func clear(_ id: String, in home: URL = Inbox.home) { try? FileManager.default.removeItem(at: folder(id, in: home)) }

    /// 给文件起个放得下、读得出的名字；重名的后面排号
    static func name(_ want: String, _ ext: String, taken: [String]) -> String {
        var stem = String(want.filter { !"/\\:\0".contains($0) && !$0.isNewline }.trimmingCharacters(in: .whitespaces).prefix(80))
        while stem.hasPrefix(".") { stem.removeFirst() }
        if !ext.isEmpty, stem.lowercased().hasSuffix("." + ext.lowercased()) { stem.removeLast(ext.count + 1) }
        if stem.isEmpty || stem == "parcel" { stem = "分享的文件" }
        let tail = ext.isEmpty ? "" : "." + ext
        var out = stem + tail, k = 2
        while taken.contains(out) { out = "\(stem) \(k)\(tail)"; k += 1 }
        return out
    }
}
