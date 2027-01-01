import SwiftUI
import UniformTypeIdentifiers
import CryptoKit
import ImageIO

/// 带出去用的文件：AI 写的文档、表格、网页、代码……放在 chats/files/，跟着备份走，能预览、分享
extension Home {
    var fileDir: URL { shelf.home.appending(path: "files") }

    /// 作品页列的：最新的在前
    func files() -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: fileDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        func when(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        return all.filter { !$0.lastPathComponent.hasPrefix(".") }.sorted { when($0) > when($1) }
    }

    nonisolated static let fileKinds: Set<String> = ["md", "txt", "csv", "tsv", "json", "html", "htm", "svg", "xml", "ics", "vcf", "yaml", "yml", "py", "js", "ts", "swift", "css", "sql", "sh", "tex", "srt"]

    /// 存成什么样的字节。表格和 txt 开头带个记号：不然电脑上的 Excel 会把中文当成别的编码，全是乱码；日历、名片的规矩是回车加换行
    nonisolated static func pack(_ text: String, _ ext: String) -> Data {
        switch ext.lowercased() {
        case "csv", "tsv", "txt", "html", "htm": Data("\u{FEFF}".utf8) + Data((text.unicodeScalars.first?.value == 0xFEFF ? String(String.UnicodeScalarView(text.unicodeScalars.dropFirst())) : text).utf8)      // 自己已经带着的不再加一个
        case "ics", "vcf": Data(text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n").utf8)
        default: Data(text.utf8)
        }
    }
    /// 读出来给人改、给 AI 看：记号拿掉，换行统一
    nonisolated static func unpack(_ d: Data) -> String {
        let s = String(decoding: d, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
        return s.unicodeScalars.first?.value == 0xFEFF ? String(String.UnicodeScalarView(s.unicodeScalars.dropFirst())) : s
    }

    /// AI 改之前的那一份，留着能换回来（点开头的文件夹，列表里看不见）
    func past(_ u: URL) -> URL { fileDir.appending(path: ".past").appending(path: u.lastPathComponent) }

    /// 换成新的，原来那份留作上一份。先把要留的写好再换，最后才顶掉更早的上一份：哪一步没地方存了，两份都还是原样
    func trade(_ u: URL, to new: Data, keeping now: Data) -> Bool {
        let fm = FileManager.default, slot = past(u), next = slot.deletingLastPathComponent().appending(path: "." + UUID().uuidString)
        do {
            try fm.createDirectory(at: slot.deletingLastPathComponent(), withIntermediateDirectories: true)
            try now.write(to: next, options: .atomic)
            try new.write(to: u, options: .atomic)
        } catch { try? fm.removeItem(at: next); return false }
        if Darwin.rename(next.path(percentEncoded: false), slot.path(percentEncoded: false)) == 0 { return true }      // 一下子顶掉，中间不会两份都没有
        try? now.write(to: u, options: .atomic)
        try? fm.removeItem(at: next)
        return false
    }

    /// 文件名最多八十个字（手机存得下的长度也有限，一个表情抵好几个字），太长截前面那截，后缀留着
    nonisolated static func trim(_ name: String) -> String {
        guard name.count > 80 || name.utf8.count > 240 else { return name }
        let ext = (name as NSString).pathExtension
        var stem = String((name as NSString).deletingPathExtension.prefix(max(1, 79 - ext.count)))
        while stem.count > 1, stem.utf8.count + ext.utf8.count + 1 > 240 { stem.removeLast() }
        return ext.isEmpty ? stem : stem + "." + ext
    }

    /// AI 写一份文件，或者改它写过的。名字只留安全的字；没说要改的，同名的不盖掉，后面加 (2)
    func makeFile(_ d: [String: Any]) -> String {
        let raw = (d["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var content = d["content"] as? String ?? ""
        guard !raw.isEmpty else { return "没写文件名（要带后缀，比如 计划.md）" }
        let whole = String(raw.filter { !"/\\:*?\"<>|「」".contains($0) && !$0.isNewline })
        let clean = fileURL(whole) != nil ? whole : Home.trim(whole)      // 已经有的照原名找；新写的名字别太长（后缀留着）
        let ext = (clean as NSString).pathExtension.lowercased()
        guard Home.fileKinds.contains(ext) else { return "这种后缀现在做不了，能做：" + Home.fileKinds.sorted().joined(separator: "、") }
        let stem = (clean as NSString).deletingPathExtension
        guard !stem.isEmpty, !stem.hasPrefix(".") else { return "文件名不对" }
        let fm = FileManager.default, had = fileURL(clean), edits = d["edits"] as? [[String: Any]] ?? []
        if d["back"] as? Bool == true {      // 换回上一份：两份对调，还能再换回来
            guard let had, let old = try? Data(contentsOf: past(had)), let now = try? Data(contentsOf: had) else { return "「\(clean)」没有上一份可以换回" }
            guard trade(had, to: old, keeping: now) else { return "手机没地方存了，没换" }
            filesVersion += 1
            return "存好了「\(clean)」，换回了上一份"
        }
        if !edits.isEmpty {
            guard let had, let now = try? Data(contentsOf: had) else { return "没有叫「\(clean)」的文档。" + fileBrief }
            var text = Home.unpack(now)
            for e in edits {
                guard let a = (e["old"] as? String)?.replacingOccurrences(of: "\r\n", with: "\n"), !a.isEmpty, let b = e["new"] as? String else { return "每处都要写 old 和 new，都没改" }
                let n = text.components(separatedBy: a).count - 1
                guard n == 1 else { return "这段在文档里有 \(n) 处，要正好一处，都没改（对方可能自己改过，先用 read_made 看现在的内容）：\(a.prefix(80))" }
                text = text.replacingOccurrences(of: a, with: b)
            }
            content = text
        }
        guard !content.isEmpty else { return "没写内容" }
        guard content.utf8.count <= 2_000_000 else { return "太长了（超过 2MB），分成几份写" }
        let over = !edits.isEmpty || d["replace"] as? Bool == true && had != nil
        var name = clean, n = 2
        if !over { let gone = Set(Home.goneFiles); while gone.contains(name) || fm.fileExists(atPath: fileDir.appending(path: name).path(percentEncoded: false)) { name = "\(stem) (\(n)).\(ext)"; n += 1 } }
        if over {
            guard let had, let now = try? Data(contentsOf: had), trade(had, to: Home.pack(content, ext), keeping: now) else { return "手机没地方存了，没改" }
        } else {
            do {
                try fm.createDirectory(at: fileDir, withIntermediateDirectories: true)
                tagNew(name)
                try Home.pack(content, ext).write(to: fileDir.appending(path: name), options: .atomic)
            } catch { return "手机没地方存了" }
        }
        filesVersion += 1
        return "存好了「\(name)」，" + (over ? "原来那份换掉了，对方要换回去就写 back" : "对方在「作品」→「文档」里能预览、编辑、分享")
    }

    /// 有哪些文档，给 AI 看
    var fileBrief: String {
        let all = files().prefix(20).map(\.lastPathComponent)
        return all.isEmpty ? "现在没有文档" : "现有的文档：" + all.joined(separator: "、")
    }

    /// 看一份文档现在的内容。没写后缀、只有一份对得上的也认
    func readFile(_ name: String, from: Int, count: Int) -> String? {
        let all = files().filter { Home.fileKinds.contains($0.pathExtension.lowercased()) }
        let near = all.filter { $0.deletingPathExtension().lastPathComponent == name }
        guard let u = fileURL(name) ?? (near.count == 1 ? near[0] : nil), Home.fileKinds.contains(u.pathExtension.lowercased()), let d = try? Data(contentsOf: u) else { return nil }
        return "文档「\(u.lastPathComponent)」" + Hold.slice(Home.unpack(d), from: from, count: count)
    }

    /// 只认作品文件夹里直接放着的普通文件（聊天记录里的名字不可信）
    /// 删掉的文档叫什么：名字不再给别的用，不然以前那张卡片点开是后来的那份
    static var goneFiles: [String] {
        get { UserDefaults.standard.stringArray(forKey: "files.gone") ?? [] }
        set { UserDefaults.standard.set(Array(newValue.suffix(500)), forKey: "files.gone") }
    }

    func fileURL(_ name: String) -> URL? {
        guard !name.isEmpty, !name.contains("/"), !name.contains("\\"), name != ".", name != "..", !name.hasPrefix(".") else { return nil }
        let u = fileDir.appending(path: name)      // 名字里没有斜杠，出不了这个文件夹；链接不算普通文件
        return (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true ? u : nil
    }

    /// 结果里写的文件名
    nonisolated static func madeFile(_ result: String) -> String? {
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
    @Environment(\.horizontalSizeClass) private var wide
    private var roomy: Bool { wide == .regular }
    @Environment(\.paint) private var paint
    @State private var side = Side.home
    @State private var peek: Thing?
    @State private var file: URL?
    struct Shared: Identifiable { let id = UUID(); let url: URL }

    enum Side: String, CaseIterable, Hashable {
        case home = "应用", out = "文档", media = "媒体", project = "项目"
        var title: String { String(localized: String.LocalizationValue(rawValue)) }
    }
    @State private var selecting = false           // 文档：正在挑几份一起分享、删除
    @State private var picked = Set<URL>()
    @State private var tossingAll: [URL]?          // 问的时候就定下是哪几份
    @State private var showing: String?
    @State private var hiding: String?      // 正看着的这张点了移除：关上以后再拿掉
    @State private var binning: Thing?      // 要删的应用：先问一声
    @State private var opened: Side?        // 资料库里点开的那一类
    @State private var tossing: URL?        // 要删的文档

    var body: some View {
        let _ = home.filesVersion
        page
            .sheet(item: $peek, onDismiss: { home.playWaiting() }) { ThingPreview(thing: $0).modifier(Follow()) }
            .doc($file, own: true)
            .fullScreenCover(item: Binding { showing.map(Pic.init) } set: { showing = $0?.name }, onDismiss: { if let n = hiding { hiding = nil; home.hideMedia(n) } }) { p in      // 要移除的等缩回去了再拿掉，不然没地方缩
                PictureViewer(name: p.name) { hiding = p.name }.zoomTarget("pic." + p.name)
            }
    }

    /// 列表本身和它的标题、工具栏、删除确认（拆开写：一串太长编译器算不过来）
    private var page: some View {
        chosen
            .askDelete($binning, title: { String(localized: "删除「\($0.name)」？") }, message: { home.deleteNote($0) }) { home.bin($0) }
            .askDelete($tossing, title: { String(localized: "删除「\($0.deletingPathExtension().lastPathComponent)」？") }, message: { DeleteNote.doc($0) }) { toss([$0]) }
            .navigationTitle(only?.title ?? String(localized: "作品")).navigationBarTitleDisplayMode(.inline)
            .toolbar(tabbed && only == nil && !home.editing("works") ? .hidden : .automatic, for: .navigationBar)      // 点着改这一页时顶栏要在：「完成」在上面
            .task(id: home.filesVersion) { if only == nil || only == .media { await home.findMedia() } }
            .navigationDestination(item: $opened) { Works(only: $0).toolbarVisibility(.hidden, for: .tabBar) }
            .onChange(of: home.pageAsk) { if home.pageWanted == "works" { opened = nil } }      // 要来装饰作品页：资料库子页先收回来
            .toolbar { if only == .home, !home.apps.isEmpty { ToolbarItem(placement: .topBarTrailing) { viewMenu } } }
    }

    private func toss(_ all: [URL]) {
        var left: [URL] = []
        for u in all {
            if !home.tossDoc(u) { left.append(u) }
        }
        home.filesVersion += 1
        if !left.isEmpty { home.flash(String(localized: "\(left.count) 份文档未能删除，请重试")) }
        if selecting { if left.isEmpty { pick(false) } else { picked = Set(left) } }
    }

    /// 文档页能多选：右上角「选择」，挑好的一起分享、一起删
    private var chosen: some View {
        lists
            .environment(\.editMode, .constant(selecting ? .active : .inactive))
            .navigationBarBackButtonHidden(selecting)
            .toolbar { if only == .out, !home.files().isEmpty { picking } }
            .askDelete($tossingAll, title: { String(localized: "删除所选的 \($0.count) 份文档？") }, message: { DeleteNote.doc($0[0]) }) { toss($0) }
            .onChange(of: home.filesVersion) {      // 挑着的时候少了几份：只留还在的；一份都没了就退出来，不然没有「完成」可点
                guard selecting else { return }
                let now = home.files()
                if now.isEmpty { pick(false) } else { picked.formIntersection(now) }
            }
    }

    private func pick(_ on: Bool) { withAnimation(Motion.pick(Motion.layout)) { (selecting, picked) = (on, []) } }

    @ToolbarContentBuilder private var picking: some ToolbarContent {
        let all = home.files()
        if selecting {
            ToolbarItem(placement: .topBarLeading) { Button(picked.count == all.count ? "取消全选" : "全选") { picked = picked.count == all.count ? [] : Set(all) } }
            ToolbarItem(placement: .bottomBar) { Button("分享", systemImage: "square.and.arrow.up") { Share.present(all.filter(picked.contains)) }.disabled(picked.isEmpty) }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) { Text(picked.isEmpty ? "选择文档" : "已选择 \(picked.count) 项").font(.ui(.subheadline)).foregroundStyle(.secondary).fixedSize() }.sharedBackgroundVisibility(.hidden)
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) { Button("删除", systemImage: "trash") { tossingAll = all.filter(picked.contains) }.disabled(picked.isEmpty) }
        }
        ToolbarItem(placement: .topBarTrailing) { Button(selecting ? "完成" : "选择") { pick(!selecting) } }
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
        List(selection: only == .out ? $picked : nil) {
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
        .modifier(TabSlide())      // 按着底下那一排滑：列表跟着淡出去（底不动）
        .modifier(Floor(page: "works", top: only == nil))
        .modifier(DecorIf(page: only == nil ? "works" : nil))
        .modifier(TweakHost(page: only == nil ? "works" : nil))
        .overlay { empty }
    }

    /// 长按一个应用：打开、作品详情（版本、分享）、删除
    @ViewBuilder private func appMenu(_ t: Thing) -> some View {
        Button("打开", systemImage: "play") { home.play(t) }
        Button("作品详情", systemImage: "info.circle") { peek = t }
        Button("删除", systemImage: "trash", role: .destructive) { binning = t }
    }

    /// 格子里的一个应用：点一下打开，长按出它自己的菜单。
    /// 这些格子整个在列表的一行里：用 contextMenu 的话系统当成「按这一行」，整块被提起来，菜单也认成头一个
    private func appCell<L: View>(_ t: Thing, zoom: String, @ViewBuilder label: () -> L) -> some View {
        Menu { appMenu(t) } label: { label() } primaryAction: { home.play(t, from: zoom) }
            .menuStyle(.button).buttonStyle(.plain).menuOrder(.fixed)
            .accessibilityLabel(t.name)
    }

    @ViewBuilder private var homeSide: some View {
        if !home.apps.isEmpty {
            if paint.worksView == "list" {
                Section {
                    ForEach(home.apps) { t in
                        HStack(spacing: 4) {
                            Button { home.play(t) } label: {      // 点一下就打开，跟首页、聊天里一样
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
                        .swipeActions { Button("删除", systemImage: "trash") { binning = t }.tint(.red) }
                    }
                }
            } else {
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: paint.worksView == "large" ? 150 : 96), spacing: 14)], spacing: 16) {
                        ForEach(home.apps) { t in
                            appCell(t, zoom: "tile.\(t.root)") { Tile(thing: t).zoomSource("tile.\(t.root)") }
                        }
                    }
                    .listRowInsets(.init(top: 12, leading: 12, bottom: 14, trailing: 12)).listRowBackground(Color.clear)
                }
            }
        }
    }

    /// 作品首页：我的应用、资料库（不放推荐：要什么跟 AI 说，它做）
    @ViewBuilder private var overview: some View {
        Section {
            // 四列图标：最近的十一个，最后一格是「新建」；再多的在「全部应用」里
            LazyVGrid(columns: roomy ? [GridItem(.adaptive(minimum: 88), spacing: 8)] : Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 18) {      // iPad：一行能放几个放几个，从左边排起
                ForEach(home.apps.prefix(11)) { t in
                    appCell(t, zoom: "row.\(t.root)") {
                        VStack(spacing: 6) {
                            AppGlyph(thing: t, side: 60).zoomSource("row.\(t.root)")
                            Text(t.name).font(.ui(.caption)).lineLimit(1).foregroundStyle(.primary)
                        }
                        .frame(maxWidth: .infinity).contentShape(.rect)
                    }
                }
                Button {
                    if home.orphan, home.mind != nil { home.begin() }      // 上次那段的 AI 断开了，发不出去：换一段新的
                    home.prefill = String(localized: "帮我做一个应用：")
                    home.prefillTurn += 1
                    home.goChat += 1
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "plus").font(.ui(.title2).weight(.medium)).foregroundStyle(.secondary)
                            .frame(width: 60, height: 60)
                            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }
                        Text("新建").font(.ui(.caption)).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("让 AI 新建应用")
            }
            .padding(.vertical, 6)
            .listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(.init(top: 6, leading: 16, bottom: 6, trailing: 16))
            if !home.apps.isEmpty {      // 全部应用：能换显示方式（小格子、大卡片、列表）
                NavigationLink(value: Route.apps) { HStack { Text("全部应用"); Spacer(); Text("\(home.apps.count)").foregroundStyle(.secondary) } }
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("library.应用")
            }
        } header: { Text("应用").head() } footer: { Group { if home.apps.isEmpty { Text("可以让 AI 制作应用，例如「做一个喝水打卡」。") } }.foot() }
        Section {
            // 左边一张大卡是媒体（AI 做的图，最近四张的缩略图；还没有也摆着），右边上下两张小卡是文档、项目
            HStack(spacing: 10) {
                mediaCard
                VStack(spacing: 10) {
                    library(.out, "doc.text", home.files().count)
                    library(.project, "desktopcomputer", nil)
                }
            }
            .frame(height: 200)
            .listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(.init(top: paint.surface == "neon" ? Neon.room : 10, leading: 20, bottom: paint.surface == "neon" ? Neon.room : 14, trailing: 20))      // 上下留够：浮雕的影子、霓虹的光不被这一行的边切断
        } header: { Text("资料库").head() }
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
                    Text(Side.media.title).font(.ui(.subheadline).weight(.medium))
                    Spacer()
                    if home.mediaBook != nil { Text(verbatim: all.count > home.mediaRoom ? "\(home.mediaRoom)+" : "\(all.count)").font(.ui(.footnote)).foregroundStyle(.secondary).monospacedDigit() }      // 还没翻完：不先写个数
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .surface(18)
            .environment(\.neonSlot, 0)
            .contentShape(.rect(cornerRadius: 18))
        }
        .buttonStyle(Press())
        .modifier(Tappable(bit: .surface, page: "works", corner: 18))
        .accessibilityLabel(home.mediaBook == nil ? Side.media.title : String(localized: "媒体，\(all.count) 项"))
        .accessibilityIdentifier("library." + Side.media.rawValue)
    }

