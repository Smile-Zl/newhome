import SwiftUI
import QuickLook

/// 带出去用的文件：AI 写的文档、表格、网页、代码……放在 chats/files/，跟着备份走，能预览、分享
extension Home {
    var fileDir: URL { shelf.home.appending(path: "files") }

    /// 作品页列的：最新的在前
    func files() -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: fileDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        func when(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        return all.filter { !$0.lastPathComponent.hasPrefix(".") }.sorted { when($0) > when($1) }
    }

    static let fileKinds: Set<String> = ["md", "txt", "csv", "tsv", "json", "html", "htm", "svg", "xml", "ics", "vcf", "yaml", "yml", "py", "js", "ts", "swift", "css", "sql", "sh", "tex", "srt"]

    /// AI 写一份文件。名字只留安全的字；同名的不盖掉，后面加 (2)
    func makeFile(_ d: [String: Any]) -> String {
        let raw = (d["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let content = d["content"] as? String ?? ""
        guard !raw.isEmpty else { return "没写文件名（要带后缀，比如 计划.md）" }
        guard !content.isEmpty else { return "没写内容" }
        guard content.utf8.count <= 2_000_000 else { return "太长了（超过 2MB），分成几份写" }
        let clean = String(raw.filter { !"/\\:*?\"<>|「」".contains($0) && !$0.isNewline }.prefix(80))
        let ext = (clean as NSString).pathExtension.lowercased()
        guard Home.fileKinds.contains(ext) else { return "这种后缀现在做不了，能做：" + Home.fileKinds.sorted().joined(separator: "、") }
        let stem = (clean as NSString).deletingPathExtension
        guard !stem.isEmpty, !stem.hasPrefix(".") else { return "文件名不对" }
        var name = clean, n = 2
        while FileManager.default.fileExists(atPath: fileDir.appending(path: name).path(percentEncoded: false)) { name = "\(stem) (\(n)).\(ext)"; n += 1 }
        do {
            try FileManager.default.createDirectory(at: fileDir, withIntermediateDirectories: true)
            try Data(content.utf8).write(to: fileDir.appending(path: name), options: .atomic)
        } catch { return "手机没地方存了" }
        filesVersion += 1
        return "存好了「\(name)」，放在作品页「带出去的」里，对方能预览、分享出去"
    }

    /// 只认作品文件夹里直接放着的普通文件（聊天记录里的名字不可信）
    func fileURL(_ name: String) -> URL? {
        guard !name.isEmpty, !name.contains("/"), !name.contains("\\"), name != ".", name != "..", !name.hasPrefix(".") else { return nil }
        let u = fileDir.appending(path: name).standardizedFileURL
        guard u.deletingLastPathComponent().standardizedFileURL.path(percentEncoded: false) == fileDir.standardizedFileURL.path(percentEncoded: false),
              (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return nil }
        return u
    }

    /// 结果里写的文件名
    static func madeFile(_ result: String) -> String? {
        guard result.hasPrefix("存好了「"), let a = result.firstIndex(of: "「"), let b = result.firstIndex(of: "」"), a < b else { return nil }
        return String(result[result.index(after: a)..<b])
    }
}

/// 作品：在家里用的（小程序、背景、样子）和带出去的（文件）分开，点开先预览
struct Works: View {
    @Environment(Home.self) private var home
    @State private var side = Side.home
    @State private var peek: Thing?
    @State private var file: URL?

    enum Side: String, CaseIterable { case home = "家里用的", out = "带出去的" }

    private var scenes: [Thing] {
        var seen = Set<Int>()
        return home.things.reversed().filter { seen.insert($0.root).inserted }.filter(\.scene)
    }

    /// 换过的样子：起了名字的，每个名字留最近一次
    private var looks: [Look] {
        var seen = Set<String>()
        return home.looks.reversed().filter { l in l.name.map { !$0.isEmpty && seen.insert($0).inserted } ?? false }
    }

    var body: some View {
        let _ = home.filesVersion
        List {
            Section {
                Picker("哪一类", selection: $side) { ForEach(Side.allCases, id: \.self) { Text($0.rawValue) } }
                    .pickerStyle(.segmented).listRowBackground(Color.clear).listRowInsets(.init())
            }
            if side == .home { homeSide } else { outSide }
        }
        .modifier(Floor())
        .overlay { empty }
        .navigationTitle("作品").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $peek) { ThingPreview(thing: $0).modifier(Follow()) }
        .quickLookPreview($file, in: home.files())
    }

    @ViewBuilder private var homeSide: some View {
        if !home.apps.isEmpty {
            Section("小程序") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 14)], spacing: 16) {
                    ForEach(home.apps) { t in
                        Button { peek = t } label: { Tile(thing: t) }.buttonStyle(.plain)
                            .contextMenu { Button("删掉", systemImage: "trash", role: .destructive) { withAnimation { home.bin(t) } } }
                    }
                }
                .listRowInsets(.init(top: 12, leading: 12, bottom: 14, trailing: 12)).listRowBackground(Color.clear)
            }
        }
        if !scenes.isEmpty {
            Section("背景") {
                ForEach(scenes) { t in
                    Button { peek = t } label: {
                        HStack(spacing: 12) {
                            Still(thing: t).frame(width: 44, height: 64).clipShape(.rect(cornerRadius: 10))
                            Text(t.name)
                            Spacer()
                            if home.thing(home.look.scene)?.root == t.root { Text("正在用").foregroundStyle(.secondary) }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { Button("删掉", systemImage: "trash", role: .destructive) { withAnimation { home.bin(t) } } }
                }
            }
        }
        if !looks.isEmpty {
            Section("样子") {
                ForEach(looks, id: \.name) { l in
                    Button { home.wear(l) } label: {
                        HStack {
                            Circle().fill(LinearGradient(colors: Paint(l, dark: false).ground.map(\.color), startPoint: .top, endPoint: .bottom)).frame(width: 30, height: 30)
                                .overlay { Circle().strokeBorder(Color(.separator), lineWidth: 0.5) }
                            Text(l.name ?? "")
                            Spacer()
                            if home.look == l { Text("正在用").foregroundStyle(.secondary) } else { Text("换上").foregroundStyle(.tint) }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder private var outSide: some View {
        let all = home.files()
        if !all.isEmpty {
            Section {
                ForEach(all, id: \.self) { u in
                    Button { file = u } label: { FileRow(url: u) }.buttonStyle(.plain)
                        .swipeActions {
                            Button("删掉", role: .destructive) { try? FileManager.default.removeItem(at: u); home.filesVersion += 1 }
                            ShareLink(item: u) { Label("分享", systemImage: "square.and.arrow.up") }.tint(.blue)
                        }
                }
            }
        }
    }

    @ViewBuilder private var empty: some View {
        if side == .home, home.apps.isEmpty, scenes.isEmpty, looks.isEmpty {
            ContentUnavailableView("还没有作品", systemImage: "square.grid.2x2", description: Text("跟 AI 说想要什么，比如「做个记账的」「换个下雪的背景」。"))
        } else if side == .out, home.files().isEmpty {
            ContentUnavailableView("还没有能带出去的", systemImage: "doc", description: Text("跟 AI 说「帮我把这个写成一份文件」，比如计划、表格、网页，做好就在这里，能预览、分享。"))
        }
    }
}

/// 小程序的方块：截图 + 名字
private struct Tile: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    let thing: Thing

    var body: some View {
        VStack(spacing: 6) {
            LinearGradient(colors: paint.ground.map(\.color), startPoint: .top, endPoint: .bottom)
                .overlay { Still(thing: thing) }
                .aspectRatio(0.7, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 18))
                .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Color(.separator), lineWidth: 0.5) }
            Text(thing.name).font(.footnote).lineLimit(1)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore).accessibilityLabel(thing.name).accessibilityAddTraits(.isButton)
    }
}

/// 点开先看一眼：小程序能打开、分享网页；背景能用上
struct ThingPreview: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    let thing: Thing

    private var page: URL? {
        guard let html = try? String(contentsOf: home.box.page(thing.id), encoding: .utf8) else { return nil }
        let out = URL.temporaryDirectory.appending(path: thing.name.filter { !"/\\:".contains($0) } + ".html")
        return (try? html.write(to: out, atomically: true, encoding: .utf8)) == nil ? nil : out
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Still(thing: thing).aspectRatio(0.62, contentMode: .fit).clipShape(.rect(cornerRadius: 26))
                    .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(Color(.separator), lineWidth: 0.5) }
                    .frame(maxHeight: .infinity)
                Text(thing.date.formatted(.dateTime.locale(Locale(identifier: "zh_CN")).month().day().hour().minute()) + " 做的").font(.footnote).foregroundStyle(.secondary)
                if thing.scene {
                    let on = home.thing(home.look.scene)?.root == thing.root
                    Button(on ? "不用了" : "用上") {
                        var l = home.look
                        l.scene = on ? nil : "#\(thing.id)"
                        home.wear(l)
                        dismiss()
                    }
                    .buttonStyle(.glassProminent).controlSize(.large)
                } else {
                    Button("打开") { dismiss(); home.playing = thing }.buttonStyle(.glassProminent).controlSize(.large)
                }
            }
            .padding(24)
            .navigationTitle(thing.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } }
                if !thing.scene, let p = page { ToolbarItem(placement: .primaryAction) { ShareLink(item: p) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("带出去") } }
            }
        }
        .presentationDetents([.large])
    }
}

/// 一份文件：图标、名字、什么时候
struct FileRow: View {
    let url: URL

    private var icon: String {
        switch url.pathExtension.lowercased() {
        case "csv", "tsv": "tablecells"
        case "html", "htm": "globe"
        case "svg": "photo"
        case "ics": "calendar"
        case "vcf": "person.crop.circle"
        case "md", "txt", "tex", "srt": "doc.text"
        default: "chevron.left.forwardslash.chevron.right"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.title3).foregroundStyle(.tint).frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent).lineLimit(1)
                if let d = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate {
                    Text(d.formatted(.dateTime.locale(Locale(identifier: "zh_CN")).month().day().hour().minute())).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .contentShape(.rect)
    }
}

/// 聊天里 AI 刚写好的文件：点开预览，旁边能分享
struct FileCard: View {
    @Environment(Home.self) private var home
    let name: String
    @State private var open: URL?

    var body: some View {
        if let u = home.fileURL(name) {
            HStack {
                Button { open = u } label: { FileRow(url: u) }.buttonStyle(.plain)
                ShareLink(item: u) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("分享")
            }
            .padding(12)
            .background(.regularMaterial, in: .rect(cornerRadius: 16))
            .quickLookPreview($open)
        }
    }
}
