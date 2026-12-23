import SwiftUI
import Vision
import CoreImage
import UIKit.UIGestureRecognizerSubclass

/// 抠图：手机先自己认出照片里的物体（不联网）。直接在图上操作：
/// 「点选」点图里的物体，选中或取消；「涂抹」把要的地方涂回来；「擦除」擦掉不要的；不想抠就用「整张」（原样、圆形、圆角）。
/// 没选上的部分淡淡地留在底下，一眼看得出留下了什么、去掉了什么
struct CutoutSheet: View {
    let done: (Data) -> Void
    @State private var image: UIImage
    @Environment(\.dismiss) private var dismiss
    @State private var masks: [CGImage] = []          // 每个物体一张
    @State private var bits: [Bits] = []              // 同一张的灰度，点哪儿查哪个物体
    @State private var chosen: Set<Int> = []
    @State private var finding = true
    @State private var tool = Tool.pick
    @State private var strokes: [Stroke] = []
    @State private var drawing: Stroke?
    @State private var brush: Double = 28
    @State private var shape = Outline.plain
    @State private var steps: [Step] = []             // 撤销用：一笔、或者点选了一下
    @State private var missed = false
    @State private var blank = false                  // 全擦掉了，没东西可用
    @State private var zoom: CGFloat = 1              // 两指放大到几倍
    @State private var pan = CGSize.zero              // 放大以后挪开多少
    @State private var pinching = false               // 两指正按着：这会儿不画
    @State private var sharp = false                  // 放大停下来以后画细一点，边才看得清
    @State private var slide: CGSize?                 // 一指挪之前在哪（点选、整张时一指就能挪）

    init(image: UIImage, done: @escaping (Data) -> Void) {
        _image = State(initialValue: CutoutSheet.upright(image))
        self.done = done
    }

    enum Tool: String, CaseIterable {
        case pick = "点选", keep = "涂抹", erase = "擦除", whole = "整张"
        var icon: String {
            switch self { case .pick: "hand.tap"; case .keep: "paintbrush.pointed"; case .erase: "eraser"; case .whole: "photo" }
        }
    }
    enum Outline: String, CaseIterable { case plain = "原样", circle = "圆形", round = "圆角" }
    enum Step { case stroke, toggle(Int) }
    struct Stroke { var points: [CGPoint]; var width: CGFloat; var erase: Bool }      // 点是 0～1 的比例
    nonisolated struct Bits: Sendable {
        let w: Int, h: Int, px: [UInt8]
        let box: CGRect      // 物体占的那一块（0～1 的比例）
        init(w: Int, h: Int, px: [UInt8]) {
            (self.w, self.h, self.px) = (w, h, px)
            var (l, r, t, b) = (w, -1, h, -1)
            for y in 0..<h { for x in 0..<w where px[y * w + x] > 127 { l = min(l, x); r = max(r, x); t = min(t, y); b = max(b, y) } }
            box = r < l ? CGRect(x: 0, y: 0, width: 1, height: 1) : CGRect(x: Double(l) / Double(w), y: Double(t) / Double(h), width: Double(r - l + 1) / Double(w), height: Double(b - t + 1) / Double(h))
        }
    }

