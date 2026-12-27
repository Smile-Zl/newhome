import SwiftUI
import PhotosUI
import Vision
import ImageIO
import CoreText
import UniformTypeIdentifiers

/// 图：她发的图存在 chats/pictures/，跟着备份走。发给模型前缩到长边 1600、JPEG
extension Home {
    var pictureDir: URL { shelf.home.appending(path: "pictures") }

    /// 存一张，回文件名；读不出、存不下就算了
    func keepPicture(_ data: Data, side: Int? = nil, quality: Double = 0.8) -> String? {
        guard let small = Home.slim(data, side: side, quality: quality) else { return nil }
        let name = UUID().uuidString + ".jpg"
        do {
            try FileManager.default.createDirectory(at: pictureDir, withIntermediateDirectories: true)
            try small.write(to: pictureDir.appending(path: name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return name
        } catch { return nil }
    }

    func pictureURL(_ name: String) -> URL? {
        guard name.hasSuffix(".jpg"), Hold.ok(String(name.dropLast(4))) else { return nil }      // 只认自己起的名字
        return pictureDir.appending(path: name)
    }

    /// 首页照片、贴纸那一张不用了：删掉（加的时候都是另存的一份，别处没在用）
    func dropPicture(_ name: String) {
        guard !Slabs.demo, let u = pictureURL(name) else { return }
        try? FileManager.default.removeItem(at: u)
    }

    /// 拿去当头像、背景、照着画的：长截图还是缩到长边 1600，别的原样
    func flat(_ name: String) -> Data? { picture(name).flatMap { pieces(name) > 1 ? Home.slim($0, side: 1600) : $0 } }

    func picture(_ name: String) -> Data? { passing[name] ?? pictureURL(name).flatMap { try? Data(contentsOf: $0) } }

    /// 格子、长条里的小图：按画面上要多大解开，不把两千见方的原图一张张摊进内存。side：画面上长边大约多少点
    func small(_ name: String, _ side: CGFloat) -> UIImage? { small(name, side) { picture(name) } }
    func small(_ data: Data, _ side: CGFloat) -> UIImage? { small("\(data.count).\(data.suffix(256).hashValue)", side) { data } }
    private func small(_ key: String, _ side: CGFloat, _ load: () -> Data?) -> UIImage? {
        let k = "\(key)|\(Int(side))" as NSString
        if let had = smalls.object(forKey: k) { return had }
        guard let img = load().flatMap({ Home.shrink($0, side: side * 3) }) else { return nil }
        smalls.setObject(img, forKey: k, cost: Int(img.size.width * img.size.height) * 4)
        return img
    }

    /// 改外观时样例里那张图：头一回画一张存下，以后都用它（被清掉了就再画）
    func demoPicture() -> String? {
        if let n = UserDefaults.standard.string(forKey: "demo.picture"), picture(n) != nil { return n }
        let size = CGSize(width: 640, height: 420)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            let colors = [UIColor.systemTeal.cgColor, UIColor.systemIndigo.cgColor] as CFArray
            guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) else { return }
            ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
        }
        guard let d = img.jpegData(compressionQuality: 0.8), let n = keepPicture(d) else { return nil }
        UserDefaults.standard.set(n, forKey: "demo.picture")
        return n
    }

