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
        (self.mark, self.x, self.y, self.size, self.turn) = (mark, min(max(x, 0), 1), min(max(y, 0), 1), min(max(size, 24), 160), min(max(turn, -180), 180))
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

/// 设置 → 外观 → 编辑外观：点一页，就到那一页本身去改（聊天改颜色字体气泡；别的页换背景、拖贴纸）
struct DecorStudio: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    @State private var staging = false

    static let names: [(String, String)] = [("home", "首页"), ("past", "对话"), ("works", "作品"), ("notes", "记忆"), ("settings", "设置"), ("call", "通话")]

    var body: some View {
        List {
            Section {
                Button {      // 聊天：回到聊天里点哪块改哪块
                    home.switching = false
                    home.goChat += 1
                    Task { try? await Task.sleep(for: .milliseconds((UserDefaults.standard.object(forKey: "layout.tabs") as? Bool ?? true) ? 1000 : 450)); home.startTweak() }      // 等设置收起、聊天出来
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "bubble.left.and.text.bubble.right").font(.title3).foregroundStyle(.tint)
                            .frame(width: 46, height: 100).background(.fill.tertiary, in: .rect(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("聊天")
                            Text("颜色、字体、气泡、背景").font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("编辑聊天外观")
                ForEach(DecorStudio.names, id: \.0) { key, name in
                    if key == "call" {
                        Button { staging = true } label: { row(key, name) }.buttonStyle(.plain)
                    } else {
                        Button { home.decorPage(key) } label: { row(key, name) }.buttonStyle(.plain)
                    }
                }
            } footer: { Text("点一页，直接在那一页上修改。聊天页点选要改的区域；其他页面可以换背景照片、添加贴纸。") }
        }
        .modifier(Floor())
        .navigationTitle("编辑外观")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $staging) { CallStage() }
    }

    private func row(_ key: String, _ name: String) -> some View {
        HStack(spacing: 14) {
            PagePreview(page: key).frame(width: 46, height: 100)
            Text(name)
            Spacer()
            let d = home.look.decor?[key]
            Text(d == nil ? "未装饰" : "\((d?.stickers ?? []).count) 个贴纸" + (d?.photo == nil ? "" : " · 照片")).font(.footnote).foregroundStyle(.secondary)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .contentShape(.rect)
    }
}

/// 通话界面的样板页：不打电话，直接在上面装饰、换样式
struct CallStage: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            Group {
                switch paint.callStyle {
                case "avatar": if let m = home.mind { Avatar(mind: m, side: 200) } else { Circle().fill(paint.accent.color).frame(width: 200, height: 200) }
                case "minimal": HStack(spacing: 5) { ForEach(0..<7, id: \.self) { i in Capsule().fill(paint.accent.color).frame(width: 6, height: 12 + CGFloat([0.5, 0.75, 0.9, 1, 0.9, 0.75, 0.5][i]) * 40) } }.frame(height: 80)
                default: Circle().fill(paint.accent.color).frame(width: 140, height: 140).background { Circle().fill(paint.accent.color.opacity(0.18)).frame(width: 220, height: 220) }
                }
            }
            Text(home.mind?.name ?? "AI").font(.title2.weight(.semibold))
            if paint.callWords { Text("通话时的字幕显示在这里").foregroundStyle(.secondary) }
            Spacer()
            HStack(spacing: 36) { ForEach(0..<3, id: \.self) { i in Circle().fill(i == 2 ? Color.red : Color(.secondarySystemFill)).frame(width: 72, height: 72) } }.padding(.bottom, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            ZStack {
                if let p = paint.decor["call"]?.photo { PhotoGround(name: p) }
                else {
                    switch paint.callGround {
                    case "dark": Color.black.ignoresSafeArea()
                    case "plain": Color(.systemBackground).ignoresSafeArea()
                    default: Ground().ignoresSafeArea()
                    }
                }
                if let s = paint.decor["call"]?.stickers, !s.isEmpty, home.decorating != "call" { Stickers(stickers: s) }
            }
        }
        .environment(\.colorScheme, paint.callGround == "dark" ? .dark : paint.callGround == "theme" ? (paint.dark ? .dark : .light) : .light)
        .decorEditing("call")
        .onAppear { home.startDecor("call") }
        .onChange(of: home.decorating) { _, now in if now == nil { dismiss() } }      // 点了完成：关掉样板页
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
                if let s = d?.stickers, !s.isEmpty { Stickers(stickers: s, scale: scale) }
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
    var scale: CGFloat = 1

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
        StickerFace(sticker: Sticker(mark: s.mark, x: s.x, y: s.y, size: s.size), scale: scale)      // 角度外面转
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
