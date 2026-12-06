import SwiftUI

@main struct NewhomeApp: App {
    @State private var home: Home
    @State private var path = [0]      // 打开就在聊天里，往右滑回去是以前的聊天
    @Environment(\.scenePhase) private var phase

    init() {
        Backup.applyAtLaunch()      // 有等着换上的备份，先换，再读
        _home = State(initialValue: Home())
    }

    var body: some Scene {
        WindowGroup {
            NavigationStack(path: $path) {
                Past { path = [0] }.navigationDestination(for: Int.self) { _ in Talk() }
            }
            .sheet(isPresented: $home.switching) { Switches().modifier(Follow()) }
            .sheet(isPresented: $home.recalling) { Notes().modifier(Follow()) }
            .fullScreenCover(item: $home.playing) { Play(thing: $0) }
            .modifier(Skin())
            .environment(home)
            .onChange(of: phase) { if phase == .background { home.flush(); home.helperUnload() } }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in home.helperUnload() }
        }
    }
}

struct Past: View {
    @Environment(Home.self) private var home
    @State private var find = ""
    let enter: () -> Void

    private var shown: [Entry] { find.isEmpty ? home.entries : home.entries.filter { $0.title.localizedCaseInsensitiveContains(find) } }

    var body: some View {
        List {
            if find.isEmpty {
                // 作品、记忆：会话列表最上面两行
                Section {
                    NavigationLink { Works() } label: { Label("作品", systemImage: "square.grid.2x2") }
                    Button { home.recalling = true } label: { Label("记忆", systemImage: "bookmark").frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }
                        .buttonStyle(.plain)
                }
                .listRowBackground(Color.clear)
            }
            ForEach(shown) { e in
                Button { home.open(e.id); enter() } label: {
                    HStack {
                        Text(e.title).lineLimit(1)
                        Spacer()
                        Text(e.date, format: .relative(presentation: .named)).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .contextMenu { Button("删掉", systemImage: "trash", role: .destructive) { withAnimation { home.drop(e.id) } } }
            }
        }
        .listStyle(.plain)
        .modifier(Floor())
        .navigationTitle("聊天").navigationBarTitleDisplayMode(.inline)      // 大标题滑回来时会压着第一行跳一下
        .searchable(text: $find, prompt: "搜索")
        .overlay { if home.entries.isEmpty { ContentUnavailableView("还没聊过", systemImage: "bubble") } }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("设置", systemImage: "gearshape") { home.switching = true }
                Button("开新的", systemImage: "square.and.pencil") { home.fresh(); enter() }
            }
        }
    }
}

/// 记忆、工具点进去：总开关，底下读和改分开（工具默认收起，只显示开了几项）
struct Grips: View {
    @Environment(Home.self) private var home
    let part: Part
    @State private var readOpen = false
    @State private var changeOpen = false

    private var reads: [Grip] { part.grips.filter(\.reads) }
    private var changes: [Grip] { part.grips.filter { !$0.reads } }

    var body: some View {
        List {
            Section {
                Toggle(isOn: Binding { !home.off.contains(part) } set: { home.flip(part, $0) }) { Text(part == .make ? "允许 AI 使用工具" : "跨聊天记忆") }
            } footer: { Text(part == .memory ? "关了它就不记、不翻，也不认得以前的事了。" : "关了它就只能聊天。也可以直接跟 AI 说，比如「别改我记账的数据，看可以」。") }
            if part == .make, !home.grants.filter({ $0.kind != "no" }).isEmpty {
                Section {
                    ForEach(home.grants.filter { $0.kind != "no" }, id: \.self) { g in
                        Text(g.name + " · 给 " + (home.minds.first { $0.id == g.ai }?.name ?? g.ai)).swipeActions { Button("撤回", role: .destructive) { home.revoke(g) } }
                    }
                } header: { Text("已经允许 AI 看的") } footer: { Text("往左滑撤回。撤回以后 AI 再要看，会重新问你。") }
                .id(home.consentVersion)
            }
            if part == .make {
                Section {
                    DisclosureGroup(isExpanded: $readOpen) {
                        ForEach(reads, id: \.self) { g in Toggle(g.rawValue, isOn: on(g)) }.disabled(home.off.contains(part))
                    } label: { row("读", reads, extra: 0) }
                    DisclosureGroup(isExpanded: $changeOpen) {
                        Toggle(Part.look.title, isOn: Binding { !home.off.contains(.look) } set: { home.flip(.look, $0) })
                        ForEach(changes, id: \.self) { g in Toggle(g.rawValue, isOn: on(g)) }.disabled(home.off.contains(part))
                    } label: { row("做与改", changes, extra: home.off.contains(.look) ? 0 : 1, total: changes.count + 1) }
                }      // 换样子不归总开关管，总开关关了它也能单独开关
            } else {
                Section {
                    ForEach(part.grips, id: \.self) { g in Toggle(g.rawValue, isOn: on(g)) }
                }
                .disabled(home.off.contains(part))
            }
        }
        .modifier(Floor())
        .navigationTitle(part == .make ? "工具" : "记忆设置").navigationBarTitleDisplayMode(.inline)
    }

    private func on(_ g: Grip) -> Binding<Bool> { Binding { !home.gripsOff.contains(g) } set: { home.flip(g, $0) } }

    private func row(_ name: String, _ gs: [Grip], extra: Int, total: Int? = nil) -> some View {
        let n = (home.off.contains(part) ? 0 : gs.filter { !home.gripsOff.contains($0) }.count) + extra, all = total ?? gs.count
        return HStack { Text(name); Spacer(); Text(n == all ? "全开" : n == 0 ? "全关" : "开了 \(n) 项").foregroundStyle(.secondary) }
    }
}

/// 设置：四行。别的要么在各自的页里，要么跟 AI 说一句
struct Switches: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink { MindsPage() } label: {
                        HStack { Label("AI 连接", systemImage: "link"); Spacer(); Text(home.minds.isEmpty ? "还没接" : "\(home.minds.count) 个").foregroundStyle(.secondary) }
                    }
                    NavigationLink { Grips(part: .make) } label: {
                        HStack {
                            Label("工具", systemImage: "hammer")
                            Spacer()
                            Text(home.off.contains(.make) ? "关" : Part.make.grips.contains(where: home.gripsOff.contains) || home.off.contains(.look) ? "部分开" : "开").foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    NavigationLink { UsagePage() } label: { UsageRow() }
                    NavigationLink { List { BackupSection() }.modifier(Floor()).navigationTitle("备份").navigationBarTitleDisplayMode(.inline) } label: { Label("备份", systemImage: "externaldrive") }
                }
            }
            .modifier(Floor())
            .navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
            .sheet(isPresented: Binding { home.choosing && home.switching } set: { if !$0 { home.choosing = false } }) { Choose() }
        }
        .presentationDetents([.large])
    }
}

/// 接着的 AI：点一个换模型、断开；最下面添加
struct MindsPage: View {
    @Environment(Home.self) private var home

    var body: some View {
        List {
            ForEach(home.minds) { one in
                Section(one.name) {
                    Picker("用哪个模型", selection: Binding { one.model } set: { home.use(one, $0) }) {
                        ForEach(one.models.prefix(60), id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                    Button("断开", role: .destructive) { home.cut(one) }
                }
            }
            Section { Button { home.choosing = true } label: { Label("添加 AI", systemImage: "plus") } }
        }
        .modifier(Floor())
        .navigationTitle("AI 连接").navigationBarTitleDisplayMode(.inline)
    }
}
