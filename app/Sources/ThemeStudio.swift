import SwiftUI
import PhotosUI

/// 设置 → 外观 → 编辑外观：最上面一直有一块实时预览，下面分四栏（外观、聊天、页面、方案）。
/// 改的时候整个 App 跟着变；「取消」全部退回进来时的样子，「完成」才算数，中间能一步步撤销
struct ThemeStudio: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var tab = Tab.look
    @State private var naming = false
    @State private var planName = ""
    @State private var leaving = false

    enum Tab: String, CaseIterable { case look = "外观", chat = "聊天", pages = "页面", plans = "方案" }

    var body: some View {
        VStack(spacing: 0) {
            ThemePreview()
                .frame(height: 188)
                .padding(.horizontal, 16).padding(.top, 4)
            Picker("分栏", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("主题分栏")
                .padding(.horizontal, 16).padding(.vertical, 10)
            Group {
                switch tab {
                case .look: VStack(spacing: 0) { SeedStrip(); Tweak(sections: [.ground, .words, .accent, .feel]) }
                case .chat: Tweak(sections: [.mine, .theirs, .layout, .decor])
                case .pages: DecorStudio(embedded: true)
                case .plans: plans
                }
            }
            .frame(maxHeight: .infinity)
        }
        .background { Ground().ignoresSafeArea() }
        .navigationTitle("编辑外观").navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { if home.canRevertTweak { leaving = true } else { close(keep: false) } } }
            ToolbarItem(placement: .primaryAction) {
                Button("撤销", systemImage: "arrow.uturn.backward") { home.undoTweak() }.disabled(home.tweakSteps.isEmpty)
            }
            ToolbarItem(placement: .confirmationAction) { Button("完成") { close(keep: true) }.buttonStyle(.glassProminent).accessibilityIdentifier("主题完成") }
        }
        .confirmationDialog("放弃这次的更改？", isPresented: $leaving, titleVisibility: .visible) {
            Button("放弃更改", role: .destructive) { close(keep: false) }
            Button("继续编辑", role: .cancel) {}
        }
        .alert("保存为方案", isPresented: $naming) {
            TextField("方案名称", text: $planName)
            Button("保存") {
                let n = String(planName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
                planName = ""
                guard !n.isEmpty else { return }
                home.tweak { $0.name = n }
            }
            Button("取消", role: .cancel) { planName = "" }
        } message: { Text("保存后可以在「方案」里随时换回来，也可以分享给别人。") }
        .onAppear { home.startTweak(inChat: false) }
        .onDisappear { if home.tweaking, !home.tweakInChat { home.revertTweak(); home.endTweak() } }      // 没点「完成」就被关掉（比如整个设置被收起）：当作取消
    }

    private func close(keep: Bool) {
        if !keep { home.revertTweak() }
        home.endTweak()
        dismiss()
    }

    /// 方案：存过的样子，点一下换上（还在草稿里，「完成」才算）
    private var plans: some View {
        let saved: [Look] = {
            var seen = Set<String>()
            return home.savedLooks.reversed().filter { l in l.name.map { !$0.isEmpty && seen.insert($0).inserted } ?? false }
        }()
        return List {
          Group {
            Section {
                Button("保存为方案", systemImage: "square.and.arrow.down") { planName = home.look.name ?? ""; naming = true }
            }
            if !saved.isEmpty {
                Section("我的方案") {
                    ForEach(saved, id: \.name) { l in
                        Button { home.tweak { $0 = l.keeping($0) } } label: {      // 只换样子，页面装饰、通话这些自己的设置留着
                            HStack {
                                Circle().fill(LinearGradient(colors: Paint(l, dark: scheme == .dark).ground.map(\.color), startPoint: .top, endPoint: .bottom))
                                    .frame(width: 28, height: 28).overlay { Circle().strokeBorder(Color(.separator), lineWidth: 0.5) }
                                Text(l.name ?? "")
                                Spacer()
                                if home.look.name == l.name { Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityLabel("使用中") }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Section {
                Button("恢复默认外观", systemImage: "arrow.counterclockwise", role: .destructive) { home.tweak { $0 = Look().keeping($0) } }
            } footer: { Text("分享和导入主题在上一页「主题」里。") }
          }
          .themedRow()      // 行底跟着「表面」走
        }
        .modifier(Floor(bare: true))
    }
}

/// 外观栏最上面：一排主色。点一个，背景、气泡、按钮颜色一起配好（文字深浅自动保证看得清）；也能从照片里取色
private struct SeedStrip: View {
    @Environment(Home.self) private var home
    @Environment(\.colorScheme) private var scheme
    @State private var photo: PhotosPickerItem?
    @State private var picked: [RGB] = []      // 从照片里取到的几种颜色

    static let seeds = ["#E8DCC8", "#F2C9C4", "#C9D8E8", "#CFE3CF", "#D9CDEB", "#7A8B99", "#3E4A5C", "#2B2B2E"].compactMap { RGB($0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("主色").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 28)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Array((picked + SeedStrip.seeds).enumerated()), id: \.offset) { _, c in
                        Button { use(c) } label: {
                            Circle().fill(c.color).frame(width: 34, height: 34)
                                .overlay { Circle().strokeBorder(Color(.separator), lineWidth: 0.5) }
                                .padding(4)
                                .overlay { if isOn(c) { Circle().strokeBorder(Color.primary, lineWidth: 2) } }      // 现在用的是哪个
                        }
                        .buttonStyle(Press())
                        .accessibilityLabel("主色 " + c.hex)
                        .accessibilityAddTraits(isOn(c) ? .isSelected : [])
                    }
                    PhotosPicker(selection: $photo, matching: .images) {
                        Image(systemName: "photo").font(.body).frame(width: 34, height: 34)
                            .overlay { Circle().strokeBorder(Color(.separator), lineWidth: 0.5) }
                            .padding(4)
                    }
                    .accessibilityLabel("从照片取色")
                }
                .padding(.vertical, 2).padding(.horizontal, 24)
            }
        }
        .padding(.bottom, 6)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self) {
                    let found = await Task.detached { SeedStrip.colors(in: d) }.value
                    picked = found
                    if let first = found.first { use(first) }
                }
                photo = nil
            }
        }
    }

    /// 一个主色配一整套：浅色底就配浅的，深色模式下配深的；字的颜色交给 Paint 自动算，保证看得清
    /// 现在的底色是不是从这个主色配出来的
    private func isOn(_ c: RGB) -> Bool {
        guard let b = home.look.background?.first else { return false }
        return b == c.mix(.white, 0.55).hex || b == c.mix(.black, 0.72).hex
    }

    private func use(_ c: RGB) {
        let darkSeed = c.contrast(.white) > c.contrast(.black)
        let dark = scheme == .dark || darkSeed
        home.tweak { l in
            if dark {
                l.background = [c.mix(.black, 0.72).hex, c.mix(.black, 0.82).hex]
                l.my_bubble = c.mix(.black, 0.45).hex
            } else {
                l.background = [c.mix(.white, 0.55).hex, c.mix(.white, 0.25).hex]
                l.my_bubble = c.mix(.white, 0.35).hex
            }
            // 按钮、开关的颜色：保住主色的色相，提到够鲜艳（浅色主色直接压暗会发灰，开关看着像没开）
            l.accent = c.toned(vivid: max(0.55, min(c.vivid * 2.4, 0.8)), bright: dark ? 0.86 : 0.6).hex
            l.text = nil
            if l.ai_bubble != "none" { l.ai_bubble = nil }
        }
    }

    /// 照片里挑几种有代表性的颜色：缩成小图，按色相分桶，取最多的三桶
    nonisolated static func colors(in data: Data) -> [RGB] {
        guard let img = UIImage(data: data)?.cgImage else { return [] }
        let w = 24, h = 24
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ok = px.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return [] }
        var buckets: [Int: (n: Int, r: Double, g: Double, b: Double)] = [:]
        for i in 0..<(w * h) {
            let r = Double(px[i * 4]) / 255, g = Double(px[i * 4 + 1]) / 255, b = Double(px[i * 4 + 2]) / 255
            let mx = max(r, g, b), mn = min(r, g, b)
            var hue = 0.0
            if mx > mn {
                let d = mx - mn
                hue = mx == r ? (g - b) / d : mx == g ? 2 + (b - r) / d : 4 + (r - g) / d
                hue = (hue < 0 ? hue + 6 : hue) / 6
            }
            let key = mx - mn < 0.08 ? (mx > 0.5 ? 100 : 101) : Int(hue * 12)      // 灰的另算（亮灰、暗灰）
            let o = buckets[key] ?? (0, 0, 0, 0)
            buckets[key] = (o.n + 1, o.r + r, o.g + g, o.b + b)
        }
        return buckets.values.sorted { $0.n > $1.n }.prefix(3).map { RGB(r: $0.r / Double($0.n), g: $0.g / Double($0.n), b: $0.b / Double($0.n)) }
    }
}