    private var kept: Bool { tool == .whole || !chosen.isEmpty || strokes.contains { !$0.erase } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                GeometryReader { g in
                    let fit = fitted(in: g.size), k: CGFloat = sharp ? 2 : 1, big = CGSize(width: fit.width * k, height: fit.height * k)
                    ZStack {
                        Checker()
                        if tool != .whole { Image(uiImage: image).resizable().opacity(0.28) }      // 没选上的：淡淡留着
                        result(big)
                        if tool == .pick {      // 旁白点不了图上的位置：一个物体一个选项
                            ForEach(bits.indices, id: \.self) { i in
                                let b = bits[i].box
                                Color.clear.frame(width: big.width * b.width, height: big.height * b.height)
                                    .accessibilityElement().accessibilityLabel("物体 \(i + 1)")
                                    .accessibilityAddTraits(chosen.contains(i) ? [.isButton, .isSelected] : .isButton)
                                    .accessibilityAction { toggle(i) }
                                    .allowsHitTesting(false)      // 手指照旧点图
                                    .position(x: big.width * b.midX, y: big.height * b.midY)
                            }
                        }
                    }
                    .frame(width: big.width, height: big.height)
                    .clipShape(.rect(cornerRadius: 6 * k / zoom))
                    .scaleEffect(zoom / k)
                    .position(x: g.size.width / 2 + pan.width, y: g.size.height / 2 + pan.height)
                    .frame(width: g.size.width, height: g.size.height)
                    .clipped()
                    .overlay { if finding { ProgressView("正在识别图中的物体…").padding(14).background(.regularMaterial, in: .rect(cornerRadius: 12)) } }
                    .contentShape(.rect)
                    .gesture(paint(fit, g.size), isEnabled: tool == .keep || tool == .erase)
                    .gesture(drag(fit, g.size), isEnabled: zoom > 1 && (tool == .pick || tool == .whole))
                    .onTapGesture(coordinateSpace: .local) { p in if tool == .pick { tap(spot(p, fit, g.size)) } }
                    .gesture(TwoFingers(began: { pinching = true; drawing = nil },
                                        moved: { by, at, move in pinched(by, at, move, fit, g.size) },
                                        ended: { pinching = false; drawing = nil; sharp = zoom > 1.5 }))
                    .overlay(alignment: .topTrailing) {
                        if zoom > 1.01 {
                            Button("还原大小", systemImage: "arrow.down.right.and.arrow.up.left") { withAnimation(Motion.pick(Motion.layout)) { zoom = 1; pan = .zero }; sharp = false }
                                .labelStyle(.iconOnly).buttonStyle(.glass).padding(8)
                                .accessibilityIdentifier("抠图.还原大小")
                        }
                    }
                    .onChange(of: g.size) { turned($0, $1) }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("抠图预览")
                    .accessibilityHint(hint)
                }
                .padding(.horizontal)
                controls
            }
            .navigationTitle("抠图")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") { if let d = export() { done(d); dismiss() } else { blank = true } }.disabled(!kept || finding)
                }
            }
            .alert("未保留任何内容", isPresented: $blank) { Button("好") {} }
            .task { await find() }
        }
        .interactiveDismissDisabled(!steps.isEmpty || zoom > 1)      // 抠到一半往下划不关掉；放大了往下划是挪图
    }

    /// 屏幕上一点，是图上的哪里（0～1 的比例）
    private func spot(_ p: CGPoint, _ fit: CGSize, _ area: CGSize) -> CGPoint {
        CGPoint(x: (p.x - area.width / 2 - pan.width) / (fit.width * zoom) + 0.5, y: (p.y - area.height / 2 - pan.height) / (fit.height * zoom) + 0.5)
    }

    /// 两指动了一下：手指底下那一点不动，从捏的地方放大，不是从正中间
    private func pinched(_ by: CGFloat, _ at: CGPoint, _ move: CGSize, _ fit: CGSize, _ area: CGSize) {
        let z = min(max(zoom * by, 1), 8), k = z / zoom
        let x = at.x - area.width / 2, y = at.y - area.height / 2
        pan = held(CGSize(width: x - (x - move.width - pan.width) * k, height: y - (y - move.height - pan.height) * k), z, fit, area)
        zoom = z
    }

    /// 转屏、拉窗口：正看着的那一块还在眼前，不跑到外面去
    private func turned(_ was: CGSize, _ now: CGSize) {
        let a = fitted(in: was), b = fitted(in: now)
        guard zoom > 1, a.width > 0, a.height > 0 else { return }
        pan = held(CGSize(width: pan.width * b.width / a.width, height: pan.height * b.height / a.height), zoom, b, now)
    }

    /// 挪开的距离收在看得见图的范围里
    private func held(_ p: CGSize, _ z: CGFloat, _ fit: CGSize, _ area: CGSize) -> CGSize {
        guard z > 1 else { return .zero }
        let x = max(0, (fit.width * z - area.width) / 2 + 60), y = max(0, (fit.height * z - area.height) / 2 + 60)
        return CGSize(width: min(max(p.width, -x), x), height: min(max(p.height, -y), y))
    }

    /// 放大以后一指挪（点选、整张的时候；涂抹和擦除一指是画，用两指挪）
    private func drag(_ fit: CGSize, _ area: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { v in
                guard !pinching else { slide = nil; return }
                if slide == nil { slide = CGSize(width: pan.width - v.translation.width, height: pan.height - v.translation.height) }
                if let s = slide { pan = held(CGSize(width: s.width + v.translation.width, height: s.height + v.translation.height), zoom, fit, area) }
            }
            .onEnded { _ in slide = nil }
    }

    private var hint: String {
        switch tool {
        case .pick:
            if finding { return String(localized: "正在识别…") }
            if masks.isEmpty { return String(localized: "未识别到物体。请使用「涂抹」在图上涂出要保留的部分。") }
            if missed { return String(localized: "此处未识别到物体。可以使用「涂抹」手动涂出。") }
            return String(localized: "轻点图中的物体以选中或取消选中。双指可放大。")
        case .keep: return String(localized: "涂抹要保留的部分。双指可放大、移动。")
        case .erase: return String(localized: "擦除不需要的部分。双指可放大、移动。")
        case .whole: return String(localized: "不抠图，使用整张照片。")
        }
    }

    @ViewBuilder private var controls: some View {
        VStack(spacing: 12) {
            HStack {
                Button("撤销", systemImage: "arrow.uturn.backward") { undo() }.labelStyle(.iconOnly).frame(width: 44, height: 44).disabled(steps.isEmpty || tool == .whole)
                Text(hint).font(.ui(.footnote)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: .infinity).animation(nil, value: hint)
                Button("重新开始", systemImage: "arrow.counterclockwise") { reset() }.labelStyle(.iconOnly).frame(width: 44, height: 44).disabled(tool == .whole || (steps.isEmpty && chosen == Set(masks.indices)))
            }
            if tool == .keep || tool == .erase {
                HStack(spacing: 12) {
                    Image(systemName: "circle.fill").font(.system(size: 8)).foregroundStyle(.secondary)
                    Slider(value: $brush, in: 8...80) { Text("笔刷大小") }
                    Image(systemName: "circle.fill").font(.system(size: 20)).foregroundStyle(.secondary)
                }
            }
            if tool == .whole {
                Picker("形状", selection: $shape) { ForEach(Outline.allCases, id: \.self) { Text(String(localized: String.LocalizationValue($0.rawValue))) } }.pickerStyle(.segmented)
            }
            HStack(spacing: 0) {
                ForEach(Tool.allCases, id: \.self) { t in
                    Button { tool = t; missed = false } label: {
                        VStack(spacing: 4) {
                            Image(systemName: t.icon).font(.ui(.title3))
                            Text(String(localized: String.LocalizationValue(t.rawValue))).font(.ui(.caption))
                        }
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .foregroundStyle(tool == t ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .background(tool == t ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 12))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(tool == t ? .isSelected : [])
                }
            }
        }
        .padding(.horizontal)
        .padding(.bottom)
    }

    private func fitted(in s: CGSize) -> CGSize {
        let k = min(s.width / max(image.size.width, 1), s.height / max(image.size.height, 1))
        return CGSize(width: image.size.width * k, height: image.size.height * k)
    }

    /// 点了图上一处：那里是哪个物体就选上或取消
    private func tap(_ p: CGPoint) {
        guard !finding, (0...1).contains(p.x), (0...1).contains(p.y) else { return }      // 点在图外面：不算
        let hit = bits.indices.filter { i in
            let b = bits[i]
            let x = min(b.w - 1, max(0, Int(p.x * CGFloat(b.w)))), y = min(b.h - 1, max(0, Int(p.y * CGFloat(b.h))))
            return b.px[y * b.w + x] > 127
        }
        guard let i = hit.first else { missed = true; return }
        toggle(i)
    }

    private func toggle(_ i: Int) {
        missed = false
        flip(i)
        steps.append(.toggle(i))
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func flip(_ i: Int) { if chosen.contains(i) { chosen.remove(i) } else { chosen.insert(i) } }

    private func undo() {
        guard let last = steps.popLast() else { return }
        switch last {
        case .stroke: _ = strokes.popLast()
        case .toggle(let i): flip(i)
        }
    }

    private func reset() {
        chosen = Set(masks.indices)
        strokes = []
        steps = []
        missed = false
    }

    /// 现在抠出来的样子（预览）
    @ViewBuilder private func result(_ size: CGSize) -> some View {
        let photo = Image(uiImage: image).resizable().frame(width: size.width, height: size.height)
        if tool == .whole {
            switch shape {
            case .circle: photo.clipShape(.circle)
            case .round: photo.clipShape(.rect(cornerRadius: min(size.width, size.height) * 0.12))
            case .plain: photo
            }
        } else {
            photo.mask { maskView(size) }
        }
    }

    /// 选中的物体，加上画的（擦掉的抠掉、涂的补上）
    private func maskView(_ size: CGSize) -> some View {
        ZStack {
            Canvas { ctx, s in
                for i in chosen.sorted() where i < masks.count {      // 先铺选中的物体（亮的地方留下）
                    ctx.drawLayer { l in
                        l.addFilter(.luminanceToAlpha)
                        l.draw(Image(decorative: masks[i], scale: 1), in: CGRect(origin: .zero, size: s))
                    }
                }
                for st in strokes + (drawing.map { [$0] } ?? []) {
                    var path = Path()
                    let pts = st.points.map { CGPoint(x: $0.x * s.width, y: $0.y * s.height) }
                    path.addLines(pts.count == 1 ? [pts[0], CGPoint(x: pts[0].x + 0.1, y: pts[0].y)] : pts)      // 点一下也画出一个圆点
                    if st.erase { ctx.blendMode = .destinationOut } else { ctx.blendMode = .normal }
                    ctx.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: st.width * s.width, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .compositingGroup()
        .frame(width: size.width, height: size.height)
    }

    private func paint(_ fit: CGSize, _ area: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                guard !pinching else { return }      // 第二根手指落下来了：是在放大，不是在画
                let p = spot(v.location, fit, area)
                if drawing == nil { drawing = Stroke(points: [p], width: brush / (fit.width * zoom), erase: tool == .erase) } else { drawing?.points.append(p) }      // 笔在屏幕上一样粗：放大了画得就细
            }
            .onEnded { _ in 
                if let d = drawing, !pinching, d.points.contains(where: { (0...1).contains($0.x) && (0...1).contains($0.y) }) { strokes.append(d); steps.append(.stroke) }      // 整笔都画在图外面：不算
                drawing = nil
            }
    }

    /// 照片带着「转了多少度」的标记：先画正，识别出来的轮廓才对得上
    static func upright(_ img: UIImage) -> UIImage {
        guard img.imageOrientation != .up else { return img }
        let f = UIGraphicsImageRendererFormat.default()
        f.scale = img.scale
        return UIGraphicsImageRenderer(size: img.size, format: f).image { _ in img.draw(in: CGRect(origin: .zero, size: img.size)) }
    }

    /// 认出照片里的物体（手机自己认）
    private func find() async {
        guard let cg = image.cgImage else { finding = false; return }
        let found = await Task.detached { () -> [(CGImage, Bits)] in
            let ask = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(cgImage: cg)
            guard (try? handler.perform([ask])) != nil, let r = ask.results?.first else { return [] }
            let ctx = CIContext()
            return r.allInstances.compactMap { i in
                guard let buf = try? r.generateScaledMaskForImage(forInstances: IndexSet(integer: i), from: handler) else { return nil }
                let ci = CIImage(cvPixelBuffer: buf)
                guard let m = ctx.createCGImage(ci, from: ci.extent) else { return nil }
                // 灰度一份（最长边 400 够点选用）
                let k = min(1, 400 / Double(max(m.width, m.height)))
                let w = max(1, Int(Double(m.width) * k)), h = max(1, Int(Double(m.height) * k))
                var px = [UInt8](repeating: 0, count: w * h)
                let ok = px.withUnsafeMutableBytes { raw -> Bool in
                    guard let g = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                    g.draw(m, in: CGRect(x: 0, y: 0, width: w, height: h))
                    return true
                }
                return ok ? (m, Bits(w: w, h: h, px: px)) : nil
            }
        }.value
        masks = found.map(\.0)
        bits = found.map(\.1)
        chosen = Set(found.indices)
        finding = false
        if found.isEmpty, tool == .pick { tool = .keep }      // 没认出来：直接让她自己涂（她已经换了别的方式就不动）
    }

    /// 按原图大小画出来，存成带透明的 PNG（最长边 512）
    private func export() -> Data? {
        let k = min(1, 512 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * k, height: image.size.height * k)
        let r = ImageRenderer(content: result(size).frame(width: size.width, height: size.height))
        r.scale = 1
        r.isOpaque = false
        guard let img = r.uiImage else { return nil }
        return trimmed(img)?.pngData()
    }

    /// 四周透明的地方裁掉；整张都透明（全擦掉了）是 nil
    private func trimmed(_ img: UIImage) -> UIImage? {
        guard let cg = img.cgImage else { return img }
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return img }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))      // RGBA，透明度在第 4 个字节
        var (minX, minY, maxX, maxY) = (w, h, -1, -1)
        for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4 + 3] > 8 { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) } }
        guard maxX >= minX, maxY >= minY else { return nil }
        guard let cut = cg.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)) else { return img }
        return UIImage(cgImage: cut)
    }
}

