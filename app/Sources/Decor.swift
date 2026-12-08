import SwiftUI
import PhotosUI
import Vision
import CoreImage

/// 贴在聊天背景上的小东西：emoji、苹果的符号，或者从照片里抠出来的
nonisolated struct Sticker: Codable, Equatable, Hashable, Sendable {
    var mark: String       // 「🌙」这种 emoji；sf:star.fill 是苹果符号；pic:文件名 是抠出来的图
    var x: Double          // 0 到 1，从左到右
    var y: Double          // 0 到 1，从上到下
    var size: Int          // 24 到 160
    var turn: Int = 0      // 歪一点：-45 到 45 度

    init(mark: String, x: Double, y: Double, size: Int, turn: Int = 0) {
        (self.mark, self.x, self.y, self.size, self.turn) = (mark, min(max(x, 0), 1), min(max(y, 0), 1), min(max(size, 24), 160), min(max(turn, -45), 45))
    }

    /// AI 写来的，认得的留下
    init?(_ d: [String: Any]) {
        guard let m = (d["mark"] as? String)?.trimmingCharacters(in: .whitespaces), !m.isEmpty, m.count <= 60, !m.hasPrefix("pic:") else { return nil }
        func num(_ k: String, _ v: Double) -> Double { (d[k] as? NSNumber)?.doubleValue ?? (d[k] as? String).flatMap(Double.init) ?? v }
        self.init(mark: m, x: num("x", 0.85), y: num("y", 0.15), size: Int(num("size", 56)), turn: Int(num("turn", 0)))
    }
}

/// 气泡上的花纹
enum Pattern: String, CaseIterable {
    case plain, dots, stripes, grid, paper, hearts, stars
    var title: String { ["plain": "纯色", "dots": "圆点", "stripes": "条纹", "grid": "格子", "paper": "纸纹", "hearts": "小心心", "stars": "星星"][rawValue] ?? rawValue }
}

/// 气泡的底：颜色上叠一层花纹（花纹用字的颜色、很淡，不挡字）
struct BubbleFill: View {
    let color: Color
    let ink: Color
    let pattern: String?
    let corner: Double

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner)
        shape.fill(color)
            .overlay {
                if let p = pattern.flatMap(Pattern.init), p != .plain {
                    Canvas { ctx, size in BubbleFill.draw(p, in: &ctx, size: size, ink: ink) }
                        .clipShape(shape)
                        .allowsHitTesting(false)
                }
            }
    }

    static func draw(_ p: Pattern, in ctx: inout GraphicsContext, size: CGSize, ink: Color) {
        let faint = GraphicsContext.Shading.color(ink.opacity(0.09))
        switch p {
        case .dots:
            for x in stride(from: 6.0, to: size.width, by: 14) { for y in stride(from: 6.0, to: size.height, by: 14) { ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 3.5, height: 3.5)), with: faint) } }
        case .stripes:
            var path = Path()
            for x in stride(from: -size.height, to: size.width, by: 10) { path.move(to: CGPoint(x: x, y: size.height)); path.addLine(to: CGPoint(x: x + size.height, y: 0)) }
            ctx.stroke(path, with: faint, lineWidth: 3)
        case .grid:
            var path = Path()
            for x in stride(from: 0.0, to: size.width, by: 12) { path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height)) }
            for y in stride(from: 0.0, to: size.height, by: 12) { path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y)) }
            ctx.stroke(path, with: faint, lineWidth: 0.8)
        case .paper:
            var r = SystemRandomNumberGenerator()
            for _ in 0..<Int(size.width * size.height / 40) {
                let pt = CGPoint(x: .random(in: 0...size.width, using: &r), y: .random(in: 0...size.height, using: &r))
                ctx.fill(Path(ellipseIn: CGRect(origin: pt, size: CGSize(width: 1.2, height: 1.2))), with: faint)
            }
        case .hearts, .stars:
            let s = ctx.resolve(Text(p == .hearts ? "♥" : "★").font(.system(size: 9)).foregroundStyle(ink.opacity(0.12)))
            for (i, x) in stride(from: 8.0, to: size.width, by: 18).enumerated() {
                for (j, y) in stride(from: 8.0, to: size.height, by: 16).enumerated() { ctx.draw(s, at: CGPoint(x: x + ((i + j) % 2 == 0 ? 0 : 5), y: y)) }
            }
        case .plain: break
        }
    }
}