/// 预览里的贴纸：用手指直接拖。拖的时候只是跟着动，松手才记成一步（能撤销）
private struct DragStickers: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    @State private var moving: (i: Int, x: Double, y: Double)?

    var body: some View {
        GeometryReader { g in
            ForEach(Array(paint.stickers.enumerated()), id: \.offset) { i, s in
                let x = moving?.i == i ? moving!.x : Double(s.x), y = moving?.i == i ? moving!.y : Double(s.y)
                StickerFace(sticker: { var t = s; t.turn = 0; return t }(), scale: 0.5)
                    .rotationEffect(.degrees(Double(s.turn)))
                    .contentShape(.rect)
                    .position(x: g.size.width * x, y: g.size.height * y)
                    .gesture(DragGesture(minimumDistance: 2)
                        .onChanged { v in
                            moving = (i, min(max(Double(v.location.x / g.size.width), 0.02), 0.98), min(max(Double(v.location.y / g.size.height), 0.02), 0.98))
                        }
                        .onEnded { _ in
                            if let m = moving, m.i < paint.stickers.count { home.tweak(animated: false) { $0.stickers?[m.i].x = m.x; $0.stickers?[m.i].y = m.y } }
                            moving = nil
                        })
            }
        }
    }
}

/// 主题页顶上的预览：底色或照片、两句对话、一个输入框，都用现在的颜色、字体、圆角
struct ThemePreview: View {
    @Environment(\.paint) private var paint
    @Environment(Home.self) private var home

