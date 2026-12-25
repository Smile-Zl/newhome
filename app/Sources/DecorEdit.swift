import SwiftUI
import PhotosUI

/// 在真页面上装饰：拖贴纸、捏大小、转角度，换背景照片。
/// 拖不准的时候：靠中线会吸住并轻震（可关）；点一下贴纸，下面出来一块面板，能一点点挪、调大小角度、调前后、删除。能撤销、能还原
struct DecorEditing: ViewModifier {
    @Environment(Home.self) private var home
    let page: String
    func body(content: Content) -> some View {
        let on = home.decorating == page
        // 摆贴纸那一层自己带顶栏、底栏（一套导航）。不能直接盖在页面上：页面本身在导航里，导航里再套一套，
        // 外面那套会被重置——聊天页刚推出来就退回首页。所以另起一层透明的全屏，底下的页面照样看得见
        content
            .background { BarFade(on: on) }      // 那一页自己的标题、按钮先隐去：装饰那层有自己的顶栏，叠在一起会重影
            .fullScreenCover(isPresented: Binding { home.decorating == page } set: { if !$0, home.decorating == page { home.endDecor() } }) {
                DecorEditor(page: page).presentationBackground(.clear).modifier(Follow())      // 深浅跟着 App 的外观，不跟系统
            }
            .toolbar(.hidden, for: .tabBar)      // 系统的标签条一直藏着（底下那一排是自己画的）
            .navigationBarBackButtonHidden(on)
            .interactiveDismissDisabled(on)
    }
}

/// 装饰某一页时，把那一页的顶栏遮掉（套一个空的遮罩，什么都露不出来）。
/// 不能收起顶栏，也不能把透明度调成 0：两样系统都当顶栏不在了，整页往上顶一截，贴纸的位置就跟平时对不上
private struct BarFade: UIViewRepresentable {
    let on: Bool
    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ v: Probe, context: Context) { v.want = on }
    static func dismantleUIView(_ v: Probe, coordinator: ()) { v.want = false }

    final class Probe: UIView {
        private weak var faded: UINavigationBar?
        private var was: UIView?      // 原来的遮罩，原样还回去（平常没有）
        var want = false { didSet { if want != oldValue { apply() } } }
        override func didMoveToWindow() { super.didMoveToWindow(); apply() }
        private func apply() {
            let now = want && window != nil ? bar() : nil
            if let f = faded, f !== now { f.mask = was; was = nil; faded = nil }      // 不装饰了、离开窗口、换了一套导航：先把旧的还回去
            if let b = now, faded == nil { was = b.mask; b.mask = UIView(); faded = b }
        }
        /// 往上找这一页所在的导航，拿它的顶栏
        private func bar() -> UINavigationBar? {
            var r: UIResponder? = self
            while let n = r {
                if let vc = n as? UIViewController, let nav = vc.navigationController { return nav.navigationBar }
                r = n.next
            }
            return nil
        }
    }
}

/// 只有某些情况才能装饰（比如作品首页能，资料库点进去的子页不能）
struct DecorIf: ViewModifier {
    let page: String?
    func body(content: Content) -> some View {
        if let page { content.decorEditing(page) } else { content }
    }
}

extension View {
    /// 这一页能在真页面上装饰
    func decorEditing(_ page: String) -> some View { modifier(DecorEditing(page: page)) }
}

/// 贴纸本身的样子（贴着的、正在拖的都用它）。scale：缩小预览里按比例画
struct StickerFace: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    let sticker: Sticker
    var scale: CGFloat = 1
    var body: some View {
        let side = CGFloat(sticker.size) * scale
        Group {
            if let t = sticker.text {
                Text(t).font(.system(size: side * 0.42, weight: .semibold, design: sticker.design)).fixedSize()
                    .foregroundStyle(sticker.color.flatMap { RGB($0) }.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(paint.ink.color))
            } else if sticker.mark.hasPrefix("sf:") {
                Image(systemName: String(sticker.mark.dropFirst(3))).resizable().scaledToFit().frame(width: side, height: side).foregroundStyle(.tint).symbolRenderingMode(.hierarchical)
            } else if sticker.mark.hasPrefix("pic:"), let d = home.picture(String(sticker.mark.dropFirst(4))), let img = UIImage(data: d) {
                Image(uiImage: img).resizable().scaledToFit().frame(width: side, height: side)
            } else {
                Text(sticker.mark).font(.system(size: side * 0.8))
            }
        }
        .modifier(Edge(on: sticker.border == true, width: max(1.5, side * 0.035)))
        .shadow(color: .black.opacity(sticker.shadow == true ? 0.28 : 0), radius: side * 0.05, y: side * 0.03)
        .rotationEffect(.degrees(Double(sticker.turn)))
    }
}