    /// 测试截图用：一张竖着的海边（天、太阳、海、沙滩）
    func posterPicture() -> String? {
        let size = CGSize(width: 1200, height: 1600)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            let c = ctx.cgContext
            func band(_ a: UIColor, _ b: UIColor, _ top: CGFloat, _ bottom: CGFloat) {
                guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [a.cgColor, b.cgColor] as CFArray, locations: [0, 1]) else { return }
                c.saveGState(); c.clip(to: CGRect(x: 0, y: top, width: size.width, height: bottom - top))
                c.drawLinearGradient(g, start: CGPoint(x: 0, y: top), end: CGPoint(x: 0, y: bottom), options: []); c.restoreGState()
            }
            band(UIColor(red: 0.20, green: 0.42, blue: 0.72, alpha: 1), UIColor(red: 0.98, green: 0.78, blue: 0.62, alpha: 1), 0, 760)
            UIColor(red: 1, green: 0.95, blue: 0.82, alpha: 1).setFill(); c.fillEllipse(in: CGRect(x: 520, y: 470, width: 170, height: 170))
            band(UIColor(red: 0.16, green: 0.45, blue: 0.62, alpha: 1), UIColor(red: 0.10, green: 0.30, blue: 0.48, alpha: 1), 760, 1280)
            band(UIColor(red: 0.88, green: 0.78, blue: 0.62, alpha: 1), UIColor(red: 0.74, green: 0.60, blue: 0.44, alpha: 1), 1280, 1600)
        }
        return img.jpegData(compressionQuality: 0.85).flatMap { keepPicture($0) }
    }

    /// 缩小但保住透明（抠图用：不转成 JPEG）
    nonisolated static func shrink(_ data: Data, side: CGFloat = 1200) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),      // 直接取缩略，不把几千万像素的原图整张解开
              let cg = CGImageSourceCreateThumbnailAtIndex(src, CGImageSourceGetPrimaryImageIndex(src), [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                     kCGImageSourceThumbnailMaxPixelSize: Int(side)] as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// 已经是 App 压好的 JPEG（够小、没带拍摄地点机型这些）：原样用，不再压第二遍（发九张要卡一下，画质也多掉一次）
    nonisolated static func ready(_ data: Data, side: Int) -> Bool {
        guard data.starts(with: [0xFF, 0xD8, 0xFF]), data.prefix(65_536).range(of: Data("ns.adobe.com/xap".utf8)) == nil,
              let src = CGImageSourceCreateWithData(data as CFData, nil), let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int, max(w, h) <= side,
              (p[kCGImagePropertyOrientation] as? Int ?? 1) == 1 else { return false }
        let extra = [kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary, kCGImagePropertyMakerAppleDictionary, kCGImagePropertyExifAuxDictionary]
        let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:], tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        return extra.allSatisfy { p[$0] == nil }
            && Set(exif.keys).isSubset(of: [kCGImagePropertyExifColorSpace, kCGImagePropertyExifPixelXDimension, kCGImagePropertyExifPixelYDimension])
            && Set(tiff.keys).isSubset(of: [kCGImagePropertyTIFFOrientation, kCGImagePropertyTIFFXResolution, kCGImagePropertyTIFFYResolution, kCGImagePropertyTIFFResolutionUnit])
    }

    // MARK: 长截图

    /// 又窄又长的：长边压到 1600 就只剩一条，字全糊了。宽留到 1080 以内、长不过 12000
    nonisolated static func room(_ w: Int, _ h: Int) -> Int {
        guard w > 0, h > 1600, h * 2 > w * 5 else { return 1600 }
        let k = min(1, 1080 / Double(w), 12000 / Double(h))
        return max(1600, Int((Double(h) * k).rounded()))
    }

    /// 发给模型时切成几截：整张发过去，那边也会缩成一条。一般的是 1
    nonisolated static func pieces(_ w: Int, _ h: Int, most: Int = 8) -> Int {
        guard w > 0, h > 1600, h * 2 > w * 5 else { return 1 }
        return min(most, max(2, Int((Double(h) / (Double(w) * 1.5)).rounded(.up))))
    }

    /// 摆正以后的宽和高（只看一眼文件头，不解开）
    nonisolated static func pixels(_ s: CGImageSource) -> (w: Int, h: Int)? {
        guard let p = CGImageSourceCopyPropertiesAtIndex(s, CGImageSourceGetPrimaryImageIndex(s), nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (p[kCGImagePropertyOrientation] as? Int ?? 1) > 4 ? (h, w) : (w, h)
    }

    /// 从上到下切开，接缝处多带一条，字不会刚好被切成两半
    nonisolated static func slice(_ cg: CGImage, most: Int = 8) -> [CGImage] {
        let n = pieces(cg.width, cg.height, most: most)
        guard n > 1 else { return [cg] }
        let step = (cg.height + n - 1) / n
        return (0..<n).compactMap { i in
            let top = max(0, i * step - 48), end = min(cg.height, (i + 1) * step)
            return cg.cropping(to: CGRect(x: 0, y: top, width: cg.width, height: end - top))
        }
    }

    nonisolated static func cutUp(_ data: Data, most: Int = 8) -> [Data] {
        guard let cg = UIImage(data: data)?.cgImage else { return [data] }
        let all = slice(cg, most: most).compactMap { shrink(UIImage(cgImage: $0), to: 1700).jpegData(compressionQuality: 0.8) }      // 份额少、一截还很长的：再缩一点
        return all.isEmpty ? [data] : all
    }

    private static var tall: [String: Int] = [:]
    private static let cuts = NSCache<NSString, NSArray>()

    /// 存着的这张要切成几截
    func pieces(_ name: String) -> Int {
        if let n = Home.tall[name] { return n }
        guard let u = pictureURL(name), let s = CGImageSourceCreateWithURL(u as CFURL, nil), let z = Home.pixels(s) else { return 1 }
        let n = Home.pieces(z.w, z.h)
        Home.tall[name] = n
        return n
    }

    /// 一条里的每张各切几截：一条最多二十截上下，一次发九张长图也不会撑爆
    func shares(_ names: [String]) -> [Int] {
        let long = names.filter { pieces($0) > 1 }.count, most = min(8, max(1, (20 - names.count + long) / max(long, 1)))
        return names.map { min(most, pieces($0)) }
    }

    /// 先在后台切好，切过的记着：一回里要发好几次
    func cutLong(_ names: [String]) async {
        for (n, k) in zip(names, shares(names)) where k > 1 && Home.cuts.object(forKey: "\(n)|\(k)" as NSString) == nil {
            guard let d = picture(n) else { continue }
            let all = await Task.detached { Home.cutUp(d, most: k) }.value
            Home.cuts.setObject(all as NSArray, forKey: "\(n)|\(k)" as NSString)
        }
    }

    /// 发给模型的那几张：长图是切开的，别的就它一张
    func strips(_ names: [String]) -> [Data] {
        var out: [Data] = []
        for (n, k) in zip(names, shares(names)) {
            let key = "\(n)|\(k)" as NSString
            if k > 1, let had = Home.cuts.object(forKey: key) as? [Data] { out += had; continue }
            guard let d = picture(n) else { continue }
            guard k > 1 else { out.append(pieces(n) > 1 ? Home.slim(d, side: 1600) ?? d : d); continue }
            let all = Home.cutUp(d, most: k)
            Home.cuts.setObject(all as NSArray, forKey: key)
            out += all
        }
        return out
    }

    /// 不整张解开，直接取缩略再压成 JPEG（九张大图也不撑爆内存）。side 不写：长边 1600，长截图放宽
    nonisolated static func slim(_ data: Data, side: Int? = nil, quality: Double = 0.8) -> Data? {
        let side = side ?? CGImageSourceCreateWithData(data as CFData, nil).flatMap(Home.pixels).map { Home.room($0.w, $0.h) } ?? 1600
        if ready(data, side: side) { return data }
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, CGImageSourceGetPrimaryImageIndex(src), [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                     kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary) else { return nil }
        return UIImage(cgImage: cg).jpegData(compressionQuality: quality)
    }

    nonisolated static func shrink(_ img: UIImage, to side: CGFloat = 1600) -> UIImage {
        let s = img.size, long = max(s.width, s.height)
        guard long > side else { return img }
        let k = side / long, size = CGSize(width: (s.width * k).rounded(), height: (s.height * k).rounded())
        let f = UIGraphicsImageRendererFormat.default()
        f.scale = 1
        return UIGraphicsImageRenderer(size: size, format: f).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
    }

    /// 还发着的图里还没认过字的，认一遍（手机自己认，不联网）
    func readPictures() async {
        let chat = id
        for b in live() where b.mine && !b.pictures.isEmpty && b.sight.isEmpty {
            var got: [String] = []
            for (i, name) in b.pictures.enumerated() {
                guard let d = picture(name) else { continue }
                let t = await Task.detached { Home.letters(d) }.value
                got.append(b.pictures.count > 1 ? "第\(i + 1)张：" + (t.isEmpty ? "（没看出什么）" : t) : t)
            }
            guard b.sight.isEmpty else { continue }      // 认的这会儿，别家已经帮忙看过了
            b.sight = got.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if b.sight.isEmpty { b.sight = "（手机没看出什么）" }
            guard !bubbles.contains(where: { $0 === b }) else { continue }
            // 认的这会儿换了对话：写回原来那段，不然按图里的字搜不到
            if let now = bubbles.first(where: { $0.id == b.id }) { if now.sight.isEmpty { now.sight = b.sight } } else if id != chat { fillSight(chat, line: b.id, b.sight) }
        }
    }

    /// 模型自己看得了图的：不等手机认完，先发出去（一次发九张长截图，要认好几秒）。认出的字留着搜索、以后不带原图时用
    func readAside() {
        func left() -> Bool { live().contains { $0.mine && !$0.pictures.isEmpty && $0.sight.isEmpty } }
        guard !sighting, left() else { return }
        sighting = true
        let chat = id
        Task {
            while id == chat, left() { await readPictures() }      // 认的这会儿又发来的，接着认。换了对话就停，那边回复时再认自己的
            sighting = false
            if id == chat, !writing { save() }      // 回复比认字先完：补存一次
            if id != chat { readAside() }      // 换过去的那段也发了图，刚才被这一趟挡着
        }
    }

    /// 手机自己看一眼：画面里大概是什么（英文词，模型看得懂）+ 认出的字
    nonisolated static func letters(_ data: Data) -> String {
        guard let cg = UIImage(data: data)?.cgImage else { return "" }
        let look = VNClassifyImageRequest()
        let codes = VNDetectBarcodesRequest(), faces = VNDetectFaceRectanglesRequest(), pets = VNRecognizeAnimalsRequest()
        try? VNImageRequestHandler(cgImage: cg).perform([look, codes, faces, pets])
        var lines: [String] = []
        let parts = slice(cg)      // 长截图一截一截认：整张认，字太小会漏
        for part in parts {
            let read = VNRecognizeTextRequest()
            read.recognitionLevel = .accurate
            read.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
            read.usesLanguageCorrection = true
            try? VNImageRequestHandler(cgImage: part).perform([read])
            let got = (read.results ?? []).compactMap { $0.topCandidates(1).first?.string }, before = lines.suffix(3)
            lines += got.prefix(3).filter { !before.contains($0) }      // 接缝处多带的那条，不写两遍
            lines += got.dropFirst(3)
        }
        let things = (look.results ?? []).filter { $0.confidence > 0.3 }.prefix(8).map(\.identifier)
        let words = lines.joined(separator: "\n").prefix(parts.count > 1 ? 8000 : 3000)
        var out: [String] = []
        if !things.isEmpty { out.append("画面里大概有：" + things.joined(separator: ", ")) }
        if let n = faces.results?.count, n > 0 { out.append("看得到 \(n) 张人脸") }
        let animals = (pets.results ?? []).compactMap { $0.labels.first?.identifier }
        if !animals.isEmpty { out.append("动物：" + animals.joined(separator: ", ")) }
        let links = (codes.results ?? []).compactMap(\.payloadStringValue).prefix(5)
        if !links.isEmpty { out.append("二维码、条形码里写着：" + links.joined(separator: "；")) }
        if !words.isEmpty { out.append("图里的字：" + words) }
        return out.joined(separator: "\n")
    }

    /// 允许过帮忙看图的 AI（问过一次就记住）。认的是「哪一家 + 哪个地址」：换了中转要重新问
    static func eye(_ m: Mind) -> String { m.id + "|" + Home.mark(m.base) }
    var lookers: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "lookers") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "lookers") }
    }

    /// 现在这个看不了图：找接着的另一家（没试出看不了的），先问她，允许了就让它写几句描述
    func borrowEyes(for mind: Mind) async {
        let waiting = live().filter { $0.mine && !$0.pictures.isEmpty && !lookOdd.contains($0.id) && !$0.sight.contains("帮忙看的）") }
        let pick = Ability.eyes      // 设置 → 能力 → 图片识别：自动、指定一家、不借
        guard pick != "none" else { return }
        let can = minds.filter { $0.id != mind.id && $0.blind != true }
        guard !waiting.isEmpty, let eyes = pick.isEmpty ? can.first : can.first(where: { $0.id == pick }), !lookDeclined.contains(Home.eye(eyes)) else { return }
        if !lookers.contains(Home.eye(eyes)) {
            guard lookAnswer == nil, !Task.isCancelled else { return }      // 停了就别再挂弹窗
            let yes = await withCheckedContinuation { c in lookAnswer = c; lookAsk = eyes }
            guard yes, !Task.isCancelled else { if !yes { lookDeclined.insert(Home.eye(eyes)) }; return }
        }
        let client = eyes.client
        for b in waiting {
            await cutLong(b.pictures)
            let pics = strips(b.pictures)
            guard !pics.isEmpty else { continue }
            let ask = Turn(mine: true, text: "用中文把这\(pics.count > 1 ? "几" : "")张图看仔细：画面里有什么、在干什么、感觉怎样，图里的字原样抄下来。只写看到的，不猜。", pictures: pics)
            var got = ""
            do {
                let said = try await hear(client.reply([ask], model: eyes.model, system: "你在帮另一个看不了图的 AI 看图。", hands: false), model: eyes.model, base: eyes.base)
                if said?.blind == true { markBlind(eyes.id); return }      // 它其实也看不了：不当描述
                if said?.unseen == true { lookOdd.insert(b.id); continue }      // 只嫌这几张：没看到，不当描述，也别每一步都再借一回
                got = said?.text ?? ""
            } catch { return }      // 借不成：退回手机自己认
            if Task.isCancelled { return }
            let t = got.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { b.sight = "（\(eyes.name) 帮忙看的）" + t }
        }
        save()
    }

    func answerLook(_ yes: Bool) {
        if yes, let m = lookAsk { lookers.insert(Home.eye(m)) }
        lookAsk = nil
        lookAnswer?.resume(returning: yes)
        lookAnswer = nil
    }

    /// AI 截一眼现在的屏幕（只截这个 app 自己的窗口，键盘不在里面）
    func lookAtScreen(_ one: Act, in b: Bubble) async -> String {
        try? await Task.sleep(for: .milliseconds(700))      // 刚换的样子、刚开的页面等它动完
        guard let w = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows).first(where: \.isKeyWindow) else { return "现在截不了屏" }
        let f = UIGraphicsImageRendererFormat.default()
        f.scale = min(2, w.traitCollection.displayScale)
        let img = UIGraphicsImageRenderer(bounds: w.bounds, format: f).image { _ in _ = w.drawHierarchy(in: w.bounds, afterScreenUpdates: true) }
        guard let raw = img.jpegData(compressionQuality: 0.9), let small = Home.slim(raw, side: 1200), let name = keepPicture(small) else { return "截屏没存下来" }
        if let i = b.acts.firstIndex(where: { $0.id == one.id }) { b.acts[i].shot = name }
        shotFor[one.id] = name
        let blind = mind?.blind == true
        let note = blind ? "\n你看不了图，手机替你看了一眼：" + (await Task.detached { Home.letters(small) }.value) : ""
        return "截好了，图就在这次结果里（\(w.traitCollection.userInterfaceStyle == .dark ? "深色" : "浅色")模式，竖着 \(Int(w.bounds.width))×\(Int(w.bounds.height))）" + note
    }

    /// 工具 look_at_file：把文件的一页、一帧拿给 AI 亲眼看（跟截屏走同一条路，图跟着这次结果发过去）
    func lookAtFile(_ one: Act, _ d: [String: Any], in b: Bubble) async -> String {
        guard let c = (d["name"] as? String).flatMap(hold.near) else { return "没有这份。" + carriedBrief }
        guard granted("carried", c.id) else { return asking(c.about, kind: "carried", id: c.id) }
        guard let f = hold.named(c) else { return "「\(c.name)」打不开" }
        let page = max((d["page"] as? Int) ?? 1, 1)
        let second = max((d["second"] as? Double) ?? Double((d["second"] as? Int) ?? 0), 0)
        guard let got = await FileText.picture(of: f, name: c.name, page: page, second: second),
              let small = await Task.detached(operation: { Home.slim(got.data, side: 1800) }).value, let name = keepPicture(small) else {
            return "「\(c.name)」没有能看的画面：不是 PDF、图片、视频，或者页数超了，或者是加了密的 PDF"
        }
        if let i = b.acts.firstIndex(where: { $0.id == one.id }) { b.acts[i].shot = name }
        shotFor[one.id] = name
        seen[Home.seenKey(one, in: b), default: []].append(Grant(kind: "carried", id: c.id, ai: whoAsks, name: c.about))
        let note = mind?.blind == true ? "\n你看不了图，手机替你看了一眼：" + (await Task.detached { Home.letters(small) }.value) : ""
        return "看到了，图就在这次结果里：" + got.note + note
    }

    /// 导入的字体放 chats/fonts/，每次打开 app 登记一遍（只在这个 app 里能用）
    var fontDir: URL { shelf.home.appending(path: "fonts") }

    func registerFonts() {
        for u in (try? FileManager.default.contentsOfDirectory(at: fontDir, includingPropertiesForKeys: nil)) ?? [] {
            CTFontManagerRegisterFontsForURL(u as CFURL, .process, nil)
        }
    }

    /// 导一个字体文件进来，回它的名字（导不进回 nil）
    func importFont(_ url: URL) -> String? {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        guard let names = (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.compactMap({ CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String }),
              let name = names.first else { return nil }
        let had = (try? FileManager.default.contentsOfDirectory(at: fontDir, includingPropertiesForKeys: nil)) ?? []
        if had.contains(where: { FileManager.default.contentsEqual(atPath: $0.path(percentEncoded: false), andPath: url.path(percentEncoded: false)) }) { return name }      // 同一个文件导过了：不再存一份
        let to = fontDir.appending(path: UUID().uuidString + "." + url.pathExtension.lowercased()), listed = fonts.contains(name)
        do {
            try FileManager.default.createDirectory(at: fontDir, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: to)
        } catch { return nil }
        guard CTFontManagerRegisterFontsForURL(to as CFURL, .process, nil) else {      // 系统不收：没有同名的就是导不进；导过同名的，这份不留；跟系统自带的同名，留着这份，菜单里才列得出来
            let works = UIFont(name: name, size: 12) != nil
            if listed || !works { try? FileManager.default.removeItem(at: to) }
            return works ? name : nil
        }
        return name
    }

    /// 导入过的字体名
    var fonts: [String] {
        ((try? FileManager.default.contentsOfDirectory(at: fontDir, includingPropertiesForKeys: nil)) ?? []).flatMap { u in
            ((CTFontManagerCreateFontDescriptorsFromURL(u as CFURL) as? [CTFontDescriptor]) ?? []).compactMap { CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String }
        }
    }

    /// 「对方最近发的那张」当背景：拷一份（删了那段聊天，背景也还在）
    func lastPicture(before: Bubble? = nil) -> String? {
        guard let n = lastPhoto(before: before), let d = flat(n) else { return nil }
        return keepPicture(d)
    }

    /// 她说这句的时间，写在这句前面给 AI 看
    nonisolated static func stamp(_ d: Date) -> String {
        d.formatted(.ai.month().day().weekday(.abbreviated).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }
}

/// 聊天里她发的图：小方块排着，点开看大的
struct PictureStrip: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    let names: [String]
    var leading = false      // AI 从相册里拿出来的：跟它的话一起靠左
    @State private var open: String?
    @State private var spot = UUID().uuidString      // 从点的那张放大、缩回那张

    var body: some View {
        ScrollView(.horizontal) {
        HStack(spacing: 6) {
            ForEach(names, id: \.self) { n in
                if let img = home.small(n, names.count == 1 ? 320 : 200) {
                    Image(uiImage: img).resizable().scaledToFill()
                        .frame(width: names.count == 1 ? 180 : 96, height: names.count == 1 ? 180 : 96)
                        .clipShape(.rect(cornerRadius: 14))
                        .contentShape(.rect(cornerRadius: 14))
                        .onTapGesture { open = n }
                        .zoomSource(spot + n)
                        .accessibilityLabel("图片")
                        .accessibilityAddTraits(.isButton)
                }
            }
        }
        }
        .scrollIndicators(.hidden)
        .defaultScrollAnchor(leading || paint.left ? .leading : .trailing)
        .fullScreenCover(item: Binding { open.map(Shown.init) } set: { open = $0?.id }) { s in
            PictureViewer(name: s.id).zoomTarget(spot + s.id)
        }
    }

    private struct Shown: Identifiable { let id: String }
}

/// 输入框上面待发的图
struct PendingPictures: View {
    @Environment(Home.self) private var home
    @Binding var picked: [Data]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(picked.indices, id: \.self) { i in
                    if let img = home.small(picked[i], 120) {
                        Image(uiImage: img).resizable().scaledToFill().frame(width: 60, height: 60).clipShape(.rect(cornerRadius: 12))
                            .overlay(alignment: .topTrailing) {
                                Button { picked.remove(at: i) } label: { Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.6)) }
                                    .buttonStyle(.plain).padding(3).accessibilityLabel("移除待发送图片")
                            }
                    }
                }
            }
            .padding(.horizontal, 20).padding(.top, 10)
        }
        .scrollIndicators(.hidden)
    }
}