    var body: some View {
        ZStack {
            Ground()
            VStack(alignment: .leading, spacing: 10) {
                mineLine
                if paint.avatar || paint.names { who }
                theirLine
                if paint.time == "group" { Text("22:41").font(.caption2).foregroundStyle(paint.ink.color.opacity(0.55)) }
                Spacer(minLength: 0)
                if !paint.flat { bar.glassEffect(in: .capsule) }
            }
            .padding(14).padding(.bottom, paint.flat ? 36 : 0)
            if !paint.stickers.isEmpty { DragStickers() }      // 贴纸在最上面：直接拖到想放的地方
            if paint.flat {      // 输入框选了「底栏」：贴着底一整条
                bar.padding(.horizontal, 6).background(.bar).frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .fontDesign(home.look.design)
        .clipShape(.rect(cornerRadius: 22, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color(.separator), lineWidth: 0.5) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("外观预览")
    }

    private var small: Double { paint.pad * 0.75 }

    private var bar: some View {
        HStack {
            Text("输入消息").font(.footnote).foregroundStyle(.secondary)
            Spacer()
            Image(systemName: paint.sendIcon.count > 2 ? paint.sendIcon : "arrow.up").font(.caption.weight(.bold)).foregroundStyle(.white)
                .frame(width: 24, height: 24).background(paint.accent.color, in: .circle)
        }
        .padding(.horizontal, 12).frame(height: 36)
    }

    private var mineLine: some View {
        Text("今晚想听点轻松的歌")
            .font(.subheadline).lineSpacing(paint.line).foregroundStyle(paint.mineInk.color)
            .padding(.horizontal, small).padding(.vertical, (small * 0.62).rounded())
            .background { BubbleFill(color: paint.mine.color, ink: paint.mineInk.color, pattern: paint.minePattern, corner: min(paint.corner, 18), style: paint.bubbleStyle, alpha: paint.alpha) }
            .frame(maxWidth: .infinity, alignment: paint.left ? .leading : .trailing)
    }

    private var who: some View {
        HStack(spacing: 5) {
            if paint.avatar, let m = home.mind ?? home.minds.first { Avatar(mind: m, side: 18) }
            else if paint.avatar { Circle().fill(.tint).frame(width: 18, height: 18) }      // 还没接 AI：放个圆点示意
            if paint.names { Text(home.mind?.name ?? "AI").font(.caption2.weight(.semibold)).foregroundStyle(paint.ink.color.opacity(0.6)) }
        }
    }

    private var theirLine: some View {
        Text("好呀，我把灯调暗一点，我们就坐在这里听一会儿。")
            .font(.subheadline).lineSpacing(paint.line).foregroundStyle(paint.theirInk.color)
            .padding(.horizontal, paint.theirs == nil ? 0 : small).padding(.vertical, paint.theirs == nil ? 0 : (small * 0.62).rounded())
            .background { if let c = paint.theirs { BubbleFill(color: c.color, ink: paint.theirInk.color, pattern: paint.theirPattern, corner: min(paint.corner, 18), style: paint.bubbleStyle, alpha: paint.alpha) } }
    }
}
