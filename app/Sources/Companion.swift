import SwiftUI

/// 「它」：一个 AI 自己的设置（记忆分不分）。它是什么样、怎么跟你配合，都在记忆里「关于它」那一边。
/// 跟用哪家服务商分开：换了大脑（模型）还是它
nonisolated struct Companion: Codable, Equatable, Sendable {
    var memory = Memory.own       // 记忆分不分：默认每个 AI 之间互不知道
    var reach = Reach.off         // 主动消息：默认关；开了默认它自己看着办
    var quiet = true              // 夜间不打扰
    var prompt = ""               // 对方给它写的 Prompt：想让它是什么样、怎么说话、怎么配合
    var effort = ""               // 思考强度：这一家的原样的值；空的是用它自己的默认

    static let promptMost = 6000

    enum Reach: String, Codable, Sendable, CaseIterable {
        case off, auto, sometimes, daily
        var title: String {
            switch self {
            case .off: String(localized: "关闭")
            case .auto: String(localized: "由 AI 决定")
            case .sometimes: String(localized: "偶尔")
            case .daily: String(localized: "每天")
            }
        }
    }

    init() {}
    init(memory: Memory) { self.memory = memory }

    /// 少了哪项就用默认（以后加的设置，旧存档也能读）
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        memory = (try? c.decodeIfPresent(Memory.self, forKey: .memory)) ?? .own
        reach = (try? c.decodeIfPresent(Reach.self, forKey: .reach)) ?? .off
        quiet = (try? c.decodeIfPresent(Bool.self, forKey: .quiet)) ?? true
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
            case .split: String(localized: "你的生日、喜好、近期在忙的事等信息，其他 AI 也能知道；该 AI 自己的事以及与你的约定仅它自己知道。")
            case .shared: String(localized: "该 AI 记住的内容其他 AI 都能知道（并会知道由谁记录）。")
            }
        }
    }

    private static var all: [String: Companion] {
        get { (UserDefaults.standard.data(forKey: "companions")).flatMap { try? JSONDecoder().decode([String: Companion].self, from: $0) } ?? [:] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "companions") }
    }

    static func of(_ id: String) -> Companion { all[id] ?? Companion() }

    static func save(_ id: String, _ c: Companion) {
        var a = all
        a[id] = c == Companion() ? nil : c
        all = a
    }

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

/// 设置 → 聊天：每个 AI 一个「主动消息」开关（只在这一处）
struct ReachSection: View {
    @Environment(Home.self) private var home
    @State private var on: [String: Bool] = [:]
    @State private var missed: String?

    var body: some View {
        if !home.minds.isEmpty {
            Section {
                ForEach(home.minds) { m in
                    Toggle(isOn: Binding { on[m.id] ?? (Companion.of(m.id).reach != .off) } set: { flip(m, $0) }) {
                        HStack(spacing: 10) {
                            Avatar(mind: m, side: 28)
                            Text(m.name)
                        }
                    }
                }
            } header: { Text("主动消息").head() } footer: { Group {
                Text("开启后，由 AI 决定何时主动发消息，没有需要说的内容时不会打扰。在后台使用你的 API 密钥运行，计入用量。后台唤醒时间由 iPhone 决定，可能间隔数小时。") }.foot() }
            .alert("主动消息未开启", isPresented: Binding { missed != nil } set: { if !$0 { missed = nil } }) { Button("好", role: .cancel) {} } message: { Text(missed ?? "") }
        }
    }

    private func flip(_ m: Mind, _ v: Bool) {
        var c = Companion.of(m.id)
        c.reach = v ? .auto : .off
        Companion.save(m.id, c)
        on[m.id] = v
        if v { Reach.set(m.id, .now.addingTimeInterval(Reach.soonest)) } else { Reach.forget(m.id) }      // 刚打开不马上来，过一阵再醒
        Scout.plan()
        guard v else { return }
        Task {      // 没有通知权限：消息来了也看不见，还在后台花钱。关回去，说清楚
            if await Notify.ask() { return }
            var c = Companion.of(m.id)
            c.reach = .off
            Companion.save(m.id, c)
            on[m.id] = false
            Reach.forget(m.id)
            Scout.plan()
            missed = String(localized: "Yowo 尚未获得通知权限。请前往「设置 → Yowo → 通知」允许通知后再开启。")
        }
    }
}

