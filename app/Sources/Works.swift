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

/// 作品：AI 干活的成果。首页上面一张今日推荐，下面「我的应用」一排、「资料库」（文档、媒体、项目）各进一页
/// （主题、壁纸不算作品，在 设置 → 外观）
struct Works: View {
    @Environment(Home.self) private var home
    var only: Side? = nil      // 有就是资料库里点进来的那一类
    var tabbed = false         // 标签版：底下的标签已经写着「作品」，顶上不放标题栏
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.paint) private var paint
    @State private var side = Side.home
    @State private var peek: Thing?
    @State private var file: URL?
    struct Shared: Identifiable { let id = UUID(); let url: URL }

    enum Side: String, CaseIterable, Hashable { case home = "应用", out = "文档", media = "媒体", project = "项目" }
    @State private var editing: URL?
    @State private var showing: String?
    @State private var binning: Thing?      // 要删的应用：先问一声
    @State private var opened: Side?        // 资料库里点开的那一类
    @State private var tossing: URL?        // 要删的文档

    var body: some View {
        let _ = home.filesVersion
        page
            .sheet(item: $peek) { ThingPreview(thing: $0).modifier(Follow()) }
            .quickLookPreview($file, in: home.files())
            .sheet(item: Binding { editing.map(Doc.init) } set: { editing = $0?.url }) { DocEditor(url: $0.url).modifier(Follow()) }
            .fullScreenCover(item: Binding { showing.map(Pic.init) } set: { showing = $0?.name }) { p in picture(p.name).zoomTarget("pic." + p.name) }
    }

    /// 看一张图：黑底铺满，右上角关
    private func picture(_ name: String) -> some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let d = home.picture(name), let img = UIImage(data: d) { Image(uiImage: img).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity) }
            Button(role: .close) { showing = nil }.padding()
        }
    }

    /// 列表本身和它的标题、工具栏、删除确认（拆开写：一串太长编译器算不过来）
    private var page: some View {
        lists
            .askDelete($binning, title: { "删除「\($0.name)」？" }, message: { _ in DeleteNote.app }) { home.bin($0) }
            .askDelete($tossing, title: { "删除「\($0.deletingPathExtension().lastPathComponent)」？" }, message: { _ in DeleteNote.file }) { u in
                try? FileManager.default.removeItem(at: u); home.filesVersion += 1
            }
            .navigationTitle(only?.rawValue ?? "作品").navigationBarTitleDisplayMode(.inline)
            .toolbar(tabbed && only == nil && home.decorating != "works" && !home.editing("works") ? .hidden : .automatic, for: .navigationBar)      // 装饰这一页时顶栏要在：「完成」在上面
            .navigationDestination(item: $opened) { Works(only: $0) }
            .toolbar { if only == .home, !home.apps.isEmpty { ToolbarItem(placement: .topBarTrailing) { viewMenu } } }
    }

    private var viewMenu: some View {
        Menu {
            Picker("显示方式", selection: Binding { paint.worksView } set: { v in home.restyle { $0.works_view = v == "grid" ? nil : v } }) {
                Label("小格子", systemImage: "square.grid.3x3").tag("grid")
                Label("大卡片", systemImage: "square.grid.2x2").tag("large")
                Label("列表", systemImage: "list.bullet").tag("list")
            }
        } label: { Image(systemName: paint.worksView == "list" ? "list.bullet" : "square.grid.2x2") }
        .accessibilityLabel("显示方式")
    }

    private var lists: some View {
        List {
          Group {
            if let only {
                switch only {
                case .home: homeSide
                case .out: outSide
                case .media: mediaSide
                case .project: Projects()
                }
            } else { overview }
          }
          .themedRow()      // 行底跟着「表面」走
        }
        .modifier(Floor(page: "works", top: only == nil))
        .modifier(DecorIf(page: only == nil ? "works" : nil))
        .modifier(TweakHost(page: only == nil ? "works" : nil))
        .overlay { empty }
    }

    /// 长按一个应用：打开、作品详情（版本、分享）、删除
    @ViewBuilder private func appMenu(_ t: Thing) -> some View {
        Button("打开", systemImage: "play") { home.playing = t }
        Button("作品详情", systemImage: "info.circle") { peek = t }
        Button("删除", systemImage: "trash", role: .destructive) { binning = t }
    }

    @ViewBuilder private var homeSide: some View {
        if !home.apps.isEmpty {
            if paint.worksView == "list" {
                Section {
                    ForEach(home.apps) { t in
                        HStack(spacing: 4) {
                            Button { home.playing = t } label: {      // 点一下就打开，跟首页、聊天里一样
                                HStack(spacing: 12) {
                                    Tile(thing: t, label: false).frame(width: 44)
                                    Text(t.name).foregroundStyle(.primary)
                                    Spacer(minLength: 0)
                                }
                                .contentShape(.rect)      // 名字和右边之间的空白也点得到
                            }
                            .buttonStyle(.borderless)
                            Button { peek = t } label: { Image(systemName: "info.circle").frame(width: 44, height: 44).contentShape(.rect) }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("「\(t.name)」的作品详情")
                        }
                        .contextMenu { appMenu(t) }
                        .swipeActions { Button("删除", systemImage: "trash", role: .destructive) { binning = t } }
                    }
                }
            } else {
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: paint.worksView == "large" ? 150 : 96), spacing: 14)], spacing: 16) {
                        ForEach(home.apps) { t in
                            Button { home.zoomFrom = "tile.\(t.root)"; home.playing = t } label: { Tile(thing: t).zoomSource("tile.\(t.root)") }.buttonStyle(Press())      // 点一下就打开
                                .contextMenu { appMenu(t) }
                        }
                    }
                    .listRowInsets(.init(top: 12, leading: 12, bottom: 14, trailing: 12)).listRowBackground(Color.clear)
                }
            }
        }
    }

    /// 还没装的现成应用：每天换一个放在最上面
    private var notInstalled: [Preset] { Preset.all.filter { p in !home.apps.contains { $0.name == p.name } } }
    private var featured: Preset? {
        let all = notInstalled
        guard !all.isEmpty else { return nil }
        let day = Calendar.current.ordinality(of: .day, in: .era, for: .now) ?? 0
        return all[day % all.count]
    }

    /// 作品首页：我的应用、资料库（不放推荐：要什么跟 AI 说，它做）
    @ViewBuilder private var overview: some View {
        Section {
            // 四列图标：最近的十一个，最后一格是「新建」；再多的在「全部应用」里
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 18) {
                ForEach(home.apps.prefix(11)) { t in
                    Button { home.zoomFrom = "row.\(t.root)"; home.playing = t } label: {
                        VStack(spacing: 6) {
                            AppGlyph(thing: t, side: 60).zoomSource("row.\(t.root)")
                            Text(t.name).font(.caption).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity).contentShape(.rect)
                    }
                    .buttonStyle(Press())
                    .accessibilityLabel(t.name)
                    .contextMenu { appMenu(t) }
                }
                Button {
                    home.prefill = "帮我做一个应用："
                    home.prefillTurn += 1
                    home.goChat += 1
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "plus").font(.title2.weight(.medium)).foregroundStyle(.secondary)
                            .frame(width: 60, height: 60)
                            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }
                        Text("新建").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("让 AI 新建应用")
            }
            .padding(.vertical, 6)
            .frame(maxWidth: 560).frame(maxWidth: .infinity)      // iPad：不摊满一整行
            .listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(.init(top: 4, leading: 16, bottom: 4, trailing: 16))
            if !home.apps.isEmpty {      // 全部应用：能换显示方式（小格子、大卡片、列表）
                NavigationLink { Works(only: .home) } label: { HStack { Text("全部应用"); Spacer(); Text("\(home.apps.count)").foregroundStyle(.secondary) } }
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("library.应用")
            }
        } header: { Text("应用") } footer: { if home.apps.isEmpty { Text("让 AI 做一个，比如「做个喝水打卡」，做好的应用放在这里。") } }
        Section {
            // 有 AI 做的图：左边一张大卡是媒体（最近四张的缩略图），右边上下两张小卡是文档、项目。
            // 还没有：媒体那张不摆（空着一大块没用），文档、项目并排
            if home.media().isEmpty {
                HStack(spacing: 10) {
                    library(.out, "doc.text", home.files().count)
                    library(.project, "desktopcomputer", nil)
                }
                .frame(height: 95)
                .frame(maxWidth: 560).frame(maxWidth: .infinity)
            } else {
                HStack(spacing: 10) {
                    mediaCard
                    VStack(spacing: 10) {
                        library(.out, "doc.text", home.files().count)
                        library(.project, "desktopcomputer", nil)
                    }
                }
                .frame(height: 200)
                .frame(maxWidth: 560).frame(maxWidth: .infinity)
            }
            .listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(.init(top: 4, leading: 20, bottom: 12, trailing: 20))
        } header: { Text("资料库") }
    }

    /// 资料库里的媒体：一张大卡，上面是最近四张的缩略图
    private var mediaCard: some View {
        let all = home.media()
        return Button { opened = .media } label: {
            VStack(alignment: .leading, spacing: 10) {
                Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                    GridRow { thumb(all, 0); thumb(all, 1) }
                    GridRow { thumb(all, 2); thumb(all, 3) }
                }
                HStack {
                    Text(Side.media.rawValue).font(.subheadline.weight(.medium))
                    Spacer()
                    Text("\(all.count)").font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .surface(18)
            .contentShape(.rect(cornerRadius: 18))
        }
        .buttonStyle(Press())
        .modifier(Tappable(bit: .surface, page: "works", corner: 18))
        .accessibilityLabel("媒体，\(all.count) 项")
        .accessibilityIdentifier("library." + Side.media.rawValue)
    }

    private func thumb(_ all: [String], _ i: Int) -> some View {
        Color.primary.opacity(0.06)
            .overlay { if i < all.count, let d = home.picture(all[i]), let img = UIImage(data: d) { Image(uiImage: img).resizable().scaledToFill() } }
            .clipShape(.rect(cornerRadius: 8, style: .continuous))
    }

    /// 资料库的一张小卡：图标、名字、有几个；点进去是那一类
    private func library(_ s: Side, _ icon: String, _ count: Int?) -> some View {
        Button { opened = s } label: {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: icon).font(.title3).foregroundStyle(.primary)
                Spacer(minLength: 8)
                HStack {
                    Text(s.rawValue).font(.subheadline.weight(.medium))
                    Spacer()
                    if let count {
                        Text("\(count)").font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                            .contentTransition(still ? .identity : .numericText(value: Double(count))).animation(still ? nil : Motion.layout, value: count)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .surface(18)
            .contentShape(.rect(cornerRadius: 18))
        }
        .buttonStyle(Press())
        .modifier(Tappable(bit: .surface, page: "works", corner: 18))
        .accessibilityLabel(count.map { "\(s.rawValue)，\($0) 项" } ?? s.rawValue)
        .accessibilityIdentifier("library." + s.rawValue)
    }

    @ViewBuilder private var mediaSide: some View {
        let all = home.media()
        if !all.isEmpty {
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 4)], spacing: 4) {
                    ForEach(all, id: \.self) { n in
                        if let d = home.picture(n), let img = UIImage(data: d) {
                            Image(uiImage: img).resizable().scaledToFill().frame(minWidth: 0, maxWidth: .infinity).frame(height: 110).clipped()
                                .contentShape(.rect).onTapGesture { showing = n }
                                .zoomSource("pic." + n)
                                .accessibilityLabel("图片").accessibilityAddTraits(.isButton)
                        }
                    }
                }
                .listRowInsets(.init()).listRowBackground(Color.clear)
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
                            Button("删除", role: .destructive) { tossing = u }
                            Button("编辑") { editing = u }.tint(.orange)
                            ShareLink(item: u) { Label("分享", systemImage: "square.and.arrow.up") }.tint(.blue)
                        }
                }
            }
        }
    }

    @ViewBuilder private var empty: some View {
        let side = only ?? .home
        if only == .home, home.apps.isEmpty {
            ContentUnavailableView("没有应用", systemImage: "square.grid.2x2", description: Text("让 AI 做一个，比如「做个记账的」「做个喝水打卡」。"))
        } else if side == .out, home.files().isEmpty {
            ContentUnavailableView("没有文档", systemImage: "doc", description: Text("让 AI 把内容写成文档，比如计划、表格、网页，可以预览、编辑、分享。"))
        } else if side == .media, home.media().isEmpty {
            ContentUnavailableView("没有媒体", systemImage: "photo.on.rectangle", description: Text("聊天里的图片会放在这里。"))
        }
    }
}