/// 白边：同一个形状染白，往八个方向各挪一点垫在底下
private struct Edge: ViewModifier {
    let on: Bool
    let width: CGFloat
    func body(content: Content) -> some View {
        if on {
            content.background {
                ZStack {
                    ForEach(0..<8, id: \.self) { i in
                        let a = Double(i) * .pi / 4
                        content.brightness(1).offset(x: cos(a) * width, y: sin(a) * width)
                    }
                }
            }
        } else { content }
    }
}

private struct DecorEditor: View {
    @Environment(Home.self) private var home
    let page: String
    @State private var picked: Int?
    @State private var inspecting = false      // 选中的那个的面板开着
    @State private var photo: PhotosPickerItem?
    @State private var cut: PhotosPickerItem?
    @State private var cutting: CutImage?
    @State private var asking = false
    @State private var mark = ""
    @State private var guides: (v: Bool, h: Bool) = (false, false)
    @AppStorage("decor.snap") private var snap = true      // 自动对齐：想随手摆就关掉
    @State private var spreading = false      // 「应用到所有页面」先问一声
    @State private var writing = false        // 加文字贴纸
    @State private var words = ""
    @State private var grounding = false      // 背景面板
    @Environment(\.paint) private var paint

    private var now: PageLook { home.look.allDecor[page] ?? PageLook() }
    private var list: [Sticker] { now.stickers ?? [] }

    /// 改这一页的装饰；已经不在装饰这一页了（点了完成、换了页）就不改
    private func change(_ f: (inout PageLook) -> Void) {
        guard home.decorating == page else { return }
        home.decor { l in
            var all = l.allDecor
            var p = all[page] ?? PageLook()
            f(&p)
            if p.stickers?.isEmpty == true { p.stickers = nil }
            all[page] = p.empty ? nil : p
            l.allDecor = all
        }
    }