/// 记忆页「关于它」那一边：挑哪个 AI，名字头像，它的性格、怎么配合你，记忆分不分、主动消息
struct AboutIt: View {
    @Environment(Home.self) private var home
    @Binding var who: String
    let memos: [Memo]
    @State private var adding: Memo.Subject?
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
                .task(id: one.id) { c = Companion.of(one.id) }
                .modifier(AboutAsks(adding: $adding, editing: $editing, draft: $draft, missed: $missed, owner: one.id))
                .askDelete($erasing, title: { _ in String(localized: "删除这条记忆？") }, message: { _ in DeleteNote.memory }) { m in Task { missed = await home.forget(m) } }
        }
    }

    private func list(_ one: Mind, _ s: Memo.Subject) -> [Memo] {
        memos.filter { $0.head.facts.subject == s && ($0.ai == one.id || $0.ai == Recall.ai) && $0.room == nil }
    }

    private func save(_ id: String) {
        let before = Companion.of(id).memory
        Companion.save(id, c)
        if before != c.memory { home.memorySharingChanged() }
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

    /// 主动消息：只有开和关，开了什么时候来、多久来一次都是它自己定
    @ViewBuilder private func reach(_ one: Mind) -> some View {
        Section {
            Toggle("主动消息", isOn: Binding { c.reach != .off } set: { on in
                c.reach = on ? .auto : .off
                save(one.id)
                if on { Reach.set(one.id, .now.addingTimeInterval(Reach.soonest)) } else { Reach.forget(one.id) }      // 刚打开不马上来，过一阵再醒
                Scout.plan()
                if on {
                    Task {      // 没有通知权限：消息来了也看不见，还在后台花钱。关回去，说清楚
                        if await Notify.ask() { return }
                        c.reach = .off; save(one.id); Reach.forget(one.id); Scout.plan()
                        missed = String(localized: "Yowo 尚未获得通知权限，主动消息已关闭。请前往「设置 → Yowo → 通知」允许通知后再开启。")
                    }
                }
            })
        } footer: { Text(c.reach == .off ? "开启后，由 AI 决定何时主动发消息；没有需要说的内容时不会打扰。" : "由 AI 决定何时主动发消息。在后台使用你的 API 密钥，计入用量；系统专注模式开启时同样静音。").foot() }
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
                .swipeActions { Button("删除", role: .destructive) { erasing = m } }
                .swipeActions(edge: .leading) {
                    if m.head.facts.review != .accepted { Button("确认保留") { Task { missed = await home.touch(m) { $0.review = .accepted; $0.proactive = true } } }.tint(.green) }
                }
            }
        } header: { Text(title).head() } footer: { Group { if list.isEmpty { Text(empty) } }.foot() }
    }
}

/// 关于它那一边的几个弹窗（单独拆出来，编译器才算得过来）
private struct AboutAsks: ViewModifier {
    @Environment(Home.self) private var home
    @Binding var adding: Memo.Subject?
    @Binding var editing: Memo?
    @Binding var draft: String
    @Binding var missed: String?
    let owner: String

    func body(content: Content) -> some View {
        content
            .alert(adding == .ai ? "性格与风格" : "相处方式", isPresented: Binding { adding != nil } set: { if !$0 { adding = nil } }) {
                TextField(adding == .ai ? "例如：说话简洁，偶尔幽默" : "例如：先说结论，再讲细节", text: $draft)
                Button("添加") { add() }
                Button("取消", role: .cancel) {}
            }
            .alert("修改", isPresented: Binding { editing != nil } set: { if !$0 { editing = nil } }) {
                TextField("", text: $draft)
                Button("保存") { change() }
                Button("取消", role: .cancel) {}
            }
            .alert("操作未完成", isPresented: Binding { missed != nil } set: { if !$0 { missed = nil } }) { Button("确定") {} } message: { Text(missed ?? "") }
    }

    private func add() {
        guard let s = adding else { return }
        let t = draft, o = owner
        Task { missed = await home.write(t, about: s, owner: o) }
    }

    private func change() {
        guard let m = editing else { return }
        let t = draft
        Task { missed = await home.touch(m) { $0.text = t } }
    }
}
