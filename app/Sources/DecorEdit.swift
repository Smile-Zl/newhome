import SwiftUI
import PhotosUI

/// 在真页面上装饰：拖贴纸、捏大小、转角度，换背景照片。
/// 拖不准的时候：靠中线会吸住并轻震（可关）；点一下贴纸，下面出来一块面板，能一点点挪、调大小角度、调前后、删除。能撤销、能还原
struct DecorEditing: ViewModifier {
    @Environment(Home.self) private var home
    let page: String
    func body(content: Content) -> some View {
        let on = home.decorating == page
        content
            .overlay { if on { DecorEditor(page: page).transition(.opacity) } }
            .toolbar(on ? .hidden : .automatic, for: .tabBar)
            .navigationBarBackButtonHidden(on)
            .interactiveDismissDisabled(on)
            .onDisappear { if home.decorating == page { home.endDecor() } }      // 离开这一页：改的照样存下
    }
}

extension View {
    /// 这一页能在真页面上装饰
    func decorEditing(_ page: String) -> some View { modifier(DecorEditing(page: page)) }
}

/// 贴纸本身的样子（贴着的、正在拖的都用它）。scale：缩小预览里按比例画
struct StickerFace: View {
    @Environment(Home.self) private var home
    let sticker: Sticker
    var scale: CGFloat = 1
    var body: some View {
        let side = CGFloat(sticker.size) * scale
        Group {
            if sticker.mark.hasPrefix("sf:") {
                Image(systemName: String(sticker.mark.dropFirst(3))).resizable().scaledToFit().frame(width: side, height: side).foregroundStyle(.tint).symbolRenderingMode(.hierarchical)
            } else if sticker.mark.hasPrefix("pic:"), let d = home.picture(String(sticker.mark.dropFirst(4))), let img = UIImage(data: d) {
                Image(uiImage: img).resizable().scaledToFit().frame(width: side, height: side)
            } else {
                Text(sticker.mark).font(.system(size: side * 0.8))
            }
        }
        .rotationEffect(.degrees(Double(sticker.turn)))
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
    @Environment(\.paint) private var paint

    private var now: PageLook { home.look.decor?[page] ?? PageLook() }
    private var list: [Sticker] { now.stickers ?? [] }

    /// 改这一页的装饰；已经不在装饰这一页了（点了完成、换了页）就不改
    private func change(_ f: (inout PageLook) -> Void) {
        guard home.decorating == page else { return }
        home.decor { l in
            var all = l.decor ?? [:]
            var p = all[page] ?? PageLook()
            f(&p)
            if p.stickers?.isEmpty == true { p.stickers = nil }
            all[page] = p.empty ? nil : p
            l.decor = all.isEmpty ? nil : all
        }
    }

    var body: some View {
        NavigationStack {
            GeometryReader { g in
                ZStack {
                    Color.black.opacity(0.06).contentShape(.rect).onTapGesture { picked = nil }      // 挡住下面的页面，点空处取消选中
                    if guides.v { Rectangle().fill(.tint).frame(width: 1).frame(maxHeight: .infinity).position(x: g.size.width / 2, y: g.size.height / 2) }
                    if guides.h { Rectangle().fill(.tint).frame(height: 1).frame(maxWidth: .infinity).position(x: g.size.width / 2, y: g.size.height / 2) }
                    ForEach(Array(list.enumerated()), id: \.offset) { i, s in
                        Handle(sticker: s, area: g.size, selected: picked == i, snap: snap,
                               pick: { picked = i },
                               open: { picked = i; inspecting = true },
                               guides: { guides = $0 },
                               commit: { x, y, size, turn in change { $0.stickers?[i] = Sticker(mark: s.mark, x: x, y: y, size: size, turn: turn) } })
                    }
                }
            }
            .ignoresSafeArea()
            .navigationTitle("装饰此页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar, .bottomBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("还原") { home.revertDecor(); picked = nil }.disabled(home.decorStart?.decor == home.look.decor)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { picked = nil; home.endDecor() }.buttonStyle(.glassProminent)
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Menu {
                        PhotosPicker(selection: $photo, matching: .images) { Label(now.photo == nil ? "选择照片" : "更换照片", systemImage: "photo.on.rectangle") }
                        if now.photo != nil { Button("移除照片", systemImage: "trash", role: .destructive) { change { $0.photo = nil } } }
                    } label: { Label("背景", systemImage: "photo") }
                    Spacer()
                    Menu {
                        Button("Emoji", systemImage: "face.smiling") { asking = true }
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
                    Button(snap ? "关闭自动对齐" : "开启自动对齐", systemImage: snap ? "dot.squareshape.split.2x2" : "squareshape.dotted.split.2x2") { snap.toggle() }
                        .tint(snap ? Color.accentColor : Color.secondary)
                }
            }
            .containerBackground(.clear, for: .navigation)
            .sheet(isPresented: Binding { inspecting && picked != nil && (picked ?? 0) < list.count } set: { if !$0 { inspecting = false } }) { inspector }
        }
        .sensoryFeedback(.alignment, trigger: guides.v || guides.h) { _, on in on }
        .alert("添加 Emoji", isPresented: $asking) {
            TextField("例如 🌙", text: $mark)
            Button("添加") { add() }
            Button("取消", role: .cancel) { mark = "" }
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self), let small = await Task.detached(operation: { Home.slim(d) }).value, let name = home.keepPicture(small) { change { $0.photo = name } }
                photo = nil
            }
        }
        .onChange(of: cut) { _, item in
            guard let item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self), let img = await Task.detached(operation: { Home.shrink(d) }).value { cutting = CutImage(image: img) }
                cut = nil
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
                    Section {
                        LabeledContent("大小") {
                            Slider(value: Binding { Double(s.size) } set: { v in change { $0.stickers?[i].size = Int(v) } }, in: 24...160, step: 2)
                        }
                        LabeledContent("角度") {
                            Slider(value: Binding { Double(s.turn) } set: { v in change { $0.stickers?[i].turn = Int(v) } }, in: -180...180, step: 1)
                        }
                    }
                    Section("微调位置") {
                        HStack {
                            Spacer()
                            nudge("arrow.left", "左移") { (max(0, $0 - 0.005), $1) }
                            nudge("arrow.up", "上移") { ($0, max(0, $1 - 0.005)) }
                            nudge("arrow.down", "下移") { ($0, min(1, $1 + 0.005)) }
                            nudge("arrow.right", "右移") { (min(1, $0 + 0.005), $1) }
                            Spacer()
                        }
                    }
                    Section {
                        HStack {
                            layer("置于底层", "square.3.layers.3d.bottom.filled", to: 0, disabled: i == 0)
                            layer("下移一层", "square.2.layers.3d.bottom.filled", to: i - 1, disabled: i == 0)
                            Spacer()
                            Text("第 \(i + 1) / \(list.count) 层").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                            Spacer()
                            layer("上移一层", "square.2.layers.3d.top.filled", to: i + 1, disabled: i == list.count - 1)
                            layer("置于顶层", "square.3.layers.3d.top.filled", to: list.count - 1, disabled: i == list.count - 1)
                        }
                    } header: { Text("层级") } footer: { Text("背景照片始终在最底层。") }
                    Section {
                        Button("删除贴纸", systemImage: "trash", role: .destructive) { change { $0.stickers?.remove(at: i) }; picked = nil }
                    }
                }
                .modifier(Floor(page: ""))      // 只跟主题：不带哪一页的装饰
                .navigationTitle("贴纸")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { picked = nil } } }
            }
            .presentationDetents([.height(340), .large])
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
            .onTapGesture { open() }
            .accessibilityLabel("贴纸")
            .accessibilityAddTraits(.isButton)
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
        withAnimation(Motion.pick(Motion.fade)) { decorating = page }
    }

    /// 改一下（不走换样子的转场，拖的时候才跟手）。撤销只记各页装饰那一块，别的设置不跟着退
    func decor(_ change: (inout Look) -> Void) {
        var l = look
        change(&l)
        guard l != look else { return }
        if l.decor != look.decor { decorSteps.append(look.decor ?? [:]) }
        setLook(l, pushed: &decorPushed)
    }

    var canUndoDecor: Bool { !decorSteps.isEmpty }

    func undoDecor() {
        guard let last = decorSteps.popLast() else { return }
        var l = look
        l.decor = last.isEmpty ? nil : last
        setLook(l, pushed: &decorPushed)
    }

    func revertDecor() {
        guard let s = decorStart, s.decor != look.decor else { return }
        decorSteps.append(look.decor ?? [:])
        var l = look
        l.decor = s.decor
        setLook(l, pushed: &decorPushed)
    }

    func endDecor() {
        guard decorating != nil else { return }
        finishLooks(pushed: decorPushed)
        decorPushed = false
        decorSteps = []
        decorStart = nil
        withAnimation(Motion.pick(Motion.fade)) { decorating = nil }
    }
}