/// 小程序的方块：图标 + 名字（「大卡片」显示截图）
private struct Tile: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    let thing: Thing
    var label = true

    var body: some View {
        VStack(spacing: 6) {
            if paint.worksView == "large" {
                LinearGradient(colors: paint.ground.map(\.color), startPoint: .top, endPoint: .bottom)
                    .overlay { Still(thing: thing) }
                    .aspectRatio(0.7, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 18))
                    .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Color(.separator), lineWidth: 0.5) }
            } else {
                AppGlyph(thing: thing, side: label ? 64 : 44)
            }
            if label { Text(thing.name).font(.footnote).lineLimit(1) }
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
    @State private var coding = false
    @State private var iconing = false
    @State private var rolling: Thing?      // 要退回的那一版：先问
    @State private var rollNote: String?
    @State private var rollingBusy = false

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
                if !thing.scene {
                    Button { iconing = true } label: {
                        HStack(spacing: 10) {
                            AppGlyph(thing: home.apps.first { $0.root == thing.root } ?? thing, side: 36)
                            Text("更换图标")
                        }
                    }
                    .buttonStyle(.bordered).buttonBorderShape(.capsule)
                }
                if thing.scene {
                    let on = home.thing(home.look.scene)?.root == thing.root
                    Button(on ? "停用动态壁纸" : "设为动态壁纸") {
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
                if !thing.scene, let p = page { ToolbarItem(placement: .primaryAction) { ShareLink(item: p) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("分享") } }
                ToolbarItem(placement: .primaryAction) { Button("代码", systemImage: "chevron.left.forwardslash.chevron.right") { coding = true } }
                // 每改一次都留着一版：改坏了退回去
                let older = home.things.filter { $0.root == thing.root && $0.id != thing.id }.sorted { $0.date > $1.date }
                if !older.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Section("历史版本") {
                                ForEach(older.prefix(20)) { v in
                                    Button(v.date.formatted(.dateTime.locale(Locale(identifier: "zh_CN")).month().day().hour().minute())) { rolling = v }
                                }
                            }
                        } label: { Image(systemName: "clock.arrow.circlepath") }
                        .accessibilityLabel("历史版本")
                    }
                }
            }
        }
        .sheet(isPresented: $coding) { CodeEditor(thing: thing).modifier(Follow()) }
        .alert("恢复此版本？", isPresented: Binding { rolling != nil } set: { if !$0 { rolling = nil } }, presenting: rolling) { v in
            Button("恢复此版本") {
                rolling = nil
                guard !rollingBusy else { return }
                rollingBusy = true
                Task {
                    let r = await home.restore(v, as: thing)
                    rollingBusy = false
                    if r.hasPrefix("做好了") { dismiss() } else { rollNote = r }
                }
            }
            Button("取消", role: .cancel) { rolling = nil }
        } message: { v in Text("当前的代码和配套文件会换成 " + v.date.formatted(.dateTime.locale(Locale(identifier: "zh_CN")).month().day().hour().minute()) + " 的版本。当前版本会留在历史版本里。应用里存的数据不受影响。") }
        .alert("没有恢复", isPresented: Binding { rollNote != nil } set: { if !$0 { rollNote = nil } }) { Button("好", role: .cancel) {} } message: { Text(rollNote ?? "") }
        .sheet(isPresented: $iconing) { IconEdit(thing: home.apps.first { $0.root == thing.root } ?? thing).modifier(Follow()) }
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
            .card()
            .quickLookPreview($open)
        }
    }
}

