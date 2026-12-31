import SwiftUI

/// 知识库：她写的一条条资料（标题、关键词、内容）。聊天里出现关键词，这条就跟着她那句一起给 AI 参考；不出现就不占地方
nonisolated struct Lore: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var title: String
    var keys: [String]          // 出现其中一个就带上
    var text: String
    var on = true
    var at: Date?               // 最近一次改是什么时候（27-01-01 起才记）：几台设备对的时候，后改的算

    /// 她这几句里有没有提到它
    func hit(_ said: String) -> Bool {
        on && keys.contains { k in let t = k.trimmingCharacters(in: .whitespaces); return !t.isEmpty && said.localizedCaseInsensitiveContains(t) }
    }

    /// 「咖啡，拿铁, latte」→ 一个个关键词
    static func keys(_ s: String) -> [String] {
        var seen = Set<String>()
        return s.split(whereSeparator: { $0.isNewline || "，,、;；".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// 这几句带上哪几条：按命中的先后，装到字数为止
    static func pick(_ all: [Lore], said: String, room: Int) -> String {
        var out: [String] = [], left = room
        let cut = "…（这条太长，后面没带）"      // 让它知道没看全，别当成只有这些
        for l in all where l.hit(said) {
            var t = "【\(l.title)】" + l.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.count > left { guard left > 80 else { break }; t = String(t.prefix(left - cut.count)) + cut }
            out.append(t)
            left -= t.count + 1
        }
        return out.joined(separator: "\n")
    }
}

extension Home {
    private var loreURL: URL { shelf.home.appending(path: "lore.json") }
    /// 文件上回什么时候写的、多大：没变就不用再读
    var loreTrace: String { (try? FileManager.default.attributesOfItem(atPath: loreURL.path(percentEncoded: false))).map { "\(($0[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)|\($0[.size] ?? 0)" } ?? "" }
    /// 读不出来的回 nil：跟「一条都没有」分开
    var loreSure: [Lore]? { Backup.exists(loreURL) ? try? JSONDecoder().decode([Lore].self, from: Data(contentsOf: loreURL)) : [] }

    var lore: [Lore] {
        get { (try? JSONDecoder().decode([Lore].self, from: Data(contentsOf: loreURL))) ?? [] }
        set { _ = keepLore(newValue) }
    }

    /// 存好了才算。told：别的设备上改的，不用再告诉它们
    func keepLore(_ all: [Lore], told: Bool = false) -> Bool {
        var all = all
        if !told {
            let was = Dictionary(lore.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for i in all.indices where was[all[i].id] != all[i] { all[i].at = .now }
            Sync.toss(.lore, was.keys.filter { id in !all.contains { $0.id == id } })
        }
        try? FileManager.default.createDirectory(at: shelf.home, withIntermediateDirectories: true)
        guard let d = try? JSONEncoder().encode(all), (try? d.write(to: loreURL, options: [.atomic, .completeFileProtection])) != nil else { return false }
        loreVersion += 1
        memoEdits += 1      // 以前贴在她那句上的资料可能是旧的：都不再贴
        if !told { syncSoon() }
        return true
    }
}

/// 记忆 → 知识库：一条条资料
struct LoreList: View {
    @Environment(Home.self) private var home
    @State private var editing: Lore?
    @State private var binning: Lore?

    var body: some View {
        let _ = home.loreVersion
        let all = home.lore
        List {
          Group {
            Section {
                ForEach(all) { l in
                    let keys = l.keys.joined(separator: String(localized: "、"))
                    Button { editing = l } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(l.title).foregroundStyle(l.on ? .primary : .secondary)
                            Text("关键词：\(keys)").font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(allowsFullSwipe: false) {
                        Button("删除") { binning = l }.tint(.red)
                        Button(l.on ? "停用" : "启用") { if let i = home.lore.firstIndex(where: { $0.id == l.id }) { home.lore[i].on.toggle() } }
                    }
                }
            } footer: { Group {
                Text("对话中出现关键词时，AI 会自动参考对应的内容，平时不占用上下文。") }.foot() }
          }
          .themedRow()      // 行底跟着「表面」走
        }
        .modifier(Floor())
        .overlay { if all.isEmpty { ContentUnavailableView("暂无条目", systemImage: "books.vertical", description: Text("轻点右上角的 + 添加。适合存放菜单、规则、设定、常用资料等。")) } }
        .navigationTitle("知识库").navigationBarTitleDisplayMode(.inline)
        .askDelete($binning, title: { String(localized: "删除「\($0.title)」？") }, message: { _ in String(localized: "删除后无法恢复。") }) { l in home.lore.removeAll { $0.id == l.id } }
        .toolbar { ToolbarItem(placement: .primaryAction) { Button("添加", systemImage: "plus") { editing = Lore(title: "", keys: [], text: "") } } }
        .sheet(item: $editing) { l in LoreEdit(lore: l).modifier(Follow()) }
    }
}

private struct LoreEdit: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    let lore: Lore
    @State private var title: String
    @State private var keys: String
    @State private var text: String
    @State private var failed = false

    @State private var leaving = false

    init(lore: Lore) {
        self.lore = lore
        (_title, _keys, _text) = (State(initialValue: lore.title), State(initialValue: lore.keys.joined(separator: "，")), State(initialValue: lore.text))
    }

    @State private var clash = false
    @State private var known = false      // 改的是已有的一条，不是新添的。打开时看一次：写在页面里算的话，每打一个字都把整个库读一遍

    private func save() {
        var all = home.lore
        var l = all.first { $0.id == lore.id } ?? lore
        (l.title, l.keys, l.text) = (title.trimmingCharacters(in: .whitespaces), Lore.keys(keys), text)
        if let i = all.firstIndex(where: { $0.id == l.id }) { all[i] = l } else { all.append(l) }
        if home.keepLore(all) { dismiss() } else { failed = true }
    }

    private var was: [String] { [lore.title, lore.keys.joined(separator: "，"), lore.text] }
    private var dirty: Bool { [title, keys, text] != was }
    private func key(_ known: Bool) -> String { "lore/" + (known ? lore.id.uuidString : "new") }

    var body: some View {
        NavigationStack {
            Form {
              Group {
                Section { TextField("标题", text: $title) }
                Section { TextField("关键词，用逗号分隔", text: $keys, axis: .vertical) } footer: { Text("对话中出现任意一个关键词时生效。").foot() }
                Section(header: Text("内容").head()) { TextEditor(text: $text).frame(minHeight: 180) }
              }
              .themedRow()      // 行底跟着「表面」走
            }
            .modifier(Floor())
            .navigationTitle(known ? "编辑条目" : "添加条目").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { if dirty { leaving = true } else { dismiss() } } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if let now = home.lore.first(where: { $0.id == lore.id }), (now.title, now.text) != (lore.title, lore.text) || now.keys != lore.keys { clash = true } else { save() }
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || Lore.keys(keys).isEmpty || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .modifier(KeepEdits(dirty: dirty, leaving: $leaving, clash: $clash, key: key(known), half: Halfway(was: was, now: [title, keys, text]), save: save))
            .onAppear {
                let had = home.lore.contains { $0.id == lore.id }
                known = had
                if let h = Halfway.take(key(had)), h.was == was { (title, keys, text) = (h.now[0], h.now[1], h.now[2]) }
            }      // 上回没存、App 被关掉的：接着改
            .alert("保存失败", isPresented: $failed) { Button("确定", role: .cancel) {} } message: { Text("请检查设备存储空间后重试，内容已保留。") }
        }
    }
}
