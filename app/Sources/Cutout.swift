import SwiftUI
import Vision
import CoreImage

/// 抠图：手机先自己认出照片里的主体（不联网），再让她自己挑、自己修。
/// 认出几个主体就列几个，点着选要哪几个；边缘不干净用「擦除」「恢复」画一画；实在不想抠，整张用（原样、圆形、圆角）
struct CutoutSheet: View {
    let image: UIImage
    let done: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var masks: [CGImage] = []          // 每个主体一张
    @State private var chosen: Set<Int> = []
    @State private var finding = true
    @State private var mode = Mode.auto
    @State private var strokes: [Stroke] = []
    @State private var drawing: Stroke?
    @State private var erase = true
    @State private var brush: Double = 28
    @State private var shape = Outline.plain

    enum Mode: String, CaseIterable { case auto = "选主体", fix = "修边缘", whole = "整张" }
    enum Outline: String, CaseIterable { case plain = "原样", circle = "圆形", round = "圆角" }
    struct Stroke { var points: [CGPoint]; var width: CGFloat; var erase: Bool }      // 点是 0～1 的比例

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                GeometryReader { g in
                    let fit = fitted(in: g.size)
                    ZStack {
                        Checker().frame(width: fit.width, height: fit.height)
                        result(fit)
                        if finding { ProgressView("正在识别主体…") }
                    }
                    .frame(width: fit.width, height: fit.height)
                    .contentShape(.rect)
                    .gesture(paint(fit), isEnabled: mode == .fix)
                    .position(x: g.size.width / 2, y: g.size.height / 2)
                }
                .padding(.horizontal)
                controls
            }
            .navigationTitle("抠图")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { if let d = export() { done(d) }; dismiss() }
                        .disabled(mode != .whole && chosen.isEmpty && !strokes.contains { !$0.erase })
                }
            }
            .task { await find() }
        }
    }

    @ViewBuilder private var controls: some View {
        VStack(spacing: 12) {
            Picker("方式", selection: $mode) { ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) } }
                .pickerStyle(.segmented)
            switch mode {
            case .auto:
                if !finding && masks.isEmpty {
                    Text("没有认出主体。可以用「修边缘」自己画出要的部分，或者用整张。").font(.footnote).foregroundStyle(.secondary)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(masks.indices, id: \.self) { i in
                                Toggle("主体 \(i + 1)", isOn: Binding { chosen.contains(i) } set: { if $0 { chosen.insert(i) } else { chosen.remove(i) } })
                                    .toggleStyle(.button)
                            }
                        }
                    }
                }
            case .fix:
                Picker("画笔", selection: $erase) {
                    Label("擦除", systemImage: "eraser").tag(true)
                    Label("恢复", systemImage: "paintbrush.pointed").tag(false)
                }
                .pickerStyle(.segmented)
                HStack {
                    Text("笔刷").font(.subheadline)
                    Slider(value: $brush, in: 8...80)
                    Button("撤销", systemImage: "arrow.uturn.backward") { _ = strokes.popLast() }.labelStyle(.iconOnly).disabled(strokes.isEmpty)
                }
            case .whole:
                Picker("形状", selection: $shape) { ForEach(Outline.allCases, id: \.self) { Text($0.rawValue) } }
                    .pickerStyle(.segmented)
            }
        }
        .padding(.horizontal)
        .padding(.bottom)
    }

    private func fitted(in s: CGSize) -> CGSize {
        let k = min(s.width / image.size.width, s.height / image.size.height)
        return CGSize(width: image.size.width * k, height: image.size.height * k)
    }

    /// 现在抠出来的样子（预览）
    @ViewBuilder private func result(_ size: CGSize) -> some View {
        let photo = Image(uiImage: image).resizable().frame(width: size.width, height: size.height)
        if mode == .whole {
            switch shape {
            case .circle: photo.clipShape(.circle)
            case .round: photo.clipShape(.rect(cornerRadius: min(size.width, size.height) * 0.12))
            case .plain: photo
            }
        } else {
            photo.mask { maskView(size) }
        }
    }

    /// 选中的主体，加上画的（擦掉的抠掉、恢复的补上）
    private func maskView(_ size: CGSize) -> some View {
        ZStack {
            Canvas { ctx, s in
                for i in chosen.sorted() where i < masks.count {      // 先铺选中的主体（亮的地方留下）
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
                if drawing == nil { drawing = Stroke(points: [p], width: brush / size.width, erase: erase) } else { drawing?.points.append(p) }
            }
            .onEnded { _ in if let d = drawing { strokes.append(d) }; drawing = nil }
    }

    /// 认出照片里的主体（手机自己认）
    private func find() async {
        guard let cg = image.cgImage else { finding = false; return }
        let found = await Task.detached { () -> [CGImage] in
            let ask = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(cgImage: cg)
            guard (try? handler.perform([ask])) != nil, let r = ask.results?.first else { return [] }
            let ctx = CIContext()
            return r.allInstances.compactMap { i in
                guard let buf = try? r.generateScaledMaskForImage(forInstances: IndexSet(integer: i), from: handler) else { return nil }
                let ci = CIImage(cvPixelBuffer: buf)
                return ctx.createCGImage(ci, from: ci.extent)
            }
        }.value
        masks = found
        chosen = Set(found.indices)
        finding = false
        if found.isEmpty, mode == .auto { mode = .fix; erase = false }      // 没认出来：直接让她自己画（她已经换了别的方式就不动）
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