/// 系统的分享面板
/// 系统分享面板：从最上面那一页弹出（iPad 上是屏幕中间的小窗，iPhone 上从底下升起）
enum Share {
    static func present(_ url: URL) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first,
              var top = scene.keyWindow?.rootViewController else { return }
        while let p = top.presentedViewController, !p.isBeingDismissed { top = p }
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let pop = vc.popoverPresentationController {
            pop.sourceView = top.view
            pop.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
            pop.permittedArrowDirections = []
        }
        top.present(vc, animated: true)
    }
}

extension View {
    /// 有了要分享的文件就弹系统分享面板
    func share(_ item: Binding<Works.Shared?>) -> some View {
        onChange(of: item.wrappedValue?.id) {
            guard let u = item.wrappedValue?.url else { return }
            item.wrappedValue = nil
            Task { try? await Task.sleep(for: .milliseconds(250)); Share.present(u) }      // 等菜单收起来
        }
    }
}

/// 样子打成一个文件发给别人：颜色排版这些 + 用到的照片、贴纸图（字体不打包，对方没有就用平常的）
extension Home {
    private struct LookPack: Codable { var newhome = 1; var look: Look; var files: [String: Data] }

    func packLook(_ l: Look) -> URL? {
        var files: [String: Data] = [:]
        var names = [l.photo].compactMap { $0 }
        names += (l.stickers ?? []).compactMap { $0.mark.hasPrefix("pic:") ? String($0.mark.dropFirst(4)) : nil }
        for p in (l.decor ?? [:]).values {
            if let ph = p.photo { names.append(ph) }
            names += (p.stickers ?? []).compactMap { $0.mark.hasPrefix("pic:") ? String($0.mark.dropFirst(4)) : nil }
        }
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
        guard let d = try? Data(contentsOf: url), d.count < 30_000_000, let p = try? JSONDecoder().decode(LookPack.self, from: d), p.newhome == 1 else { return "这个文件不是 Uwo 的样子" }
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
        if let all = l.decor {
            var out: [String: PageLook] = [:]
            for (k, var p) in all {
                if let ph = p.photo { p.photo = renamed[ph] }
                p.stickers = p.stickers?.compactMap { s in
                    guard s.mark.hasPrefix("pic:") else { return s }
                    guard let n = renamed[String(s.mark.dropFirst(4))] else { return nil }
                    var t = s; t.mark = "pic:" + n; return t
                }
                if !p.empty { out[k] = p }
            }
            l.decor = out.isEmpty ? nil : out
        }
        if let f = l.font, f.hasPrefix("custom:"), l.custom == nil { l.font = nil }      // 对方的字体这边没有：用平常的
        wear(l)
        return "换上了「\(l.name ?? "导入的样子")」。不喜欢的话，跟 AI 说「改回去」就回到原来的。"
    }
}