    private func thumb(_ all: [String], _ i: Int) -> some View {
        Color.primary.opacity(0.06)
            .overlay { if i < all.count, let img = home.small(all[i], 220) { Image(uiImage: img).resizable().scaledToFill() } }
            .clipShape(.rect(cornerRadius: 8, style: .continuous))
    }

    /// 资料库的一张小卡：图标、名字、有几个；点进去是那一类
    private func library(_ s: Side, _ icon: String, _ count: Int?) -> some View {
        Button { opened = s } label: {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: icon).font(.ui(.title3)).foregroundStyle(.primary)
                Spacer(minLength: 8)
                HStack {
                    Text(s.title).font(.ui(.subheadline).weight(.medium))
                    Spacer()
                    if let count {
                        Text("\(count)").font(.ui(.footnote)).foregroundStyle(.secondary).monospacedDigit()
                            .contentTransition(still ? .identity : .numericText(value: Double(count))).animation(still ? nil : Motion.layout, value: count)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .surface(18)
            .environment(\.neonSlot, s == .out ? 1 : 2)
            .contentShape(.rect(cornerRadius: 18))
        }
        .buttonStyle(Press())
        .modifier(Tappable(bit: .surface, page: "works", corner: 18))
        .accessibilityLabel(count.map { String(localized: "\(s.title)，\($0) 项") } ?? s.title)
        .accessibilityIdentifier("library." + s.rawValue)
    }

    @ViewBuilder private var mediaSide: some View {
        let all = home.media()
        if !all.isEmpty {
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 4)], spacing: 4) {
                    ForEach(Array(all.prefix(home.mediaRoom).enumerated()), id: \.element) { i, n in
                        if let img = home.small(n, 220) {
                            Image(uiImage: img).resizable().scaledToFill().frame(minWidth: 0, maxWidth: .infinity).frame(height: 110).clipped()
                                .contentShape(.rect).onTapGesture { showing = n }
                                .zoomSource("pic." + n)
                                .accessibilityLabel(String(localized: "图片，第 \(i + 1) 张")).accessibilityAddTraits(.isButton)
                        }
                    }
                }
                .listRowInsets(.init()).listRowBackground(Color.clear)
                if all.count > home.mediaRoom {      // 翻到底了，前面还有：再摆三百张
                    ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear).listRowSeparator(.hidden)
                        .onAppear { home.mediaRoom += 300; Task { await home.findMedia() } }
                }
            }
        }
    }

    @ViewBuilder private var outSide: some View {
        let all = home.files()
        if !all.isEmpty {
            Section {
                ForEach(all, id: \.self) { u in
                    if selecting { FileRow(url: u) } else {      // 挑的时候点一下是选中，不是打开
                        Button { file = u } label: { FileRow(url: u) }.buttonStyle(.plain)
                            .swipeActions { Button("删除") { tossing = u }.tint(.red) }
                    }
                }
            }
        }
    }

    @ViewBuilder private var empty: some View {
        let side = only ?? .home
        if only == .home, home.apps.isEmpty {
            ContentUnavailableView("暂无应用", systemImage: "square.grid.2x2", description: Text("可以让 AI 制作应用，例如「做一个记账应用」「做一个喝水打卡」。"))
        } else if side == .out, home.files().isEmpty {
            ContentUnavailableView("暂无文档", systemImage: "doc", description: Text("可以让 AI 编写文档，例如计划、表格、网页。"))
        } else if side == .media, home.media().isEmpty {
            if home.mediaBook == nil { ProgressView() } else { ContentUnavailableView("暂无媒体", systemImage: "photo.on.rectangle", description: Text("AI 生成的图片会显示在这里。")) }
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
            if label { Text(thing.name).font(.ui(.footnote)).lineLimit(1) }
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

    @State private var page: URL?      // 能分享出去的网页

    /// 这一页开着的时候改了代码：看的、打开的、分享的都是新的那一版
    private var now: Thing { home.things.last { $0.root == thing.root } ?? thing }

    /// 拆开的文件、游戏引擎并进一个网页
    private func pack() async {
        page = nil
        guard !now.scene else { return }
        let t = now, box = home.box, light = Plug.tint(Paint(Look(), dark: false)), dark = Plug.tint(Paint(Look(), dark: true))
        let made = await Task.detached { () -> URL? in
            guard let html = try? String(contentsOf: box.page(t.id), encoding: .utf8) else { return nil }
            let dir = URL.temporaryDirectory.appending(path: "share-\(t.id)"), out = dir.appending(path: t.name.filter { !"/\\:".contains($0) } + ".html")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let whole = Portable.page(html, name: t.name, files: box.read(t.id), light: light, dark: dark)
            guard !whole.isEmpty else { return nil }
            return (try? whole.write(to: out, atomically: true, encoding: .utf8)) == nil ? nil : out
        }.value
        if !Task.isCancelled, now.id == t.id { page = made }      // 打包的时候又换了一版：这份不要
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Still(thing: now).aspectRatio(0.62, contentMode: .fit).clipShape(.rect(cornerRadius: 26))
                    .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(Color(.separator), lineWidth: 0.5) }
                    .frame(maxHeight: .infinity)
                Text(String(localized: "创建于 \(now.date.moment())")).font(.ui(.footnote)).foregroundStyle(.secondary)
                if !now.scene {
                    Button { iconing = true } label: {
                        HStack(spacing: 10) {
                            AppGlyph(thing: now, side: 36)
                            Text("更换图标")
                        }
                    }
                    .buttonStyle(.bordered).buttonBorderShape(.capsule)
                }
                if now.scene {
                    let on = home.thing(home.look.scene)?.root == now.root
                    Button(on ? "停用动态壁纸" : "设为动态壁纸") {
                        var l = home.look
                        l.scene = on ? nil : "#\(now.id)"
                        home.wear(l)
                        dismiss()
                    }
                    .buttonStyle(.glassProminent).controlSize(.large)
                } else {
                    Button("打开") { home.playLater(now); dismiss() }
                        .buttonStyle(.glassProminent).controlSize(.large)
                }
            }
            .padding(24)
            .navigationTitle(now.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } }
                if !now.scene, let p = page { ToolbarItem(placement: .primaryAction) { Button("分享", systemImage: "square.and.arrow.up") { Share.present(p) } } }
                ToolbarItem(placement: .primaryAction) { Button("代码", systemImage: "chevron.left.forwardslash.chevron.right") { coding = true } }
                // 每改一次都留着一版：改坏了退回去
                let older = home.things.filter { $0.root == now.root && $0.id != now.id }.sorted { $0.date > $1.date }
                if !older.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Section(header: Text("历史版本").head()) {
                                ForEach(older.prefix(20)) { v in
                                    Button(v.date.moment()) { rolling = v }
                                }
                            }
                        } label: { Image(systemName: "clock.arrow.circlepath") }
                        .accessibilityLabel("历史版本")
                    }
                }
            }
        }
        .task(id: now.id) { await pack() }
        .sheet(isPresented: $coding) { CodeEditor(thing: now).modifier(Follow()) }
        .alert("恢复此版本？", isPresented: Binding { rolling != nil } set: { if !$0 { rolling = nil } }, presenting: rolling) { v in
            Button("恢复此版本") {
                rolling = nil
                guard !rollingBusy else { return }
                rollingBusy = true
                Task {
                    let r = await home.restore(v, as: now)
                    rollingBusy = false
                    if r.hasPrefix("做好了") { dismiss() } else { rollNote = r }
                }
            }
            Button("取消", role: .cancel) { rolling = nil }
        } message: { v in Text(String(localized: "将恢复到 \(v.date.moment()) 的版本。当前版本和应用中的数据都会保留。")) }
        .alert("未恢复", isPresented: Binding { rollNote != nil } set: { if !$0 { rollNote = nil } }) { Button("好", role: .cancel) {} } message: { Text(rollNote ?? "") }
        .sheet(isPresented: $iconing) { IconEdit(thing: now).modifier(Follow()) }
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
        case "mp4": "film"
        case "vcf": "person.crop.circle"
        case "md", "txt", "tex", "srt": "doc.text"
        default: "chevron.left.forwardslash.chevron.right"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.ui(.title3)).foregroundStyle(.tint).frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent).lineLimit(1)
                if let d = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate {
                    Text(d.moment()).font(.ui(.caption)).foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .contentShape(.rect)
    }
}

