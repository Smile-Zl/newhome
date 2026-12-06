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
            if find.isEmpty, !home.apps.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 14) { ForEach(home.apps) { Cover(thing: $0, tall: 150).frame(width: 106) } }.padding(.horizontal, 20)
                }
                .scrollIndicators(.hidden)
                .listRowInsets(.init(top: 10, leading: 0, bottom: 14, trailing: 0)).listRowSeparator(.hidden).listRowBackground(Color.clear)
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
            ToolbarItemGroup(placement: .topBarLeading) {
                Button("记忆", systemImage: "bookmark") { home.recalling = true }
                Button("开关", systemImage: "switch.2") { home.switching = true }
            }
            ToolbarItem { Button("开新的", systemImage: "square.and.pencil") { home.fresh(); enter() } }
        }
    }
}

struct Switches: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Part.allCases, id: \.self) { p in
                        Toggle(isOn: Binding { !home.off.contains(p) } set: { home.flip(p, $0) }) { Label(p.rawValue, systemImage: p.icon) }
                    }
                }
                BackupSection()
            }
            .modifier(Floor())
            .navigationTitle("开关").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
