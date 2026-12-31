import SwiftUI

/// 一个 AI 自己的一页：名字头像、Prompt、用哪个模型、主动消息。
/// 从聊天页顶上点它的名字，或者设置最上面那一排点它进来。它记下的事在「记忆」里，不放这儿
struct MindPage: View {
    @Environment(Home.self) private var home
    let id: String
    @State private var name = ""
    @State private var whose = ""      // name 是哪一家的：iPad 上换了一家，手里那份不能写到别家头上
    @State private var took = ""       // 拿来时叫什么：没动过就不写回去，免得把它自己刚改的名字盖掉
    @FocusState private var naming: Bool
    @State private var prompt = ""
    @State private var reach = false
    @State private var loaded = false
    @State private var missed: String?
    @State private var cutting: Mind?      // 要断开：先问
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let one = home.minds.first(where: { $0.id == id }) {
            Form {
              Group {
                Section {
                    HStack(spacing: 12) {
                        AvatarPicker(one: one)
                        // 写完再存：边打边存的话，空格打不上去，删光了重写、写到一半走开，会剩下半个名字
                        TextField("名字", text: $name).focused($naming).submitLabel(.done).onSubmit { settle(one) }
                    }
                }
                Section {
                    TextEditor(text: $prompt)
                        .frame(minHeight: 180)
                        .accessibilityIdentifier("Prompt")
                } header: { Text("Prompt").head() } footer: { Group {
                    if prompt.count > Companion.promptMost * 9 / 10 { Text("\(prompt.count) / \(Companion.promptMost)") } }.foot() }
                Section {
                    LabeledContent("服务商", value: Provider.all.first { $0.id == one.keyID }?.name ?? one.keyID)
                    Picker("模型", selection: Binding { one.model } set: { home.setModel(one, $0) }) {
                        let list = one.models      // 中转、硅基这种一家几百个：全列出来，只列前面几十个的话，后面的就选不到了
                        ForEach(list.contains(one.model) ? list : [one.model] + list, id: \.self) { Text($0).tag($0) }      // 选着的那个名单上没有了：也写出来
                    }
                    .pickerStyle(.navigationLink)
                    ContextRow(one: one)
                }
                Section {
                    Toggle("主动消息", isOn: Binding { reach } set: { flip(one, $0) })
                }
                Section { Button("断开连接", role: .destructive) { cutting = one } }
              }
              .themedRow()      // 行底跟着「表面」走
            }
            .modifier(Floor())
            .navigationTitle(one.name).navigationBarTitleDisplayMode(.inline)
            .askDelete($cutting, title: { String(localized: "断开「\($0.name)」？") }, message: { _ in String(localized: "与它的单独对话将无法继续，授权也会撤销。对话记录和记忆会保留，重新连接后可继续使用。") }, button: String(localized: "断开连接")) { dismiss(); home.cut($0) }
            .onChange(of: naming) { _, on in if !on { settle(one) } }
            .onDisappear { settle(one); if home.tending == one.id { home.tending = nil }; home.syncSoon() }
            .onChange(of: id) { take(); home.tending = id }
            .onAppear { take(); home.tending = id; home.freshenModels(force: true) }      // 点进来就去问一次有没有新模型
            .task(id: id) {
                let c = Companion.of(id)
                (prompt, reach, loaded) = (c.prompt, c.reach != .off, true)
                if reach, await !Notify.allowed() { reach = false }      // 通知权限关了：其实不会来，别显示成开着（设定留着，权限开回来就接着）
            }
            .onChange(of: prompt) { was, now in
                guard loaded else { return }
                if now.count > Companion.promptMost { prompt = Home.fit(was, now, Companion.promptMost); return }      // 太长：当场截住，框里看到的就是存下的
                var c = Companion.of(id)
                guard c.prompt != now else { return }
                c.prompt = now
                Companion.save(id, c)
            }
            .alert("主动消息未开启", isPresented: Binding { missed != nil } set: { if !$0 { missed = nil } }) { Button("好", role: .cancel) {} } message: { Text(missed ?? "") }
        }
    }

    private func take() {
        took = home.minds.first { $0.id == id }?.name ?? ""
        (name, whose) = (took, id)
    }

    /// 名字写好了：存下；空着的换回原来的
    private func settle(_ m: Mind) {
        guard whose == m.id, let now = home.minds.first(where: { $0.id == m.id }) else { return }
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty, n != took, n != now.name { home.rename(now, n) }
        took = home.minds.first { $0.id == m.id }?.name ?? n
        name = took
    }

    /// 开、关主动消息。没有通知权限的：消息来了也看不见，还在后台花钱，关回去并说清楚
    private func flip(_ m: Mind, _ v: Bool) {
        var c = Companion.of(m.id)
        c.reach = v ? .auto : .off
        Companion.save(m.id, c)
        reach = v
        if v { Reach.set(m.id, .now.addingTimeInterval(Reach.soonest)) } else { Reach.forget(m.id) }      // 刚打开不马上来，过一阵再醒
        Scout.plan()
        guard v else { return }
        Task {
            if await Notify.ask() { return }
            var c = Companion.of(m.id)
            c.reach = .off
            Companion.save(m.id, c)
            reach = false
            Reach.forget(m.id)
            Scout.plan()
            missed = String(localized: "Yowo 尚未获得通知权限。请前往「设置 → Yowo → 通知」允许通知后再开启。")
        }
    }
}