    var body: some View {
        NavigationStack {
            GeometryReader { outer in      // 外面这层量顶栏多高（里面那层铺满全屏，量不到）
            GeometryReader { g in
                ZStack {
                    Color.black.opacity(0.06).contentShape(.rect).onTapGesture { picked = nil }      // 挡住下面的页面，点空处取消选中
                    // 顶栏底下垫一层磨砂，往下渐渐淡掉（跟系统的一样）：底下那页的字不再跟「装饰此页」叠在一起
                    VStack(spacing: 0) {
                        Rectangle().fill(.ultraThinMaterial)
                            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.7), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                            .frame(height: outer.safeAreaInsets.top + 16)
                        Spacer(minLength: 0)
                    }
                    .allowsHitTesting(false)
                    if guides.v { Rectangle().fill(.tint).frame(width: 1).frame(maxHeight: .infinity).position(x: g.size.width / 2, y: g.size.height / 2) }
                    if guides.h { Rectangle().fill(.tint).frame(height: 1).frame(maxWidth: .infinity).position(x: g.size.width / 2, y: g.size.height / 2) }
                    ForEach(Array(list.enumerated()), id: \.offset) { i, s in
                        Handle(sticker: s, area: g.size, selected: picked == i, snap: snap,
                               pick: { picked = i },
                               open: { picked = i; if !grounding { inspecting = true } },      // 背景面板开着：先不弹贴纸面板
                               guides: { guides = $0 },
                               commit: { x, y, size, turn in change { l in
                                   guard var t = l.stickers?[i] else { return }
                                   t.x = min(max(x, 0), 1); t.y = min(max(y, 0), 1); t.size = min(max(size, 24), 160); t.turn = min(max(turn, -180), 180)
                                   l.stickers?[i] = t
                               } })
                    }
                }
            }
            .ignoresSafeArea()
            }
            .navigationTitle("装饰此页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar, .bottomBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { picked = nil; home.endDecor() }.buttonStyle(.glassProminent)
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    if page != "chat" {      // 聊天页的背景在「编辑外观」里调，这里只摆贴纸
                        Button("背景", systemImage: "photo") { picked = nil; grounding = true }
                        Spacer()
                    }
                    Menu {
                        Button("Emoji", systemImage: "face.smiling") { asking = true }
                        Button("文字", systemImage: "textformat") { writing = true }
                        PhotosPicker(selection: $cut, matching: .images) { Label("从照片抠图", systemImage: "scissors") }
                    } label: { Label("添加贴纸", systemImage: "plus") }
                    .disabled(list.count >= 12)
                    if page == "call" {      // 通话界面自己的样子
                        Spacer()
                        Menu {
                            Picker("样式", selection: Binding { paint.callStyle } set: { v in home.restyle { $0.call_style = v == "orb" ? nil : v } }) {
                                Text("圆形").tag("orb"); Text("动态头像").tag("avatar"); Text("极简").tag("minimal")
                            }
                            Picker("背景", selection: Binding { paint.callGround } set: { v in home.restyle { $0.call_ground = v == "theme" ? nil : v } }) {
                                Text("跟随聊天").tag("theme"); Text("深色").tag("dark"); Text("系统").tag("plain")
                            }
                            Toggle("显示字幕", isOn: Binding { paint.callWords } set: { v in home.restyle { $0.call_words = v ? nil : false } })
                        } label: { Label("通话样式", systemImage: "slider.horizontal.3") }
                    }
                    Spacer()
                    Button("撤销", systemImage: "arrow.uturn.backward") { home.undoDecor(); picked = nil }.disabled(!home.canUndoDecor)
                    Spacer()
                    Menu {
                        Toggle("自动对齐", systemImage: "dot.squareshape.split.2x2", isOn: $snap)
                        Button("还原本次更改", systemImage: "arrow.counterclockwise") { home.revertDecor(); picked = nil }
                            .disabled(home.decorStart.map { Dress($0) } == Dress(home.look))
                        if page != "chat" {
                            Button("应用到所有页面", systemImage: "square.on.square") { spreading = true }
                                .disabled(now.empty)
                        }
                        Button(page == "chat" ? "移除全部贴纸" : page == "past" ? "恢复跟随首页" : "恢复跟随整体", systemImage: page == "chat" ? "trash" : "arrow.counterclockwise", role: .destructive) { change { $0 = PageLook() }; picked = nil }
                            .disabled(now.empty)
                    } label: { Label("更多", systemImage: "ellipsis.circle") }
                }
            }
            .containerBackground(.clear, for: .navigation)
            .sheet(isPresented: Binding { inspecting && picked != nil && (picked ?? 0) < list.count } set: { if !$0 { inspecting = false } }) { inspector }
        }
        .sensoryFeedback(.alignment, trigger: guides.v || guides.h) { _, on in on }
        .confirmationDialog("应用到所有页面？", isPresented: $spreading, titleVisibility: .visible) {
            Button("应用到所有页面") { spread() }
        } message: { Text("首页、对话、作品、记忆和通话页面都将使用此页面的背景照片和贴纸，之后仍可单独修改每个页面。") }
        .alert("添加文字", isPresented: $writing) {
            TextField("例如 今天也要好好吃饭", text: $words)
            Button("添加") {
                let t = String(words.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
                words = ""
                guard !t.isEmpty else { return }
                change { $0.stickers = Array((($0.stickers ?? []) + [Sticker(mark: "txt:" + t, x: 0.5, y: 0.5, size: 56)]).prefix(12)) }
                picked = list.count - 1
            }
            Button("取消", role: .cancel) { words = "" }
        }
        .sheet(isPresented: $grounding) { groundPanel }
        .alert("添加 Emoji", isPresented: $asking) {
            TextField("例如 🌙", text: $mark)
            Button("添加") { add() }
            Button("取消", role: .cancel) { mark = "" }
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self), let small = await Task.detached(operation: { Home.slim(d, side: 1600) }).value,
                   photo == item, home.decorating == page, let name = home.keepPicture(small) { change { $0.photo = name; $0.colors = nil } }      // 读的时候又挑了别的、装饰完了：这张不要了
                if photo == item { photo = nil }
            }
        }
        .onChange(of: cut) { _, item in
            guard let item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self), let img = await Task.detached(operation: { Home.shrink(d) }).value, cut == item { cutting = CutImage(image: img) }
                if cut == item { cut = nil }
            }
        }
        .sheet(item: $cutting) { c in
            CutoutSheet(image: c.image) { png in
                guard home.decorating == page, let name = home.keepCutout(png) else { return }
                change { $0.stickers = Array((($0.stickers ?? []) + [Sticker(mark: "pic:" + name, x: 0.5, y: 0.5, size: 120)]).prefix(12)) }
                picked = list.count - 1
            }
        }
    }

    /// 选中一个贴纸：下面出来的面板（还能隔着它拖上面的页面）
    @ViewBuilder private var inspector: some View {
        if let i = picked, i < list.count {
            let s = list[i]
            NavigationStack {
                Form {
                  Group {
                    Section {
                        LabeledContent("大小") {
                            Slider(value: Binding { Double(s.size) } set: { v in change { $0.stickers?[i].size = Int(v) } }, in: 24...160, step: 2)
                        }
                        LabeledContent("角度") {
                            Slider(value: Binding { Double(s.turn) } set: { v in change { $0.stickers?[i].turn = Int(v) } }, in: -180...180, step: 1)
                        }
                    }
                    Section {
                        if s.text != nil {
                            TextField("文字", text: Binding { s.text ?? "" } set: { v in
                                let t = String(v.prefix(40)); if !t.isEmpty { change { $0.stickers?[i].mark = "txt:" + t } }
                            })
                            ColorPicker("颜色", selection: Binding { s.color.flatMap { RGB($0) }?.color ?? paint.ink.color } set: { c in change { $0.stickers?[i].color = AppGlyph.hex(c) } }, supportsOpacity: false)
                            Picker("字体", selection: Binding { s.font ?? "plain" } set: { v in change { $0.stickers?[i].font = v == "plain" ? nil : v } }) {
                                Text("默认").tag("plain"); Text("圆体").tag("round"); Text("衬线").tag("serif"); Text("等宽").tag("mono")
                            }
                        }
                        Toggle("白边", isOn: Binding { s.border == true } set: { v in change { $0.stickers?[i].border = v ? true : nil } })
                        Toggle("阴影", isOn: Binding { s.shadow == true } set: { v in change { $0.stickers?[i].shadow = v ? true : nil } })
                    }
                    Section(header: Text("微调位置").head()) {
                        HStack {
                            Spacer()
                            nudge("arrow.left", String(localized: "左移")) { (max(0, $0 - 0.005), $1) }
                            nudge("arrow.up", String(localized: "上移")) { ($0, max(0, $1 - 0.005)) }
                            nudge("arrow.down", String(localized: "下移")) { ($0, min(1, $1 + 0.005)) }
                            nudge("arrow.right", String(localized: "右移")) { (min(1, $0 + 0.005), $1) }
                            Spacer()
                        }
                    }
                    Section {
                        HStack {
                            layer(String(localized: "置于底层"), "square.3.layers.3d.bottom.filled", to: 0, disabled: i == 0)
                            layer(String(localized: "下移一层"), "square.2.layers.3d.bottom.filled", to: i - 1, disabled: i == 0)
                            Spacer()
                            Text("第 \(i + 1) / \(list.count) 层").font(.ui(.subheadline)).foregroundStyle(.secondary).monospacedDigit()
                            Spacer()
                            layer(String(localized: "上移一层"), "square.2.layers.3d.top.filled", to: i + 1, disabled: i == list.count - 1)
                            layer(String(localized: "置于顶层"), "square.3.layers.3d.top.filled", to: list.count - 1, disabled: i == list.count - 1)
                        }
                    } header: { Text("层级").head() } footer: { Text("背景照片始终在最底层。").foot() }
                    Section {
                        Button("删除贴纸", systemImage: "trash", role: .destructive) { change { $0.stickers?.remove(at: i) }; picked = nil }
                    }
                  }
                  .themedRow()      // 行底跟着「表面」走
                }
                .modifier(Floor(page: ""))      // 只跟主题：不带哪一页的装饰
                .navigationTitle("贴纸")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { picked = nil } } }
            }
            .presentationDetents([.height(340)])      // 只开这么高：上面的贴纸一直看得见
            .presentationBackgroundInteraction(.enabled(upThrough: .height(340)))
            .presentationDragIndicator(.visible)
        }
    }

    /// 把选中的这个挪到第几层
    private func layer(_ name: String, _ icon: String, to: Int, disabled: Bool) -> some View {
        Button(name, systemImage: icon) {
            guard let i = picked, i < list.count, to >= 0, to < list.count, to != i else { return }
            change { l in
                guard var all = l.stickers, i < all.count else { return }
                let s = all.remove(at: i)
                all.insert(s, at: min(to, all.count))
                l.stickers = all
            }
            picked = to
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .frame(width: 44, height: 44)
        .disabled(disabled)
    }

    private func nudge(_ icon: String, _ name: String, _ move: @escaping (Double, Double) -> (Double, Double)) -> some View {
        Button(name, systemImage: icon) {
            guard let i = picked, i < list.count else { return }
            let (x, y) = move(list[i].x, list[i].y)
            change { $0.stickers?[i].x = x; $0.stickers?[i].y = y }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.bordered)
        .buttonBorderShape(.circle)
        .frame(width: 52, height: 44)
        .buttonRepeatBehavior(.enabled)      // 按住一直挪
    }

    /// 不调的时候照片上蒙多少：对话列表的字不压在照片上，不蒙
    private var veil: Int { page == "past" ? 0 : 35 }

    /// 背景面板：跟随整体、照片（模糊、蒙层）、纯色、渐变。开着的时候还能看到底下的页面跟着变
    private var groundPanel: some View {
        let kind = now.photo != nil ? "photo" : (now.colors ?? []).count > 1 ? "gradient" : (now.colors ?? []).count == 1 ? "solid" : "none"
        let c = (now.colors ?? []).compactMap { RGB($0) }
        func color(_ i: Int) -> Binding<Color> {
            Binding { (i < c.count ? c[i] : paint.ground[min(i, 2)]).color } set: { v in
                change { p in var all = p.colors ?? []; while all.count <= i { all.append(all.last ?? AppGlyph.hex(v)) }; all[i] = AppGlyph.hex(v); p.colors = all }
            }
        }
        return NavigationStack {
            Form {
              Group {
                Section {
                    Picker("背景", selection: Binding { kind } set: { v in
                        change { p in
                            switch v {
                            case "none": p.photo = nil; p.colors = nil
                            case "solid": p.photo = nil; p.colors = [c.first.map { AppGlyph.hex($0.color) } ?? AppGlyph.hex(paint.ground[1].color)]
                            case "gradient": p.photo = nil; p.colors = c.count > 1 ? p.colors : [AppGlyph.hex(paint.ground[0].color), AppGlyph.hex(paint.ground[2].color)]
                            default: break
                            }
                        }
                    }) {
                        Text(page == "past" ? "跟随首页" : "跟随整体").tag("none"); Text("纯色").tag("solid"); Text("渐变").tag("gradient")
                        if now.photo != nil { Text("照片").tag("photo") }
                    }
                    .pickerStyle(.segmented)
                    PhotosPicker(selection: $photo, matching: .images) { Label(now.photo == nil ? "使用照片" : "更换照片", systemImage: "photo.on.rectangle") }
                }
                if kind == "solid" { Section { ColorPicker("颜色", selection: color(0), supportsOpacity: false) } }
                if kind == "gradient" {
                    Section {
                        ColorPicker("上", selection: color(0), supportsOpacity: false)
                        ColorPicker("下", selection: color(1), supportsOpacity: false)
                    }
                }
                if kind == "photo" {
                    Section {
                        LabeledContent("模糊") { Slider(value: Binding { Double(now.blur ?? 0) } set: { v in change { $0.blur = Int(v) == 0 ? nil : Int(v) } }, in: 0...30, step: 1) }
                        LabeledContent("遮罩") { Slider(value: Binding { Double(now.dim ?? veil) } set: { v in change { $0.dim = Int(v) == veil ? nil : Int(v) } }, in: 0...80, step: 1) }
                        Button("移除照片", systemImage: "trash", role: .destructive) { change { $0.photo = nil; $0.blur = nil; $0.dim = nil } }
                    } footer: { Text("遮罩可使照片上的文字更清晰。").foot() }
                }
              }
              .themedRow()      // 行底跟着「表面」走
            }
            .modifier(Floor(page: ""))
            .navigationTitle("背景").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { grounding = false } } }
        }
        .presentationDetents([.height(360)])      // 只开这么高：上面的页面一直看得见
        .presentationBackgroundInteraction(.enabled(upThrough: .height(360)))
        .presentationDragIndicator(.visible)
    }

    /// 这一页的背景和贴纸，给每一页都来一份（之后每页还能单独改）
    private func spread() {
        guard home.decorating == page else { return }
        let mine = now
        home.decor { l in
            var all = l.decor ?? [:]
            for (key, _) in DecorStudio.names { all[key] = mine }
            l.decor = all
        }
        picked = nil
    }

    private func add() {
        let m = String(mark.trimmingCharacters(in: .whitespaces).prefix(8))
        mark = ""
        guard !m.isEmpty else { return }
        change { $0.stickers = Array((($0.stickers ?? []) + [Sticker(mark: m, x: 0.5, y: 0.5, size: 64)]).prefix(12)) }
        picked = list.count - 1
    }
}

