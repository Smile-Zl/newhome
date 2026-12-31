import SwiftUI

/// 「它」：一个 AI 自己的设置（记忆分不分）。它是什么样、怎么跟你配合，都在记忆里「关于它」那一边。
/// 跟用哪家服务商分开：换了大脑（模型）还是它
nonisolated struct Companion: Codable, Equatable, Sendable {
    var memory = Memory.own       // 记忆分不分：默认每个 AI 之间互不知道
    var reach = Reach.off         // 主动消息：默认关；开了默认它自己看着办
    var prompt = ""               // 对方给它写的 Prompt：想让它是什么样、怎么说话、怎么配合
    var effort = ""               // 思考强度：这一家的原样的值；空的是用它自己的默认

    static let promptMost = 6000

    enum Reach: String, Codable, Sendable { case off, auto }

    init() {}
    init(memory: Memory) { self.memory = memory }

    /// 少了哪项就用默认（以后加的设置，旧存档也能读）
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        memory = (try? c.decodeIfPresent(Memory.self, forKey: .memory)) ?? .own
        reach = (try? c.decodeIfPresent(String.self, forKey: .reach)).map { ["auto", "sometimes", "daily"].contains($0) } == true ? .auto : .off      // 早先还分「偶尔」「每天」：都算开着
        prompt = (try? c.decodeIfPresent(String.self, forKey: .prompt)) ?? ""
        effort = (try? c.decodeIfPresent(String.self, forKey: .effort)) ?? ""
    }

    enum Memory: String, Codable, Sendable, CaseIterable {
        case own, split, shared
        var title: String {
            switch self {
            case .own: String(localized: "各自保留")
            case .split: String(localized: "共享关于你的信息")
            case .shared: String(localized: "全部共享")
            }
        }
        var note: String {
            switch self {
            case .own: String(localized: "该 AI 记住的内容仅它自己知道，它也无法得知其他 AI 记住的内容。")
            case .split: String(localized: "你的生日、喜好、近况等信息，其他 AI 也能知道；该 AI 自己的事和与你的约定仅它自己知道。")
            case .shared: String(localized: "该 AI 记住的内容其他 AI 都能知道（并会知道由谁记录）。")
            }
        }
    }

    private static var all: [String: Companion] {
        get { (UserDefaults.standard.data(forKey: "companions")).flatMap { try? JSONDecoder().decode([String: Companion].self, from: $0) } ?? [:] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "companions") }
    }

    static func of(_ id: String) -> Companion { all[id] ?? Companion() }

    /// 每家的记忆分不分，是哪一刻选的（几台设备对的时候，后选的算）。told：别的设备上选的、接回来恢复的，不算这台刚选
    static var chosen: [String: Double] { UserDefaults.standard.dictionary(forKey: "companion.chosen") as? [String: Double] ?? [:] }

    static func save(_ id: String, _ c: Companion, told: Bool = false) {
        var a = all
        let was = a[id] ?? Companion()
        if !told, was.memory != c.memory { choose(id) }
        if !told, was.prompt != c.prompt { choose(id + "|prompt") }
        a[id] = c == Companion() ? nil : c
        all = a
    }

    /// 名字、头像、Prompt 也记在这一份里：「编号|哪一样」
    static func choose(_ key: String, at: Date = .now) { UserDefaults.standard.set(chosen.merging([key: at.timeIntervalSince1970]) { $1 }, forKey: "companion.chosen") }
    /// 换了个地方新接上的：名字、头像、Prompt 是默认的，不是对方改回去的
    /// 换回了备份：Prompt、记忆分不分、对方的昵称都是以前的，哪一刻改的对不上，算说不准。AI 的名字和头像不在备份里，照旧
    static func unchooseRestored() { UserDefaults.standard.set(chosen.filter { $0.key.hasSuffix("|mark") || $0.key.hasSuffix("|name") && $0.key != "|name" }, forKey: "companion.chosen") }
    static func unchoose(_ id: String) { UserDefaults.standard.set(chosen.filter { !$0.key.hasPrefix(id + "|") }, forKey: "companion.chosen") }

    static func forget(_ id: String) { var a = all; a[id] = nil; all = a }
}

extension Companion {
    /// 这条记忆，这个 AI 能不能看到。以前（还没分 AI 时）记的、你在记忆页自己写的「关于你」，谁都能看到
    static func sees(_ me: String, owner: String, subject: Memo.Subject) -> Bool {
        if owner == me || owner == Recall.ai { return true }
        let mine = of(me).memory, theirs = of(owner).memory
        guard mine != .own, theirs != .own else { return false }      // 有一边要互不知道：不给
        if mine == .shared, theirs == .shared { return true }
        return subject == .user      // 有一边只共用「关于你」
    }

