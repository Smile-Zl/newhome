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
            .onChange(of: home.goChat) { path = [0] }
            .onChange(of: phase) {
                if phase == .background { home.flush(); home.helperUnload() }
                if phase == .active { home.freshenModels() }
            }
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

/// 工具：一个总开关，底下读取、写入两个。细的跟 AI 说一句就行
struct Grips: View {
    @Environment(Home.self) private var home
    let part: Part

    private var reads: [Grip] { Part.make.grips.filter(\.reads) }
    private var writes: [Grip] { Part.make.grips.filter { !$0.reads } }

    var body: some View {
        List {
            Section {
                Toggle("允许 AI 使用工具", isOn: Binding { !home.off.contains(Part.make) } set: { home.flip(Part.make, $0) })
            } footer: { Text("关了就只能聊天。") }
            Section {
                Toggle("读取", isOn: Binding { reads.allSatisfy { !home.gripsOff.contains($0) } } set: { v in reads.forEach { home.flip($0, v) } })
                Toggle("写入", isOn: Binding { writes.allSatisfy { !home.gripsOff.contains($0) } && !home.off.contains(.look) } set: { v in writes.forEach { home.flip($0, v) }; home.flip(.look, v) })
            } footer: { Text("读取：看小程序、里面的数据和你导入的资料。写入：做小程序、改数据、换样子。") }
            .disabled(home.off.contains(Part.make))
            if !home.grants.filter({ $0.kind != "no" }).isEmpty {
                Section {
                    ForEach(home.grants.filter { $0.kind != "no" }, id: \.self) { g in
                        Text(g.name + " · 给 " + home.aiName(g.ai)).swipeActions { Button("撤回", role: .destructive) { home.revoke(g) } }
                    }
                } header: { Text("已经允许 AI 看的") } footer: { Text("往左滑撤回。撤回以后 AI 再要看，会重新问你。") }
                .id(home.consentVersion)
            }
        }
        .modifier(Floor())
        .navigationTitle("工具").navigationBarTitleDisplayMode(.inline)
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
                    NavigationLink { ChatSettings() } label: { Label("聊天", systemImage: "bubble.left.and.text.bubble.right") }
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
                    ContextRow(one: one)
                    Button("断开", role: .destructive) { home.cut(one) }
                }
            }
            Section { Button { home.choosing = true } label: { Label("添加 AI", systemImage: "plus") } }
        }
        .modifier(Floor())
        .navigationTitle("AI 连接").navigationBarTitleDisplayMode(.inline)
        .onAppear { home.freshenModels(force: true) }      // 点进来就去问一次有没有新模型
    }
}

/// 上下文：默认拉满到这个模型的上限，能往小调（省 token，早的话会更早压成前情提要）
private struct ContextRow: View {
    @Environment(Home.self) private var home
    let one: Mind
    @State private var n = 0.0

    var body: some View {
        let top = Double(one.window), low = min(32_000, top)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("上下文")
                Spacer()
                Text(Int(n) >= one.window ? "最大 " + Usage.count(one.window) : Usage.count(Int(n))).foregroundStyle(.secondary).monospacedDigit()
            }
            Slider(value: $n, in: low...max(top, low + 1), step: max(1000, (top - low) / 40))
                .onChange(of: n) { _, v in home.limit(one, Int(v) >= one.window - 1000 ? one.window : Int(v)) }
        }
        .padding(.vertical, 4)
        .onAppear { n = Double(one.context) }
    }
}

/// 设置 → 聊天：回车、用量显示、自己调样子
struct ChatSettings: View {
    @Environment(Home.self) private var home
    @AppStorage("returnSends") private var returnSends = true
    @AppStorage("showUsage") private var showUsage = true

    var body: some View {
        List {
            Section {
                Toggle("回车直接发送", isOn: $returnSends)
                Toggle("每句回答下面显示用了多少", isOn: $showUsage)
            } footer: { Text("关掉回车直接发送，回车就是换行。") }
            Section {
                Button("自己调样子") {
                    home.switching = false
                    home.goChat += 1
                    Task { try? await Task.sleep(for: .milliseconds(450)); home.startTweak() }
                }
                if home.look != Look() { Button("改回原来的样子") { home.wear(Look()) } }
            } footer: { Text("点进聊天，点哪块调哪块。也可以直接跟 AI 说想要什么样。") }
        }
        .modifier(Floor())
        .navigationTitle("聊天").navigationBarTitleDisplayMode(.inline)
    }
}