/// 设置 → 外观：编辑外观（只这一个入口）、主题、动态壁纸、导航方式
struct AppearancePage: View {
    @State private var cardsOpen = false
    @State private var making = false         // 正在配一个新主题
    @State private var resetting = false      // 恢复默认外观：先问一声
    @Environment(Home.self) private var home
    @AppStorage("layout.tabs") private var tabs = true
    @AppStorage("appearance.mode") private var mode = "system"
    @Environment(\.colorScheme) private var scheme
    @State private var peek: Thing?
    @State private var sharing: Works.Shared?
    @State private var taking = false
    @State private var note: String?
    @State private var binning: Thing?      // 要删的动态背景：先问一声
    @State private var undo: (look: Look, words: String, id: UUID)?      // 刚换的主题：几秒内能撤销

    private var scenes: [Thing] {
        var seen = Set<Int>()
        return home.things.reversed().filter { seen.insert($0.root).inserted }.filter(\.scene)
    }

    /// 存过的主题：起了名字的，每个名字留最近一次
    private var looks: [Look] {
        var seen = Set<String>()
        return home.looks.reversed().filter { l in l.name.map { !$0.isEmpty && seen.insert($0).inserted } ?? false }
    }

    /// 能到页面上动手改的几页
    static let pages: [(key: String, name: String, icon: String)] = [("chat", "聊天", "bubble.left"), ("home", "首页", "house"), ("past", "对话列表", "bubble.left.and.bubble.right"), ("works", "作品", "square.grid.2x2")]

