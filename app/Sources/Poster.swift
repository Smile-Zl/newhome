import SwiftUI
import Vision
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import os

/// 对话列表的照片：铺在上面一截，往下化成从照片里取出来的颜色，字全写在那块颜色上（学的苹果音乐的专辑页）。
/// 字不压在照片上，所以照片不用蒙灰；跟着列表一起往上滚走
nonisolated enum Poster {
    /// 照片这一截占多高：整屏的四成九，再怎么大也不超过 540（iPad、横屏）
    static func height(_ screen: CGSize) -> CGFloat { min(screen.height * 0.49, screen.width * 1.15, 540) }
    /// 从哪里开始化、标题摆在哪（都是占照片这一截的几成）
    static let melt = 0.60, title = 0.83

    // MARK: 颜色

    /// 一张照片的颜色：浅色主题用浅的，深色主题用深的。不跟着照片自己的明暗走——不然夜里点开一张白照片，整个屏幕刺眼
    struct Tones: Equatable, Sendable {
        var light, dark: RGB
    }

    /// 做好的图，和它顶上那一条（时间、按钮后面）暗的那头、亮的那头：看要不要垫一点，时间才看得清
    struct Print: Sendable { var image: UIImage; var dim, bright: Double }

    /// 照着一块地方的平均颜色定底色：色相照旧，明暗固定；照片越灰底色越灰，不硬染
    static func tones(_ mean: RGB) -> Tones {
        let q = min(mean.vivid / 0.25, 1)
        return Tones(light: mean.toned(vivid: 0.075 * q, bright: 0.937), dark: mean.toned(vivid: 0.42 * q, bright: 0.216))
    }

    @MainActor private static var seen: [String: Tones] = [:]

    /// 照片按名字算一次记着
    @MainActor static func tones(_ name: String, in home: Home) -> Tones? {
        if let t = seen[name] { return t }
        guard let d = home.picture(name), let cg = small(d, 64) else { return nil }
        let t = read(cg)
        seen[name] = t
        return t
    }

    /// 缩成 24×24 个点
    private static func dots(_ cg: CGImage) -> [RGB] {
        let w = 24, h = 24
        var px = [UInt8](repeating: 0, count: w * h * 4)
        px.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return stride(from: 0, to: px.count, by: 4).map { RGB(r: Double(px[$0]) / 255, g: Double(px[$0 + 1]) / 255, b: Double(px[$0 + 2]) / 255) }
    }

    /// 中间偏下那一段的平均：化进颜色的差不多就是这一带，接得上
    static func read(_ cg: CGImage) -> Tones {
        let some = dots(cg)[(8 * 24)..<(18 * 24)], n = Double(some.count)
        let sum = some.reduce(RGB.black) { RGB(r: $0.r + $1.r, g: $0.g + $1.g, b: $0.b + $1.b) }
        return tones(RGB(r: sum.r / n, g: sum.g / n, b: sum.b / n))
    }

    /// 这一页的颜色：底换成照片里取的那个，字和按钮照着它配。没有照片就原样
    @MainActor static func paint(_ p: Paint, in home: Home) -> Paint {
        guard let n = name(p, in: home), let t = tones(n, in: home) else { return p }
        return tint(p, t)
    }

    static func tint(_ p: Paint, _ t: Tones) -> Paint {
        var q = p
        let base = p.dark ? t.dark : t.light
        q.ground = [base, base, base]
        q.ink = base.mix(p.dark ? .white : .black, 0.9).clear(on: [base], 7)
        q.soft = base.mix(q.ink, p.dark ? 0.12 : 0.07)
        q.accent = p.accent.clear(on: [base], 3)
        (q.photo, q.mesh, q.own) = (nil, nil, true)
        return q
    }

    /// 这一页的底：单独给它设过的；没设过就跟首页；首页也没单独设过是 nil（用整体那张）
    /// good：照片打不打得开，打不开的跳过、接着往下找
    static func own(_ p: Paint, good: (String) -> Bool = { _ in true }) -> PageLook? {
        for page in ["past", "home"] {
            guard var d = p.decor[page], d.ground, d.photo.map(good) ?? true else { continue }
            if page == "home" { (d.stickers, d.dim) = (nil, nil) }      // 首页的遮罩是给压在照片上的字用的，这一页的字不压在照片上
            return d
        }
        return nil
    }

    /// 照片还在、打得开
    @MainActor static func good(_ n: String, in home: Home) -> Bool {
        guard let u = home.pictureURL(n), FileManager.default.fileExists(atPath: u.path) else { return false }
        return tones(n, in: home) != nil
    }

    /// 这一页用哪张。设的是颜色的、文件没了或打不开的，都当没有照片
    @MainActor static func name(_ p: Paint, in home: Home) -> String? {
        if let d = own(p, good: { good($0, in: home) }) { return d.photo }
        return p.photo.flatMap { good($0, in: home) ? $0 : nil }
    }

    // MARK: 裁

    /// 从照片上裁哪一块（照片的像素坐标，左上是原点）。有脸：脸留在清楚的那一截里，太小就凑近一点；没有：靠上居中
    static func crop(_ image: CGSize, face: CGRect?, box: CGSize) -> CGRect {
        guard image.width > 0, image.height > 0, box.width > 0, box.height > 0 else { return CGRect(origin: .zero, size: image) }
        let fill = max(box.width / image.width, box.height / image.height)
        var zoom: CGFloat = 1
        if let f = face, f.width > 0 { zoom = min(max(box.width * 0.26 / (f.width * fill), 1), 1.7) }
        let w = min(box.width / (fill * zoom), image.width), h = min(box.height / (fill * zoom), image.height)
        var x = (image.width - w) / 2, y = (image.height - h) * 0.35
        if let f = face {
            x = f.midX - w / 2
            y = f.midY - h * 0.40
            if f.maxY - y > h * 0.58 { y = f.maxY - h * 0.58 }      // 下巴别落进化掉的那一截
        }
        return CGRect(x: min(max(x, 0), image.width - w), y: min(max(y, 0), image.height - h), width: w, height: h)
    }

    /// 照片里的脸：最大的那张，跟它差不多大的也算上（合照）；几张脸隔太远、裁出来装不下的，只顾最大的那张
    static func face(_ cg: CGImage, box: CGSize) -> CGRect? {
        let ask = VNDetectFaceRectanglesRequest()
        guard (try? VNImageRequestHandler(cgImage: cg).perform([ask])) != nil, let all = ask.results?.map(\.boundingBox), let big = all.max(by: { $0.width * $0.height < $1.width * $1.height }) else { return nil }
        let w = CGFloat(cg.width), h = CGFloat(cg.height), most = box.width / max(box.width / w, box.height / h) / w      // 最多能留下多宽（占整张的几成）
        var r = all.filter { $0.width * $0.height >= big.width * big.height * 0.4 }.reduce(CGRect.null) { $0.union($1) }
        if r.width > most * 0.95 { r = big }
        return CGRect(x: r.minX * w, y: (1 - r.maxY) * h, width: r.width * w, height: r.height * h)
    }

    static func small(_ d: Data, _ side: Int) -> CGImage? {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary)
    }

    /// 做图单独排一条队，一张一张来。不能放进公用的那几根线程：认脸那一步会占着线程等别的线程，
    /// 几张一起做就互相等死，整个 App 的后台活全跟着停（测试机上就是这么卡住的）
    private static let line = DispatchQueue(label: "app.newhome.poster", qos: .userInitiated)

    /// 排队做一张。还没轮到就不要了的（尺寸又变了、页面关了），轮到时直接跳过。
    /// 做好的在缓存里存一份：下次打开 App 直接拿来，照片一进来就在，不用再认一遍脸
    static func make(_ d: Data, name: String, box: CGSize, scale: CGFloat, blur: Double) async -> Print? {
        let gone = OSAllocatedUnfairLock(initialState: false)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<Print?, Never>) in
                line.async {
                    if gone.withLock({ $0 }) { c.resume(returning: nil); return }
                    let stem = name.replacingOccurrences(of: ".jpg", with: "")
                    let dir = URL.cachesDirectory.appending(path: "poster"), file = dir.appending(path: "\(stem)_\(Int((box.width * scale).rounded()))x\(Int((box.height * scale).rounded()))_\(Int(blur))_2.jpg")
                    if let k = try? Data(contentsOf: file), let cg = UIImage(data: k)?.preparingForDisplay()?.cgImage { c.resume(returning: sheet(cg, scale)); return }
                    let (made, sure) = bake(d, box: box, scale: scale, blur: blur)
                    c.resume(returning: made)
                    // 存不存：脸没认完（超时、上一张还占着）的不存，下回再认；已经不要了的不存；原图可能带透明的（不是 JPEG）不存
                    guard sure, !gone.withLock({ $0 }), d.starts(with: [0xFF, 0xD8]), let jpg = made?.image.jpegData(compressionQuality: 0.92) else { return }
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    guard (try? jpg.write(to: file, options: .atomic)) != nil else { return }
                    for old in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where !(old.lastPathComponent.hasPrefix(stem) && old.lastPathComponent.hasSuffix("_\(Int(blur))_2.jpg")) { try? FileManager.default.removeItem(at: old) }      // 换了照片、换了模糊：旧的不留（只留横竖屏各一张）
                }
            }
        } onCancel: { gone.withLock { $0 = true } }
    }

    /// 配上顶上那一条的明暗：时间和按钮压着的地方（顶上五分之一）
    private static func sheet(_ cg: CGImage, _ scale: CGFloat) -> Print {
        let top = dots(cg).prefix(5 * 24).map(\.light).sorted()
        return Print(image: UIImage(cgImage: cg, scale: scale, orientation: .up), dim: top[top.count / 4], bright: top[top.count * 3 / 4])
    }

    /// 有一张正在认脸。等超时的那张还没真的停下，新的就不再排上去（不然一张张卡着，越攒越多）
    private static let looking = OSAllocatedUnfairLock(initialState: false)

    /// 认脸最多等四秒：认不出来就当没有脸，照样裁，不让照片一直出不来
    /// sure：真的认完了（没有脸也算）
    private static func faceSoon(_ cg: CGImage, box: CGSize) -> (rect: CGRect?, sure: Bool) {
        guard looking.withLock({ on in if on { return false }; on = true; return true }) else { return (nil, false) }
        let got = OSAllocatedUnfairLock<CGRect?>(initialState: nil), done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) let pic = cg
        DispatchQueue.global(qos: .userInitiated).async {
            let f = face(pic, box: box)
            got.withLock { $0 = f }
            looking.withLock { $0 = false }
            done.signal()
        }
        let sure = done.wait(timeout: .now() + 4) == .success
        return (got.withLock { $0 }, sure)
    }

    /// 裁好、越往下越糊，做成一张现成的图（滚动的时候不用每一帧现算）
    static func bake(_ d: Data, box: CGSize, scale: CGFloat, blur: Double) -> (Print?, sure: Bool) {
        guard box.width > 1, box.height > 1, let cg = small(d, 2600) else { return (nil, false) }
        let full = CGSize(width: cg.width, height: cg.height)
        let face = faceSoon(cg, box: box)
        guard let cut = cg.cropping(to: crop(full, face: face.rect, box: box).integral) else { return (nil, false) }
        let px = CGSize(width: (box.width * scale).rounded(), height: (box.height * scale).rounded())
        let k = CGAffineTransform(scaleX: px.width / CGFloat(cut.width), y: px.height / CGFloat(cut.height))
        let area = CGRect(origin: .zero, size: px)
        var img = CIImage(cgImage: cut).transformed(by: k)
        if blur > 0 { img = img.clampedToExtent().applyingGaussianBlur(sigma: blur * scale).cropped(to: area) }      // 自己给这一页的照片调过模糊
        let ramp = CIFilter.smoothLinearGradient()      // 原点在左下：越靠下越白，白的地方糊
        ramp.point0 = CGPoint(x: 0, y: px.height * 0.40)
        ramp.point1 = CGPoint(x: 0, y: px.height * 0.06)
        ramp.color0 = .black
        ramp.color1 = .white
        let soft = CIFilter.maskedVariableBlur()
        soft.inputImage = img.clampedToExtent()
        soft.mask = ramp.outputImage
        soft.radius = Float(20 * scale)
        let out = soft.outputImage?.cropped(to: area) ?? img
        guard let done = CIContext().createCGImage(out, from: area) ?? CIContext().createCGImage(img, from: area) else { return (nil, false) }
        return (sheet(done, scale), face.sure)
    }
}

