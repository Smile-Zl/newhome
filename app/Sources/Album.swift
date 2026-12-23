import Photos
import UIKit
import Vision

/// 手机相册：只在对方要找照片的时候翻。认字、认东西都在手机上做，发给 AI 的是认出来的字；
/// 点名要哪一张才把那一张拿出来
enum Album {
    nonisolated struct Hit: Sendable, Equatable {
        var id: String
        var at: Date
        var screen: Bool
        var words = ""
        var things: [String] = []

        func line(_ n: Int) -> String {
            "- #\(n) " + Phone.stamp(at) + (screen ? " 截图" : " 照片") + (things.isEmpty ? "" : "，画面：" + things.prefix(5).joined(separator: "、"))
                + (words.isEmpty ? "" : "，图里的字：" + String(words.replacingOccurrences(of: "\n", with: " ").prefix(160)))
        }
    }

    static var allowed: Bool { [.authorized, .limited].contains(PHPhotoLibrary.authorizationStatus(for: .readWrite)) }
    static func ask() async -> Bool { [.authorized, .limited].contains(await PHPhotoLibrary.requestAuthorization(for: .readWrite)) }

    /// 对得上没有：要找的字里有一个在图里，或者要找的东西里有一个在画面里；都没写就都算
    nonisolated static func match(_ h: Hit, words: [String], things: [String]) -> Bool {
        if words.isEmpty, things.isEmpty { return true }
        let text = h.words.lowercased().filter { !$0.isWhitespace }
        return words.contains { text.contains($0.lowercased().filter { !$0.isWhitespace }) } || things.contains { t in h.things.contains { $0.lowercased().contains(t.lowercased()) } }
    }

    /// 从新到旧翻这段日子里的照片，最多翻 60 张、25 秒。ok：还让不让翻（翻到一半在设置里关掉了就停）；missed：原图没下载下来、没看到里面的有几张
    @concurrent static func find(from: Date, to: Date, screen: Bool?, words: [String], things: [String], want: Int, ok: @escaping @MainActor @Sendable () -> Bool) async -> (hits: [Hit], looked: Int, all: Int, missed: Int) {
        let o = PHFetchOptions()
        o.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate < %@ AND mediaType == %d", from as NSDate, to as NSDate, PHAssetMediaType.image.rawValue)
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let found = PHAsset.fetchAssets(with: o), until = Date.now.addingTimeInterval(25)
        var all: [PHAsset] = []
        found.enumerateObjects { a, _, _ in all.append(a) }
        if let screen { all.removeAll { $0.mediaSubtypes.contains(.photoScreenshot) != screen } }
        var hits: [Hit] = [], looked = 0, missed = 0
        for a in all.prefix(60) {
            if Task.isCancelled || hits.count >= want || Date.now > until { break }
            guard await ok() else { break }
            looked += 1
            let img = await picture(a, side: 1400, wait: 4), cg = img?.cgImage
            if cg == nil { missed += 1 }
            autoreleasepool {
                var h = Hit(id: a.localIdentifier, at: a.creationDate ?? from, screen: a.mediaSubtypes.contains(.photoScreenshot))
                if let img, let cg { (h.words, h.things) = see(cg, CGImagePropertyOrientation(img.imageOrientation)) }
                if match(h, words: words, things: things) { hits.append(h) }
            }
        }
        return (hits, looked, all.count, missed)
    }

    @concurrent static func full(_ id: String) async -> Data? {
        guard let a = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        return await picture(a, side: 1800, wait: 30)?.jpegData(compressionQuality: 0.85)
    }

    /// 取一张。原图在 iCloud 上的要下载：最多等 wait 秒，到时间、停下了就不等了
    nonisolated private static func picture(_ a: PHAsset, side: CGFloat, wait: Double) async -> UIImage? {
        let o = PHImageRequestOptions()
        o.isNetworkAccessAllowed = true
        o.deliveryMode = .highQualityFormat      // 只回一次
        o.resizeMode = .exact
        let once = Once()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<UIImage?, Never>) in
                once.hold(c)
                once.begin(PHImageManager.default().requestImage(for: a, targetSize: CGSize(width: side, height: side), contentMode: .aspectFit, options: o) { i, _ in once.give(i) })
                Task {
                    try? await Task.sleep(for: .seconds(wait))
                    once.quit()
                }
            }
        } onCancel: { once.quit() }
    }

    /// 几边都可能来回话：只算头一个
    private nonisolated final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: CheckedContinuation<UIImage?, Never>?, done = false, request: PHImageRequestID?
        /// 系统那边的编号。还没拿到就已经停下了：一拿到就撤
        func begin(_ n: PHImageRequestID) {
            lock.lock()
            let late = done
            request = n
            lock.unlock()
            if late { PHImageManager.default().cancelImageRequest(n) }
        }
        /// 不等了：系统那边的下载也停
        func quit() {
            lock.lock()
            let n = done ? nil : request, c = waiting
            (waiting, done) = (nil, true)
            lock.unlock()
            c?.resume(returning: nil)
            if let n { PHImageManager.default().cancelImageRequest(n) }
        }
        func hold(_ c: CheckedContinuation<UIImage?, Never>) {
            lock.lock()
            let late = done
            if !late { waiting = c }
            lock.unlock()
            if late { c.resume(returning: nil) }      // 还没开始就停下了
        }
        @discardableResult func give(_ i: UIImage?) -> Bool {
            lock.lock()
            let c = waiting
            (waiting, done) = (nil, true)
            lock.unlock()
            c?.resume(returning: i)
            return c != nil
        }
    }

    /// up：拍的时候手机横着竖着，字才是正的
    nonisolated private static func see(_ cg: CGImage, _ up: CGImagePropertyOrientation) -> (String, [String]) {
        let read = VNRecognizeTextRequest(), look = VNClassifyImageRequest()
        read.recognitionLevel = .accurate
        read.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        try? VNImageRequestHandler(cgImage: cg, orientation: up).perform([read, look])
        return ((read.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n"),
                (look.results ?? []).filter { $0.confidence > 0.3 }.prefix(8).map(\.identifier))
    }
}