/// 聊天里 AI 刚写好的文件：点开看，在里面编辑、分享
struct FileCard: View {
    @Environment(Home.self) private var home
    let name: String
    var uid: String? = nil
    var far = false      // 在别的设备上写的
    @State private var open: URL?

    var body: some View {
        let _ = home.filesVersion      // 刚同步过来的：卡片当场变成点得开的
        if let u = home.docURL(name, uid: uid, far: far) {
            Button { open = u } label: { FileRow(url: u) }.buttonStyle(.plain)      // 分享、编辑都在点开的那一页
                .padding(12)
                .card()
                .doc($open, own: true)
        } else if far {
            Away(name: name).padding(12).card()
        }
    }
}

/// 在别的设备上的文件：写明名字，点不开
struct Away: View {
    let name: String
    var icon: String?
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon ?? AttachmentCard.icon(name)).font(.ui(.title3)).foregroundStyle(.secondary).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.ui(.subheadline)).lineLimit(1).truncationMode(.middle)
                Text("不在此设备上").font(.ui(.caption)).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// 系统分享面板：从最上面那一页弹出（iPad 上是屏幕中间的小窗，iPhone 上从底下升起）
enum Share {
    /// 现在盖在最上面的那一页
    static func top() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first,
              var top = scene.keyWindow?.rootViewController else { return nil }
        while let p = top.presentedViewController, !p.isBeingDismissed { top = p }
        return top
    }

    /// 最上面那一页现在能不能再升一页：它自己还在进场、它上面那页（文件选择、菜单）还没退干净，都不行
    static func ready() -> UIViewController? {
        guard let t = top(), !t.isBeingPresented, t.presentedViewController == nil, t.view.window != nil else { return nil }
        return t
    }

    /// 别的页正在进出就等它停稳，最多三秒。没停稳的时候再升一页，系统不升也不报
    static func settled() async -> UIViewController? {
        for _ in 0..<30 {
            if let t = ready() { return t }
            guard (try? await Task.sleep(for: .milliseconds(100))) != nil else { return nil }
        }
        return ready()
    }

    private final class Held { weak var page: UIViewController? }

    /// 升上来的那一页。被收起（点了按钮、往下拉走）的时候说一声
    private final class Page<V: View>: UIHostingController<V> {
        var gone: (() -> Void)?
        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            if isBeingDismissed || presentingViewController == nil { gone?(); gone = nil }
        }
    }

    /// 在最上面再升一页。make 拿到的那个动作是「收起这一页」；gone 在这一页收起以后叫一次（一直升不上来也叫）。
    /// App 刚被叫起来、别的页正在退的时候升不上去：隔一会儿再试，试几秒
    static func sheet<V: View>(tries: Int = 16, _ make: @escaping (@escaping () -> Void) -> V, gone: @escaping () -> Void = {}) {
        guard let top = ready() else {
            guard tries > 0 else { gone(); return }
            Task { try? await Task.sleep(for: .milliseconds(250)); sheet(tries: tries - 1, make, gone: gone) }
            return
        }
        let held = Held()
        let page = Page(rootView: make { held.page?.dismiss(animated: true) })
        held.page = page
        page.gone = gone
        page.sheetPresentationController?.detents = [.medium(), .large()]
        top.present(page, animated: true)
    }

    static func alert(_ title: String, _ words: String) {
        Task {
            guard let top = await settled() ?? Share.top() else { return }
            let a = UIAlertController(title: title, message: words, preferredStyle: .alert)
            a.addAction(UIAlertAction(title: String(localized: "好"), style: .default))
            top.present(a, animated: true)
        }
    }

    /// 交给别的 App 的是抄出来的一份，放在临时文件夹、不上锁：直接给原件，微信要拿的时候读不到，报「发生异常，无法分享」（12-28 她碰到的）
    private nonisolated static func copies(_ urls: [URL]) -> [URL]? {
        let fm = FileManager.default, room = fm.temporaryDirectory.appending(path: "share")
        for old in (try? fm.contentsOfDirectory(at: room, includingPropertiesForKeys: [.creationDateKey])) ?? [] {      // 一天前抄的不要了：刚抄的对方可能还在读
            if let d = (try? old.resourceValues(forKeys: [.creationDateKey]))?.creationDate, d.timeIntervalSinceNow < -86_400 { try? fm.removeItem(at: old) }
        }
        return try? urls.map { u in
            guard u.isFileURL else { return u }
            let dir = room.appending(path: UUID().uuidString), to = dir.appending(path: u.lastPathComponent)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.none])
            try fm.copyItem(at: u, to: to)
            try fm.setAttributes([.protectionKey: FileProtectionType.none], ofItemAtPath: to.path(percentEncoded: false))
            return to
        }
    }

    private static var turn = 0      // 连着点两下「分享」：前一回的还没弹就不弹了
    static func present(_ url: URL) { present([url]) }
    static func present(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        turn += 1
        let mine = turn
        Task {      // 抄在后台：大视频不卡住这一页。抄不成就明说，不拿原件凑数
            let ready = await Task.detached(operation: { Share.copies(urls) }).value
            guard mine == turn else { return }
            if let ready { await panel(ready, mine) }
            else { alert(String(localized: "无法分享"), String(localized: "文件可能已移除，或存储空间不足。")) }
        }
    }

    /// 编辑页刚退下去那一下就点「分享」，面板以前不出来（12-30 测试的截图里看见的）：等它退干净再升
    private static func panel(_ urls: [URL], _ mine: Int) async {
        guard let top = await settled() ?? Share.top(), mine == turn, !(top is UIActivityViewController) else { return }
        let vc = UIActivityViewController(activityItems: urls, applicationActivities: nil)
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

/// 主题打成一个文件发给别人：颜色排版这些 + 用到的照片、贴纸图 + 名称、作者（字体不打包，对方没有就用平常的）
extension Home {
    private struct LookPack: Codable { var newhome = 1; var look: Look; var files: [String: Data]; var author: String? }

    /// 别人发来、还没换上的主题。files 是这次新存下的图：不要了就删掉
    struct Incoming: Identifiable { let id = UUID(); var look: Look; var author: String?; var files: [String] }

    /// 预览那一页和收尾的人共用：点了「使用」没有
    final class Taken { var yes = false }

    static let themeFile = "yowotheme"      // 主题文件的后缀：别的 App 里点开能进 Yowo
    static let themeLimit = 30_000_000     // 一个主题文件最大这么多（导出、导入同一个数）
    static let demoImport = ProcessInfo.processInfo.arguments.contains("-themeDemo")      // 自动测试：「导入主题」不开文件选择，直接拿一份现成的

    private static func short(_ s: String?) -> String? {
        let t = String((s ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
        return t.isEmpty ? nil : t
    }

    /// 是一张大小正常的图。文件是别人写的，什么都可能有：先只看尺寸，不解开（超大的图一解开能把内存撑爆）
    nonisolated static func plainImage(_ data: Data) -> Bool {
        guard data.count <= 12_000_000, let src = CGImageSourceCreateWithData(data as CFData, nil), (1...60).contains(CGImageSourceGetCount(src)),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue, let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue else { return false }
        return w > 0 && h > 0 && w <= 8192 && h <= 8192
    }

    /// 发来的贴纸：数字夹回该有的范围，认不得的颜色、字体不要
    nonisolated private static func tidy(_ s: Sticker) -> Sticker? {
        guard s.x.isFinite, s.y.isFinite, !s.mark.isEmpty, s.mark.count <= 120 else { return nil }
        var t = Sticker(mark: s.mark, x: s.x, y: s.y, size: s.size, turn: s.turn)
        t.border = s.border == true ? true : nil
        t.shadow = s.shadow == true ? true : nil
        t.color = s.color.flatMap { RGB($0) == nil ? nil : $0 }
        t.font = s.font.flatMap { ["plain", "round", "serif", "mono"].contains($0) ? $0 : nil }
        return t
    }

    func packLook(_ l: Look, name: String? = nil, author: String? = nil) -> URL? {
        var files: [String: Data] = [:]
        var names = [l.photo].compactMap { $0 }
        names += (l.stickers ?? []).compactMap { $0.mark.hasPrefix("pic:") ? String($0.mark.dropFirst(4)) : nil }
        names += (l.icons ?? [:]).values      // 换成图片的按钮
        for p in (l.decor ?? [:]).values {
            if let ph = p.photo { names.append(ph) }
            names += (p.stickers ?? []).compactMap { $0.mark.hasPrefix("pic:") ? String($0.mark.dropFirst(4)) : nil }
        }
        for n in names where files[n] == nil { if let d = picture(n) { files[n] = d } }
        var out = l
        out.scene = nil      // 会动的背景是小程序，另外分享
        out.name = Home.short(name) ?? Home.short(l.name) ?? String(localized: "theme.defaultName", defaultValue: "我的主题")
        guard let d = try? JSONEncoder().encode(LookPack(look: out, files: files, author: Home.short(author))), d.count < Home.themeLimit else { return nil }
        let file = (out.name ?? "我的主题").filter { !"/\\:".contains($0) }
        let u = URL.temporaryDirectory.appending(path: file + "." + Home.themeFile)
        return (try? d.write(to: u, options: .atomic)) == nil ? nil : u
    }

    /// 读一个主题文件：用到的图先存下，样子先不换。读不出来回 nil
    func stageLook(_ url: URL) -> Incoming? {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size >= Home.themeLimit { return nil }      // 太大的不读
        guard let d = try? Data(contentsOf: url), d.count < Home.themeLimit, let p = try? JSONDecoder().decode(LookPack.self, from: d), p.newhome == 1 else { return nil }
        var l = p.look
        var renamed: [String: String] = [:], fresh: [String] = []
        // 一张图：主题里用到了才收。同样的图永远叫同一个名字（同一个主题导两回，不多存一份、也不多出一个主题）
        func take(_ n: String) -> String? {
            if let r = renamed[n] { return r }
            guard renamed.count < 400,      // 七页各四十张贴纸，加壁纸和按钮：分享得出去的就收得下
                  let data = p.files[n], Home.plainImage(data) else { return nil }
            let new = SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined() + ".jpg"
            let to = pictureDir.appending(path: new)
            if !FileManager.default.fileExists(atPath: to.path(percentEncoded: false)) {
                try? FileManager.default.createDirectory(at: pictureDir, withIntermediateDirectories: true)
                guard (try? data.write(to: to, options: .atomic)) != nil else { return nil }      // 原样存（贴纸是带透明的，不能转成 JPEG）
                fresh.append(new)
            }
            renamed[n] = new
            return new
        }
        func tidied(_ all: [Sticker]?) -> [Sticker]? {
            let out = (all ?? []).prefix(40).compactMap { s -> Sticker? in
                guard var t = Home.tidy(s) else { return nil }
                if t.mark.hasPrefix("pic:") {
                    guard let n = take(String(t.mark.dropFirst(4))) else { return nil }
                    t.mark = "pic:" + n
                }
                return t
            }
            return out.isEmpty ? nil : out
        }
        l.photo = l.photo.flatMap { take($0) }
        l.stickers = tidied(l.stickers)
        let spots = Set(Tweak.iconSpots.map(\.key))
        let icons = (l.icons ?? [:]).filter { spots.contains($0.key) }.compactMapValues { take($0) }
        l.icons = icons.isEmpty ? nil : icons
        l.background = l.background.map { Array($0.prefix(4)) }
        if let all = l.decor {
            var out: [String: PageLook] = [:]
            for (k, var page) in all where PageLook.pages.contains(k) {
                page.photo = page.photo.flatMap { take($0) }
                page.stickers = tidied(page.stickers)
                page.colors = page.colors.map { Array($0.prefix(3)) }
                if !page.empty { out[k] = page }
            }
            l.decor = out.isEmpty ? nil : out
        }
        // 对方自己导入的字体这边没有：名字留着，先用平常的画；以后装上了就用得上
        l.scene = nil      // 会动的背景是这台手机上的小程序，文件里写的编号对不上
        l.name = Home.short(l.name) ?? String(localized: "导入的主题")
        return Incoming(look: l, author: Home.short(p.author), files: fresh)
    }

    /// 换上发来的主题。名字跟自己已有的撞了：另起一个，不盖掉自己的
    func takeLook(_ i: Incoming) {
        endTweak()      // 手上正调着的先存下：不然它会被存在发来的这套名下
        var l = i.look
        if let n = l.name, Look.plain(n) || themes.contains(where: { $0.name == n && $0 != l }) { l.name = freshThemeName(n) }      // 一模一样的那套已经有了：就用它
        wear(l)
    }

    /// 看了不要：这次新存下的图删掉
    func dropIncoming(_ i: Incoming) {
        for n in i.files { try? FileManager.default.removeItem(at: pictureDir.appending(path: n)) }
    }

    /// 把发来的主题摆出来给人看（点「使用」才换上）。不管现在开着哪一页，都盖在最上面。读不出来回 false
    @discardableResult func showIncoming(_ url: URL) -> Bool {
        guard let item = stageLook(url) else { return false }
        let taken = Taken()
        Share.sheet({ close in IncomingTheme(item: item, taken: taken, close: close).environment(self) },
                    gone: { [weak self] in if !taken.yes { self?.dropIncoming(item) } })
        return true
    }

    /// 别的 App 里点开一个主题文件
    func openFile(_ url: URL) {
        let shown = showIncoming(url)      // 这一下已经把要用的都读出来了
        func plain(_ u: URL) -> String {
            var p = u.resolvingSymlinksInPath().path(percentEncoded: false)
            while p.count > 1, p.hasSuffix("/") { p.removeLast() }
            return p
        }
        if plain(url.deletingLastPathComponent()) == plain(URL.documentsDirectory.appending(path: "Inbox")) {      // 系统拷进来的那一份，读完就不留
            try? FileManager.default.removeItem(at: url)
        }
        if !shown { Share.alert(String(localized: "无法导入"), String(localized: "此文件不是 Yowo 主题。")) }
    }

    /// 自动测试用的一份现成主题。带一张竖长的照片当壁纸：铺进扁的预览里上下会多出一大截，正好看它溢不溢出来
    func demoPack() -> URL? {
        var l = Look()
        (l.background, l.text, l.my_bubble, l.accent) = (["#FBF3EE", "#F3E3E6"], "#4A3B40", "#F2C9D2", "#B8566F")
        let size = CGSize(width: 600, height: 1300)
        let img = UIGraphicsImageRenderer(size: size).image { c in
            let colors = [UIColor(red: 0.98, green: 0.86, blue: 0.88, alpha: 1).cgColor, UIColor(red: 0.74, green: 0.82, blue: 0.93, alpha: 1).cgColor] as CFArray
            if let g = CGGradient(colorsSpace: nil, colors: colors, locations: nil) {
                c.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
        }
        if let d = img.jpegData(compressionQuality: 0.8) { l.photo = keepPicture(d) }
        return packLook(l, name: "樱花奶油", author: "小满")
    }
}

/// 发来的主题：先看一眼长什么样，点「使用」才换上
struct IncomingTheme: View {
    @Environment(Home.self) private var home
    @Environment(\.colorScheme) private var scheme
    let item: Home.Incoming
    let taken: Home.Taken
    let close: () -> Void
    var title = String(localized: "导入主题")
    var taking: () -> Void = {}      // 点了「使用」以后，叫它的那一页要做的事

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LookPreview(look: item.look).environment(\.paint, Paint(item.look, dark: scheme == .dark))
                        .listRowInsets(.init()).listRowBackground(Color.clear)
                }
                Section {
                    LabeledContent("名称", value: item.look.name ?? "")
                    if let a = item.author { LabeledContent("作者", value: a) }
                }
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { close() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("使用") { taken.yes = true; home.takeLook(item); taking(); close() }.accessibilityIdentifier("主题.使用")
                }
            }
        }
    }
}

