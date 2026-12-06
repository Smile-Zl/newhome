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

    nonisolated enum Trouble: Error { case tooBig(String), unreadable(String) }
    static let most = 20 * 1024 * 1024
}

nonisolated struct Hold: Sendable {
    let home: URL      // chats/carried
    var list: URL { home.appending(path: "carried.json") }
    func file(_ c: Carried) -> URL { home.appending(path: c.id).appending(path: c.name) }

    func all() -> [Carried] {
        (try? JSONDecoder().decode([Carried].self, from: Data(contentsOf: list))) ?? []
    }

    private func keep(_ l: [Carried]) throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try JSONEncoder().encode(l).write(to: list, options: .atomic)
    }

    /// 收一个文件进来：原样抄一份。同名同内容的收过就不再收
    @discardableResult func take(_ url: URL, about: String? = nil, from: String) throws -> Carried {
        let fm = FileManager.default
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= Carried.most else { throw Carried.Trouble.tooBig(url.lastPathComponent) }
        guard let d = try? Data(contentsOf: url) else { throw Carried.Trouble.unreadable(url.lastPathComponent) }
        let name = url.lastPathComponent
        var l = all()
        let sum = Move.sha(d)
        if let had = l.first(where: { $0.name == name && (try? Data(contentsOf: file($0))).map(Move.sha) == sum }) { return had }
        let s = String(data: d, encoding: .utf8)
        let c = Carried(id: String(UUID().uuidString.prefix(8)).lowercased(), name: name, about: about ?? name, from: from, size: d.count,
                        text: s != nil, lines: s.map { $0.split(whereSeparator: \.isNewline).count } ?? 0, at: .now)
        try fm.createDirectory(at: home.appending(path: c.id), withIntermediateDirectories: true)
        try d.write(to: file(c), options: .atomic)
        l.append(c)
        try keep(l)
        return c
    }

    /// 一个文件夹里的都收（搬家包自己的那几个除外）
    func takeAll(_ dir: URL, abouts: [String: String] = [:], from: String, skip: Set<String> = []) -> (took: [Carried], missed: [String]) {
        var took: [Carried] = [], missed: [String] = []
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path(percentEncoded: false))) ?? []).sorted()
        for n in names where !skip.contains(n) && !n.hasPrefix(".") {
            let u = dir.appending(path: n)
            guard (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            do { took.append(try take(u, about: abouts[n], from: from)) } catch { missed.append(n) }
        }
        return (took, missed)
    }

    func find(_ name: String) -> Carried? {
        let l = all()
        return l.first { $0.name == name } ?? l.first { $0.about == name } ?? l.first { $0.id == name }
    }

    func read(_ c: Carried) -> String? { (try? Data(contentsOf: file(c))).flatMap { String(data: $0, encoding: .utf8) } }

    func mark(_ c: Carried, used thing: String) {
        var l = all()
        guard let i = l.firstIndex(where: { $0.id == c.id }), !l[i].used.contains(thing) else { return }
        l[i].used.append(thing)
        try? keep(l)
    }

    /// 删掉：挪进 chats/trash，找得回来
    func drop(_ c: Carried) throws {
        var l = all()
        l.removeAll { $0.id == c.id }
        try keep(l)
        let trash = home.deletingLastPathComponent().appending(path: "trash/carried-\(c.id)")
        try? FileManager.default.createDirectory(at: trash.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.moveItem(at: home.appending(path: c.id), to: trash)
    }

    /// 一行行切出来，给 AI 看一段
    static func slice(_ text: String, from: Int, count: Int) -> String {
        let rows = text.split(separator: "\n", omittingEmptySubsequences: false)
        let a = max(0, from - 1), b = min(rows.count, a + max(1, min(count, 400)))
        guard a < rows.count else { return "（一共 \(rows.count) 行，已经到底了）" }
        var out = rows[a..<b].joined(separator: "\n")
        if out.count > 30000 { out = String(out.prefix(30000)) + "\n（太长，后面截了）" }
        return "第 \(a + 1)–\(b) 行，一共 \(rows.count) 行：\n" + out
    }
}

extension Home {
    var hold: Hold { Hold(home: shelf.home.appending(path: "carried")) }

    /// 带过来、还没地方放的，告诉 AI 一声
    var carriedBrief: String {
        let l = hold.all()
        if l.isEmpty { return "现在没有带过来的数据" }
        return "带过来的数据：" + l.map { c in
            "\(c.name)（\(c.about == c.name ? "" : c.about + "，")\(c.text ? "\(c.lines) 行" : "不是文字")\(c.used.isEmpty ? "，还没地方放" : "，倒进了「" + c.used.joined(separator: "」「") + "」")）"
        }.joined(separator: "、")
    }

    /// 整个 app 现在什么样，给 AI 看
    func around() async -> String {
        var out: [String] = []
        var shown = look
        shown.scene = thing(look.scene)?.name
        out.append("样子：" + (look == Look() ? "最开始的样子" : ((try? JSONEncoder().encode(shown)).map { String(decoding: $0, as: UTF8.self) } ?? "")))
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
    func carry(_ urls: [URL]) -> String {
        var took: [String] = [], missed: [String] = []
        for u in urls {
            let open = u.startAccessingSecurityScopedResource()
            defer { if open { u.stopAccessingSecurityScopedResource() } }
            do { took.append(try hold.take(u, from: "自己放的").name) }
            catch Carried.Trouble.tooBig(let n) { missed.append("\(n)（太大，超过 20MB）") }
            catch { missed.append("\(u.lastPathComponent)（读不出来）") }
        }
        bump()
        return (took.isEmpty ? "" : "放进来了：" + took.joined(separator: "、") + "。跟 AI 说一声，它能帮你做个小程序装进去。")
            + (missed.isEmpty ? "" : (took.isEmpty ? "" : "\n") + "没放进来：" + missed.joined(separator: "、"))
    }
}

/// 记忆页里「带过来的」那一节
struct CarriedSection: View {
    @Environment(Home.self) private var home
    let items: [Carried]
    let changed: () -> Void

    var body: some View {
        if !items.isEmpty {
            Section {
                ForEach(items) { c in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(c.about)
                        Text([c.about == c.name ? nil : c.name, c.text ? "\(c.lines) 行" : "不是文字", c.from,
                              c.used.isEmpty ? "还没地方放" : "倒进了「" + c.used.joined(separator: "」「") + "」"].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .contextMenu {
                        Button("删掉", systemImage: "trash", role: .destructive) { try? home.hold.drop(c); changed() }
                    }
                }
            } header: {
                Text("带过来的")
            } footer: {
                Text("别处带来、这里还没有对应东西的数据，原样收着。跟 AI 说一声，它会做个小程序装进去。")
            }
        }
    }
}
