import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// 系统分享面板里点 Yowo 升起来的那一页：看一眼分享了什么，写一句话，交给 App。
/// 这里不连网、拿不到密钥：只把东西放进 App Group，由 App 去发
final class ShareController: UIViewController {
    private let load = ShareLoad()

    override func viewDidLoad() {
        super.viewDidLoad()
        let page = UIHostingController(rootView: ShareForm(load: load, cancel: { [weak self] in self?.cancel() }, done: { [weak self] in self?.finish() }))
        addChild(page)
        page.view.frame = view.bounds
        page.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(page.view)
        page.didMove(toParent: self)
        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        Task { await load.take(items) }
        NotificationCenter.default.addObserver(self, selector: #selector(left), name: .NSExtensionHostDidEnterBackground, object: nil)
    }

    private func cancel() {
        Inbox.clear(load.id)
        extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
    }

    /// 存好以后人去了 Yowo（或者别处）：这一页收掉，回来时不再挡着
    @objc private func left() { if load.kept { finish() } }

    private func finish() { extensionContext?.completeRequest(returningItems: nil) }
}

/// 把分享过来的东西一样样收好：图和文件拷进 App Group，文字和链接记下来
@Observable final class ShareLoad {
    let id = Inbox.number()
    var text = ""
    var files: [String] = []
    var thumbs: [UIImage] = []
    var missed: [String] = []
    var ready = false
    var kept = false      // 存好了，等着打开 App

    var folder: URL { Inbox.files(id) }
    var empty: Bool { text.isEmpty && files.isEmpty }

    func take(_ items: [NSExtensionItem]) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var words: [String] = []
        for item in items {
            let title = (item.attributedContentText?.string ?? item.attributedTitle?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            var link = false, said = false
            for p in item.attachments ?? [] {
                let types = p.registeredTypeIdentifiers.compactMap { UTType($0) }
                if let t = types.first(where: { $0.conforms(to: .image) }) { await copy(p, t) }
                else if types.contains(where: { $0.conforms(to: .fileURL) }) || types.contains(where: { $0.conforms(to: .movie) || $0.conforms(to: .audio) || $0.conforms(to: .pdf) }) {
                    if let t = types.first(where: { $0.conforms(to: .data) && !$0.conforms(to: .url) }) { await copy(p, t) } else { await copyLinked(p) }
                } else if types.contains(where: { $0.conforms(to: .url) }) {
                    if let u = await string(p, NSURL.self) { words.append(title.isEmpty || title == u ? u : title + "\n" + u); link = true }
                } else if types.contains(where: { $0.conforms(to: .text) }) {
                    if let s = await string(p, NSString.self), !s.isEmpty { words.append(s); said = true }
                } else if let t = types.first(where: { $0.conforms(to: .data) }) { await copy(p, t) }
            }
            if !link, !said, !title.isEmpty, !files.contains(where: { $0.hasPrefix(title) }) { words.append(title) }      // 图文一起分享的，字也要；只是文件名的不要
        }
        let all = words.joined(separator: "\n\n")
        if all.count > 4000 {      // 一大篇：存成一份文件，不把输入框塞满
            let n = Inbox.name(String(localized: "分享的文字"), "txt", taken: files)
            if (try? Data(all.utf8).write(to: folder.appending(path: n))) != nil { files.append(n) } else { missed.append(n) }
        } else { text = all }
        ready = true
    }

    private func string(_ p: NSItemProvider, _ kind: any NSItemProviderReading.Type) async -> String? {
        await withCheckedContinuation { c in
            _ = p.loadObject(ofClass: kind) { @Sendable got, _ in c.resume(returning: (got as? NSURL)?.absoluteString ?? (got as? NSString).map { $0 as String }) }
        }
    }

    private func copy(_ p: NSItemProvider, _ type: UTType) async {
        let name = Inbox.name(p.suggestedName ?? "", type.preferredFilenameExtension ?? "", taken: files), to = folder.appending(path: name), most = Inbox.most, image = type.conforms(to: .image)
        let ok = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            _ = p.loadFileRepresentation(forTypeIdentifier: type.identifier) { @Sendable url, _ in      // 给的是临时文件，出了这里就没了：当场拷走
                guard let url, let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, image || size <= most else { c.resume(returning: false); return }
                c.resume(returning: (try? FileManager.default.copyItem(at: url, to: to)) != nil)
            }
        }
        guard ok else { missed.append(name); return }
        var kept = name
        if image, !ShareLoad.pictures.contains((name as NSString).pathExtension.lowercased()) {      // 截屏、别的 App 内存里的图不说是什么格式：看一眼内容，补上后缀，App 才当图片发
            let kind = CGImageSourceCreateWithURL(to as CFURL, nil).flatMap { CGImageSourceGetType($0) }.flatMap { UTType($0 as String) }
            kept = Inbox.name(name, kind?.preferredFilenameExtension ?? "jpg", taken: files)
            if (try? FileManager.default.moveItem(at: to, to: folder.appending(path: kept))) == nil { kept = name }
        }
        files.append(kept)
        if image, let t = ShareLoad.thumb(folder.appending(path: kept)) { thumbs.append(t) }
    }