    /// 整条看：群里说的按谁听见了算，不看是谁记的。room：现在就在哪个群里
    static func sees(_ me: String, _ m: Memo, in room: String? = nil) -> Bool {
        let s = m.head.facts.subject
        guard let r = m.room else { return sees(me, owner: m.ai, subject: s) }
        return m.heard.isEmpty ? r == room : m.heard.contains { sees(me, owner: $0, subject: s) }
    }

    /// 这段聊天，这个 AI 能不能翻到：跟它聊的、它在的群、以前没分 AI 的；两边都全部共用才看得到别家的
    static func sees(_ me: String, chat e: Entry) -> Bool {
        if e.who == me || e.group?.contains(me) == true || (e.who == nil && e.group == nil) { return true }
        guard let owner = e.who else { return false }
        return of(me).memory == .shared && of(owner).memory == .shared
    }
}

/// 记忆页「关于它」那一边：挑哪个 AI，名字头像，它的性格、怎么配合你，记忆分不分、主动消息
struct AboutIt: View {
    @Environment(Home.self) private var home
    @Binding var who: String
    var finding = false      // 正在搜：空着是没搜到，不是没记过
    let memos: [Memo]
    @State private var editing: Memo?
    @State private var draft = ""
    @State private var missed: String?
    @State private var erasing: Memo?      // 要彻底删的那条：先问一声
    @State private var c = Companion()

    private var one: Mind? { home.minds.first { $0.id == who } ?? home.mind ?? home.minds.first }

    var body: some View {
        if let one {
            head(one)
            part(String(localized: "性格与风格"), list(one, .ai), .ai, empty: String(localized: "AI 会在相处中自动记录。"))
            JotSection(owner: one.id)
            part(String(localized: "相处方式"), list(one, .us), .us, empty: String(localized: "AI 会记录你们之间的约定。"))
                .task(id: "\(one.id) \(home.memoryVersion)") { c = Companion.of(one.id) }      // AI 替对方改了也跟着
                .modifier(AboutAsks(editing: $editing, draft: $draft, missed: $missed))
                .askDelete($erasing, title: { _ in String(localized: "删除这条记忆？") }, message: { _ in DeleteNote.memory }) { m in Task { missed = await home.forget(m) } }
        }
    }

    private func list(_ one: Mind, _ s: Memo.Subject) -> [Memo] {
        memos.filter { $0.head.facts.subject == s && ($0.ai == one.id || $0.ai == Recall.ai) && $0.room == nil }
    }

    private func save(_ id: String) {
        var now = Companion.of(id)      // 只动这一样：开着这页时 AI 可能刚关了主动消息，不能拿旧的整份盖回去
        guard now.memory != c.memory else { return }
        now.memory = c.memory
        Companion.save(id, now)
        home.memorySharingChanged()
    }

    @ViewBuilder private func head(_ one: Mind) -> some View {
        Section {
            if home.minds.count > 1 {
                Picker("AI", selection: $who) {
                    ForEach(home.minds) { m in Text(m.name).tag(m.id) }
                }
            }
            Picker("记忆", selection: Binding { c.memory } set: { c.memory = $0; save(one.id) }) {
                ForEach(Companion.Memory.allCases, id: \.self) { m in Text(m.title).tag(m) }
            }
        } footer: { Text(c.memory.note).foot() }
    }

    private func part(_ title: String, _ list: [Memo], _ subject: Memo.Subject, empty: String) -> some View {
        Section {
            ForEach(list) { m in
                Button { draft = m.text; editing = m } label: {
                    HStack {
                        Text(m.text).foregroundStyle(.primary).frame(maxWidth: .infinity, alignment: .leading)
                        if m.head.facts.review != .accepted { Text("待确认").font(.ui(.caption)).foregroundStyle(.secondary) }
                    }
                }
                .swipeActions { Button("删除") { erasing = m }.tint(.red) }
                .swipeActions(edge: .leading) {
                    if m.head.facts.review != .accepted { Button("确认保留") { Task { missed = await home.touch(m) { $0.review = .accepted; $0.proactive = true } } }.tint(.green) }
                }
            }
        } header: { Text(title).head() } footer: { Group { if list.isEmpty { Text(finding ? String(localized: "无结果") : empty) } }.foot() }
    }
}

/// 关于它那一边的几个弹窗（单独拆出来，编译器才算得过来）
private struct AboutAsks: ViewModifier {
    @Environment(Home.self) private var home
    @Binding var editing: Memo?
    @Binding var draft: String
    @Binding var missed: String?

    func body(content: Content) -> some View {
        content
            .alert("修改", isPresented: Binding { editing != nil } set: { if !$0 { editing = nil } }) {
                TextField("", text: $draft)
                Button("保存") { change() }
                Button("取消", role: .cancel) {}
            }
            .alert("操作未完成", isPresented: Binding { missed != nil } set: { if !$0 { missed = nil } }) { Button("确定") {} } message: { Text(missed ?? "") }
    }

    private func change() {
        guard let m = editing else { return }
        let t = draft
        Task { missed = await home.touch(m) { $0.text = t } }
    }
}
