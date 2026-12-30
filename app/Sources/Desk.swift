import EventKit
import UserNotifications
import SwiftUI
import PhotosUI

/// 首页：今天的时间线。日历里的日程、到期的待办、新家定的提醒按钟点排成一列，下面是 AI 在帮着盯的事；
/// 底下一条输入框，说一句就记下来或者办掉。应用在「作品」，聊过的在「对话」，这里都不放（不跟那两页重复）
struct Desk: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.scenePhase) private var phase
    let chat: () -> Void
    let past: () -> Void
    var tabbed = false                // 标签版：对话、作品有自己的标签，右上角不放
    var addApp: () -> Void         // 不是标签版：右上角的「作品」
    @State private var text = ""
    @FocusState private var typing: Bool
    @State private var photos: [PhotosPickerItem] = []
    @State private var lost = 0                  // 挑的图一张都没取来：几张
    @State private var failed = false
    @State private var choosingPhotos = false
    @State private var shooting = false
    @State private var filing = false
    @State private var items: [TodayItem] = []
    @State private var loaded = false
    @State private var watches: [Watch] = []
    @State private var sky: Sky.Brief?
    @State private var visible = true      // 首页露着没有（被聊天盖住时，流动的底停下）
    @State private var tick = 0            // 要重新取一次
    @State private var keptDay = Date.distantPast      // 留着的「刚勾掉的」是哪天的
    @State private var slabs = Slabs.load()      // 首页的板子：一块都没有就是原来的样子
    @AppStorage("home.bare") private var bare = false      // 自己把首页的块全移走了：只留日期，不再摆回今天的日程
    @State private var resetting = false      // 「完成」时什么都没改、收回原来的样子：这一下不算全移走
    @State private var arranging = false         // 正在编辑首页
    @State private var seed: Slab?               // 这回进来编辑时自动补上的日程那块
    @AppStorage("home.board.free") private var free = false      // 手账排法：随手摆，能叠、能歪
    @AppStorage("home.date.format") private var dateKind = "full"      // 日期怎么写
    @AppStorage("home.date.size") private var dateScale = "standard"    // 多大
    @AppStorage("home.date.font") private var dateFace = ""             // 用什么字（空着跟整体）
    @ScaledMetric(relativeTo: .title) private var dateBase: CGFloat = 28
    @State private var dating = false      // 改日期的样子
    @State private var cutDemo: CutImage?
    @State private var adding = false

    /// 摆了天气小组件的话，顶上顺带写那个地方的天气
    private var place: String { Board.cards.flatMap(\.bricks).first { $0.kind == .weather }?.text?.trimmingCharacters(in: .whitespaces) ?? "" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                header
                if slabs.isEmpty, !arranging {
                    if !bare {
                        VStack(alignment: .leading, spacing: 30) { timeline }
                            .contextMenu { Button("编辑首页", systemImage: "square.grid.2x2") { arrange() } }
                    }
                } else {
                    BoardView(slabs: $slabs, arranging: $arranging, adding: $adding) { lines($0) }
                }
                watching
            }
            .frame(maxWidth: Talk.column, alignment: .leading).frame(maxWidth: .infinity)      // iPad：居中一栏
            .padding(.horizontal, 24)
            .padding(.top, 8).padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .modifier(TabSlide())      // 按着底下那一排滑：内容跟着淡出去（底不动）
        .overlay {      // 打着字的时候，点上面哪儿（空白、日期、哪一块）都只收键盘，不顺手把那一块点开；划一下也收
            if typing {
                Color.clear.contentShape(.rect)
                    .onTapGesture { typing = false }
                    .gesture(DragGesture(minimumDistance: 10).onChanged { _ in typing = false })
                    .accessibilityHidden(true)
            }
        }
        .environment(\.overPhoto, onPhoto)      // 首页单独放了照片：浮雕不打白光
        .background { ground }
        .decorEditing("home")
        .safeAreaInset(edge: .bottom) { if !home.editing("home"), !arranging, home.decorating != "home" { bar } }      // 点着改、编辑首页、摆贴纸的时候，底下不放输入框
        .modifier(TweakHost(page: "home"))
        .toolbar {
            if arranging {
                ToolbarItem(placement: .topBarLeading) { Button("添加", systemImage: "plus") { adding = true }.accessibilityIdentifier("板子.添加") }
                ToolbarItem(placement: .principal) {
                    Picker("排列方式", selection: $free) { Text("网格").tag(false); Text("手账").tag(true) }
                        .pickerStyle(.segmented).fixedSize()
                        .accessibilityIdentifier("板子.排列")
                }
                ToolbarItem(placement: .topBarTrailing) { Button("完成") { finish() }.buttonStyle(.glassProminent).accessibilityIdentifier("板子.完成") }
            } else {
                if !tabbed {
                    ToolbarItem(placement: .topBarTrailing) { Button("对话", systemImage: "bubble.left.and.bubble.right") { past() }.badge(home.unseenChats) }
                    ToolbarItem(placement: .topBarTrailing) { Button("作品", systemImage: "square.grid.2x2") { addApp() } }
                }
                ToolbarItem(placement: .topBarTrailing) { Button("设置", systemImage: "gearshape") { home.switching = true } }
            }
        }
        .onChange(of: slabs) { old, s in
            // 编辑中也随手存：早先要点「完成」才存，编辑到一半切走、被系统关掉，刚加的便签就没了。只是进来看看、只剩自动补上的那块日程时存成空的（跟点「完成」一样）
            if arranging { let idle = untouched(s); bare = s.isEmpty; Slabs.save(idle ? [] : s); return }
            if resetting { resetting = false } else if !s.isEmpty { bare = false } else if !old.isEmpty { bare = true }      // 平常长按把最后一块移走了，也算全移走
            Slabs.save(s)
        }
        .onChange(of: home.boardRev) { slabs = Slabs.load() }      // AI 刚摆过
        .toolbarBackground(.hidden, for: .navigationBar)
        .sheet(isPresented: $dating) { DateLook().modifier(Follow()) }
        .task {      // 测试截图、商店截图用
#if DEBUG
            if Shop.on { if let n = Shop.hills(home) { slabs = Shop.slabs(n) }; return }
#endif
            if Slabs.demo, let n = home.demoPicture() { slabs = Slabs.sample(n) }
        }
        .task { if CommandLine.arguments.contains("-cutDemo"), let i = SlabPics.image(home.demoPicture(), home) { cutDemo = CutImage(image: i) } }      // 测试用：直接打开抠图，试双指放大
        .sheet(item: $cutDemo) { CutoutSheet(image: $0.image) { _ in } }
        .onAppear { visible = true; tick += 1; home.publishGlance() }
        .onAppear { if text.isEmpty { text = home.deskText } }      // 打了一半、被系统关掉再开：还在
        .onChange(of: text) { home.deskText = text }
        .onDisappear { visible = false }
        .onChange(of: phase) { _, p in if p == .active { tick += 1 } }      // 回到前台：日历可能变了
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in tick += 1 }
        .task(id: tick) {
            try? await Task.sleep(for: .milliseconds(150))      // 连着几次变动只取一回
            if !Task.isCancelled { await load() }
        }
        .task(id: visible) {      // 首页一直开着：每分钟看一眼（过了半夜、提醒到点、后台查到了结果）
            while visible, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                if !Task.isCancelled { tick += 1 }
            }
        }
        .task(id: place) { await loadSky() }
    }

    private var ground: some View {
        ZStack {
            if let d = paint.decor["home"], d.ground { PageGround(look: d) } else if paint.homeFlow { Flow(paused: !visible) } else { Ground().ignoresSafeArea() }
            if let s = paint.decor["home"]?.stickers, !s.isEmpty, home.decorating != "home" { Stickers(stickers: s) }
        }
    }

    private func load() async {
        let fresh = await Today.all()
        if Task.isCancelled { return }
        // 刚勾掉的待办先留在原处（划掉的样子），不然一勾就没了，想反悔都找不到。只留今天勾的、系统里确实还在而且是做完的
        let today = Calendar.current.startOfDay(for: .now)
        if keptDay != today { keptDay = today; items.removeAll { $0.done } }
        let kept = items.filter { old in old.done && !fresh.contains { $0.id == old.id } && Today.isDone(old.id) }
        items = (fresh + kept).sorted { $0.rank != $1.rank ? $0.rank < $1.rank : $0.title < $1.title }
        watches = Scout.list.filter { $0.at > Date.now.timeIntervalSince1970 - 3600 }.sorted { $0.at < $1.at }
        loaded = true
    }

    private func loadSky() async {
        let p = place
        guard !p.isEmpty else { sky = nil; return }
        let w = await Sky.brief(p)
        if !Task.isCancelled { sky = w }
    }

    // MARK: 顶上：日期当标题，下面一行天气

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(DeskDate.text(dateKind, .now))
                .font(dateType)
                .lineLimit(1).minimumScaleFactor(0.5)      // 特大一行放不下：缩一点，不折行
                .modifier(NeonSign())      // 霓虹材质：日期像一块灯牌
            if let s = sky {
                Text("\(s.place) \(Sky.local(s.temp))° \(Sky.words(s.code))　最高 \(Sky.local(s.hi))° 最低 \(Sky.local(s.lo))°").font(.ui(.subheadline)).foregroundStyle(.secondary)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("首页.日期")
        .contextMenu { if !arranging { Button("编辑首页", systemImage: "square.grid.2x2") { arrange() } } }
        .modifier(Tappable(bit: .words, page: "home"))
        .overlay {
            if arranging {
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    .padding(-6)
                    .contentShape(.rect)
                    .onTapGesture { dating = true }
                    .accessibilityElement().accessibilityLabel("日期样式").accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("首页.改日期")
            }
        }
    }

    /// 日期用的字：大小按「标准、大、特大」，字体能单独挑（不挑就跟整体）
    private var dateType: Font {
        let size = dateBase * (dateScale == "huge" ? 2 : dateScale == "large" ? 1.4 : 1)
        if dateFace == "mono" { return .system(size: size, weight: .semibold, design: .monospaced) }
        if let n = dateFace.isEmpty ? FontFace.now : Faces.shared.face(dateFace) { return .custom(n, fixedSize: size) }      // size 已经跟着动态字号放大过
        return .system(size: size, weight: .semibold)
    }

    // MARK: 编辑首页

    private func arrange() {
        seed = nil
        if slabs.isEmpty, !bare { let s = Slab(kind: .timeline, w: 4, h: 2); seed = s; slabs = [s] }      // 头一回：今天的日程先占在最上面（全移走过的从空的开始摆）
        withAnimation(Motion.pick(Motion.layout)) { arranging = true }
    }

    /// 只有进来时自动补上的那块日程，一点没动
    private func untouched(_ all: [Slab]) -> Bool {
        guard let seed, all.count == 1, var only = all.first else { return false }
        only.z = nil
        if only.x == 0, only.y == 0 { only.x = nil; only.y = nil }      // 切过一下手账又切回来：位置没动也算没动
        return only == seed
    }

    private func finish() {
        withAnimation(Motion.pick(Motion.layout)) { arranging = false }
        if untouched(slabs) { resetting = true; bare = false; slabs = [] }      // 进来时自动补上的那块一点没动：回到原来的样子（自己加的日程留着）
        else { bare = slabs.isEmpty }      // 一块不剩：首页只留日期
        Slabs.save(slabs)
    }

    /// 板子上「今天」那块：放得下几行就列几行
    @ViewBuilder private func lines(_ n: Int) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 14) { ForEach(items.prefix(n)) { row($0) } }
        } else if loaded, Today.canSeeEvents || Today.canSeeTodos {
            Text("今天没有日程").font(.ui(.subheadline)).foregroundStyle(dim)
        }
        if loaded, !(Today.canSeeEvents && Today.canSeeTodos) {      // 少了权限：只在这块里说一回，缩成一行也放得下
            if Today.neverAsked {
                Button("允许访问日历和提醒事项") { Task { _ = await Phone.allow(.event); _ = await Phone.allow(.reminder); tick += 1 } }
                    .font(.ui(.subheadline)).buttonStyle(.glass)
            } else {
                Text("在「设置 → Yowo」里打开日历和提醒事项").font(.ui(.subheadline)).foregroundStyle(dim).lineLimit(2)
            }
        }
    }

    // MARK: 时间线

    /// 次要的字：底是照片时加深，不然压在照片上看不清
    private var onPhoto: Bool { paint.decor["home"].map { $0.ground ? $0.photo != nil : paint.photo != nil } ?? (paint.photo != nil) }      // 首页单独放的照片也算
    private var dim: Color { paint.ink.color.opacity(onPhoto ? 0.8 : 0.6) }
    private var faint: Color { paint.ink.color.opacity(onPhoto ? 0.68 : 0.4) }

    @ViewBuilder private var timeline: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 20) { ForEach(items) { row($0) } }
                .modifier(Tappable(bit: .accent, page: "home"))      // 圆点、勾选圈用的是强调色
        } else if loaded, Today.canSeeEvents || Today.canSeeTodos {
            VStack(alignment: .leading, spacing: 12) {
                Text("今天没有日程").font(.ui(.title3)).foregroundStyle(dim)
                Text("在下方输入，例如「下午三点提醒我取快递」。").font(.ui(.subheadline)).foregroundStyle(faint)
            }
        }
        if loaded, !(Today.canSeeEvents && Today.canSeeTodos) { access }
    }

    /// 日历、提醒事项少了哪样的权限，就提示哪样
    private var access: some View {
        let missing = [Today.canSeeEvents ? nil : String(localized: "日历"), Today.canSeeTodos ? nil : String(localized: "提醒事项")].compactMap { $0 }.joined(separator: String(localized: "和"))
        let shows = Today.canSeeEvents ? String(localized: "待办") : Today.canSeeTodos ? String(localized: "日程") : String(localized: "日程和待办")
        return VStack(alignment: .leading, spacing: 12) {
            if Today.neverAsked {
                Text("允许访问\(missing)后，这里会按时间列出今天的\(shows)。").font(.ui(.subheadline)).foregroundStyle(dim)
                Button("允许访问") { Task { _ = await Phone.allow(.event); _ = await Phone.allow(.reminder); tick += 1 } }
                    .buttonStyle(.glass)
            } else {
                Text("在 iPhone 的「设置 → Yowo」里打开\(missing)后，这里会按时间列出今天的\(shows)。").font(.ui(.subheadline)).foregroundStyle(dim)
            }
        }
    }

    /// 一件事一行：左边钟点，中间一个点（待办是能勾的圈），右边标题
    private func row(_ i: TodayItem) -> some View {
        let gone = i.done || (i.kind == .event && (i.at ?? .distantFuture) < Date.now.addingTimeInterval(-3600))      // 做完的、过去一个多小时的日程：淡下去
        return HStack(alignment: .center, spacing: 14) {
            Text(Today.stamp(i)).font(.ui(.subheadline)).monospacedDigit()
                .foregroundStyle(i.late && !i.done ? AnyShapeStyle(.orange) : AnyShapeStyle(dim))
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: Today.wide, alignment: .leading)
            mark(i)
            Text(i.title).font(.ui(.body)).strikethrough(i.done).lineLimit(2)
            Spacer(minLength: 0)
        }
        .opacity(!gone ? 1 : contrast == .increased ? 0.8 : 0.45)
        .accessibilityElement(children: .combine)      // 待办：整行就是那个勾选按钮
        .accessibilityLabel(i.kind == .event ? String(localized: "日程，\(Today.stamp(i))，\(i.title)") : i.kind == .todo ? String(localized: "待办，\(Today.stamp(i))，\(i.title)") : String(localized: "提醒，\(Today.stamp(i))，\(i.title)"))
        .accessibilityValue(i.kind == .todo ? (i.done ? "已完成" : "未完成") : "")
    }

    @ViewBuilder private func mark(_ i: TodayItem) -> some View {
        switch i.kind {
        case .event:
            Circle().fill(paint.accent.color).frame(width: 8, height: 8).frame(width: 22).accessibilityHidden(true)
        case .remind:
            Image(systemName: "bell").font(.ui(.footnote)).foregroundStyle(paint.accent.color).frame(width: 22).accessibilityHidden(true)
        case .todo:
            Button { toggle(i) } label: {
                Image(systemName: i.done ? "checkmark.circle.fill" : "circle").font(.ui(.title3))
                    .foregroundStyle(i.done ? AnyShapeStyle(paint.accent.color) : AnyShapeStyle(.secondary))
                    .frame(width: 22, height: 22).contentShape(Rectangle().inset(by: -11))      // 点得到的地方有 44
            }
            .buttonStyle(.plain)
            .accessibilityHint(i.done ? "轻点两下标记为未完成" : "轻点两下标记为已完成")
        }
    }

    private func toggle(_ i: TodayItem) {
        guard let k = items.firstIndex(where: { $0.id == i.id }) else { return }
        guard Today.setDone(i.id, !i.done) else { home.flash(String(localized: "未能更新待办")); return }
        if home.look.haptics != false { Home.buzz("light") }
        withAnimation(Motion.pick(Motion.fade)) { items[k].done.toggle() }
        tick += 1      // 勾之前发出去的查询作废：晚到的旧结果不能把这一下盖回去
    }

    // MARK: 在帮你盯的事

    @ViewBuilder private var watching: some View {
        if !watches.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                Text("正在跟进").font(.ui(.footnote).weight(.semibold)).foregroundStyle(.secondary)
                ForEach(watches, id: \.ticket) { w in
                    Button { open(w) } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: w.found == nil ? "eye" : "checkmark.circle").foregroundStyle(paint.accent.color).frame(width: 22)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(w.about).font(.ui(.body)).lineLimit(2).multilineTextAlignment(.leading)
                                Text(note(w)).font(.ui(.footnote)).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func note(_ w: Watch) -> String {
        if w.found != nil { return String(localized: "已查到结果，轻点查看") }
        let at = Date(timeIntervalSince1970: w.at), zh = Locale.shown
        if at < .now { return String(localized: "已到时间，轻点继续") }
        let when = Calendar.current.isDateInToday(at) ? at.formatted(.dateTime.hour().minute().locale(zh)) : at.moment()
        return String(localized: "\(when) 提醒") + (w.tries > 0 ? String(localized: " · 已提前查询 \(w.tries) 次") : "")
    }

    /// 点一件在跟进的事：回到当时那段对话；后台已经查好的直接给结果
    private func open(_ w: Watch) {
        let id = UUID(uuidString: w.chat)
        let now = Scout.watch(w.ticket)      // 可能刚查到结果：按现在的来。没了就是结果已经放进对话、或者取消了：去看那段
        if let now, now.found != nil { home.foundFollow(now.ticket, chat: id) }
        else if let now, now.at <= Date.now.timeIntervalSince1970 {      // 到点了还没查：让 AI 接着办。这件算办了，通知中心里那条也收掉，免得再点一回又发一遍
            Scout.remove([now.ticket])
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [now.ticket])
            home.followed(now.about, chat: id, ai: now.ai)
        }
        else if let id, home.entries.contains(where: { $0.id == id }) { home.open(id) }
        chat()
    }

    // MARK: 底下的输入框

    @State private var bringing = 0      // 正在取的图、文件
    @State private var broughtAt = Date.distantPast      // 从什么时候开始取的
    @State private var sentTo: UUID?      // 等不及先把字发出去了：晚到的图跟着那段走
    private func bring() {
        if bringing == 0 { (broughtAt, sentTo) = (.now, nil) }
        bringing += 1
    }

    /// 输入框里那句「给 DeepSeek 发消息」：外文名两边空一格，中文名不空
    nonisolated static func hint(_ name: String) -> String {
        let s = String(localized: "给 \(name) 发消息")
        guard Locale.chinese else { return s }
        func han(_ c: Character?) -> Bool { c?.unicodeScalars.first.map { (0x4E00...0x9FFF).contains($0.value) } == true }
        return s.replacingOccurrences(of: " \(name) ", with: (han(name.first) ? "" : " ") + name + (han(name.last) ? "" : " "))
    }

    private var bar: some View {
        HStack(spacing: 0) {
            // 跟聊天里的加号一样三样；选好以后进对话，东西已经挂在输入框上
            Menu {
                Button("照片", systemImage: "photo.on.rectangle") { choosingPhotos = true }
                if UIImagePickerController.isSourceTypeAvailable(.camera) { Button("拍照", systemImage: "camera") { shooting = Camera.allowed(home) } }
                Button("文件", systemImage: "folder") { filing = true }
            } label: {
                Group { if let p = paint.icons["plus"] { ButtonPic(name: p, side: 30) } else { Image(systemName: "plus").font(.ui(.body).weight(.medium)).foregroundStyle(.secondary) } }
                    .frame(width: 44, height: 50).contentShape(.rect)
            }
            .accessibilityLabel("添加")
            TextField(home.mind.map { Desk.hint($0.name) } ?? String(localized: "输入消息"), text: $text)
                .focused($typing)
                .accessibilityIdentifier("首页.输入框")
                .submitLabel(.send)
                .onSubmit(send)
                .padding(.trailing, 10)
            if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.ui(.body).weight(.semibold)).foregroundStyle(paint.accent.mark.color)      // 按钮颜色很浅时箭头用黑的
                        .frame(width: 34, height: 34).background(paint.accent.color, in: .circle)
                }
                .accessibilityLabel("发送")
            } else {
                Button { chat() } label: { Image(systemName: "bubble.left").font(.ui(.body)).foregroundStyle(.secondary).frame(width: 34, height: 34) }
                    .accessibilityLabel("打开对话")
            }
        }
        .padding(.trailing, 8)
        .frame(height: 50)
        .background { Color.clear.glassEffect(in: .capsule) }      // 玻璃单独垫一层：画在整条上的话，点加号弹菜单时整条输入框会跟着化进菜单里，看不见了
        .overlay { NeonRing(shape: Capsule()) }
        .frame(maxWidth: Talk.column + 40)
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
        .photosPicker(isPresented: $choosingPhotos, selection: $photos, maxSelectionCount: 9, matching: .images)
        .alert("\(lost) 张图片未能添加", isPresented: $failed) { Button("确定", role: .cancel) {} }
        .fullScreenCover(isPresented: $shooting) { Camera { d in attach([d]) }.ignoresSafeArea() }
        .fileImporter(isPresented: $filing, allowedContentTypes: [.item], allowsMultipleSelection: true) { r in
            let urls = home.picked(r)
            guard !urls.isEmpty else { return }
            Task {
                bring()
                let got = await home.sortPicked(urls)      // 图片当图片发；别的放进「资料」，AI 能读
                bringing -= 1
                if !got.missed.isEmpty { let list = got.missed.joined(separator: String(localized: "、")); home.flash(String(localized: "未添加：\(list)")) }
                attach(got.pictures, got.took)
            }
        }
        .onChange(of: photos) { _, now in
            guard !now.isEmpty else { return }
            photos = []
            Task {
                var got: [Data] = []
                bring()
                defer { bringing -= 1 }
                for i in now {
                    guard let d = try? await i.loadTransferable(type: Data.self) else { continue }
                    if let small = await Task.detached(operation: { Home.slim(d) }).value { got.append(small) }      // 先缩小再留着
                }
                if got.isEmpty { (lost, failed) = (now.count, true); return }
                attach(got)
                if got.count < now.count { home.flash(String(localized: "\(now.count - got.count) 张图片未能添加")) }      // 多半是还在 iCloud 上、没网下不来
            }
        }
    }

    /// 从首页挑的图：开一段新的对话，图挂在输入框上等着发
    private func attach(_ pictures: [Data], _ files: [String] = []) {
        guard !pictures.isEmpty || !files.isEmpty else { return }
        if let to = sentTo, home.id == to || home.entries.contains(where: { $0.id == to }) {
            home.lay(Home.Drop(chat: to, text: "", pictures: pictures, files: files))
            if home.id != to { home.settle() }      // 那段没开着：先存进它的草稿
            return
        }
        if home.looking {      // 取图的工夫已经进了别的对话：放进眼前这段的输入框，不把人拽走
            home.lay(Home.Drop(chat: home.id, text: "", pictures: pictures, files: files))
            return
        }
        if !home.bubbles.isEmpty { home.fresh() }
        if !visible {      // 取图的工夫去了别的标签：放进新对话等着，不把人拽过去
            let all = home.hang(pictures, files, on: home.id)
            home.noteUnsent(home.id, new: true)
            if all { home.flash(String(localized: "已添加到新对话"), ok: true) }
            return
        }
        carryText()
        home.hang(pictures, files, on: home.id)
        typing = false
        chat()
    }

    /// 首页输入框里打了一半的字：带进对话的输入框
    private func carryText() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let had = Home.draft(home.id)      // 那边已经有写了一半的：接在后面，不盖掉
        Home.setDraft(home.id, had.isEmpty || had == t ? t : had + "\n" + t)
        text = ""
    }

    private func send() {
        Home.settleKeys()
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        guard bringing == 0 || broughtAt.timeIntervalSinceNow < -15 else { home.flash(String(localized: "图片仍在导入")); return }      // 等取完一起发，不把字和图拆成两段对话。十几秒还没取来（iCloud 上的、没网）就不等了
        if !home.bubbles.isEmpty { home.fresh() }      // 从首页说的：开一段新的
        if bringing > 0 { sentTo = home.id }
        if home.say(t) { text = "" } else if home.mind == nil { carryText() }      // 还没接 AI：这句带进聊天的输入框，接好了直接发
        typing = false
        chat()
    }
}