/// 一页的装饰：自己的照片当背景，贴纸
nonisolated struct PageLook: Codable, Equatable, Sendable {
    var photo: String?
    var stickers: [Sticker]?
    var empty: Bool { photo == nil && (stickers ?? []).isEmpty }
    static let pages: Set<String> = ["home", "past", "works", "notes", "settings", "call"]
}

/// 设置 → 外观 → 页面装饰：挑一页，看着预览改背景、贴纸和这一页自己的选项
struct DecorStudio: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    @State private var page = "home"
    @State private var mark = ""
    @State private var photo: PhotosPickerItem?
    @State private var cut: PhotosPickerItem?

    static let names: [(String, String)] = [("home", "首页"), ("past", "对话"), ("works", "作品"), ("notes", "记忆"), ("settings", "设置"), ("call", "通话")]

    private func change(_ f: (inout PageLook) -> Void) {
        home.restyle { l in
            var all = l.decor ?? [:]
            var p = all[page] ?? PageLook()
            f(&p)
            if p.stickers?.isEmpty == true { p.stickers = nil }
            all[page] = p.empty ? nil : p
            l.decor = all.isEmpty ? nil : all
        }
    }

    var body: some View {
        let now = home.look.decor?[page] ?? PageLook()
        let list = now.stickers ?? []
        Form {
            Section {
                Picker("页面", selection: $page) { ForEach(DecorStudio.names, id: \.0) { Text($0.1).tag($0.0) } }
                    .pickerStyle(.segmented)
                PagePreview(page: page)
                    .frame(height: 340)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .animation(Motion.pick(Motion.fade), value: page)
            }
            Section("背景") {
                PhotosPicker(selection: $photo, matching: .images) { Label(now.photo == nil ? "使用照片" : "更换照片", systemImage: "photo") }
                if now.photo != nil { Button("移除照片", systemImage: "xmark", role: .destructive) { change { $0.photo = nil } } }
                if page == "call" {
                    Picker("通话背景", selection: Binding { paint.callGround } set: { v in home.restyle { $0.call_ground = v == "theme" ? nil : v } }) {
                        Text("跟随聊天").tag("theme")
                        Text("深色").tag("dark")
                        Text("系统").tag("plain")
                    }
                }
            }
            Section {
                ForEach(Array(list.enumerated()), id: \.offset) { i, s in
                    HStack {
                        Text(s.mark.hasPrefix("pic:") ? "抠的图" : s.mark.hasPrefix("sf:") ? String(s.mark.dropFirst(3)) : s.mark).lineLimit(1)
                        Spacer()
                        Menu("位置") {
                            ForEach(Tweak.spots, id: \.0) { name, x, y in Button(name) { change { $0.stickers?[i].x = x; $0.stickers?[i].y = y } } }
                        }
                        Stepper("大小", value: Binding { s.size } set: { v in change { $0.stickers?[i].size = v } }, in: 24...160, step: 8).labelsHidden()
                    }
                    .swipeActions { Button("删除", role: .destructive) { change { $0.stickers?.remove(at: i) } } }
                }
                HStack {
                    TextField("输入 emoji", text: $mark).onSubmit(add)
                    Button("添加", action: add).disabled(mark.trimmingCharacters(in: .whitespaces).isEmpty || list.count >= 12)
                }
                PhotosPicker(selection: $cut, matching: .images) { Label("从照片抠图", systemImage: "scissors") }.disabled(list.count >= 12)
            } header: { Text("贴纸") } footer: { Text("每一页最多 12 个。也可以让 AI 帮你贴。") }
            if page == "call" {
                Section("通话界面") {
                    Picker("样式", selection: Binding { paint.callStyle } set: { v in home.restyle { $0.call_style = v == "orb" ? nil : v } }) {
                        Text("圆形").tag("orb")
                        Text("头像").tag("avatar")
                        Text("极简").tag("minimal")
                    }
                    Toggle("显示字幕", isOn: Binding { paint.callWords } set: { v in home.restyle { $0.call_words = v ? nil : false } })
                }
            }
            if page == "works" {
                Section("作品页") {
                    Picker("应用显示方式", selection: Binding { paint.worksView } set: { v in home.restyle { $0.works_view = v == "grid" ? nil : v } }) {
                        Text("小格子").tag("grid")
                        Text("大卡片").tag("large")
                        Text("列表").tag("list")
                    }
                }
            }
        }
        .navigationTitle("页面装饰")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self), let small = await Task.detached(operation: { Home.slim(d) }).value, let name = home.keepPicture(small) {
                    change { $0.photo = name }
                }
                photo = nil
            }
        }
        .onChange(of: cut) { _, item in
            guard let item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self), let small = await Task.detached(operation: { Home.slim(d) }).value, let name = await home.cutout(small) {
                    change { $0.stickers = Array((($0.stickers ?? []) + [Sticker(mark: "pic:" + name, x: 0.8, y: 0.78, size: 120)]).prefix(12)) }
                }
                cut = nil
            }
        }
    }

    private func add() {
        let m = String(mark.trimmingCharacters(in: .whitespaces).prefix(8))
        guard !m.isEmpty else { return }
        change { $0.stickers = Array((($0.stickers ?? []) + [Sticker(mark: m, x: 0.85, y: 0.15, size: 56)]).prefix(12)) }
        mark = ""
    }
}

