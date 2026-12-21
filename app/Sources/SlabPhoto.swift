import SwiftUI

/// 首页上照片那块、贴纸那块怎么画，和照片怎么取景、换样式
enum SlabPics {
    private static let kept = NSCache<NSString, UIImage>()      // 解过一次就留着：挪来挪去不重解，也不闪一下
    static func image(_ name: String?, _ home: Home) -> UIImage? {
        guard let name else { return nil }
        if let i = kept.object(forKey: name as NSString) { return i }
        guard let i = home.picture(name).flatMap(UIImage.init(data:)) else { return nil }
        kept.setObject(i, forKey: name as NSString)
        return i
    }
}

struct SlabPhoto: View {
    @Environment(Home.self) private var home
    let slab: Slab

    var body: some View {
        Group {
            if let image = SlabPics.image(slab.photo, home) { PhotoFace(image: image, slab: slab) }
            else { Image(systemName: "photo").font(.ui(.title2)).foregroundStyle(.tertiary).frame(maxWidth: .infinity, maxHeight: .infinity).surface(22).clipShape(.rect(cornerRadius: 22, style: .continuous)) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(slab.text.map { String(localized: "照片，\($0)") } ?? String(localized: "照片"))
    }
}

/// 贴纸那块：emoji 或者抠出来的图，没有底。想盖在照片上就挪过去
struct SlabSticker: View {
    let slab: Slab
    var body: some View {
        GeometryReader { g in
            StickerFace(sticker: face, scale: min(g.size.width, g.size.height) / 100)
                .frame(width: g.size.width, height: g.size.height)
        }
        .accessibilityLabel("贴纸")
    }
    private var face: Sticker {
        var s = Sticker(mark: slab.photo.map { "pic:" + $0 } ?? slab.text ?? "🌙", x: 0, y: 0, size: 100)
        if slab.style == "edge" { s.border = true; s.shadow = true }
        return s
    }
}

/// 照片那块的样子：铺满（圆角）、白边、拍立得（下边留宽，能写字）、胶片、邮票。相纸能换颜色，上边能贴一条胶带
struct PhotoFace: View {
    nonisolated static let styles: [(key: String, name: String)] = [("fill", "铺满"), ("border", "白边"), ("polaroid", "拍立得"), ("film", "胶片"), ("stamp", "邮票")]
    let image: UIImage
    let slab: Slab

    var body: some View {
        GeometryReader { g in
            let f = PhotoFace.window(g.size, slab.style), m = min(g.size.width, g.size.height)
            let sheet = PhotoFace.sheet(slab)
            ZStack(alignment: .topLeading) {
                switch slab.style ?? "" {
                case "border": RoundedRectangle(cornerRadius: min(20, m * 0.26), style: .continuous).fill(sheet.color)
                case "polaroid": RoundedRectangle(cornerRadius: 4).fill(sheet.color)
                case "film": Film().fill(sheet.color, style: FillStyle(eoFill: true))
                case "stamp": Stamp().fill(sheet.color)
                default: EmptyView()
                }
                Aimed(image: image, focus: CGPoint(x: slab.fx ?? 0.5, y: slab.fy ?? 0.5), zoom: CGFloat(slab.zoom ?? 1))
                    .clipShape(.rect(cornerRadius: slab.style == nil ? min(22, m * 0.28) : slab.style == "border" ? min(14, m * 0.18) : 2, style: .continuous))      // 画得小（样式小样）圆角也跟着小，不然成了圆的
                    .frame(width: f.width, height: f.height)
                    .offset(x: f.minX, y: f.minY)
                if slab.style == "polaroid", let t = slab.text, !t.isEmpty {      // 写在下边留白的地方
                    let foot = g.size.height - f.maxY, size = foot * 0.46
                    Text(t).font(FontFace.now.map { Font.custom($0, fixedSize: size) } ?? Font.system(size: size, weight: .medium))
                        .foregroundStyle(PhotoFace.pen(sheet).color)
                        .lineLimit(1).minimumScaleFactor(0.4)
                        .frame(width: f.width, height: foot)
                        .offset(x: f.minX, y: f.maxY)
                }
            }
            .compositingGroup()      // 影子只给整张相片，里面的照片自己不再落一圈
            .shadow(color: .black.opacity(slab.style == nil ? 0 : 0.2), radius: 6, y: 3)
            .overlay(alignment: .topLeading) { TapeStrip(color: slab.tape, size: g.size) }
        }
    }

    /// 相纸的颜色：自己挑的，没挑按样式来
    nonisolated static func sheet(_ s: Slab) -> RGB {
        s.paper.flatMap { RGB($0) } ?? (s.style == "film" ? RGB(r: 0.1, g: 0.1, b: 0.11) : s.style == "polaroid" ? RGB(r: 0.98, g: 0.98, b: 0.96) : .white)
    }

    /// 写在相纸上的字用什么颜色：平常是深灰，相纸深了换成看得清的白或黑
    nonisolated static func pen(_ sheet: RGB) -> RGB {
        let gray = RGB(r: 0.2, g: 0.2, b: 0.22)
        return gray.contrast(sheet) >= 4.5 ? gray : RGB.white.contrast(sheet) > RGB.black.contrast(sheet) ? .white : .black
    }

    /// 照片露出来的那一块在哪、多大（扣掉相纸的边）。首页和取景框用同一套算法
    nonisolated static func window(_ s: CGSize, _ style: String?) -> CGRect {
        let m = min(s.width, s.height)
        func inset(_ x: CGFloat, _ top: CGFloat, _ bottom: CGFloat) -> CGRect {
            CGRect(x: x, y: top, width: max(s.width - 2 * x, 1), height: max(s.height - top - bottom, 1))
        }
        switch style ?? "" {
        case "border": let p = max(5, m * 0.05); return inset(p, p, p)
        case "polaroid": let side = max(6, m * 0.06); return inset(side, side, max(14, m * 0.2))
        case "film": let band = Film.band(m); return inset(max(4, m * 0.035), band, band)
        case "stamp": let p = max(8, m * 0.08); return inset(p, p, p)
        default: return CGRect(origin: .zero, size: s)
        }
    }
}

/// 一截胶片：上下两排方孔，孔是镂空的
private nonisolated struct Film: Shape {
    static func band(_ m: CGFloat) -> CGFloat { max(11, m * 0.115) }
    func path(in r: CGRect) -> Path {
        var p = Path(roundedRect: r, cornerRadius: 6)
        let band = Film.band(min(r.width, r.height)), hole = band * 0.5
        let n = max(Int(r.width / (band * 0.95)), 3), step = r.width / CGFloat(n)
        for i in 0..<n {
            let x = r.minX + step * (CGFloat(i) + 0.5) - hole * 0.4
            for y in [r.minY + (band - hole) / 2, r.maxY - (band + hole) / 2] {
                p.addPath(Path(roundedRect: CGRect(x: x, y: y, width: hole * 0.8, height: hole), cornerRadius: hole * 0.22))
            }
        }
        return p
    }
}

/// 邮票：四边一圈齿孔
private nonisolated struct Stamp: Shape {
    func path(in r: CGRect) -> Path {
        let k = max(min(r.width, r.height) * 0.024, 2.4)      // 齿孔半径
        var bites = Path()
        func row(_ length: CGFloat, _ at: (CGFloat) -> CGPoint) {
            let n = max(Int((length / (k * 3.2)).rounded()), 4), step = length / CGFloat(n)
            for i in 0...n { let c = at(step * CGFloat(i)); bites.addEllipse(in: CGRect(x: c.x - k, y: c.y - k, width: 2 * k, height: 2 * k)) }
        }
        row(r.width) { CGPoint(x: r.minX + $0, y: r.minY) }
        row(r.width) { CGPoint(x: r.minX + $0, y: r.maxY) }
        row(r.height) { CGPoint(x: r.minX, y: r.minY + $0) }
        row(r.height) { CGPoint(x: r.maxX, y: r.minY + $0) }
        return Path(r).subtracting(bites)
    }
}

/// 贴在上边正中的一条胶带（照片、便签共用）。color 不写就没有
struct TapeStrip: View {
    let color: String?
    let size: CGSize      // 那一块多大
    var body: some View {
        if let c = color.flatMap({ RGB($0) }) {
            let m = min(size.width, size.height), high = max(12, m * 0.12)
            Tape().fill(c.color.opacity(0.78)).frame(width: min(size.width * 0.5, m * 0.46), height: high)
                .rotationEffect(.degrees(-4)).offset(y: -high * 0.45)
                .frame(width: size.width, alignment: .top)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// 一条胶带：两头是撕开的锯齿
private nonisolated struct Tape: Shape {
    func path(in r: CGRect) -> Path {
        let n = 5, d = r.height / CGFloat(n), cut = d * 0.5
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        for i in 0..<n {
            p.addLine(to: CGPoint(x: r.maxX - cut, y: r.minY + d * (CGFloat(i) + 0.5)))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY + d * CGFloat(i + 1)))
        }
        for i in (0..<n).reversed() {
            p.addLine(to: CGPoint(x: r.minX, y: r.minY + d * CGFloat(i + 1)))
            p.addLine(to: CGPoint(x: r.minX + cut, y: r.minY + d * (CGFloat(i) + 0.5)))
        }
        p.closeSubpath()
        return p
    }
}

/// 照片铺满一块：按选好的那一点放在中间、放大多少取景，边上不露空
struct Aimed: View {
    let image: UIImage
    var focus = CGPoint(x: 0.5, y: 0.5)
    var zoom: CGFloat = 1

    var body: some View {
        Canvas { ctx, size in ctx.draw(Image(uiImage: image), in: Aimed.place(image.size, in: size, focus: focus, zoom: zoom)) }
    }

    /// 照片画在哪
    nonisolated static func place(_ i: CGSize, in f: CGSize, focus: CGPoint, zoom: CGFloat) -> CGRect {
        guard i.width > 0, i.height > 0 else { return .zero }
        let k = max(f.width / i.width, f.height / i.height) * max(zoom, 1)
        let w = i.width * k, h = i.height * k
        return CGRect(x: min(max(f.width / 2 - focus.x * w, f.width - w), 0), y: min(max(f.height / 2 - focus.y * h, f.height - h), 0), width: w, height: h)
    }

    /// 取景点收在挪得到的范围里（再往边上拖也不会卡住、要拖回来半天）
    nonisolated static func reach(_ i: CGSize, in f: CGSize, focus: CGPoint, zoom: CGFloat) -> CGPoint {
        guard i.width > 0, i.height > 0 else { return CGPoint(x: 0.5, y: 0.5) }
        let k = max(f.width / i.width, f.height / i.height) * max(zoom, 1)
        func fit(_ v: CGFloat, _ half: CGFloat, _ len: CGFloat) -> CGFloat { let lo = half / len; return lo >= 0.5 ? 0.5 : min(max(v, lo), 1 - lo) }
        return CGPoint(x: fit(focus.x, f.width / 2, i.width * k), y: fit(focus.y, f.height / 2, i.height * k))
    }
}

/// 照片那块的取景：在这里拖着挪、两指捏着放大，首页上就显示这一块。照首页的实际大小画好再缩小，拖的距离换回首页上的
struct PhotoAim: View {
    let image: UIImage
    @Binding var slab: Slab
    let cell: CGFloat      // 首页上一格多宽
    @GestureState private var dragging = false      // 正拖着（手势被打断会自己回到 false）
    @State private var prev: CGSize = .zero      // 这一下上回挪到哪：每次只挪多出来的那点，拖过头了往回一拖就动（以前要先拖回过头的那截）
    @GestureState private var fromZoom: CGFloat? = nil

    private var focus: CGPoint {
        get { CGPoint(x: slab.fx ?? 0.5, y: slab.fy ?? 0.5) }
        nonmutating set { slab.fx = Double(newValue.x); slab.fy = Double(newValue.y) }
    }
    private var zoom: CGFloat {
        get { CGFloat(slab.zoom ?? 1) }
        nonmutating set { slab.zoom = newValue <= 1.001 ? nil : Double(newValue) }
    }

    var body: some View {
        let gap: CGFloat = 14
        let full = CGSize(width: CGFloat(slab.w) * cell + CGFloat(slab.w - 1) * gap, height: CGFloat(slab.h) * cell + CGFloat(slab.h - 1) * gap)
        let k = min(280 / full.width, 220 / full.height, 1)
        let area = PhotoFace.window(full, slab.style).size
        PhotoFace(image: image, slab: slab)
            .frame(width: full.width, height: full.height)
            .scaleEffect(k)
            .frame(width: full.width * k, height: full.height * k)
            .contentShape(.rect)
            .highPriorityGesture(DragGesture(minimumDistance: 0)
                .updating($dragging) { _, on, _ in on = true }
                .onChanged { v in
                    let dx = v.translation.width - prev.width, dy = v.translation.height - prev.height
                    prev = v.translation
                    let f0 = Aimed.reach(image.size, in: area, focus: focus, zoom: zoom)      // 换过样式的：从现在看到的地方开始算
                    let r = Aimed.place(image.size, in: area, focus: f0, zoom: zoom)
                    focus = Aimed.reach(image.size, in: area, focus: CGPoint(x: f0.x - dx / k / max(r.width, 1), y: f0.y - dy / k / max(r.height, 1)), zoom: zoom)
                }
                .onEnded { _ in prev = .zero })
            .onChange(of: dragging) { _, on in if !on { prev = .zero } }      // 被打断、没走到 onEnded 的也清掉
            .simultaneousGesture(MagnifyGesture()
                .updating($fromZoom) { _, start, _ in if start == nil { start = zoom } }
                .onChanged { v in
                    zoom = min(max((fromZoom ?? zoom) * v.magnification, 1), 4)
                    focus = Aimed.reach(image.size, in: area, focus: focus, zoom: zoom)
                })
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)      // 胶带会探出上边一点
            .accessibilityElement()
            .accessibilityLabel("照片取景")
            .accessibilityHint("拖动选择要显示的区域，双指缩放")
            .accessibilityIdentifier("板子.取景")
    }
}

/// 照片的样式：一排小样，用这张照片画出来，点哪个换哪个
struct PhotoStyles: View {
    let image: UIImage
    @Binding var slab: Slab
    var body: some View {
        HStack(spacing: 4) {
            ForEach(PhotoFace.styles, id: \.key) { key, name in
                let on = (slab.style ?? "fill") == key
                let title = String(localized: String.LocalizationValue(name))
                Button {
                    guard !on else { return }
                    slab.style = key == "fill" ? nil : key
                    slab.paper = nil      // 相纸颜色回到这种样式平常的样子（胶片是黑的，别的是白的）
                } label: {
                    VStack(spacing: 6) {
                        PhotoFace(image: image, slab: sample(key)).frame(width: 46, height: 46)
                            .frame(maxWidth: .infinity).padding(.vertical, 8)
                            .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 12, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.tint, lineWidth: on ? 2 : 0) }
                        Text(title).font(.ui(.caption2)).foregroundStyle(on ? .primary : .secondary).lineLimit(1)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("样式." + name)
            }
        }
        .padding(.vertical, 4)
    }
    private func sample(_ key: String) -> Slab {
        var s = slab
        s.style = key == "fill" ? nil : key
        (s.paper, s.tape, s.text) = (nil, nil, nil)
        return s
    }
}
