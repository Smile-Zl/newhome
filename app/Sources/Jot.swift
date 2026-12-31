import SwiftUI

/// 手记：AI 自己写的几页，想一直记着的放这儿（答应过的、在琢磨的、一件长事做到哪了）。每次聊天都带着；对方看得到、能改
nonisolated struct Jot: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var ai: String
    var title: String
    var text: String
    var at = Date.now
    var edited: Bool?      // 对方改过

    static let most = 20, long = 400, room = 4000      // 一家最多几页、一页多长、一共多长

    /// 给 AI 看的样子。装不下的从最早的丢起
    static func brief(_ all: [Jot]) -> String {
        var left = room, out: [String] = []
        for j in all.sorted(by: { ($0.edited == true ? 1 : 0, $0.at) > ($1.edited == true ? 1 : 0, $1.at) }) {      // 对方改过的先放
            let l = "【\(j.title)】" + (j.edited == true ? "（对方改过）" : "") + j.text
            if l.count > left { continue }
            out.append(l)
            left -= l.count
        }
        return out.isEmpty ? "" : "\n\n你的手记（你自己写的，每次都在，对方看得到也能改；对方改过的照着来）：\n" + out.reversed().joined(separator: "\n")
    }
}

extension Home {
    private var jotURL: URL { shelf.home.appending(path: "jots.json") }

    func loadJots() {
        guard let d = try? Data(contentsOf: jotURL) else { return }
        if let all = try? JSONDecoder().decode([Jot].self, from: d) { jots = all; return }
        // 读不懂：挪开留着，不让后来写的盖掉。挪不开就先不许写
        jotStuck = (try? FileManager.default.moveItem(at: jotURL, to: shelf.home.appending(path: "jots.broken-\(Int(Date.now.timeIntervalSince1970)).json"))) == nil
    }

    /// 存好了才算。told：别的设备上改的，不用再告诉它们
    @discardableResult func keepJots(_ all: [Jot], told: Bool = false) -> Bool {
        guard !jotStuck else { return false }
        if !told { Sync.toss(.jot, jots.map(\.id).filter { id in !all.contains { $0.id == id } }) }      // 先记下是删的，再写文件
        try? FileManager.default.createDirectory(at: shelf.home, withIntermediateDirectories: true)
        guard let d = try? JSONEncoder().encode(all), (try? d.write(to: jotURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil else { return false }
        jots = all
        if !told { syncSoon() }
        return true
    }

    /// 工具 note：写一页、改一页、撕掉一页
    func note(_ d: [String: Any]) -> String {
        let me = memoryOwner, title = String((d["title"] as? String ?? "").split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces).prefix(20))
        guard let raw = d["text"] as? String else { return "没写 text。写这一页的全文；真要撕掉就写空字符串" }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return "没写 title" }
        guard text.count <= Jot.long else { return "一页最多 \(Jot.long) 字，现在 \(text.count) 字，没写。删短一点，或者分成两页" }
        let others = jots.filter { $0.ai == me && $0.title.localizedCaseInsensitiveCompare(title) != .orderedSame }.reduce(0) { $0 + $1.title.count + $1.text.count + 8 }
        guard text.isEmpty || others + title.count + text.count + 8 <= Jot.room else { return "手记一共最多 \(Jot.room) 字，装不下了，没写。先把旧的删短或者撕掉" }
        var all = jots
        if let i = all.firstIndex(where: { $0.ai == me && $0.title.localizedCaseInsensitiveCompare(title) == .orderedSame }) {
            if text.isEmpty { all.remove(at: i); return keepJots(all) ? "撕掉了「\(title)」" : "手机没写进去，没动" }
            (all[i].text, all[i].at, all[i].edited) = (text, .now, nil)
            return keepJots(all) ? "改好了「\(title)」" : "手机没写进去，没动"
        }
        guard !text.isEmpty else { return "没有叫「\(title)」的一页" }
        let mine = all.filter { $0.ai == me }
        guard mine.count < Jot.most else { return "手记已经有 \(Jot.most) 页了，没写。先把用不着的撕掉（text 写空）：" + mine.map(\.title).joined(separator: "、") }
        all.append(Jot(ai: me, title: title, text: text))
        return keepJots(all) ? "写好了「\(title)」" : "手机没写进去，没写"
    }
}

