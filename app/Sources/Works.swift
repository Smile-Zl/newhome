import SwiftUI
import QuickLook
import UniformTypeIdentifiers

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

/// 作品：AI 做的小程序、写的文件，点开先预览（主题、壁纸不算作品，在 设置 → 外观）
struct Works: View {
    @Environment(Home.self) private var home
    @State private var side = Side.home
    @State private var peek: Thing?
    @State private var file: URL?
    struct Shared: Identifiable { let id = UUID(); let url: URL }

    enum Side: String, CaseIterable { case home = "小程序", out = "文件" }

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
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 14)], spacing: 16) {
                    ForEach(home.apps) { t in
                        Button { peek = t } label: { Tile(thing: t) }.buttonStyle(.plain)
                            .contextMenu { Button("删除", systemImage: "trash", role: .destructive) { withAnimation { home.bin(t) } } }
                    }
                }
                .listRowInsets(.init(top: 12, leading: 12, bottom: 14, trailing: 12)).listRowBackground(Color.clear)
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
                            Button("删除", role: .destructive) { try? FileManager.default.removeItem(at: u); home.filesVersion += 1 }
                            ShareLink(item: u) { Label("分享", systemImage: "square.and.arrow.up") }.tint(.blue)
                        }
                }
            }
        }
    }

    @ViewBuilder private var empty: some View {
        if side == .home, home.apps.isEmpty {
            ContentUnavailableView("没有小程序", systemImage: "square.grid.2x2", description: Text("让 AI 做一个，比如「做个记账的」「做个喝水打卡」。"))
        } else if side == .out, home.files().isEmpty {
            ContentUnavailableView("没有文件", systemImage: "doc", description: Text("跟 AI 说「帮我把这个写成一份文件」，比如计划、表格、网页，做好就在这里，能预览、分享。"))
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

/// 系统的分享面板
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}

/// 样子打成一个文件发给别人：颜色排版这些 + 用到的照片、贴纸图（字体不打包，对方没有就用平常的）
extension Home {
    private struct LookPack: Codable { var newhome = 1; var look: Look; var files: [String: Data] }

    func packLook(_ l: Look) -> URL? {
        var files: [String: Data] = [:]
        var names = [l.photo].compactMap { $0 }
        names += (l.stickers ?? []).compactMap { $0.mark.hasPrefix("pic:") ? String($0.mark.dropFirst(4)) : nil }
        for n in names { if let d = picture(n) { files[n] = d } }
        var out = l
        out.scene = nil      // 会动的背景是小程序，另外分享
        guard let d = try? JSONEncoder().encode(LookPack(look: out, files: files)) else { return nil }
        let name = (l.name?.isEmpty == false ? l.name! : "我的样子").filter { !"/\\:".contains($0) }
        let u = URL.temporaryDirectory.appending(path: name + ".newhome.json")
        return (try? d.write(to: u, options: .atomic)) == nil ? nil : u
    }

    /// 导进来就换上（不喜欢点「改回去」就回到原来的）。回一句给人看的话
    func unpackLook(_ url: URL) -> String {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        guard let d = try? Data(contentsOf: url), d.count < 30_000_000, let p = try? JSONDecoder().decode(LookPack.self, from: d), p.newhome == 1 else { return "这个文件不是新家的样子" }
        var l = p.look
        var renamed: [String: String] = [:]
        for (n, data) in p.files.prefix(20) {
            guard UIImage(data: data) != nil else { continue }      // 只收真的图；原样存（贴纸是带透明的，不能转成 JPEG）
            let new = UUID().uuidString + ".jpg"
            try? FileManager.default.createDirectory(at: pictureDir, withIntermediateDirectories: true)
            guard (try? data.write(to: pictureDir.appending(path: new), options: .atomic)) != nil else { continue }
            renamed[n] = new
        }
        if let ph = l.photo { l.photo = renamed[ph] }
        l.stickers = l.stickers?.compactMap { s in
            guard s.mark.hasPrefix("pic:") else { return s }
            guard let n = renamed[String(s.mark.dropFirst(4))] else { return nil }
            var t = s; t.mark = "pic:" + n; return t
        }
        if let f = l.font, f.hasPrefix("custom:"), l.custom == nil { l.font = nil }      // 对方的字体这边没有：用平常的
        wear(l)
        return "换上了「\(l.name ?? "导入的样子")」。不喜欢的话，跟 AI 说「改回去」就回到原来的。"
    }
}

/// 设置 → 外观：自定义外观、主题、动态壁纸
struct AppearancePage: View {
    @Environment(Home.self) private var home
    @State private var peek: Thing?
    @State private var sharing: Works.Shared?
    @State private var taking = false
    @State private var note: String?

    private var scenes: [Thing] {
        var seen = Set<Int>()
        return home.things.reversed().filter { seen.insert($0.root).inserted }.filter(\.scene)
    }

    /// 存过的主题：起了名字的，每个名字留最近一次
    private var looks: [Look] {
        var seen = Set<String>()
        return home.looks.reversed().filter { l in l.name.map { !$0.isEmpty && seen.insert($0).inserted } ?? false }
    }

    var body: some View {
        List {
            Section {
                Button("自定义外观") {
                    home.switching = false
                    home.goChat += 1
                    Task { try? await Task.sleep(for: .milliseconds(450)); home.startTweak() }
                }
                if home.look != Look() { Button("恢复默认外观") { home.wear(Look()) } }
            } footer: { Text("在聊天页点选要修改的区域，也可以直接让 AI 修改。") }
            Section {
                ForEach(looks, id: \.name) { l in
                    Button { home.wear(l) } label: {
                        HStack {
                            Circle().fill(LinearGradient(colors: Paint(l, dark: false).ground.map(\.color), startPoint: .top, endPoint: .bottom)).frame(width: 30, height: 30)
                                .overlay { Circle().strokeBorder(Color(.separator), lineWidth: 0.5) }
                            Text(l.name ?? "")
                            Spacer()
                            if home.look == l { Text("使用中").foregroundStyle(.secondary) } else { Text("应用").foregroundStyle(.tint) }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { Button("分享", systemImage: "square.and.arrow.up") { sharing = home.packLook(l).map(Works.Shared.init) } }
                }
                Button("分享当前主题", systemImage: "square.and.arrow.up") { sharing = home.packLook(home.look).map(Works.Shared.init) }
                Button("导入主题", systemImage: "square.and.arrow.down") { taking = true }
            } header: { Text("主题") } footer: { if let note { Text(note) } }
            if !scenes.isEmpty {
                Section("动态壁纸") {
                    ForEach(scenes) { t in
                        Button { peek = t } label: {
                            HStack(spacing: 12) {
                                Still(thing: t).frame(width: 44, height: 64).clipShape(.rect(cornerRadius: 10))
                                Text(t.name)
                                Spacer()
                                if home.thing(home.look.scene)?.root == t.root { Text("使用中").foregroundStyle(.secondary) }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .contextMenu { Button("删除", systemImage: "trash", role: .destructive) { withAnimation { home.bin(t) } } }
                    }
                }
            }
        }
        .modifier(Floor())
        .navigationTitle("外观").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $peek) { ThingPreview(thing: $0).modifier(Follow()) }
        .sheet(item: $sharing) { ShareSheet(items: [$0.url]).presentationDetents([.medium, .large]) }
        .fileImporter(isPresented: $taking, allowedContentTypes: [.json, .data]) { r in
            if case .success(let u) = r { note = home.unpackLook(u) }
        }
    }
}
