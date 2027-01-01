import SwiftUI

/// 消息上的一份文件：图标、名字、大小。点开用系统的预览看。底跟着「卡片」的材质走。
/// 加了密的 PDF：下面多一行「输入密码」，输对了 AI 才读得到里面的字（密码不存）
struct AttachmentCard: View {
    @Environment(Home.self) private var home
    let name: String
    var id: String? = nil      // 它的编号（Carried.id）。以前发的没有
    var far = false      // 在别的设备上发的：还没传过来的时候，这台上同名的不是它
    @State private var info: Carried?
    @State private var locked = false
    @State private var gone = false      // 在资料里删掉了
    @State private var showing: URL?
    @State private var asking = false
    @State private var password = ""
    @State private var wrong = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                showing = info.flatMap(home.hold.named)
                if showing == nil { Task { await load() } }      // 在资料里删掉了：重新看一眼，卡片上写明白
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: locked ? "lock.doc" : AttachmentCard.icon(name)).font(.ui(.title3)).foregroundStyle(.secondary).frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(.ui(.subheadline)).lineLimit(1).truncationMode(.middle)
                        Text(info.map { ByteCountFormatter.string(fromByteCount: Int64($0.size), countStyle: .file) } ?? (far ? String(localized: "不在此设备上") : gone ? String(localized: "已删除") : String(localized: "文件"))).font(.ui(.caption)).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: 260, alignment: .leading)
                .surface(14)
                .contentShape(.rect)
            }
            .buttonStyle(.plain).disabled(info == nil && (gone || far))
            .accessibilityLabel(String(localized: "文件，\(name)"))
            if locked { Button("输入密码", systemImage: "lock.open") { (password, wrong, asking) = ("", false, true) }.font(.ui(.footnote)) }
        }
        .doc($showing)
        .task(id: [name, String(home.filesVersion)]) { await load() }
        .alert(wrong ? "密码不正确" : "输入密码", isPresented: $asking) {
            SecureField("密码", text: $password)
            Button("确定") {
                guard let c = info else { return }
                let p = password
                password = ""
                Task {
                    if await home.unlock(c, password: p) { await load() } else { (wrong, asking) = (true, true) }
                }
            }
            Button("取消", role: .cancel) { password = "" }
        } message: { Text("解锁后 AI 可以读取此文件。密码不会被保存。") }
    }

    private func load() async {
        let hold = home.hold, n = name, id = id, far = far
        let got = await Task.detached { () -> (Carried?, Bool) in
            guard let c = Home.paper(n, id: id, far: far, in: hold.all()) else { return (nil, false) }
            let shut = !c.text && n.lowercased().hasSuffix(".pdf") && (hold.file(c).flatMap { try? Data(contentsOf: $0) }.map(FileText.locked) ?? false)
            return (c, shut)
        }.value
        (info, locked, gone) = (got.0, got.1, got.0 == nil)
    }

    /// 按后缀挑图标
    nonisolated static func icon(_ name: String) -> String {
        switch name.split(separator: ".").last.map({ $0.lowercased() }) ?? "" {
        case "pdf": "doc.richtext"
        case "png", "jpg", "jpeg", "heic", "gif", "webp": "photo"
        case "zip", "rar", "7z": "doc.zipper"
        case "txt", "md", "json", "csv", "log": "doc.text"
        case "mp3", "m4a", "wav", "aac", "flac": "waveform"
        case "mp4", "mov", "m4v": "film"
        case "xlsx", "xls", "numbers": "tablecells"
        case "epub": "book.closed"
        default: "doc"
        }
    }
}

/// 输入框上面：挑好还没发的文件，一份一个小条，点叉去掉。reading：还有文件正在读
struct PendingFiles: View {
    @Binding var names: [String]
    var reading = false
    @ScaledMetric private var room: CGFloat = 160      // 字号开大，名字那一格跟着宽

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(names, id: \.self) { n in
                    HStack(spacing: 6) {
                        Image(systemName: AttachmentCard.icon(n)).foregroundStyle(.secondary)
                        Text(n).font(.ui(.footnote)).lineLimit(1).truncationMode(.middle).frame(maxWidth: room)
                        Button { names.removeAll { $0 == n } } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(String(localized: "移除 \(n)"))
                    }
                    .padding(.horizontal, 10).frame(minHeight: 34)
                    .background(.fill.tertiary, in: .capsule)
                }
                if reading {
                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text("正在读取").font(.ui(.footnote)).foregroundStyle(.secondary) }
                        .padding(.horizontal, 10).frame(minHeight: 34)
                        .background(.fill.tertiary, in: .capsule)
                }
            }
            .padding(.horizontal, 14).padding(.top, 10)
        }
    }
}