/// 记忆 → 关于它 → 手记
struct JotSection: View {
    @Environment(Home.self) private var home
    let owner: String
    @State private var editing: Jot?
    @State private var binning: Jot?

    var body: some View {
        let all = home.jots.filter { $0.ai == owner }.sorted { $0.at > $1.at }
        Section {
            ForEach(all) { j in
                Button { editing = j } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(j.title)
                        Text(Past.plain(j.text)).font(.ui(.subheadline)).foregroundStyle(.secondary).lineLimit(3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .swipeActions(allowsFullSwipe: false) { Button("删除") { binning = j }.tint(.red) }
            }
        } header: { Text("手记").head() } footer: { Group { if all.isEmpty { Text("AI 希望长期记住的内容会显示在这里。") } }.foot() }
        .askDelete($binning, title: { String(localized: "删除「\($0.title)」？") }, message: { _ in String(localized: "删除后无法恢复。") }) { j in if !home.keepJots(home.jots.filter { $0.id != j.id }) { home.flash(String(localized: "未能删除，请重试")) } }
        .sheet(item: $editing) { j in JotEdit(jot: j).modifier(Follow()) }
    }
}

private struct JotEdit: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    let jot: Jot
    @State private var title: String
    @State private var text: String
    @State private var failed = false

    init(jot: Jot) {
        self.jot = jot
        (_title, _text) = (State(initialValue: jot.title), State(initialValue: jot.text))
    }

    @State private var leaving = false
    @State private var clash = false

    /// 正在改的这一页；它撕掉又用同一个标题重写了，就认新的那页，不留两页同名的
    private func same(_ j: Jot) -> Bool {
        if home.jots.contains(where: { $0.id == jot.id }) { return j.id == jot.id }
        return j.id == jot.id || (j.ai == jot.ai && j.title.localizedCaseInsensitiveCompare(jot.title) == .orderedSame)
    }

    /// 它按标题认页：跟别的一页重名了就在后面排个号
    private var named: String {
        let base = String(title.trimmingCharacters(in: .whitespaces).prefix(20)), others = home.jots.filter { $0.ai == jot.ai && !same($0) }
        var t = base, k = 2
        while others.contains(where: { $0.title.localizedCaseInsensitiveCompare(t) == .orderedSame }) { t = String(base.prefix(17)) + " \(k)"; k += 1 }
        return t
    }

    private func save() {
        let title = named
        var all = home.jots
        if !all.contains(where: same) { all.append(jot) }      // 正改着，它自己撕掉了：改好的这页照样留下
        guard let i = all.firstIndex(where: same) else { return }
        (all[i].at, all[i].title, all[i].text, all[i].edited) = (.now, title, String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Jot.long)), true)
        if home.keepJots(all) { dismiss() } else { failed = true }
    }

    private var dirty: Bool { title != jot.title || text != jot.text }
    private var key: String { "jot/" + jot.id.uuidString }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section { TextField("标题", text: $title) }
                    Section {
                        TextEditor(text: $text).frame(minHeight: 180)
                            .onChange(of: text) { was, now in if now.count > Jot.long { text = Home.fit(was, now, Jot.long) } }      // 太长当场截住：框里看到的就是存下的
                    } header: { Text("内容").head() } footer: { Group { if text.count > Jot.long * 9 / 10 { Text("\(text.count) / \(Jot.long)") } }.foot() }
                }
                .themedRow()
            }
            .modifier(Floor())
            .navigationTitle("编辑手记").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { if dirty { leaving = true } else { dismiss() } } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if let now = home.jots.first(where: same), (now.title, now.text) != (jot.title, jot.text) { clash = true } else { save() }
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .modifier(KeepEdits(dirty: dirty, leaving: $leaving, clash: $clash, key: key, half: Halfway(was: [jot.title, jot.text], now: [title, text]), save: save))
            .onAppear { if let h = Halfway.take(key), h.was == [jot.title, jot.text] { (title, text) = (h.now[0], h.now[1]) } }      // 上回没存、App 被关掉的：接着改
            .alert("保存失败", isPresented: $failed) { Button("确定", role: .cancel) {} } message: { Text("请检查设备存储空间后重试。") }
        }
    }
}
