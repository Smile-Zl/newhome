import QuickLook
import SwiftUI

/// 消息上的一份文件：图标、名字、大小。点开用系统的预览看。底跟着「卡片」的材质走
struct FileCard: View {
    @Environment(Home.self) private var home
    let name: String
    @State private var info: Carried?
    @State private var showing: URL?

    var body: some View {
        Button { showing = info.flatMap(copy) } label: {
            HStack(spacing: 10) {
                Image(systemName: FileCard.icon(name)).font(.title3).foregroundStyle(.secondary).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.subheadline).lineLimit(1).truncationMode(.middle)
                    Text(info.map { ByteCountFormatter.string(fromByteCount: Int64($0.size), countStyle: .file) } ?? "文件").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: 260, alignment: .leading)
            .surface(14)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("文件，" + name)
        .quickLookPreview($showing)
        .task(id: name) { info = home.hold.find(name) }
    }

    /// 按后缀挑图标
    nonisolated static func icon(_ name: String) -> String {
        switch name.split(separator: ".").last.map({ $0.lowercased() }) ?? "" {
        case "pdf": "doc.richtext"
        case "png", "jpg", "jpeg", "heic", "gif", "webp": "photo"
        case "zip", "rar", "7z": "doc.zipper"
        case "txt", "md", "json", "csv", "log": "doc.text"
        case "mp3", "m4a", "wav": "waveform"
        case "mp4", "mov": "film"
        default: "doc"
        }
    }

    /// 存着的那份没有后缀名（系统预览靠后缀认类型）：按原来的名字抄一份到临时文件夹再打开
    private func copy(_ c: Carried) -> URL? {
        guard let from = home.hold.file(c) else { return nil }
        let dir = FileManager.default.temporaryDirectory.appending(path: "preview").appending(path: c.id)
        let to = dir.appending(path: c.name.replacingOccurrences(of: "/", with: "_"))
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: to.path) { try? FileManager.default.copyItem(at: from, to: to) }
        return FileManager.default.fileExists(atPath: to.path) ? to : nil
    }
}

/// 输入框上面：挑好还没发的文件，一份一个小条，点叉去掉
struct PendingFiles: View {
    @Binding var names: [String]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(names, id: \.self) { n in
                    HStack(spacing: 6) {
                        Image(systemName: FileCard.icon(n)).foregroundStyle(.secondary)
                        Text(n).font(.footnote).lineLimit(1).truncationMode(.middle).frame(maxWidth: 160)
                        Button { names.removeAll { $0 == n } } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("移除 " + n)
                    }
                    .padding(.horizontal, 10).frame(height: 34)
                    .background(.fill.tertiary, in: .capsule)
                }
            }
            .padding(.horizontal, 14).padding(.top, 10)
        }
    }
}
