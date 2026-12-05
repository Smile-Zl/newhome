import Foundation

// 以前的记忆格式，只用来搬进记忆库（Vault）

/// 记住的一件事。没有 project 的是日常，有的归那个项目。
nonisolated struct Note: Codable, Identifiable, Equatable, Sendable {
    var id: Int
    var text: String
    var date: Date
    var project: String?

    var line: String { "#\(id) \(text)（\(date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day()))）" }
}

nonisolated struct Memory: Codable, Equatable, Sendable {
    private(set) var notes: [Note] = []
    private var next = 1

    /// 按最近动过的排
    var projects: [String] {
        var seen: [String] = []
        for n in notes.reversed() { if let p = n.project, !seen.contains(p) { seen.append(p) } }
        return seen
    }

    func of(_ project: String?) -> [Note] { notes.filter { $0.project == project } }

    /// 记一条。replaces 是它要顶掉的那条。
    @discardableResult mutating func keep(_ text: String, project: String?, replaces: Int? = nil) -> Note {
        let text = String(text.split(whereSeparator: \.isNewline).joined(separator: " "))
        var project = project?.trimmingCharacters(in: .whitespacesAndNewlines)
        if project?.isEmpty == true { project = nil }
        if let p = project { project = projects.first { $0.localizedCaseInsensitiveCompare(p) == .orderedSame } ?? p }
        let same = notes.first { $0.text == text && $0.project == project }
        if let same, same.id == replaces { return same }
        let old = notes.first { $0.id == replaces && (project == nil || $0.project == project) }      // 编号写串了就不动别的项目
        notes.removeAll { $0.id == old?.id }
        if let same { return same }
        let n = Note(id: next, text: text, date: .now, project: project ?? old?.project)
        next += 1
        notes.append(n)
        return n
    }

    @discardableResult mutating func drop(_ id: Int) -> Bool {
        let had = notes.count
        notes.removeAll { $0.id == id }
        return notes.count < had
    }
}
