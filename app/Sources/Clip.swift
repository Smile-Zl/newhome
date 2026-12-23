import SwiftUI
import UniformTypeIdentifiers

/// 在别的 App 里复制了链接、图片再回来：输入框上面冒一条，点「粘贴」就进来。
/// 平时只问系统「有没有链接、图片」，不读内容，系统也不弹窗；点了系统的粘贴按钮才拿到字
enum Clip {
    /// 上回看过的是第几次复制：同一份不再冒第二遍，在 Yowo 里自己复制的也不冒
    static var seen: Int {
        get { UserDefaults.standard.integer(forKey: "clip.seen") }
        set { UserDefaults.standard.set(newValue, forKey: "clip.seen") }
    }
    static var fresh: Bool { UIPasteboard.general.changeCount != seen && (UIPasteboard.general.hasStrings || UIPasteboard.general.hasURLs || UIPasteboard.general.hasImages) }
    /// 这回打开 App 已经点过粘贴或忽略：离开之前不再冒。系统有时晚一步才把同一份记成新的一次复制，光比次数会又冒出来
    static var shut = false
    static func done() { seen = UIPasteboard.general.changeCount }
    /// 离开 App：晚到的那次也算看过；去别处再复制的照常冒
    static func leave() { if shut { done(); shut = false } }

    /// 里面有没有链接（夹在一段话里的也算，小红书、抖音复制出来的就是那样）
    static func linked() async -> Bool {
        let want: Set<PartialKeyPath<UIPasteboard.DetectedValues>> = [\.links, \.probableWebURL]
        return (try? await UIPasteboard.general.detectedPatterns(for: want))?.isEmpty == false
    }
}

struct ClipChip: View {
    let take: @MainActor (String) -> Void
    let picture: @MainActor (@escaping @MainActor () async -> Data?) -> Void      // 点的那一下就叫，图慢慢取：中间换了对话，也还是那一段的
    @Environment(\.scenePhase) private var phase
    @State private var showing = false
    @State private var image = false      // 里面是图
    @State private var looking: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            if showing {
                HStack(spacing: 10) {
                    Image(systemName: image ? "photo" : "link").foregroundStyle(.secondary)
                    Text(image ? "剪贴板中有图片" : "剪贴板中有链接").font(.ui(.footnote)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    PasteButton(supportedContentTypes: image ? [.image] : [.plainText, .url]) { got in
                        guard let p = got.first else { return }
                        if image {
                            picture { await withCheckedContinuation { c in _ = p.loadDataRepresentation(for: .image) { @Sendable d, _ in c.resume(returning: d) } } }
                            close()
                            return
                        }
                        let kind: any NSItemProviderReading.Type = p.canLoadObject(ofClass: NSString.self) ? NSString.self : NSURL.self, take = take
                        _ = p.loadObject(ofClass: kind) { @Sendable it, _ in
                            let s = (it as? NSString).map { $0 as String } ?? (it as? NSURL)?.absoluteString ?? ""
                            Task { @MainActor in if !s.isEmpty { take(s) } }
                        }
                        close()
                    }
                    .buttonBorderShape(.capsule).controlSize(.small)
                    Button(action: close) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).accessibilityLabel("忽略")
                }
                .padding(.horizontal, 20).padding(.top, 10)
            }
        }
        .task { await look() }
        .onChange(of: phase) { _, now in
            looking?.cancel()
            if now == .active { looking = Task { for wait in [0.3, 1.2] { try? await Task.sleep(for: .seconds(wait)); if Task.isCancelled { return }; await look() } } }      // 刚回来那一下，别处复制的有时还没传过来：过一会儿再看一眼
        }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in if phase == .active, !showing { Clip.done() } }      // 在 Yowo 里自己复制的：不算从外面带来的
    }

    private func look() async {
        let n = UIPasteboard.general.changeCount
        guard !Clip.shut, Clip.fresh else { showing = false; return }
        let pic = UIPasteboard.general.hasImages, yes = pic ? true : await Clip.linked()
        guard n == UIPasteboard.general.changeCount, !Clip.shut, Clip.fresh else { return }      // 问的这一会儿又换了一份（下回再看），或者已经点了粘贴、忽略（别又放出来）
        (image, showing) = (pic, yes)
        if !yes { Clip.done() }
    }

    private func close() { showing = false; Clip.shut = true; Clip.done() }
}
