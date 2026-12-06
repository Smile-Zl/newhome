import SwiftUI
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