/// 一个能拖、能捏、能转的贴纸：拖的时候靠近中线吸住
private struct Handle: View {
    let sticker: Sticker
    let area: CGSize
    let selected: Bool
    var snap = true
    let pick: () -> Void
    var open: () -> Void = {}
    let guides: ((v: Bool, h: Bool)) -> Void
    let commit: (Double, Double, Int, Int) -> Void
    @State private var move = CGSize.zero
    @State private var zoom: CGFloat = 1
    @State private var spin: Angle = .zero
    @State private var dragging = false
    @GestureState private var held = false      // 手指还在上面：被来电打断的不走 onEnded，靠它收拾
    @GestureState private var pinched = false

    /// 拖到哪了：只在拖的时候吸（停着、用箭头微调时不吸，不然挪一点点会被拉回中线）
    private func spot(_ t: CGSize, active: Bool) -> (x: Double, y: Double, v: Bool, h: Bool) {
        var x = (area.width * sticker.x + t.width) / max(area.width, 1)
        var y = (area.height * sticker.y + t.height) / max(area.height, 1)
        let snapX = active && snap && abs(x - 0.5) * area.width < 8, snapY = active && snap && abs(y - 0.5) * area.height < 8
        if snapX { x = 0.5 }
        if snapY { y = 0.5 }
        return (min(max(x, 0), 1), min(max(y, 0), 1), snapX, snapY)
    }

