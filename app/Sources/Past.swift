import SwiftUI
import PhotosUI

/// 对话列表。上面是自己的照片，往下化成照片的颜色；大字是现在看的是谁，下面一排圆头像换着看，再下面是对话
struct Past: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    @State private var find = ""
    @State private var searching = false      // 点了放大镜：标题换成搜索框，照片先收起来
    @FocusState private var typing: Bool
    @State private var lines: [Finder.Hit] = []      // 搜到的原话（各段对话里的）
    @State private var searched = ""         // 这些原话是搜哪个词搜出来的
    @State private var grouping = false
    @State private var made: UUID?           // 刚建好的群
    @State private var adding = false        // 点了虚线的加号：接一家新的
    @State private var here = false          // 这一页正露着（聊天推出来以后，弹窗由聊天那边管）
    @State private var dropping: Entry?      // 要删的那段：先问一声
    @State private var renaming: Entry?      // 要改名的那段
    @State private var newName = ""
    @State private var choosing = false      // 正在挑这一页的照片
    @State private var scroll = PosterScroll()
    @State private var tucked = false        // 大字标题滚到顶栏底下了：它淡掉，顶栏中间写小的
    @State private var room = Room.now         // 整屏多大、顶栏多高：算照片占多少
    var tabbed = false
    var beside = false      // iPad 左右分栏：聊天就在右边，点了的那段标出来；连 AI 的那页由聊天那边弹
    var folder: Folder? = nil      // 点进某个 AI（或群聊）那一栏：只列它的
    @State private var pick: Folder?      // 圆头像点了谁：只看它的（不点是全部）
    let enter: () -> Void

    private nonisolated struct Room: Equatable, Sendable {
        var size: CGSize
        var top: CGFloat

        /// 还没排版以前先照窗口的大小估，免得进来时标题先摆错再跳一下
        @MainActor static var now: Room {
            let w = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
            return Room(size: w?.bounds.size ?? CGSize(width: 393, height: 852), top: (w?.safeAreaInsets.top ?? 62) + 54)
        }
    }

    /// 对话按谁分：每个 AI 一个文件夹，群聊一个，找不到是谁的放「其他」
    nonisolated enum Folder: Hashable { case ai(String), groups, loose }

    private func inFolder(_ e: Entry, _ f: Folder) -> Bool {
        switch f {
        case .ai(let id): e.group == nil && e.who == id
        case .groups: e.group != nil
        case .loose: e.group == nil && !home.minds.contains { $0.id == e.who }
        }
    }

    private func any(_ f: Folder) -> Bool { home.entries.contains { inFolder($0, f) } }

    /// 只接了一个 AI，也没有别的：不用分，直接就是它
    private var solo: Mind? { home.minds.count == 1 && !any(.groups) && !any(.loose) ? home.minds.first : nil }

    /// 现在只看谁的：点进来的那一栏，或者圆头像点的那个（它要是没了——AI 断开了、群聊删光了——就回到全部）
    private var scope: Folder? {
        if let folder { return folder }
        if let solo { return .ai(solo.id) }
        guard let pick else { return nil }
        switch pick {
        case .ai(let id): return home.minds.contains { $0.id == id } ? pick : nil
        case .groups, .loose: return any(pick) ? pick : nil
        }
    }

    private var pool: [Entry] { (find.isEmpty ? scope : folder).map { f in home.entries.filter { inFolder($0, f) } } ?? home.entries }      // 搜索时不管点了谁，都在全部里找
    private var shown: [Entry] { word.isEmpty ? pool : pool.filter { $0.title.localizedCaseInsensitiveContains(word) } }
    private var word: String { find.trimmingCharacters(in: .whitespacesAndNewlines) }      // 前后多打的空格不算

    /// 只看一个 AI 的时候，每行前面不再重复它的头像
    private var faces: Bool { if !find.isEmpty { true } else if case .ai = scope { false } else { true } }

    /// 上面摆不摆照片。iPad 左右分开时不摆：右边聊天已经有一张背景，这边再来一张像两张图拼起来，只留照片的底色
    private var photo: Bool { folder == nil && !searching && !beside && Poster.name(paint, in: home) != nil }

    /// 标题上面空多少：照片化得差不多的地方
    private var lead: CGFloat { photo ? max(Poster.height(room.size) * Poster.title - room.top, 8) : 4 }

    /// 列表和它的底（跟标题栏、弹窗分开写：一串太长编译器算不过来）
    private func list(_ ink: Color) -> some View {
        let edge = lead + 20      // 滚过这里，大字标题就钻到顶栏底下了
        let all = shown, end = all.last?.id      // 算一次：每行都去算的话，几百段对话搜起来就卡
        return List {
          Group {
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    head(ink).opacity(tucked && !searching ? 0 : 1)      // 不然标题和放大镜会钻到右上角的按钮底下。搜索框不淡
                    if folder == nil, !searching { dots(ink) }
                }
                .padding(.top, lead).padding(.bottom, 6)
                .listRowInsets(.init()).listRowSeparator(.hidden)
            }
            if !all.isEmpty { Section { ForEach(all) { row($0, ink, last: $0.id == end) }.onMove(perform: mover) } }      // 长按拖着换顺序（搜索时不能拖）
            // 一个搜索框：对话名字和聊过的原话一起找
            if !word.isEmpty, !lines.isEmpty {
                Section {
                    ForEach(lines.prefix(40)) { h in
                        Button { home.jump(chat: h.chat, line: h.line, at: h.spot) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(Finder.mark(h, find)).font(.ui(.subheadline)).lineLimit(3)
                                HStack {
                                    Text(home.entries.first { $0.id == h.chat }?.title ?? h.title).lineLimit(1)      // 搜完又改了名：照现在的名字写
                                    Spacer()
                                    if let at = h.at { Text(at.moment()) }
                                }
                                .font(.ui(.caption)).foregroundStyle(ink.opacity(0.7))
                            }
                            .padding(.vertical, 8)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .listRowInsets(.init(top: 0, leading: 20, bottom: 0, trailing: 20))
                        .listRowSeparatorTint(ink.opacity(0.12))
                    }
                } header: { Group { Text("消息").font(.ui(.footnote).weight(.semibold)).foregroundStyle(ink.opacity(0.7)) }.head() }
            }
          }
          .listRowBackground(Color.clear)      // 一行行直接写在底色上，不垫板子
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 0)
        .foregroundStyle(ink)
        .scrollDismissesKeyboard(.immediately)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .onScrollGeometryChange(for: CGFloat.self) { ($0.contentOffset.y + $0.contentInsets.top).rounded() } action: { _, y in
            scroll.y = y
            let under = y > (tucked ? edge - 12 : edge)      // 进出差一截：停在边上不来回闪
            if under != tucked { withAnimation(Motion.pick(Motion.fade)) { tucked = under } }
        }
        .task(id: "\(find)|\(home.entries.count)|\(home.lineTurn)") {
            let w = word
            guard !w.isEmpty else { (lines, searched) = ([], ""); return }
            try? await Task.sleep(for: .milliseconds(250))      // 停一下再搜，打字时不一直扫
            if Task.isCancelled { return }
            let got = await home.findLines(w)
            if !Task.isCancelled { (lines, searched) = (got, w) }
        }
        .modifier(TabSlide())      // 按着底下那一排滑：列表跟着淡出去（底不动）
        .overlay {
            if pool.isEmpty { ContentUnavailableView("暂无对话", systemImage: "bubble.left.and.bubble.right", description: Text("轻点右上角的「新建对话」开始。")).padding(.top, photo ? lead + 130 : 90) }
            else if !word.isEmpty, shown.isEmpty, lines.isEmpty, searched == word { ContentUnavailableView.search(text: word) }      // 搜完了才说没有
        }
        .onGeometryChange(for: Room.self) { g in
            let s = g.safeAreaInsets
            return Room(size: CGSize(width: g.size.width + s.leading + s.trailing, height: g.size.height + s.top + s.bottom), top: s.top)
        } action: { room = $0 }
        .modifier(PosterFloor(scroll: scroll, hidden: !photo, bare: beside))
    }

    var body: some View {
        list(beside ? .primary : Poster.paint(paint, in: home).ink.color)      // 分栏时字写在玻璃上，跟着系统深浅
        .modifier(TweakHost(page: folder == nil ? "past" : nil))
        .modifier(DecorIf(page: folder == nil ? "past" : nil))
        .navigationTitle(folder == nil ? String(localized: "对话") : name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {      // 页面里已经有大字标题，滚上去了顶上才写
                Text(name).font(.ui(.headline)).lineLimit(1).foregroundStyle(Poster.paint(paint, in: home).ink.color)
                    .opacity(tucked && !searching ? 1 : 0).accessibilityHidden(!tucked || searching)
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if folder == nil {      // 右上角只留「新建」，记忆和设置收进「更多」
                    Menu {
                        Button("记忆", systemImage: "bookmark") { home.recalling = true }
                        Button("设置", systemImage: "gearshape") { home.switching = true }
                        if !beside {      // 这一页单独用一张；没挑过就跟首页。分栏时这边不摆照片，换了也看不见
                            Section {
                                Button("更换照片", systemImage: "photo") { choosing = true }
                                if home.look.decor?["past"]?.ground == true {
                                    Button("跟随首页", systemImage: "arrow.counterclockwise") { ground(nil) }
                                }
                            }
                        }
                    } label: { Label("更多", systemImage: "ellipsis") }
                }
                if case .ai(let id) = scope, let m = home.minds.first(where: { $0.id == id }) {      // 正看着某个 AI 的对话：直接跟它新建
                    Button("新建对话", systemImage: "square.and.pencil") { home.use(m, m.model); home.begin(); enter() }
                } else if scope == .groups {
                    Button("新建群聊", systemImage: "square.and.pencil") { grouping = true }
                } else if home.minds.count > 1 {
                    Menu {
                        ForEach(home.minds) { m in Button("新建与 \(m.name) 的对话") { home.use(m, m.model); home.begin(); enter() } }
                        Button("新建群聊", systemImage: "person.2") { grouping = true }
                    } label: { Label("新建对话", systemImage: "square.and.pencil") }
                } else {
                    Button("新建对话", systemImage: "square.and.pencil") { home.begin(); enter() }
                }
            }
        }
        .onChange(of: home.minds.map(\.id)) { old, now in      // 刚接上一家：直接看它的
            if adding, let new = now.first(where: { !old.contains($0) }) { pick = .ai(new); if beside { adding = false } }
        }
        .sheet(isPresented: Binding { adding && !beside && home.choosing && !home.switching } set: { if !$0 { adding = false; home.choosing = false } }) { Choose().modifier(Follow()).modifier(Frosted()) }
        .sheet(item: Binding { here && !beside && !home.switching ? home.connecting : nil } set: { if $0 == nil { home.connecting = nil } }) { p in NavigationStack { Connect(provider: p) }.modifier(Follow()).modifier(Frosted()) }      // 小帮手替人选了哪一家
        .modifier(PickGround(on: $choosing) { ground($0) })
        .onAppear { here = true }
        .onAppear { if folder == nil, pick == nil, case .folder(let f)? = Route(code: home.pastPick) { pick = f } }      // 选着哪一类：被系统关掉再开还在
        .onChange(of: pick) { if folder == nil { home.pastPick = pick.map { Route.folder($0).code } ?? "" } }
        .onDisappear { here = false }
        .sheet(isPresented: $grouping, onDismiss: { if let g = made { made = nil; home.open(g); enter() } }) { NewGroup { made = $0 }.modifier(Follow()) }      // 等那页收好了再进去，不抢着推
        .askDelete($dropping, title: { String(localized: "删除「\($0.title)」？") }, message: { _ in DeleteNote.chat }) { home.drop($0.id) }
        .alert("重命名", isPresented: Binding { renaming != nil } set: { if !$0 { renaming = nil } }) {
            TextField("名称", text: $newName)
            Button("取消", role: .cancel) { renaming = nil }
            Button("保存") {
                if let e = renaming { home.rename(e.id, to: newName) }
                renaming = nil
            }
            .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    /// 这一页的照片换成这张；nil 是跟回首页。贴纸留着
    private func ground(_ photo: String?) {
        home.restyle { l in
            var all = l.decor ?? [:], one = all["past"] ?? PageLook()
            (one.photo, one.colors, one.blur, one.dim) = (photo, nil, nil, nil)
            all["past"] = one.empty ? nil : one
            l.decor = all.isEmpty ? nil : all
        }
    }

    /// 现在看的是谁
    private var name: String {
        switch scope {
        case .ai(let id): home.minds.first { $0.id == id }?.name ?? String(localized: "对话")
        case .groups: String(localized: "群聊")
        case .loose: String(localized: "其他")
        case nil: String(localized: "对话")
        }
    }

    /// 大字标题，右边放大镜；点了放大镜，这一行换成搜索框
    private func head(_ ink: Color) -> some View {
        HStack(spacing: 12) {
            if searching {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(ink.opacity(0.6))
                    TextField("搜索", text: $find, prompt: Text("搜索对话和消息").foregroundStyle(ink.opacity(0.6)))
                        .focused($typing).submitLabel(.search).autocorrectionDisabled()
                        .accessibilityIdentifier("对话.搜索框")
                        .task { typing = true }      // 摆出来就能打字
                    if !find.isEmpty { Button("清除", systemImage: "xmark.circle.fill") { find = "" }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(ink.opacity(0.5)) }
                }
                .padding(.horizontal, 14).frame(height: 44)
                .background(ink.opacity(0.08), in: .capsule)
                Button("取消") { typing = false; withAnimation(Motion.pick(Motion.layout)) { searching = false; find = "" } }.buttonStyle(.plain)
            } else {
                Text(name).font(.ui(.largeTitle).weight(.bold)).lineLimit(1).minimumScaleFactor(0.6).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if !home.entries.isEmpty {
                    Button("搜索", systemImage: "magnifyingglass") { withAnimation(Motion.pick(Motion.layout)) { searching = true } }
                    .labelStyle(.iconOnly).buttonStyle(.plain)
                    .font(.ui(.body).weight(.medium))
                    .frame(width: 40, height: 40).background(ink.opacity(0.08), in: .circle)
                    .frame(width: 44, height: 44).contentShape(.circle)
                    .accessibilityIdentifier("对话.搜索")
                }
            }
        }
        .frame(minHeight: 46)
        .padding(.horizontal, 20)
    }

    /// 一排圆头像：全部、每个 AI、群聊，最后一个虚线的加号接新的。点谁，下面就只列它的对话（不跳页）
    private func dots(_ ink: Color) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 10) {
                if solo == nil, !home.entries.isEmpty || home.minds.count > 1 { dot(nil, String(localized: "全部"), ink, tag: "全部") { Dot.symbol("bubble.left", ink) } }
                ForEach(home.minds) { m in dot(.ai(m.id), m.name, ink) { Avatar(mind: m, side: Dot.side, quiet: ink) } }
                if any(.groups) { dot(.groups, String(localized: "群聊"), ink, tag: "群聊") { Dot.symbol("person.2.fill", ink) } }
                if any(.loose) { dot(.loose, String(localized: "其他"), ink, tag: "其他") { Dot.symbol("tray", ink) } }
                AIPlus(ink: ink) { adding = true; home.choosing = true }
            }
            .padding(.horizontal, 14).padding(.vertical, 3)
        }
    }

    private func dot<Icon: View>(_ f: Folder?, _ name: String, _ ink: Color, tag: String? = nil, @ViewBuilder icon: @escaping () -> Icon) -> some View {
        AIDot(name: name, on: scope == f, ink: ink, icon: icon) { withAnimation(Motion.pick(Motion.layout)) { pick = f } }
            .accessibilityIdentifier("folder." + (tag ?? name))
    }

    /// 列表里那行预览：Markdown 的记号（**、#、`、> 这些）不显示，几行并成一行
    nonisolated static func plain(_ s: String) -> String {
        var t = s.contains("$") || s.contains("\\") ? Inline.spoken(s) : s
        t = Inline.untagged(Inline.uncited(t))
        if t.contains("](") { t = Inline.beside(t) { $0.replacing(/!?\[([^\]\n]*)\]\([^)\n]*(?:\)|$)/) { $0.1 } } }      // [字](网址)：只留字（代码里的是在讲怎么写，不动）；截短了的没有收尾也算
        for mark in ["**", "__", "~~", "`"] { t = t.replacingOccurrences(of: mark, with: "") }
        return t.split(whereSeparator: \.isNewline).map { line -> String in
            var l = line.drop { $0 == " " }
            if l.count >= 3, l.allSatisfy({ "-*_|: ".contains($0) }) { return "" }      // 分隔线、表格里 | --- | 那行
            if l.first == "|" { return l.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ") }
            while let c = l.first, c == "#" || c == ">" { l = l.dropFirst() }
            if l.hasPrefix("- ") || l.hasPrefix("* ") { l = l.dropFirst(2) }
            return l.trimmingCharacters(in: .whitespaces)
        }
        .filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// 能不能拖：搜索的时候不能（单独写出类型：直接写在列表里那一串太长，编译器认不清）
    private var mover: ((IndexSet, Int) -> Void)? {
        guard find.isEmpty else { return nil }
        return { from, to in move(from, to) }
    }

    /// 拖完放下：眼前这一列可能只是某个 AI 的，放到哪一段前面，全部里也放到它前面
    private func move(_ from: IndexSet, _ to: Int) {
        let ids = shown.map(\.id), moving = from.map { ids[$0] }
        var after = ids
        after.move(fromOffsets: from, toOffset: to)
        guard after != ids, let end = after.lastIndex(where: { moving.contains($0) }) else { return }      // 原地放下：不算排过
        home.move(moving, before: after[(end + 1)...].first, among: after)
    }

    /// 一段对话：名字和时间一行，下面一行最后说的话；看全部的时候左边带头像
    private func row(_ e: Entry, _ ink: Color, last: Bool) -> some View {
        Button { home.open(e.id); enter() } label: {
            HStack(alignment: .center, spacing: 12) {
                if faces { face(e, ink) }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(e.title).font(.ui(.body).weight(.medium)).lineLimit(1)
                        Spacer(minLength: 8)
                        if e.pinned == true { Image(systemName: "pin.fill").font(.ui(.caption2)).foregroundStyle(ink.opacity(0.45)).accessibilityLabel("已置顶") }
                        TimelineView(.everyMinute) { c in Text(Past.day(e.date, now: c.date)) }.font(.ui(.footnote)).foregroundStyle(ink.opacity(0.7))
                    }
                    if let last = e.last.map(Past.plain), !last.isEmpty {
                        HStack(spacing: 8) {
                            Text(last).font(.ui(.subheadline)).foregroundStyle(ink.opacity(0.7)).lineLimit(1)
                            if home.unseen.contains(e.id.uuidString) { Spacer(minLength: 0); Circle().fill(.tint).frame(width: 9, height: 9).accessibilityLabel("未读") }
                        }
                    }
                }
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            }
            .padding(.vertical, 14).contentShape(.rect)
            .background { RoundDrag().accessibilityHidden(true) }
            .background { if beside, e.id == home.id { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ink.opacity(0.08)).padding(.horizontal, -12) } }      // 右边开着的就是这段
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(beside && e.id == home.id ? .isSelected : [])
        .modifier(Tappable(bit: .surface, page: "past", corner: 10))
        .listRowInsets(.init(top: 0, leading: 20, bottom: 0, trailing: 20))
        .listRowSeparatorTint(ink.opacity(0.12))
        .listRowSeparator(.hidden, edges: last ? .all : .top)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { dropping = e } label: { Past.glyph("trash", .systemRed, String(localized: "删除")) }.tint(ink.opacity(0.08))
            Button { newName = e.title; renaming = e } label: { Past.glyph("pencil", UIColor(ink), String(localized: "重命名")) }.tint(ink.opacity(0.08))
            // 三样都在这一边，不用猜往哪边滑
            Button { withAnimation(Motion.pick(Motion.layout)) { home.pin(e.id, e.pinned != true) } } label: {
                if e.pinned == true { Past.glyph("pin.slash", UIColor(ink), String(localized: "取消置顶")) } else { Past.glyph("pin", UIColor(ink), String(localized: "置顶")) }
            }
            .tint(ink.opacity(0.08))
        }
    }

    /// 左滑出来的图标：细线条、自己的颜色，底是淡淡一层，不写字（名字留给旁白）。
    /// 系统会把图标一律填实、染白，配深色底很重；换成定好颜色的图，它就照原样画
    private static func glyph(_ name: String, _ color: UIColor, _ words: String) -> some View {
        let set = UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)
        let image = UIImage(systemName: name, withConfiguration: set)?.withTintColor(color, renderingMode: .alwaysOriginal) ?? UIImage()
        image.accessibilityLabel = words
        return Image(uiImage: image).accessibilityLabel(Text(verbatim: words))
    }

    /// 什么时候聊的：刚刚、今天写几点、昨天、这一周写星期几，再往前写日期
    nonisolated static func day(_ d: Date, now: Date) -> String {
        let cal = Calendar.current, zh = Locale.shown
        if abs(now.timeIntervalSince(d)) < 60 { return String(localized: "刚刚") }
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: now)).day ?? 0
        if days <= 0 { return d.formatted(.dateTime.hour().minute().locale(zh)) }
        if days == 1 { return String(localized: "昨天") }
        if days < 7 { return d.formatted(.dateTime.weekday(.wide).locale(zh)) }
        if cal.component(.year, from: d) == cal.component(.year, from: now) { return d.formatted(.dateTime.month().day().locale(zh)) }
        return d.formatted(.dateTime.year().month().day().locale(zh))
    }

    /// 头像：单聊是那个 AI；群聊是前两位叠在一起
    @ViewBuilder private func face(_ e: Entry, _ ink: Color) -> some View {
        if let g = e.group {
            let ms = g.compactMap { id in home.minds.first { $0.id == id } }.prefix(2)
            ZStack(alignment: .bottomTrailing) {
                if let a = ms.first { Avatar(mind: a, side: 29, quiet: ink).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading) }
                if ms.count > 1 { Avatar(mind: ms[ms.startIndex + 1], side: 29, quiet: ink) }
            }
            .frame(width: 44, height: 44)
            .accessibilityHidden(true)
        } else if let m = home.minds.first(where: { $0.id == e.who }) {
            Avatar(mind: m, side: 44, quiet: ink).accessibilityHidden(true)
        } else {
            Dot.symbol("bubble.left", ink).accessibilityHidden(true)
        }
    }
}

