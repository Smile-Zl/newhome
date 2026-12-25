import CryptoKit
import ImageIO
import PhotosUI
import SwiftUI
import UIKit

/// 表情包里的一张
nonisolated struct Meme: Codable, Identifiable, Equatable, Sendable {
    var id: String          // 内容的指纹：同一张图导两次只留一张
    var gif: Bool           // 会动的
    var words = ""          // 它表达什么（AI 按这个挑；图上有字照抄在里面）
    var used = 0            // AI 发过几次（只是记个数，挑的时候不看它）
    var at = Date.now
}

/// 表情包库：存在手机里（chats/memes），跟着备份走。图是对方自己导的，描述是 AI 看图写的、对方也能改
nonisolated struct MemeBox: Sendable {
    let home: URL
    static let most = 300                    // 最多存这么多张
    static let biggest = 8 * 1024 * 1024     // 单张最大

    var list: URL { home.appending(path: "memes.json") }
    static func ok(_ id: String) -> Bool { id.count == 64 && id.allSatisfy(\.isHexDigit) }
    func file(_ id: String) -> URL? { MemeBox.ok(id) ? home.appending(path: id) : nil }

    func all() -> [Meme] {
        ((try? JSONDecoder().decode([Meme].self, from: Data(contentsOf: list))) ?? []).filter { MemeBox.ok($0.id) }
    }

    private func keep(_ l: [Meme]) {
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try? JSONEncoder().encode(l).write(to: list, options: .atomic)
    }

    /// 导入的图要不要发给 AI 看一眼写描述：问过一次就记住
    static var asked: Bool { UserDefaults.standard.object(forKey: "meme.ai") != nil }
    static var readsWithAI: Bool { UserDefaults.standard.bool(forKey: "meme.ai") }
    static func set(ai: Bool) { UserDefaults.standard.set(ai, forKey: "meme.ai") }

    static func isGif(_ data: Data) -> Bool { data.starts(with: [0x47, 0x49, 0x46, 0x38]) }      // GIF8

    /// 把一张图备好、写进库的文件夹（还不进目录）。动图原样留着（会动）；别的缩到长边 512（透明底留着）。太大的、不是图的回 nil。
    /// 这一步慢，放后台做；进目录用 commit，在主线程上
    func prepare(_ data: Data) -> Meme? {
        guard !data.isEmpty, data.count <= MemeBox.biggest else { return nil }
        let gif = MemeBox.isGif(data)
        let kept: Data? = gif ? data : Home.shrink(data, side: 512)?.pngData()
        guard let kept, UIImage(data: kept) != nil else { return nil }
        let id = SHA256.hash(data: kept).map { String(format: "%02x", $0) }.joined()
        guard let f = file(id) else { return nil }
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: f.path) { guard (try? kept.write(to: f, options: .atomic)) != nil else { return nil } }
        return Meme(id: id, gif: gif)
    }

    /// 备好的几张记进目录：已经有的、超过上限的不记。回来的是这次真新加的
    func commit(_ fresh: [Meme]) -> [Meme] {
        var l = all(), added: [Meme] = []
        for m in fresh where !l.contains(where: { $0.id == m.id }) && l.count < MemeBox.most {
            l.append(m)
            added.append(m)
        }
        if !added.isEmpty { keep(l) }
        return added
    }

    func setWords(_ id: String, _ words: String) {
        var l = all()
        guard let i = l.firstIndex(where: { $0.id == id }) else { return }
        l[i].words = String(words.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        keep(l)
    }

    func bump(_ id: String) {
        var l = all()
        guard let i = l.firstIndex(where: { $0.id == id }) else { return }
        l[i].used += 1
        keep(l)
    }

    /// 从面板里去掉。图留着：以前发过的这张，聊天记录里还看得到
    func remove(_ id: String) {
        var l = all()
        l.removeAll { $0.id == id }
        keep(l)
    }

    /// 想表达的意思和一张表情的描述对得上多少：整句在里面最高，再数连着的两个字有几处对上。0 是对不上
    static func score(_ intent: String, _ words: String) -> Int {
        let words = words.lowercased().filter { !$0.isWhitespace && !$0.isPunctuation }, a = Array(intent.lowercased().filter { !$0.isWhitespace && !$0.isPunctuation })      // 英文的大小写、空格不算
        guard !a.isEmpty, !words.isEmpty else { return 0 }
        var s = words.contains(String(a)) ? 6 : 0
        if a.count >= 2 { for i in 0..<(a.count - 1) where words.contains(String(a[i...(i + 1)])) { s += 2 } }
        return s
    }

    /// 按意思挑一张：对得上最多的；一样多的随手拿一张（喜欢的那张可以反复发，不特意避开）。都对不上是 nil（不随便甩一张）
    static func pick(_ intent: String, from all: [Meme]) -> Meme? {
        let pairs = max(intent.filter { !$0.isWhitespace && !$0.isPunctuation }.count - 1, 1)
        // 整句在描述里，或者连着的两个字有一半以上对上，才算对得上（「不要生气」不会挑到「生气」）
        let scored = all.map { ($0, score(intent, $0.words)) }.filter { $0.1 >= 6 || $0.1 >= pairs }
        guard let best = scored.map(\.1).max() else { return nil }
        return scored.filter { $0.1 == best }.randomElement()?.0
    }

    /// 给 AI 看、给手机认字用的一帧（动图取第一帧），JPEG
    func frame(_ id: String) -> Data? {
        guard let f = file(id), let d = try? Data(contentsOf: f), let img = UIImage(data: d) else { return nil }
        let side = max(img.size.width, img.size.height, 1), k = min(1, 512 / side)
        let size = CGSize(width: img.size.width * k, height: img.size.height * k)
        let flat = UIGraphicsImageRenderer(size: size).image { ctx in      // 透明底垫成白的，不然 JPEG 里是黑的
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            img.draw(in: CGRect(origin: .zero, size: size))
        }
        return flat.jpegData(compressionQuality: 0.85)
    }

    /// 画出来用的图：动图拆成一帧帧（最多 60 帧，再长的隔几帧取一帧、整段都放得到、缩到长边 320），不动的就是它自己
    func picture(_ id: String, still: Bool = false) -> UIImage? {
        guard let f = file(id), let d = try? Data(contentsOf: f) else { return nil }
        guard MemeBox.isGif(d), let src = CGImageSourceCreateWithData(d as CFData, nil) else { return UIImage(data: d) }
        let n = CGImageSourceGetCount(src), step = (n + 59) / 60
        let small: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 320, kCGImageSourceCreateThumbnailWithTransform: true]
        if still || n < 2 { return CGImageSourceCreateThumbnailAtIndex(src, 0, small as CFDictionary).map { UIImage(cgImage: $0) } ?? UIImage(data: d) }      // 原图可能两千见方，一张就十几 MB
        var frames: [UIImage] = [], long = 0.0
        for i in 0..<n {
            if Task.isCancelled { return nil }      // 一下滑过去了：不拆了
            let info = (CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let t = (info?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (info?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
            long += t < 0.02 ? 0.1 : t
            if i % step == 0 || i == n - 1, let cg = CGImageSourceCreateThumbnailAtIndex(src, i, small as CFDictionary) { frames.append(UIImage(cgImage: cg)) }
        }
        return frames.isEmpty ? UIImage(data: d) : UIImage.animatedImage(with: frames, duration: long)
    }

    /// 在后台取图和描述（滑走了会跟着停）
    @concurrent func look(_ id: String, still: Bool, had: UIImage?) async -> (image: UIImage?, words: String) {
        (had ?? picture(id, still: still), all().first { $0.id == id }?.words ?? "")
    }
}

extension Home {
    var memes: MemeBox { MemeBox(home: shelf.home.appending(path: "memes")) }

    /// 导进来几张，回来真收进去几张。收完在后台挨张写描述
    func addMemes(_ datas: [Data]) async -> Int {
        let box = memes
        let ready = await Task.detached { datas.compactMap { box.prepare($0) } }.value
        let fresh = box.commit(ready)      // 目录只在主线程上改：不会跟改描述、删除互相盖掉
        memeTurn += 1
        let reader = MemeBox.readsWithAI ? mind : nil      // 这一批固定用现在这一家看，中途换了 AI 也不换
        if !fresh.isEmpty {
            let before = memeReading      // 一次导几十张：排着一张张看，不一起发出去（会被限流，没写上描述的它以后不会发）
            memeReading = Task { await before?.value; for m in fresh { await describe(m, by: reader) } }
        }
        return fresh.count
    }

    /// 给一张表情写描述：接着能看图的 AI 就让它看一眼写；不然手机自己认图上的字
    func describe(_ m: Meme, by mind: Mind?) async {
        let box = memes
        guard let frame = await Task.detached(operation: { box.frame(m.id) }).value else { return }
        var words = ""
        if let mind, mind.blind != true, MemeBox.readsWithAI {      // 取图这一会儿把开关关了：不发
            let ask = "这是对方存的一张表情包。用一句话（20 字以内）写它表达的情绪或意思，像「委屈巴巴」「得意地笑」「抱抱」这样的词放前面；图上有字就照抄在后面。只写这一句。"
            let said = try? await hear(mind.client.reply([Turn(mine: true, text: ask, pictures: [frame])], model: mind.model, system: "你在给表情包写描述，只写描述本身。", hands: false), model: mind.model, base: mind.base)
            if let said, !said.unseen { words = said.text }      // 它其实没看到图：那句是瞎猜的，不要
        }
        if words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let seen = await Task.detached { Home.letters(frame) }.value
            words = seen.split(whereSeparator: \.isNewline).first { $0.hasPrefix("图里的字：") }.map { String($0.dropFirst(5)) } ?? ""
        }
        guard !words.isEmpty, box.all().first(where: { $0.id == m.id })?.words.isEmpty == true else { return }      // 这期间对方自己写了：不盖
        box.setWords(m.id, words.split(whereSeparator: \.isNewline).joined(separator: " "))
        memeTurn += 1
    }

    /// 这张表情的描述（给 AI 看的那句里用）
    func memeWords(_ id: String) -> String { memes.all().first { $0.id == id }?.words ?? "" }

    /// 工具 send_sticker：按意思挑一张发出去
    func sendMeme(_ one: Act, _ d: [String: Any], in b: Bubble) -> String {
        let intent = (d["intent"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let all = memes.all()
        guard !all.isEmpty else { return "对方还没有存表情包" }
        guard let m = MemeBox.pick(intent, from: all) else {
            let some = all.map(\.words).filter { !$0.isEmpty }.shuffled().prefix(30).map { String($0.prefix(20)) }
            return "没有对得上「\(intent)」的表情。" + (some.isEmpty ? "存的表情都还没有描述，先别发" : "照这些描述里的词再挑，都不合适就不发：" + some.joined(separator: "、"))
        }
        memes.bump(m.id)
        memeFor[one.id] = m.id
        if let i = b.acts.firstIndex(where: { $0.id == one.id }) { b.acts[i].meme = m.id }
        return "发出去了一张：\(m.words)。对方已经看到这张图了，不用再用文字描述它"
    }
}

/// 一张表情：不套气泡，动图会动
struct MemeView: View {
    @Environment(Home.self) private var home
    let id: String
    var side: CGFloat = 132
    var still = false      // 只画第一帧（面板的格子里：一屏十几张都在动，又卡又费内存）
    @State private var image: UIImage?
    @State private var words = ""
    @State private var near = false      // 在屏幕里，或者就快滑到了：这时才拆成一帧帧（一张会动的要二十多 MB）
    private static let warm: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.countLimit = 6; return c }()      // 刚看过的几张：来回滑不用再拆

    var body: some View {
        Group {
            if let image { Moving(image: image).aspectRatio(image.size.width / max(image.size.height, 1), contentMode: .fit) }
            else { RoundedRectangle(cornerRadius: 12).fill(.fill.tertiary) }
        }
        .frame(maxWidth: side, maxHeight: side)
        .accessibilityElement().accessibilityLabel(words.isEmpty ? String(localized: "表情") : String(localized: "表情：\(words)"))
        .onGeometryChange(for: Bool.self) { g in
            g.bounds(of: .scrollView).map { $0.insetBy(dx: 0, dy: -400).intersects(CGRect(origin: .zero, size: g.size)) } ?? true      // 不在能滑的地方（长按时的预览）：就算在屏幕里
        } action: { near = $0 }
        .task(id: id + (near && !still ? "|动" : "")) {
            let frozen = still || !near
            let had = frozen ? nil : MemeView.warm.object(forKey: id as NSString)
            let got = await home.memes.look(id, still: frozen, had: had)
            guard !Task.isCancelled else { return }
            (image, words) = (got.image, got.words)
            if !frozen, let i = got.image { MemeView.warm.setObject(i, forKey: id as NSString) }
        }
    }
}

/// 能放动图的图片框（SwiftUI 自己的 Image 不会动）
private struct Moving: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> UIImageView {
        let v = UIImageView()
        v.contentMode = .scaleAspectFit
        v.clipsToBounds = true
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        v.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        v.setContentHuggingPriority(.defaultLow, for: .horizontal)
        v.setContentHuggingPriority(.defaultLow, for: .vertical)
        return v
    }

    func updateUIView(_ v: UIImageView, context: Context) {
        if v.image !== image { v.image = image }
    }
}

/// 输入框加号里的「表情」：你存的表情包。第一格是加号（从相册导，动图也行），点一张就发；长按改描述、删除
struct MemePanel: View {
    @AppStorage("meme.ai") private var reads = false
    @Environment(Home.self) private var home
    let send: (String) -> Void
    @State private var all: [Meme] = []
    @State private var picked: [PhotosPickerItem] = []
    @State private var busy = false
    @State private var naming: Meme?
    @State private var words = ""
    @State private var waiting: [PhotosPickerItem] = []
    @State private var asking = false
    @State private var binning: Meme?      // 要删的那张：先问

    /// 把挑好的几张收进来：一张一张读、一张一张收
    private func take() {
        let items = waiting
        waiting = []
        Task {
            var added = 0
            for i in items {
                guard let d = try? await i.loadTransferable(type: Data.self) else { continue }
                added += await home.addMemes([d])
            }
            busy = false
            if added < items.count { home.flash(String(localized: "\(items.count - added) 张未添加（已存在、文件过大或无法读取）")) }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                    PhotosPicker(selection: $picked, maxSelectionCount: 20, matching: .images) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12).strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            if busy { ProgressView() } else { Image(systemName: "plus").font(.ui(.title3)).foregroundStyle(.secondary) }
                        }
                        .aspectRatio(1, contentMode: .fit)
                    }
                    .accessibilityLabel("添加表情")
                    ForEach(all.reversed()) { m in
                        Button { send(m.id) } label: { MemeView(id: m.id, side: 96, still: true).frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit) }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("描述", systemImage: "pencil") { words = m.words; naming = m }
                                Button("删除", systemImage: "trash", role: .destructive) { binning = m }
                            }
                    }
                }
                .padding(16)
            }
            .navigationTitle("表情").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {      // 头一回导入时问过的那件事，随时能改主意
                    Menu { Toggle("由 AI 添加描述", isOn: $reads) } label: { Label("更多", systemImage: "ellipsis") }
                }
            }
            .askDelete($binning, title: { _ in String(localized: "删除此表情？") }, message: { _ in String(localized: "已发送的消息中仍会显示此表情。") }) { home.memes.remove($0.id); home.memeTurn += 1 }
            .alert("描述", isPresented: Binding { naming != nil } set: { if !$0 { naming = nil } }) {
                TextField("表达的含义", text: $words)
                Button("保存") { if let m = naming { home.memes.setWords(m.id, words); home.memeTurn += 1 } }
                Button("取消", role: .cancel) {}
            }
            .confirmationDialog("让 \(home.mind?.name ?? "AI") 为表情添加描述？", isPresented: $asking, titleVisibility: .visible) {
                Button("允许") { MemeBox.set(ai: true); take() }
                Button("不使用") { MemeBox.set(ai: false); take() }
                Button("取消", role: .cancel) { waiting = []; busy = false }
            } message: { Text("AI 会根据描述选择表情。允许后，导入的图片会发送给当前连接的 AI 进行识别；选择「不使用」则仅在本机识别图片中的文字。") }
        }
        .task(id: home.memeTurn) { all = home.memes.all() }
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            busy = true
            waiting = items
            if MemeBox.asked || home.mind == nil { take() } else { asking = true }      // 头一回：问一声要不要让 AI 看图写描述
        }
    }
}