    /// 只给了文件在哪的：照着地方拷过来
    private func copyLinked(_ p: NSItemProvider) async {
        let folder = folder, taken = files, most = Inbox.most
        let name: String? = await withCheckedContinuation { c in
            _ = p.loadObject(ofClass: NSURL.self) { @Sendable got, _ in
                guard let url = got as? URL, url.isFileURL else { c.resume(returning: nil); return }
                let open = url.startAccessingSecurityScopedResource()
                defer { if open { url.stopAccessingSecurityScopedResource() } }
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? .max
                let name = Inbox.name(url.deletingPathExtension().lastPathComponent, url.pathExtension, taken: taken)
                c.resume(returning: size <= most && (try? FileManager.default.copyItem(at: url, to: folder.appending(path: name))) != nil ? name : nil)
            }
        }
        if let name { files.append(name) } else { missed.append(p.suggestedName ?? "文件") }
    }

    static let pictures = ["jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "bmp", "tiff"]

    /// 小图直接按小尺寸取，不整张解开：分享页能用的内存很少
    private static func thumb(_ u: URL) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(u as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 240] as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}

struct ShareForm: View {
    let load: ShareLoad
    let cancel: () -> Void
    let done: () -> Void
    @State private var note = ""
    @State private var to = Board.glance.chat == nil ? Board.glance.minds.first.map { "+" + $0.id } ?? "" : "now"      // now 是正开着的那段；+ 开头的是跟这家开一段新的
    @State private var failed = false
    @FocusState private var typing: Bool
    @Environment(\.openURL) private var openURL
    private let minds = Board.glance.minds, chat = Board.glance.chat

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if !load.ready { ProgressView().frame(maxWidth: .infinity) }
                    if !load.thumbs.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(load.thumbs.indices, id: \.self) { i in
                                    Image(uiImage: load.thumbs[i]).resizable().scaledToFill().frame(width: 72, height: 72).clipShape(.rect(cornerRadius: 12)).accessibilityLabel("图片")
                                }
                            }
                        }
                    }
                    ForEach(load.files.filter { !ShareLoad.pictures.contains(($0 as NSString).pathExtension.lowercased()) }, id: \.self) { Label($0, systemImage: "doc").lineLimit(1) }
                    if !load.text.isEmpty { Text(load.text).lineLimit(4).foregroundStyle(.secondary) }
                    if load.ready, load.empty { Text("没有可以添加的内容").foregroundStyle(.secondary) }
                } footer: {
                    if !load.missed.isEmpty { let lost = load.missed.joined(separator: String(localized: "、")); Text("未添加：\(lost)。单个文件不超过 20 MB。") }
                }
                Section { TextField("添加说明", text: $note, axis: .vertical).lineLimit(2...6).focused($typing).accessibilityIdentifier("分享.说明") }
                if !minds.isEmpty {
                    Section {
                        Picker("发送给", selection: $to) {
                            if let chat { Text(chat.name).tag("now") }
                            ForEach(minds, id: \.id) { Text("\($0.name) · 新对话").tag("+" + $0.id) }
                        }
                    }
                }
            }
            .overlay {
                if load.kept {      // 存好了就跳去 Yowo；没跳成就说一声、给个按钮，自己点开 Yowo 也一样
                    ContentUnavailableView {
                        Label("已保存到 Yowo", systemImage: "checkmark.circle")
                    } description: {
                        Text(!sends ? "打开 Yowo 后，内容会出现在输入框中。" : "打开 Yowo 后自动发送。")
                    } actions: {
                        Button("打开 Yowo", action: visit).buttonStyle(.borderedProminent).accessibilityIdentifier("分享.打开")
                    }
                    .background(Color(.systemGroupedBackground))
                }
            }
            .navigationTitle("Yowo").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if load.kept { ToolbarItem(placement: .confirmationAction) { Button("完成", action: done) } }
                else {
                    ToolbarItem(placement: .cancellationAction) { Button("取消", action: cancel) }
                    ToolbarItem(placement: .confirmationAction) { Button(sends ? "发送" : "添加", action: send).disabled(!load.ready || load.empty && said.isEmpty).accessibilityIdentifier("分享.发送") }
                }
            }
            .alert("添加失败", isPresented: $failed) { Button("确定", role: .cancel) {} }
        }
    }

    private var sends: Bool { !said.isEmpty && !to.isEmpty }      // 写了话、也有人收：才是发送（没接 AI 的只放进输入框）
    private var said: String { note.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func send() {
        let p = Parcel(id: load.id, note: said, text: load.text, files: load.files, chat: to == "now" ? chat?.id : nil, ai: to.hasPrefix("+") ? String(to.dropFirst()) : nil)
        do { try Inbox.post(p) } catch { failed = true; return }
        typing = false
        load.kept = true      // 先摆上「已保存」：没跳过去的话，这一页还在，按钮也在
        visit()
    }

    private func visit() { if let u = URL(string: "newhome://share") { openURL(u) } }
}