private struct Pic: Identifiable { var id: String { name }; let name: String }

extension Home {
    /// 作品里的媒体：AI 做出来的图，新的在前。对方自己发给 AI 的照片不是作品，不放这儿（截屏、主题用的图也不算）
    /// 从资料库拿掉过的（media.hidden）不列
    func media() -> [String] {
        _ = filesVersion      // 拿掉一张，开着的页面跟着变
        var out: [String] = [], seen = Set(UserDefaults.standard.stringArray(forKey: "media.hidden") ?? [])
        for e in Home.recent(entries) {      // 按最近聊的：列表里置顶、自己排过的先后不算
            let all: [String] = e.id == id && skip == 0 ? bubbles.reversed().flatMap { $0.mine ? [] : Shots.of($0.pictures, $0.acts) } : mediaBook?[e.id]?.all ?? []      // 眼前这段照眼前的
            for n in all where seen.insert(n).inserted { out.append(n) }
            if out.count > mediaRoom { break }
        }
        return out
    }

    /// 把各段对话里的图翻一遍，在后台（一段一段整个读，聊得多的要一会儿）。没变过的不重读
    func findMedia() async {
        let ids = Home.recent(entries).map(\.id), had = mediaBook ?? [:], shelf = shelf, room = mediaRoom, hidden = Set(UserDefaults.standard.stringArray(forKey: "media.hidden") ?? [])
        let got = await Task.detached(priority: .userInitiated) { () -> [UUID: Shots] in
            var out: [UUID: Shots] = [:], seen = Set<String>()
            for i in ids {
                let one = Shots.read(shelf, i, had[i] ?? Shots())
                out[i] = one
                seen.formUnion(one.all.filter { !hidden.contains($0) })
                if seen.count > room { break }      // 先摆这么多张（跟 media 一样，拿掉过的、重了的不算）
            }
            return out
        }.value
        if !Task.isCancelled, room == mediaRoom, got != mediaBook { mediaBook = got }      // 又有新的一趟了（翻到底、多要了三百张）：这趟是旧的
    }
}