    /// 角度绕一圈回到 -180 到 180
    private static func wrap(_ d: Double) -> Int {
        var t = d.truncatingRemainder(dividingBy: 360)
        if t > 180 { t -= 360 }
        if t < -180 { t += 360 }
        return Int(t.rounded())
    }

    var body: some View {
        let p = spot(move, active: dragging)
        StickerFace(sticker: sticker)
            .scaleEffect(zoom)
            .rotationEffect(spin)
            .padding(10)
            .overlay { if selected { RoundedRectangle(cornerRadius: 10).strokeBorder(.tint, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])) } }
            .contentShape(.rect)
            .position(x: area.width * p.x, y: area.height * p.y)
            .gesture(
                DragGesture(minimumDistance: 2)
                    .updating($held) { _, state, _ in state = true }
                    .onChanged { v in
                        if !dragging { dragging = true; pick() }
                        move = v.translation
                        let s = spot(v.translation, active: true)
                        guides((s.v, s.h))
                    }
                    .onEnded { v in
                        let s = spot(v.translation, active: true)
                        move = .zero
                        dragging = false
                        guides((false, false))
                        commit(s.x, s.y, sticker.size, sticker.turn)
                    }
            )
            .simultaneousGesture(      // 捏和转一起算，松手时一次存（不会一个盖掉另一个）
                MagnifyGesture().simultaneously(with: RotateGesture())
                    .updating($pinched) { _, state, _ in state = true }
                    .onChanged { v in
                        zoom = v.first?.magnification ?? 1
                        spin = v.second?.rotation ?? .zero
                    }
                    .onEnded { v in
                        let size = Int((CGFloat(sticker.size) * (v.first?.magnification ?? 1)).rounded())
                        let turn = Handle.wrap(Double(sticker.turn) + (v.second?.rotation.degrees ?? 0))
                        zoom = 1
                        spin = .zero
                        commit(sticker.x, sticker.y, min(max(size, 24), 160), turn)
                    }
            )
            .onChange(of: held) { _, now in if !now, dragging { move = .zero; dragging = false; guides((false, false)) } }
            .onChange(of: pinched) { _, now in if !now { zoom = 1; spin = .zero } }
            .onTapGesture { open() }
            .accessibilityLabel("贴纸")
            .accessibilityAddTraits(.isButton)
    }
}