/// 一页的缩小预览：背景、贴纸，加上那一页大概的样子
struct PagePreview: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    let page: String

    var body: some View {
        let d = paint.decor[page]
        GeometryReader { g in
            let scale = g.size.height / 760      // 按一台手机的高度缩
            ZStack {
                Group {
                    if let p = d?.photo { PhotoGround(name: p) }
                    else if page == "call", paint.callGround == "dark" { Color.black }
                    else if page == "call", paint.callGround == "plain" || ["past", "notes", "settings", "works"].contains(page) && !paint.own { Color(.systemGroupedBackground) }
                    else { Ground() }
                }
                mock.padding(20).frame(width: g.size.height * 0.46 / scale, height: 760).scaleEffect(scale).frame(width: g.size.height * 0.46, height: g.size.height)
                if let s = d?.stickers, !s.isEmpty { Stickers(stickers: s.map { var t = $0; t.size = max(12, Int(Double(t.size) * scale)); return t }) }
            }
            .frame(width: g.size.height * 0.46, height: g.size.height)
            .clipShape(.rect(cornerRadius: 28 * max(scale, 0.5), style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 28 * max(scale, 0.5), style: .continuous).strokeBorder(Color(.separator), lineWidth: 1) }
            .frame(maxWidth: .infinity)
        }
        .accessibilityElement()
        .accessibilityLabel("「\(DecorStudio.names.first { $0.0 == page }?.1 ?? "")」页预览")
    }

    /// 那一页大概的样子（不是真的页面，只给看个意思）
    @ViewBuilder private var mock: some View {
        let ink = paint.ink.color
        VStack(alignment: .leading, spacing: 14) {
            Text(DecorStudio.names.first { $0.0 == page }?.1 ?? "").font(.title.bold()).foregroundStyle(page == "call" && paint.callGround == "dark" ? .white : ink)
            switch page {
            case "home", "works":
                let cols = page == "works" && paint.worksView == "large" ? 2 : 3
                LazyVGrid(columns: Array(repeating: GridItem(spacing: 14), count: cols), spacing: 14) {
                    ForEach(0..<(cols * 3), id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 18).fill(paint.soft.color).aspectRatio(page == "works" ? 0.7 : 1, contentMode: .fit)
                    }
                }
            case "call":
                Spacer()
                Circle().fill(paint.accent.color).frame(width: 160, height: 160).frame(maxWidth: .infinity)
                Spacer()
            default:
                ForEach(0..<7, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 12).fill(paint.soft.color.opacity(paint.own ? 0.9 : 1)).frame(height: 54)
                        .overlay(alignment: .leading) { Capsule().fill(ink.opacity(0.25)).frame(width: CGFloat(120 + i * 17 % 90), height: 10).padding(.leading, 16) }
                }
            }
            Spacer(minLength: 0)
        }
    }
}