/// 列表滚到哪了。单独放：滚动时只有照片那一层跟着动，列表不用重画
@Observable final class PosterScroll { var y: CGFloat = 0 }

/// 对话列表的底：颜色铺满，上面一截是照片
struct PosterGround: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint      // 已经换成这一页的颜色了
    @Environment(\.displayScale) private var scale
    let name: String
    let look: PageLook?
    let scroll: PosterScroll
    let hidden: Bool      // 正在搜索：照片收起来，搜索框和结果顶到上面
    @State private var made: Poster.Print?
    @State private var key = ""

    var body: some View {
        GeometryReader { g in
            let h = Poster.height(g.size), want = "\(name)|\(Int(g.size.width))x\(Int(h))|\(look?.blur ?? 0)"
            ZStack(alignment: .top) {
                paint.ground[1].color
                if let made {
                    Image(uiImage: made.image).resizable()
                        .overlay { (paint.dark ? Color.black : Color.white).opacity(look?.photo == nil ? 0 : Double(min(max(look?.dim ?? 0, 0), 80)) / 100) }      // 自己给这一页调过遮罩的照他的
                        .overlay(alignment: .top) { lid(made).frame(height: 120) }
                        .overlay { melt }
                        .frame(width: g.size.width, height: h)
                        .modifier(Ride(scroll: scroll, height: h))
                        .opacity(hidden ? 0 : 1)
                        .transition(.opacity)
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .top)
            .clipped()
            .task(id: hidden ? "" : want) {      // 收着的时候不做（iPad 分栏一直收着）；露出来再做
                guard !hidden, key != want, g.size.width > 1 else { return }
                try? await Task.sleep(for: .milliseconds(made == nil ? 40 : 180))      // 刚打开尺寸会变几下，拖滑块、转屏也会连着变：停稳了再做，不堆着
                guard !Task.isCancelled, let d = home.picture(name) else { return }
                let box = CGSize(width: g.size.width, height: h), s = scale, b = Double(min(max(look?.blur ?? 0, 0), 30))
                let got = await Poster.make(d, name: name, box: box, scale: s, blur: b)
                guard !Task.isCancelled, let got else { return }
                withAnimation(Motion.pick(Motion.fade)) { made = got }
                key = want
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    /// 往下化成底色：两头都缓一缓，看不出从哪开始
    private var melt: some View {
        let c = paint.ground[1].color
        return LinearGradient(stops: (0...10).map { i in
            let t = Double(i) / 10
            return Gradient.Stop(color: c.opacity(t * t * (3 - 2 * t)), location: Poster.melt + (1 - Poster.melt) * t)
        }, startPoint: .top, endPoint: .bottom)
    }

    /// 顶上的时间和按钮：照片太暗（浅色主题）或太亮（深色主题）才垫一点，不然不垫
    private func lid(_ p: Poster.Print) -> some View {
        let need = PhotoVeil.need(dim: p.dim, bright: p.bright, dark: paint.dark)
        return LinearGradient(colors: [paint.ground[1].color.opacity(need), paint.ground[1].color.opacity(0)], startPoint: .top, endPoint: .bottom)
    }
}

/// 跟着列表滚：往上推走；往下拉的时候撑大，顶上不露缝
private struct Ride: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var still
    let scroll: PosterScroll
    let height: CGFloat
    func body(content: Content) -> some View {
        content
            .scaleEffect(scroll.y < 0 && !still ? (height - scroll.y) / height : 1, anchor: .top)
            .offset(y: -max(scroll.y, 0))
    }
}

/// 对话列表这一页的底和颜色。没有照片的照老样子（纯色、渐变、系统底）
struct PosterFloor: ViewModifier {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    let scroll: PosterScroll
    var hidden = false
    var bare = false      // iPad 分栏：列表浮在玻璃上，自己不画底
    func body(content: Content) -> some View {
        if bare {
            content.scrollContentBackground(.hidden).containerBackground(.clear, for: .navigation).environment(\.ownGround, true)
                .background { if let s = paint.decor["past"]?.stickers, !s.isEmpty, home.decorating != "past" { Stickers(stickers: s) } }
        } else if let n = Poster.name(paint, in: home) {
            let d = paint.decor["past"]
            content.scrollContentBackground(.hidden).environment(\.ownGround, true)
                .background {
                    ZStack {
                        PosterGround(name: n, look: Poster.own(paint, good: { Poster.good($0, in: home) }), scroll: scroll, hidden: hidden).id(n)
                        if let s = d?.stickers, !s.isEmpty, home.decorating != "past" { Stickers(stickers: s) }
                    }
                }
                .environment(\.paint, Poster.paint(paint, in: home))
        } else {
            content.modifier(Floor(page: "past"))
        }
    }
}