/// 挑一张照片当这一页的底
private struct PickGround: ViewModifier {
    @Environment(Home.self) private var home
    @Binding var on: Bool
    let use: (String) -> Void
    @State private var picture: PhotosPickerItem?

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $on, selection: $picture, matching: .images)
            .task(id: picture) {
                guard let item = picture else { return }
                let d = try? await item.loadTransferable(type: Data.self)
                guard !Task.isCancelled else { return }
                picture = nil
                guard let d, let n = home.keepPicture(d) else { home.flash(String(localized: "未能更换照片")); return }
                use(n)
            }
    }
}

/// 一个圆头像带名字：对话列表上面那一排、设置最上面那一排都用它。选中的外面多一圈
struct AIDot<Icon: View>: View {
    let name: String
    var on = false
    let ink: Color
    @ViewBuilder let icon: () -> Icon
    let tap: () -> Void

    var body: some View {
        Button(action: tap) {
            VStack(spacing: 5) {
                icon().padding(4).overlay { Circle().strokeBorder(ink.opacity(on ? 0.85 : 0), lineWidth: 1.8) }
                Text(name).font(.ui(.caption2).weight(on ? .medium : .regular)).foregroundStyle(ink.opacity(on ? 1 : 0.7)).lineLimit(1).minimumScaleFactor(0.75).frame(width: 62)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 圆圈里摆一个线条图标
enum Dot {
    static let side: CGFloat = 44

    static func symbol(_ name: String, _ ink: Color) -> some View {
        Image(systemName: name).font(.ui(.callout)).foregroundStyle(ink.opacity(0.75))
            .frame(width: side, height: side).background(ink.opacity(0.09), in: .circle)
    }
}

/// 一排最后那个虚线的圈：接一家新的
struct AIPlus: View {
    let ink: Color
    let tap: () -> Void
    var body: some View {
        AIDot(name: String(localized: "添加"), ink: ink, icon: {
            Image(systemName: "plus").font(.ui(.body).weight(.medium)).foregroundStyle(ink.opacity(0.7))
                .frame(width: Dot.side, height: Dot.side)
                .overlay { Circle().strokeBorder(ink.opacity(0.4), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [4, 4.5])) }
        }, tap: tap)
        .accessibilityLabel("添加 AI 连接")
        .accessibilityIdentifier("AI.添加")
    }
}