/// 一段对话里 AI 给的图（新的在前）：按这段存成的几个文件记着，哪个没变过就不重读哪个
nonisolated struct Shots: Equatable, Sendable {
    var sig: [String: String] = [:]
    var got: [String: [String]] = [:]
    var order: [String] = []      // 从早到晚；最后一截叫空名字
    var all: [String] { order.reversed().flatMap { got[$0] ?? [] } }

    static func of(_ pictures: [String], _ acts: [Act]) -> [String] { (pictures + acts.filter { $0.name == "draw" }.compactMap(\.shot)).reversed() }
    private static func names(_ lines: [Page.Line]) -> [String] { lines.reversed().flatMap { $0.mine ? [] : of($0.pictures ?? [], $0.acts ?? []) } }

    static func read(_ shelf: Shelf, _ id: UUID, _ had: Shots) -> Shots {
        let units = shelf.units(id, had: had.sig)
        if !units.isEmpty, units.count == had.sig.count, units.allSatisfy({ had.sig[$0.name] == $0.sig }) { return had }
        guard let main = units.first(where: { $0.name.isEmpty })?.sig, let page = shelf.tail(id) else { return Shots() }
        var now = Shots()
        for p in page.parts ?? [] {
            guard let sig = units.first(where: { $0.name == p.name })?.sig else { continue }
            now.order.append(p.name)
            now.sig[p.name] = sig
            now.got[p.name] = had.sig[p.name] == sig ? had.got[p.name] : shelf.part(id, p.name).map(names) ?? []
        }
        now.order.append("")
        (now.sig[""], now.got[""]) = (main, names(page.lines))
        return now
    }
}

