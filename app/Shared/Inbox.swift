import Foundation

/// 在别的 App 里点「分享」交给 Yowo 的东西：分享页放进 App Group 里，App 一打开就来取。App 和分享页两边都编这个文件
nonisolated struct Parcel: Codable, Equatable, Sendable {
    var id = Inbox.number()
    var note = ""                // 对方写的话：写了就直接发，没写就放进输入框等着
    var text = ""                // 分享过来的文字、链接
    var files: [String] = []     // 图和文件，在这一份的 files 文件夹里
    var chat: String? = nil      // 发到哪段对话
    var ai: String? = nil        // 写了就是跟这家开一段新的
    var at = Date.now
}

nonisolated enum Inbox {
    static let most = 20 * 1024 * 1024      // 单个文件最大多少，跟 App 里收文件一样
    static var home: URL { Board.folder.appending(path: "inbox") }
    static func folder(_ id: String, in home: URL = Inbox.home) -> URL { home.appending(path: id) }
    static func files(_ id: String, in home: URL = Inbox.home) -> URL { folder(id, in: home).appending(path: "files") }

    /// 编号前面带着时间：半路关掉的知道放了多久
    static func number(_ now: Date = .now) -> String { "\(Int(now.timeIntervalSince1970))-" + UUID().uuidString }

    /// 东西都放好了，最后才写这张单子：App 只认有单子的
    static func post(_ p: Parcel, in home: URL = Inbox.home) throws {
        let dir = folder(p.id, in: home)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode(p).write(to: dir.appending(path: "parcel.json"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// 还没取的，先来的在前。没写单子又放了一天的，是半路关掉的，清掉
    static func waiting(in home: URL = Inbox.home, now: Date = .now) -> [Parcel] {
        let fm = FileManager.default
        var out: [Parcel] = []
        for id in (try? fm.contentsOfDirectory(atPath: home.path(percentEncoded: false))) ?? [] {
            if let d = try? Data(contentsOf: folder(id, in: home).appending(path: "parcel.json")), let p = try? JSONDecoder().decode(Parcel.self, from: d), p.id == id { out.append(p) }
            else if let born = id.split(separator: "-").first.flatMap({ Double($0) }), now.timeIntervalSince1970 - born > 86_400 { try? fm.removeItem(at: folder(id, in: home)) }
        }
        return out.sorted { $0.at < $1.at }
    }

    static func clear(_ id: String, in home: URL = Inbox.home) { try? FileManager.default.removeItem(at: folder(id, in: home)) }

    /// 给文件起个放得下、读得出的名字；重名的后面排号
    static func name(_ want: String, _ ext: String, taken: [String]) -> String {
        var stem = String(want.filter { !"/\\:\0".contains($0) && !$0.isNewline }.trimmingCharacters(in: .whitespaces).prefix(80))
        while stem.hasPrefix(".") { stem.removeFirst() }
        if !ext.isEmpty, stem.lowercased().hasSuffix("." + ext.lowercased()) { stem.removeLast(ext.count + 1) }
        if stem.isEmpty { stem = String(localized: "分享的文件") }
        let tail = ext.isEmpty ? "" : "." + ext
        var out = stem + tail, k = 2
        while taken.contains(out) { out = "\(stem) \(k)\(tail)"; k += 1 }
        return out
    }
}
