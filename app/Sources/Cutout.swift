import SwiftUI
import Vision
import CoreImage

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
    nonisolated struct Bits: Sendable { let w: Int; let h: Int; let px: [UInt8] }

    private var kept: Bool { tool == .whole || !chosen.isEmpty || strokes.contains { !$0.erase } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                GeometryReader { g in
                    let fit = fitted(in: g.size)
                    ZStack {
                        Checker()
                        if tool != .whole { Image(uiImage: image).resizable().opacity(0.28) }      // 没选上的：淡淡留着
                        result(fit)
                        if finding {
                            ProgressView("正在识别图中的物体…").padding(14).background(.regularMaterial, in: .rect(cornerRadius: 12))
                        }
                    }
                    .frame(width: fit.width, height: fit.height)
                    .clipShape(.rect(cornerRadius: 6))
                    .contentShape(.rect)
                    .gesture(paint(fit), isEnabled: tool == .keep || tool == .erase)
                    .onTapGesture(coordinateSpace: .local) { p in
                        if tool == .pick { tap(CGPoint(x: p.x / fit.width, y: p.y / fit.height)) }
                    }
                    .position(x: g.size.width / 2, y: g.size.height / 2)
                    .accessibilityElement()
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
                    Button("应用") { if let d = export() { done(d) }; dismiss() }.disabled(!kept || finding)
                }
            }
            .task { await find() }
        }
    }

    private var hint: String {
        switch tool {
        case .pick:
            if finding { return "正在识别…" }
            if masks.isEmpty { return "没有认出物体。用「涂抹」在图上涂出要保留的部分。" }
            if missed { return "这里没有认出的物体。可以用「涂抹」自己涂出来。" }
            return "点图中的物体，选中或取消。亮的部分会保留。"
        case .keep: return "在图上涂抹，把要保留的部分涂回来。"
        case .erase: return "在图上涂抹，擦掉不要的部分。"
        case .whole: return "不抠图，使用整张照片。"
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
                Picker("形状", selection: $shape) { ForEach(Outline.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
            }
            HStack(spacing: 0) {
                ForEach(Tool.allCases, id: \.self) { t in
                    Button { tool = t; missed = false } label: {
                        VStack(spacing: 4) {
                            Image(systemName: t.icon).font(.ui(.title3))
                            Text(t.rawValue).font(.ui(.caption))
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
        guard !finding else { return }
        let hit = bits.indices.filter { i in
            let b = bits[i]
            let x = min(b.w - 1, max(0, Int(p.x * CGFloat(b.w)))), y = min(b.h - 1, max(0, Int(p.y * CGFloat(b.h))))
            return b.px[y * b.w + x] > 127
        }
        guard let i = hit.first else { missed = true; return }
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

    private func paint(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                let p = CGPoint(x: v.location.x / size.width, y: v.location.y / size.height)
                if drawing == nil { drawing = Stroke(points: [p], width: brush / size.width, erase: tool == .erase) } else { drawing?.points.append(p) }
            }
            .onEnded { _ in if let d = drawing { strokes.append(d); steps.append(.stroke) }; drawing = nil }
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
        return trimmed(img).pngData()
    }

    /// 四周透明的地方裁掉
    private func trimmed(_ img: UIImage) -> UIImage {
        guard let cg = img.cgImage else { return img }
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return img }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))      // RGBA，透明度在第 4 个字节
        var (minX, minY, maxX, maxY) = (w, h, -1, -1)
        for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4 + 3] > 8 { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) } }
        guard maxX >= minX, maxY >= minY, let cut = cg.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)) else { return img }
        return UIImage(cgImage: cut)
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
