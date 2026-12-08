import SwiftUI

/// 「它」：一个 AI 自己的设置。它是什么样、怎么跟你配合，都记在它的档案里（就是记忆里「关于它」「相处方式」的那几条）。
/// 跟用哪家服务商分开：换了大脑（模型）还是它
nonisolated struct Companion: Codable, Equatable, Sendable {
    var memory = Memory.split     // 记忆怎么分（下一步按这个分开取）

    enum Memory: String, Codable, Sendable, CaseIterable { case split, shared, own }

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

/// 它的档案：名字头像，「关于它」「相处方式」两栏（对谁都适用：做事的人写工作习惯，陪伴的人写关系）。它自己在相处中记，你也能写、能改、能删
struct Archive: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var mine: [Memo] = []
    @State private var ours: [Memo] = []
    @State private var adding: Memo.Subject?
    @State private var editing: Memo?
    @State private var draft = ""
    @State private var missed: String?

    private var one: Mind? { home.minds.first { $0.id == id } }

    var body: some View {
        NavigationStack {
            Form {
                if let one {
                    Section {
                        HStack(spacing: 12) {
                            AvatarPicker(one: one)
                            TextField("名字", text: Binding { one.name } set: { home.rename(one, $0) })
                        }
                    }
                    part("关于它", mine, .ai, empty: "它的性格、喜好和说话风格。它会自己慢慢记，你也可以写一条。")
                    part("相处方式", ours, .us, empty: "你希望它怎么配合你、你们之间的约定。它会自己慢慢记，你也可以写一条。")
                }
            }
            .navigationTitle((one?.name ?? "") + "的档案")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .task(id: home.memoryVersion) {
                let all = await home.memoryGroups().flatMap(\.memos).filter { $0.head.facts.mode != .roleplay }
                mine = all.filter { $0.head.facts.subject == .ai }
                ours = all.filter { $0.head.facts.subject == .us }
            }
            .alert(adding == .ai ? "关于它" : "相处方式", isPresented: Binding { adding != nil } set: { if !$0 { adding = nil } }) {
                TextField(adding == .ai ? "比如：说话简洁，偶尔幽默" : "比如：先说结论，再讲细节", text: $draft)
                Button("添加") { if let s = adding { Task { missed = await home.write(draft, about: s) } } }
                Button("取消", role: .cancel) {}
            }
            .alert("修改", isPresented: Binding { editing != nil } set: { if !$0 { editing = nil } }) {
                TextField("", text: $draft)
                Button("保存") { if let m = editing { let t = draft; Task { missed = await home.touch(m) { $0.text = t } } } }
                Button("取消", role: .cancel) {}
            }
            .alert("没有完成", isPresented: Binding { missed != nil } set: { if !$0 { missed = nil } }) { Button("好") {} } message: { Text(missed ?? "") }
        }
    }

    private func part(_ title: String, _ list: [Memo], _ subject: Memo.Subject, empty: String) -> some View {
        Section {
            ForEach(list) { m in
                Button { draft = m.text; editing = m } label: { Text(m.text).foregroundStyle(.primary).frame(maxWidth: .infinity, alignment: .leading) }
                    .swipeActions { Button("删除", role: .destructive) { Task { missed = await home.forget(m) } } }
            }
            Button("添加", systemImage: "plus") { draft = ""; adding = subject }
        } header: { Text(title) } footer: { if list.isEmpty { Text(empty) } }
    }
}
