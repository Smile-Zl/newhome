import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// 系统分享面板里点 Yowo 升起来的那一页：看一眼分享了什么，写一句话，交给 App。
/// 这里不连网、拿不到密钥：只把东西放进 App Group，由 App 去发
final class ShareController: UIViewController {
    private let load = ShareLoad()

    override func viewDidLoad() {
        super.viewDidLoad()
        let page = UIHostingController(rootView: ShareForm(load: load, cancel: { [weak self] in self?.cancel() }, done: { [weak self] in self?.done() }))
        addChild(page)
        page.view.frame = view.bounds
        page.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(page.view)
        page.didMove(toParent: self)
        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        Task { await load.take(items) }
    }

    private func cancel() {
        Inbox.clear(load.id)
        extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
    }

    /// 放好了：把 Yowo 打开（打不开也不要紧，下次打开 App 时会来取）
    private func done() {
        if let url = URL(string: "newhome://share") {
            var next: UIResponder? = self
            while let r = next {
                if let app = r as? UIApplication { app.open(url, options: [:], completionHandler: nil); break }
                next = r.next
            }
        }
        extensionContext?.completeRequest(returningItems: nil)
    }
}

/// 把分享过来的东西一样样收好：图和文件拷进 App Group，文字和链接记下来
@Observable final class ShareLoad {
    let id = UUID().uuidString
    var text = ""
    var files: [String] = []
    var thumbs: [UIImage] = []
    var missed: [String] = []
    var ready = false
    static let most = 20_000_000      // 跟 App 里收文件的上限一样

    var folder: URL { Inbox.folder(id) }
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
                    if let t = types.first(where: { $0.conforms(to: .data) && !$0.conforms(to: .url) }) { await copy(p, t) }
                } else if types.contains(where: { $0.conforms(to: .url) }) {
                    if let u = await string(p, NSURL.self) { words.append(title.isEmpty || title == u ? u : title + "\n" + u); link = true }
                } else if types.contains(where: { $0.conforms(to: .text) }) {
                    if let s = await string(p, NSString.self), !s.isEmpty { words.append(s); said = true }
                } else if let t = types.first(where: { $0.conforms(to: .data) }) { await copy(p, t) }
            }
            if !link, !said, !title.isEmpty, files.isEmpty { words.append(title) }
        }
        let all = words.joined(separator: "\n\n")
        if all.count > 4000 {      // 一大篇：存成一份文件，不把输入框塞满
            let n = Inbox.name(String(all.prefix(20)), "txt", taken: files)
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
        let name = Inbox.name(p.suggestedName ?? "", type.preferredFilenameExtension ?? "", taken: files), to = folder.appending(path: name), most = ShareLoad.most, image = type.conforms(to: .image)
        let ok = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            _ = p.loadFileRepresentation(forTypeIdentifier: type.identifier) { @Sendable url, _ in      // 给的是临时文件，出了这里就没了：当场拷走
                guard let url, let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, image || size <= most else { c.resume(returning: false); return }
                c.resume(returning: (try? FileManager.default.copyItem(at: url, to: to)) != nil)
            }
        }
        guard ok else { missed.append(name); return }
        var kept = name
        if image, (name as NSString).pathExtension.isEmpty {      // 截屏、别的 App 内存里的图不说是什么格式：看一眼内容，补上后缀，App 才当图片发
            let kind = CGImageSourceCreateWithURL(to as CFURL, nil).flatMap { CGImageSourceGetType($0) }.flatMap { UTType($0 as String) }
            kept = Inbox.name(name, kind?.preferredFilenameExtension ?? "jpg", taken: files)
            if (try? FileManager.default.moveItem(at: to, to: folder.appending(path: kept))) == nil { kept = name }
        }
        files.append(kept)
        if image, let t = ShareLoad.thumb(folder.appending(path: kept)) { thumbs.append(t) }
    }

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
    @State private var fresh = false
    @State private var ai = Board.glance.using ?? ""
    @State private var failed = false
    private let minds = Board.glance.minds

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
                    ForEach(load.files.filter { n in !["jpg", "jpeg", "png", "heic", "gif", "webp"].contains((n as NSString).pathExtension.lowercased()) }, id: \.self) { Label($0, systemImage: "doc").lineLimit(1) }
                    if !load.text.isEmpty { Text(load.text).lineLimit(4).foregroundStyle(.secondary) }
                    if load.ready, load.empty { Text("没有可以添加的内容").foregroundStyle(.secondary) }
                } footer: {
                    if !load.missed.isEmpty { Text("未添加：" + load.missed.joined(separator: "、") + "。单个文件不超过 20 MB。") }
                }
                Section { TextField("添加说明", text: $note, axis: .vertical).lineLimit(2...6) }
                Section {
                    Picker("添加到", selection: $fresh) {
                        Text("当前对话").tag(false)
                        Text("新对话").tag(true)
                    }
                    if fresh, minds.count > 1 { Picker("AI", selection: $ai) { ForEach(minds, id: \.id) { Text($0.name).tag($0.id) } } }
                }
            }
            .navigationTitle("Yowo").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消", action: cancel) }
                ToolbarItem(placement: .confirmationAction) { Button(said.isEmpty ? "添加" : "发送", action: send).disabled(!load.ready || load.empty && said.isEmpty) }
            }
            .alert("添加失败", isPresented: $failed) { Button("确定", role: .cancel) {} }
        }
    }

    private var said: String { note.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func send() {
        let p = Parcel(id: load.id, note: said, text: load.text, files: load.files, fresh: fresh, ai: fresh && !ai.isEmpty ? ai : nil)
        do { try Inbox.post(p); done() } catch { failed = true }
    }
}