extension View {
    /// 这一页用自己的装饰（在 设置 → 外观 → 页面装饰 里改）
    func decorated(_ page: String) -> some View { modifier(Floor(page: page)) }
}

/// 自己的照片铺满当背景（蒙一层，字看得清）
struct PhotoGround: View {
    @Environment(Home.self) private var home
    @Environment(\.colorScheme) private var scheme
    let name: String
    var body: some View {
        if let d = home.picture(name), let img = UIImage(data: d) {
            Color.clear
                .overlay { Image(uiImage: img).resizable().scaledToFill() }
                .overlay { (scheme == .dark ? Color.black : Color.white).opacity(0.35) }
                .clipped()
                .ignoresSafeArea()
                .accessibilityHidden(true)
        }
    }
}

/// 聊天背景上的贴纸层：不挡手，读屏不念
struct Stickers: View {
    @Environment(Home.self) private var home
    let stickers: [Sticker]

    var body: some View {
        GeometryReader { g in
            ForEach(Array(stickers.enumerated()), id: \.offset) { _, s in
                one(s).rotationEffect(.degrees(Double(s.turn))).position(x: g.size.width * s.x, y: g.size.height * s.y)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func one(_ s: Sticker) -> some View {
        let side = CGFloat(s.size)
        if s.mark.hasPrefix("sf:") {
            Image(systemName: String(s.mark.dropFirst(3))).resizable().scaledToFit().frame(width: side, height: side).foregroundStyle(.tint).symbolRenderingMode(.hierarchical)
        } else if s.mark.hasPrefix("pic:"), let d = home.picture(String(s.mark.dropFirst(4))), let img = UIImage(data: d) {
            Image(uiImage: img).resizable().scaledToFit().frame(width: side, height: side)
        } else {
            Text(s.mark).font(.system(size: side * 0.8))
        }
    }
}

extension Home {
    /// 从照片里把主体抠出来，存成透明的图当贴纸（手机自己抠，不联网）
    func cutout(_ data: Data) async -> String? {
        let png = await Task.detached { () -> Data? in
            guard let cg = UIImage(data: data)?.cgImage else { return nil }
            let ask = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(cgImage: cg)
            guard (try? handler.perform([ask])) != nil, let r = ask.results?.first,
                  let buf = try? r.generateMaskedImage(ofInstances: r.allInstances, from: handler, croppedToInstancesExtent: true) else { return nil }
            let ci = CIImage(cvPixelBuffer: buf)
            guard let out = CIContext().createCGImage(ci, from: ci.extent) else { return nil }
            let img = UIImage(cgImage: out)
            let k = min(1, 512 / max(img.size.width, img.size.height))
            let size = CGSize(width: img.size.width * k, height: img.size.height * k)
            let f = UIGraphicsImageRendererFormat.default(); f.scale = 1
            return UIGraphicsImageRenderer(size: size, format: f).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }.pngData()
        }.value
        guard let png else { return nil }
        let name = UUID().uuidString + ".jpg"      // 名字沿用 .jpg（picture() 只认这个），里面是带透明的 PNG
        do {
            try FileManager.default.createDirectory(at: pictureDir, withIntermediateDirectories: true)
            try png.write(to: pictureDir.appending(path: name), options: .atomic)
            return name
        } catch { return nil }
    }
}