/// 两根手指：捏着放大缩小，一起动就是挪
private struct TwoFingers: UIGestureRecognizerRepresentable {
    let began: () -> Void
    let moved: (_ by: CGFloat, _ at: CGPoint, _ move: CGSize) -> Void      // 比上一下放大了多少、两指中间在哪、挪了多少
    let ended: () -> Void

    final class Both: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }      // 跟画画那一指同时认，认出两指就把那一笔作废
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Both { Both() }
    func makeUIGestureRecognizer(context: Context) -> Pair {
        let g = Pair()
        g.delegate = context.coordinator
        g.cancelsTouchesInView = false
        return g
    }
    func handleUIGestureRecognizerAction(_ g: Pair, context: Context) {
        switch g.state {
        case .began: began()
        case .changed:
            moved(g.by, context.converter.localLocation, CGSize(width: g.at.x - g.was.x, height: g.at.y - g.was.y))
        case .ended, .cancelled: ended()
        default: break
        }
    }

    /// 系统的捏合要两指间距变了才算开始，两指一起平着挪会先被当成画画。这个是第二根手指一落下就算，手全抬起来才算完
    final class Pair: UIGestureRecognizer {
        private(set) var was = CGPoint.zero      // 上一下两指中间在哪（窗口里的位置）
        private(set) var at = CGPoint.zero
        private(set) var by: CGFloat = 1         // 比上一下放大了多少
        private var apart: CGFloat = 0
        private var down: [UITouch] = []

        private func look() -> (mid: CGPoint, apart: CGFloat)? {
            guard down.count >= 2 else { return nil }
            let a = down[0].location(in: nil), b = down[1].location(in: nil)
            return (CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), max(hypot(a.x - b.x, a.y - b.y), 1))
        }
        /// 手指多了或者少了：从现在这一下重新算，不然中点会跳
        private func rebase() { if let n = look() { (was, at, apart, by) = (n.mid, n.mid, n.apart, 1) } }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            down += touches.filter { !down.contains($0) }
            rebase()
            if state == .possible, down.count >= 2 { state = .began }
        }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            guard state == .began || state == .changed, let n = look() else { return }
            (was, at, by, apart) = (at, n.mid, n.apart / max(apart, 1), n.apart)
            state = .changed
        }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches, .ended) }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches, .cancelled) }
        private func lift(_ touches: Set<UITouch>, _ how: UIGestureRecognizer.State) {
            down.removeAll { touches.contains($0) }
            rebase()
            guard down.isEmpty else { return }
            state = state == .possible ? .failed : how
        }
        override func reset() { super.reset(); down = []; by = 1 }
    }
}

/// 透明的地方画成灰白格子（一看就知道哪里抠掉了）
private struct Checker: View {
    var body: some View {
        Canvas { ctx, s in
            let n: CGFloat = 10
            for x in stride(from: 0, to: s.width, by: n) {
                for y in stride(from: 0, to: s.height, by: n) where (Int(x / n) + Int(y / n)) % 2 == 0 {
                    ctx.fill(Path(CGRect(x: x, y: y, width: n, height: n)), with: .color(Color(.systemGray5)))
                }
            }
        }
        .background(Color(.systemBackground))
    }
}

/// 要抠的那张（给 sheet 用）
struct CutImage: Identifiable { let id = UUID(); let image: UIImage }

extension Home {
    /// 抠好的图存起来当贴纸
    func keepCutout(_ png: Data) -> String? {
        let name = UUID().uuidString + ".jpg"      // 名字沿用 .jpg（picture() 只认这个），里面是带透明的 PNG
        do {
            try FileManager.default.createDirectory(at: pictureDir, withIntermediateDirectories: true)
            try png.write(to: pictureDir.appending(path: name), options: .atomic)
            return name
        } catch { return nil }
    }
}