extension Home {
    /// 不想在资料库里看见的图：只是不列，对话里的原图还在
    func hideMedia(_ name: String) {
        var all = UserDefaults.standard.stringArray(forKey: "media.hidden") ?? []
        guard !all.contains(name) else { return }
        all.append(name)
        UserDefaults.standard.set(all, forKey: "media.hidden")
        filesVersion += 1
    }
}

/// 改文档：直接编辑文字，保存
struct DocEditor: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    let url: URL
    @State private var text = ""
    @State private var was = ""      // 打开时的样子
    @State private var failed = false

    @State private var leaving = false
    @State private var clash = false
    private var dirty: Bool { text != was }
    private var key: String { "doc/" + url.lastPathComponent }

    private func save() {
        let new = Home.pack(text, url.pathExtension), old = try? Data(contentsOf: url)
        if let old, old == new || Home.unpack(old) == text { was = text; return dismiss() }      // 字没变：不写，也别把真正的上一份顶掉
        // 原来那份留作上一份：叫 AI 换回去，换到的是这次保存以前的
        if old.map({ home.trade(url, to: new, keeping: $0) }) ?? ((try? new.write(to: url, options: .atomic)) != nil) { home.filesVersion += 1; was = text; dismiss() } else { failed = true }
    }

    var body: some View {
        NavigationStack {
            TextEditor(text: $text).font(.ui(.body).monospaced()).padding(.horizontal, 12).modifier(PlainKeys())
                .navigationTitle(url.lastPathComponent).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { if dirty { leaving = true } else { dismiss() } } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") { if let now = try? Data(contentsOf: url), Home.unpack(now) != was { clash = true } else { save() } }
                    }
                }
                .modifier(KeepEdits(dirty: dirty, leaving: $leaving, clash: $clash, key: key, half: Halfway(was: [was], now: [text]), save: save))
                .alert("保存失败", isPresented: $failed) { Button("确定", role: .cancel) {} }
        }
        .onAppear {
            text = (try? Data(contentsOf: url)).map(Home.unpack) ?? ""
            was = text
            if let h = Halfway.take(key) { (was, text) = (h.was[0], h.now[0]) }      // 上回没存、App 被关掉的：接着改（中间文件变过的，保存时会问要不要覆盖）
        }
    }
}