/// 装饰时动得到的几样：各页的背景和贴纸，通话页的样式、背景、字幕。撤销、还原都照它
struct Dress: Equatable {
    let pages: [String: PageLook]
    let style: String?, ground: String?
    let words: Bool?

    init(_ l: Look) { (pages, style, ground, words) = (l.allDecor, l.call_style, l.call_ground, l.call_words) }
    func on(_ l: Look) -> Look {
        var l = l
        (l.allDecor, l.call_style, l.call_ground, l.call_words) = (pages, style, ground, words)
        return l
    }
}

extension Home {
    /// 进到某一页的装饰：记下进来时的样子（还原用）
    func startDecor(_ page: String) {
        if decorating != nil { endDecor() }
        endTweak()
        decorStart = look
        decorSteps = []
        decorPushed = false
        var t = Transaction()
        t.disablesAnimations = true      // 那一层直接出现，不从底下滑上来（看着跟盖在页面上一样）
        withTransaction(t) { decorating = page }
    }

    /// 改一下（不走换样子的转场，拖的时候才跟手）。撤销只记各页装饰那一块，别的设置不跟着退
    func decor(_ change: (inout Look) -> Void) {
        var l = look
        change(&l)
        guard l != look else { return }
        if Dress(l) != Dress(look) { decorSteps.append(Dress(look)) }
        setLook(l, pushed: &decorPushed)
    }

    var canUndoDecor: Bool { !decorSteps.isEmpty }

    func undoDecor() {
        guard let last = decorSteps.popLast() else { return }
        setLook(last.on(look), pushed: &decorPushed)
    }

    func revertDecor() {
        guard let s = decorStart, Dress(s) != Dress(look) else { return }
        decorSteps.append(Dress(look))
        setLook(Dress(s).on(look), pushed: &decorPushed)
    }

    /// 去聊天页上摆贴纸：设置、主题页开着就先收起，聊天页出来了再进装饰（真页面上拖，比小预览好摆）
    func decorateChat() {
        bit = nil
        styling = false      // 外观页是从聊天里升上来的：收起它，摆贴纸的那层才露得出来
        endTweak()      // 这次调的先算数
        if looking, !switching { startDecor("chat"); return }      // 已经在聊天页上
        decorPage("chat")      // 设置开着：App 那边等它收干净了再开聊天、再进装饰（一边收一边推，推的那下会被吞掉，人就落回首页）
    }

    func endDecor() {
        guard decorating != nil else { return }
        finishLooks(pushed: decorPushed)
        decorPushed = false
        decorSteps = []
        decorStart = nil
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { decorating = nil }
    }
}