    /// 主题那一排里「默认」那张卡画的样子
    private var plain: Look { var l = home.look.reset(); l.name = "默认"; return l }

    /// 一张主题卡：真的气泡、底色缩小了画出来，点一下换上
    private func themeCard(_ l: Look, on: Bool, pick: @escaping () -> Void) -> some View {
        Button(action: pick) { Sample(look: l, paint: Paint(l, dark: scheme == .dark), on: on).frame(width: 118) }
            .buttonStyle(.plain)
    }

    /// 换上一个主题，底下留几秒「撤销」
    private func apply(_ l: Look, _ words: String, keep: Bool = true) {
        let before = home.look
        guard before != l else { return }
        home.wear(l, keep: keep)
        undo = (before, words, UUID())
        drop()
    }

    private func drop() {
        let w = undo?.id
        Task { try? await Task.sleep(for: .seconds(6)); if undo?.id == w { undo = nil } }
    }

    var body: some View {
        List {
          Group {
            Section {
                Picker("外观模式", selection: $mode) {
                    Text("跟随系统").tag("system")
                    Text("浅色").tag("light")
                    Text("深色").tag("dark")
                }
                .pickerStyle(.segmented)
                .disabled(home.look.background != nil || home.look.photo != nil)
            }
            Section("主题") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        themeCard(plain, on: home.look == home.look.reset()) { apply(home.look.reset(), "已应用「默认」", keep: false) }
                        ForEach(looks, id: \.name) { l in
                            themeCard(l, on: home.look.name == l.name) { apply(l, "已应用「\(l.name ?? "")」") }
                                .contextMenu { Button("分享", systemImage: "square.and.arrow.up") { sharing = home.packLook(l).map(Works.Shared.init) } }
                        }
                        Button { making = true } label: {
                            VStack(spacing: 9) {
                                Image(systemName: "plus").font(.title2).foregroundStyle(.secondary)
                                    .frame(width: 118, height: 168)
                                    .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4])) }
                                Text("新主题").font(.subheadline)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("新主题")
                    }
                    .padding(.horizontal, 20).padding(.vertical, 6)
                }
                .listRowInsets(.init()).listRowBackground(Color.clear)
                .sheet(isPresented: $making) { NewTheme { l in apply(l, "已应用「\(l.name ?? "")」") }.modifier(Follow()) }
            }
            Section("自定义") {      // 收起设置，去那一页，点到哪里改哪里
                ForEach(AppearancePage.pages, id: \.key) { p in
                    Button { home.tweakPage(p.key) } label: {
                        HStack {
                            Label(p.name, systemImage: p.icon).foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("自定义." + p.key)
                }
            }
            Section {
                Button("导入主题", systemImage: "square.and.arrow.down") { taking = true }
                Button("分享当前主题", systemImage: "square.and.arrow.up") { sharing = home.packLook(home.look).map(Works.Shared.init) }
            } footer: { if let note { Text(note) } }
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
                        .contextMenu { Button("删除", systemImage: "trash", role: .destructive) { binning = t } }
                    }
                }
            }
            Section {
                Button { cardsOpen = true } label: {      // 跟以前从首页进一样，从下面升上来
                    HStack { Label("桌面小组件", systemImage: "square.grid.2x2").foregroundStyle(.primary); Spacer(); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .sheet(isPresented: $cardsOpen) { NavigationStack { CardsPage() }.modifier(Follow()) }
                Picker("导航方式", selection: $tabs) {
                    Text("首页导航").tag(false)
                    Text("标签栏").tag(true)
                }
            }
            if home.look != home.look.reset() {      // 真有东西可恢复才出现；恢复完它就没了
                Section {
                    Button("恢复默认外观", systemImage: "arrow.counterclockwise", role: .destructive) { resetting = true }
                        .confirmationDialog("恢复默认外观？", isPresented: $resetting, titleVisibility: .visible) {
                            Button("全部恢复默认", role: .destructive) { apply(home.look.reset(), "已恢复默认外观", keep: false) }
                        } message: { Text("颜色、字体、气泡、每一页的背景和贴纸都会回到默认。恢复后几秒内可以撤销。") }
                }
            }
          }
          .themedRow()      // 行底跟着「表面」走
        }
        .modifier(Floor())
        .navigationTitle("外观").navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .bottom) {
            if let u = undo {
                HStack(spacing: 16) {
                    Text(u.words).font(.subheadline).lineLimit(1)
                    Button("撤销") { home.wear(u.look); undo = nil }.font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, 18).frame(minHeight: 44)
                .glassEffect(.regular, in: .capsule)
                .padding(.bottom, 12)
                .transition(.opacity)
            }
        }
        .animation(Motion.pick(Motion.fade), value: undo?.id)
        .askDelete($binning, title: { "删除「\($0.name)」？" }, message: { _ in DeleteNote.app }) { home.bin($0) }
        .sheet(item: $peek) { ThingPreview(thing: $0).modifier(Follow()) }
        .share($sharing)
        .fileImporter(isPresented: $taking, allowedContentTypes: [.json, .data]) { r in
            if case .success(let u) = r {
                let before = home.look
                note = home.unpackLook(u)
                if home.look != before { undo = (before, "已导入主题", UUID()); note = nil; drop() }
            }
        }
    }
}