/// 首页日期的几种写法
nonisolated enum DeskDate {
    static let kinds = ["full", "dots", "en"]

    static func text(_ kind: String, _ d: Date) -> String {
        switch kind {
        case "dots": write("MM.dd EEE", Locale.shown.identifier, d)
        case "en": write("EEE MMM d", "en_US_POSIX", d).uppercased()
        default: d.formatted(.dateTime.locale(.shown).month().day().weekday(.wide))
        }
    }

    private static func write(_ pattern: String, _ locale: String, _ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: locale)
        f.dateFormat = pattern
        return f.string(from: d)
    }
}

/// 改首页日期的样子：怎么写、多大、什么字。改了首页上马上跟着变
private struct DateLook: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("home.date.format") private var kind = "full"
    @AppStorage("home.date.size") private var scale = "standard"
    @AppStorage("home.date.font") private var face = ""

    var body: some View {
        NavigationStack {
            Form {
                Picker("格式", selection: $kind) { ForEach(DeskDate.kinds, id: \.self) { Text(DeskDate.text($0, .now)).tag($0) } }
                Picker("大小", selection: $scale) { Text("标准").tag("standard"); Text("大").tag("large"); Text("特大").tag("huge") }
                Picker("字体", selection: $face) {
                    Text("跟随整体").tag(""); Text("圆体").tag("round"); Text("宋体").tag("serif"); Text("楷体").tag("kai"); Text("等宽").tag("mono")
                }
                if Faces.families[face] != nil, Faces.shared.face(face) == nil {
                    Text("正在下载字体").foregroundStyle(.secondary)
                }
            }
            .navigationTitle("日期").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .task(id: face) { Faces.shared.fetch(face) }      // 圆体、宋体、楷体第一次用：先下载
        }
        .presentationDetents([.medium])
    }
}