/// 改应用的代码：保存时先试跑一遍，跑不起来就告诉哪里错，不替换
struct CodeEditor: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    let thing: Thing
    @State private var code = ""
    @State private var was = ""      // 打开时的样子
    @State private var trouble: String?
    @State private var saving = false

    @State private var leaving = false
    @State private var clash = false
    private var dirty: Bool { code != was || saving }
    private var key: String { "app/\(thing.root)" }
    /// 现在这版的代码：编辑的时候 AI 可能交了新的一版
    private var latest: String? { try? String(contentsOf: home.box.page(home.things.last { $0.root == thing.root }?.id ?? thing.id), encoding: .utf8) }

    private func save() {
        saving = true
        Task {
            let r = await home.rewrite(thing, html: code)
            saving = false
            if r.hasPrefix("做好了") { was = code; Halfway.drop(key); dismiss() } else { trouble = r }      // 试跑时切出去留的那份不要了
        }
    }

    var body: some View {
        NavigationStack {
            TextEditor(text: $code).font(.ui(.footnote).monospaced()).disabled(saving).autocorrectionDisabled().textInputAutocapitalization(.never).padding(.horizontal, 8).modifier(PlainKeys())
                .navigationTitle(thing.name).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { if dirty { leaving = true } else { dismiss() } }.disabled(saving) }
                    ToolbarItem(placement: .confirmationAction) {
                        if saving { ProgressView() } else {
                            Button("保存") { if let latest, latest != was { clash = true } else { save() } }
                        }
                    }
                }
                .modifier(KeepEdits(dirty: dirty, leaving: $leaving, clash: $clash, key: key, half: Halfway(was: [was], now: [code]), save: save))
                .safeAreaInset(edge: .bottom) {
                    if let trouble { Text(trouble).font(.ui(.footnote)).foregroundStyle(.red).padding().frame(maxWidth: .infinity, alignment: .leading).background(.bar) }
                }
        }
        .onAppear {
            code = (try? String(contentsOf: home.box.page(thing.id), encoding: .utf8)) ?? ""
            was = code
            if let h = Halfway.take(key) { (was, code) = (h.was[0], h.now[0]) }
        }
    }
}
