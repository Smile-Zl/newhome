import SwiftUI
import Vision

/// 通话里的头像「活」起来：跟着它真正放出来的声音动嘴，平时轻轻呼吸、偶尔眨眼。
/// 照片认得出正脸就动下巴；认不出（侧脸、插画、动物）整张轻轻起伏；没有照片画一张简单的脸。
/// 全在手机上算，不往外发任何东西。打开「减弱动态效果」时不动
struct LiveAvatar: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    @Environment(\.accessibilityReduceMotion) private var still
    let mind: Mind
    let call: Call
    var side: CGFloat = 230
    @State private var face: Face?      // 照片和照片上嘴在哪
    @State private var tried = ""       // 认过的是哪张：换了头像再认

    struct Face { let image: UIImage; let mouth: CGPoint?; let chin: CGFloat; let half: CGFloat }      // mouth、chin、half（嘴的半宽）都是 0～1 比例（左上为原点）

    var body: some View {
        let a = mind.avatar ?? ""
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: still)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let open = still ? 0 : CGFloat(call.mouth())
            let breathe = still ? 1 : 1 + 0.012 * sin(t * 2 * .pi / 4.2)
            let sway = still ? 0 : 0.6 * sin(t * 2 * .pi / 7.3)
            figure(a, open: open, t: t)
                .scaleEffect(breathe)
                .rotationEffect(.degrees(sway))
        }
        .frame(width: side, height: side)
        .task(id: a) { await look(a) }
        .accessibilityHidden(true)
    }

    @ViewBuilder private func figure(_ a: String, open: CGFloat, t: Double) -> some View {
        if a.hasPrefix("pic:"), let f = face, tried == a {
            photo(f, open: open)
        } else if a.hasPrefix("#") || a.isEmpty {
            drawn(open: open, t: t, fill: RGB(a)?.color ?? paint.accent.color)
        } else {      // emoji 或者一个字：整个跟着声音轻轻一跳
            Avatar(mind: mind, side: side)
                .scaleEffect(1 + open * 0.05)
                .offset(y: -open * 4)
        }
    }

    /// 照片：认得出嘴就拉下巴，认不出整张跟着声音轻轻动
    private func photo(_ f: Face, open: CGFloat) -> some View {
        let inner = side * 0.84
        let w = f.image.size.width, h = f.image.size.height
        let s = inner / max(w, h)
        let ox = (inner - w * s) / 2, oy = (inner - h * s) / 2      // 放进去以后图在框里的位置（等比放进框）
        return ZStack {
            Circle().fill(.quaternary)
            Group {
                if let m = f.mouth {
                    let mouth = CGPoint(x: ox + m.x * w * s, y: oy + m.y * h * s)
                    let down = max(8, (f.chin - m.y) * h * s)
                    let half = max(6, f.half * w * s * 1.3)
                    Image(uiImage: f.image).resizable().scaledToFit()
                        .frame(width: inner, height: inner)
                        .distortionEffect(ShaderLibrary.jaw(.float2(mouth), .float2(half, down), .float(Float(open))),
                                          maxSampleOffset: CGSize(width: 0, height: down * 0.3))
                } else {
                    Image(uiImage: f.image).resizable().scaledToFit()
                        .frame(width: inner, height: inner)
                        .scaleEffect(1 + open * 0.04, anchor: .bottom)
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(.circle)
    }

    /// 没有照片：主题色的圆，两只眼睛、一张会张的嘴
    private func drawn(open: CGFloat, t: Double, fill: Color) -> some View {
        let blink = still ? 1 : LiveAvatar.blink(t)
        return ZStack {
            Circle().fill(fill)
            HStack(spacing: side * 0.2) {
                ForEach(0..<2, id: \.self) { _ in
                    Capsule().fill(.white.opacity(0.92)).frame(width: side * 0.07, height: side * 0.12 * blink)
                }
            }
            .offset(y: -side * 0.08)
            Capsule().fill(.white.opacity(0.92))
                .frame(width: side * (0.16 + open * 0.04), height: side * 0.025 + open * side * 0.1)
                .offset(y: side * 0.14)
        }
        .frame(width: side, height: side)
        .clipShape(.circle)
    }

    /// 眨眼：大约四秒一次，一下 0.15 秒
    static func blink(_ t: Double) -> CGFloat {
        let p = t.truncatingRemainder(dividingBy: 4.3)
        return p < 0.15 ? max(0.1, abs(p - 0.075) / 0.075) : 1
    }

    /// 认一次照片上的嘴和下巴（换了头像才再认）
    private func look(_ a: String) async {
        guard a.hasPrefix("pic:"), let data = home.picture(String(a.dropFirst(4))), let img = UIImage(data: data) else {
            if !Task.isCancelled { face = nil; tried = a }
            return
        }
        let spots = await Task.detached { LiveAvatar.spots(img) }.value
        guard !Task.isCancelled, (mind.avatar ?? "") == a else { return }      // 认的时候又换了：这份不要
        face = Face(image: img, mouth: spots?.mouth, chin: spots?.chin ?? 1, half: spots?.half ?? 0.06)
        tried = a
    }

    /// 只认一张清楚的正脸；多张脸、侧得厉害、认不清就不动嘴
    nonisolated static func spots(_ img: UIImage) -> (mouth: CGPoint, chin: CGFloat, half: CGFloat)? {
        guard let cg = img.cgImage else { return nil }
        let req = VNDetectFaceLandmarksRequest()
        let orient = CGImagePropertyOrientation(img.imageOrientation)
        try? VNImageRequestHandler(cgImage: cg, orientation: orient).perform([req])
        guard let faces = req.results, faces.count == 1, let f = faces.first, abs(f.yaw?.doubleValue ?? 0) < 0.45, abs(f.roll?.doubleValue ?? 0) < 0.25,      // 侧得厉害、歪着头的不动嘴
              let lips = f.landmarks?.outerLips, lips.pointCount > 0, let contour = f.landmarks?.faceContour, contour.pointCount > 0 else { return nil }
        let box = f.boundingBox      // Vision 的比例坐标，原点在左下
        func flat(_ p: CGPoint) -> CGPoint { CGPoint(x: box.minX + p.x * box.width, y: 1 - (box.minY + p.y * box.height)) }
        let lip = lips.normalizedPoints.map(flat)
        let mouth = CGPoint(x: lip.map(\.x).reduce(0, +) / CGFloat(lip.count), y: lip.map(\.y).reduce(0, +) / CGFloat(lip.count))
        let chin = contour.normalizedPoints.map(flat).map(\.y).max() ?? mouth.y + 0.1
        guard chin > mouth.y + 0.02 else { return nil }
        let half = ((lip.map(\.x).max() ?? 0) - (lip.map(\.x).min() ?? 0)) / 2
        return (mouth, chin, max(half, 0.01))
    }
}

extension CGImagePropertyOrientation {
    nonisolated init(_ o: UIImage.Orientation) {
        switch o {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