private struct Doc: Identifiable { var id: URL { url }; let url: URL }
private struct Pic: Identifiable { var id: String { name }; let name: String }

extension Home {
    /// 作品里的媒体：AI 做出来的图，新的在前。对方自己发给 AI 的照片不是作品，不放这儿（截屏、主题用的图也不算）
    func media() -> [String] {
        var out: [String] = [], seen = Set<String>()
        for e in entries {
            let lines = e.id == id ? bubbles.filter { !$0.mine }.map { $0.pictures } : (shelf.page(e.id)?.lines.filter { !$0.mine }.map { $0.pictures ?? [] } ?? [])
            for n in lines.joined().reversed() where seen.insert(n).inserted { out.append(n) }
            if out.count > 300 { break }
        }
        return out
    }
}

/// 改文档：直接编辑文字，保存
private struct DocEditor: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    let url: URL
    @State private var text = ""
    @State private var failed = false

    var body: some View {
        NavigationStack {
            TextEditor(text: $text).font(.body.monospaced()).padding(.horizontal, 12)
                .navigationTitle(url.lastPathComponent).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            if (try? Data(text.utf8).write(to: url, options: .atomic)) != nil { home.filesVersion += 1; dismiss() } else { failed = true }
                        }
                    }
                }
                .alert("保存失败", isPresented: $failed) { Button("确定", role: .cancel) {} }
        }
        .onAppear { text = (try? String(contentsOf: url, encoding: .utf8)) ?? "" }
    }
}

/// 改应用的代码：保存时先试跑一遍，跑不起来就告诉哪里错，不替换
struct CodeEditor: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    let thing: Thing
    @State private var code = ""
    @State private var trouble: String?
    @State private var saving = false

    var body: some View {
        NavigationStack {
            TextEditor(text: $code).font(.footnote.monospaced()).autocorrectionDisabled().textInputAutocapitalization(.never).padding(.horizontal, 8)
                .navigationTitle(thing.name).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        if saving { ProgressView() } else {
                            Button("保存") {
                                saving = true
                                Task {
                                    let r = await home.make(["name": thing.name, "kind": thing.scene ? "background" : "page", "html": code])
                                    saving = false
                                    if r.hasPrefix("做好了") { dismiss() } else { trouble = r }
                                }
                            }
                        }
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    if let trouble { Text(trouble).font(.footnote).foregroundStyle(.red).padding().frame(maxWidth: .infinity, alignment: .leading).background(.bar) }
                }
        }
        .onAppear { code = (try? String(contentsOf: home.box.page(thing.id), encoding: .utf8)) ?? "" }
    }
}