extension Home {
    /// 工具 photos：在相册里找、拿出一张
    func photos(_ one: Act, _ d: [String: Any], in b: Bubble) async -> String {
        let chat = id
        guard await Album.ask() else { return "对方没让 Yowo 看相册。要用就请对方到 iPhone 的 设置 → Yowo → 照片 里打开，或者直接把那张发到聊天里" }
        if let n = (d["show"] as? Int) ?? Int(d["show"] as? String ?? "") {
            let had = album[id] ?? []
            guard n >= 1, n <= had.count else { return "没有 #\(n)，先找一遍再说要哪张" }
            let h = had[n - 1]
            guard let data = await Album.full(h.id) else { return "这张打不开，可能刚被删了，或者原图在 iCloud 上没下载下来" }
            guard !Task.isCancelled, id == chat else { return "停下了" }
            guard !blocked.contains("photos") else { return "对方刚才把看相册关掉了，没拿" }
            guard let name = keepPicture(data) else { return "这张没存下来" }
            if let i = b.acts.firstIndex(where: { $0.id == one.id }) { b.acts[i].shot = name }
            shotFor[one.id] = name
            let note = mind?.blind == true ? "\n你看不了图，手机替你看了一眼：" + (await Task.detached { Home.letters(data) }.value) : ""
            return "放出来了，对方看得到，图也在这次结果里：" + Phone.stamp(h.at) + (h.screen ? " 的截图" : " 拍的") + note
        }
        let cal = Calendar.current
        func day(_ k: String) -> Date? { (d[k] as? String).flatMap { $0.isEmpty ? nil : Phone.when($0)?.date }.map(cal.startOfDay) }
        for k in ["from", "to"] { if let s = d[k] as? String, !s.isEmpty, day(k) == nil { return "\(k) 认不出是哪天，写成 2026-12-08" } }
        let last = day("to") ?? day("from") ?? cal.startOfDay(for: .now)
        let first = day("from") ?? cal.date(byAdding: .day, value: -30, to: last) ?? last      // 没说哪天：最近一个月
        guard first <= last, let end = cal.date(byAdding: .day, value: 1, to: last) else { return "from 要在 to 前面" }
        func list(_ k: String) -> [String] { ((d[k] as? [String]) ?? (d[k] as? String)?.components(separatedBy: CharacterSet(charactersIn: " ,，、")) ?? []).filter { !$0.isEmpty } }
        let words = list("words"), things = list("things")
        let screen: Bool? = ["photo": false, "screenshot": true][d["kind"] as? String ?? ""]
        let got = await Album.find(from: first, to: end, screen: screen, words: words, things: things, want: 10) { [weak self] in self?.blocked.contains("photos") == false }
        guard !Task.isCancelled, id == chat else { return "停下了" }
        guard !blocked.contains("photos") else { return "对方刚才把看相册关掉了，没再翻" }
        let dim = got.missed == 0 ? "" : "（里面有 \(got.missed) 张原图还在 iCloud 上、没下载下来，不知道拍的是什么）"
        let some = PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited ? "（对方只给 Yowo 看了一部分照片，没给的找不到）" : ""
        let range = Recall.day(first) + (first == last ? "" : " 到 " + Recall.day(last))
        guard !got.hits.isEmpty else { return range + " 一共 \(got.all) 张，翻了最近的 \(got.looked) 张，没有对得上的。" + dim + (got.looked < got.all ? "把日子说得具体一点再找" : "") + some }
        let base = album[id]?.count ?? 0
        album[id, default: []] += got.hits
        return range + " 一共 \(got.all) 张，翻了 \(got.looked) 张，对得上的\(dim)：\n" + got.hits.enumerated().map { $1.line(base + $0 + 1) }.joined(separator: "\n")
            + "\n这些是手机认出来的字和东西，不一定准，也还没给对方看。要把哪张拿出来给对方看、自己也看清楚，就写 show" + some
    }
}
