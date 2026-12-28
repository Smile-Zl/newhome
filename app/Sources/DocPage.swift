import QuickLook
import SwiftUI

/// 要点开的一份文档
struct Doc: Identifiable { var id: URL { url }; let url: URL }

extension View {
    /// 点开一份文档。own：作品里的（能改）；电脑交来的、对方发的只看
    func doc(_ url: Binding<URL?>, own: Bool = false) -> some View {
        sheet(item: Binding { url.wrappedValue.map(Doc.init) } set: { url.wrappedValue = $0?.url }) { DocPage(url: $0.url, own: own).presentationSizing(.page).modifier(Follow()) }
    }
}

/// 一份文档：Markdown 排好版给人看，别的交给系统画。编辑、分享都在右上角，只有这一处
/// （以前整页用系统的快速查看：Markdown 露着井号星号，标题里和右下角各有一个一样的分享，编辑又藏在列表的左滑里）
struct DocPage: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    let url: URL
    let own: Bool
    @State private var parts: [Piece]?
    @State private var stamp: Date?      // 现在画的是哪一版：别的文件变了不重画，视频不从头放
    @State private var gone = false
    @State private var editing = false

    private var kind: String { url.pathExtension.lowercased() }
    private var rich: Bool { ["md", "markdown"].contains(kind) }

    var body: some View {
        NavigationStack {
            Group {
                if gone {
                    ContentUnavailableView("文件已移除", systemImage: "doc")
                } else if !rich, let stamp {
                    QuickView(url: url).id(stamp).ignoresSafeArea(edges: .bottom)
                } else if let parts {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 11) {      // 几万字的也打得开：露出来的才排
                            ForEach(Array(parts.enumerated()), id: \.offset) { PieceView(piece: $0.element) }
                        }
                        .textSelection(.enabled)
                        .frame(maxWidth: 680, alignment: .leading).frame(maxWidth: .infinity).padding(20)
                    }
                    .modifier(Floor())
                } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
            .navigationTitle(url.deletingPathExtension().lastPathComponent).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    if own, kind != "mp4" { Button("编辑", systemImage: "square.and.pencil") { editing = true }.disabled(gone) }
                    Button("分享", systemImage: "square.and.arrow.up") { Share.present(url) }.disabled(gone)
                }
            }
        }
        .task(id: home.filesVersion) {      // 改过、AI 换过：跟着变
            let u = url
            let now = (try? FileManager.default.attributesOfItem(atPath: u.path(percentEncoded: false)))?[.modificationDate] as? Date
            gone = now == nil
            guard let now, now != stamp else { return }
            if rich {      // 读和拆都在后台：几十万字的也不卡这一页
                parts = await Task.detached { () -> [Piece] in
                    guard let d = try? Data(contentsOf: u) else { return [] }
                    return Piece.split(Home.unpack(Data((FileText.plain(d) ?? String(decoding: d, as: UTF8.self)).utf8)))
                }.value
            }
            stamp = now
        }
        .sheet(isPresented: $editing) { DocEditor(url: url).modifier(Follow()) }
    }
}

/// 系统画的那几种（表格、网页、代码、PDF、视频）：只要内容，不要它自带的标题栏和按钮
private struct QuickView: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> One { One(url) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let c = QLPreviewController()
        c.dataSource = context.coordinator
        return c
    }
    func updateUIViewController(_ c: QLPreviewController, context: Context) {}

    final class One: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(_ url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem { url as NSURL }
    }
}

extension Home {
    /// 测试截图用：几份不同的文档，聊天里摆一张文件卡
    func seatDocs() {
        let all = ["周报.md": "# 本周小结\n\n**一句话**：资料都整理好了，还差两张图。\n\n## 做完的\n\n- 看完 14 份资料\n- 按主题分成三类\n\n## 下周\n\n1. 补图\n2. 给老师看一遍\n\n| 类别 | 份数 |\n|---|---|\n| 市场 | 6 |\n| 用户 | 5 |\n",
                   "预算.csv": "项目,金额\n房租,3200\n吃饭,1500\n", "说明.txt": "这是一份纯文字。\n第二行。\n"]
        try? FileManager.default.createDirectory(at: fileDir, withIntermediateDirectories: true)
        for (n, t) in all { try? Home.pack(t, (n as NSString).pathExtension).write(to: fileDir.appending(path: n), options: .atomic) }
        filesVersion += 1
        // 没写成的把原因露在截图上
        var line = Page.Line(id: UUID(), mine: false, text: fileURL("周报.md") == nil ? "没写成：\(files().map(\.lastPathComponent)) \(fileDir.path(percentEncoded: false))" : "写好了。", at: .now)
        line.acts = [Act(id: "f", name: "make_file", input: "{}", result: "存好了「周报.md」")]
        seat("文档", [Page.Line(id: UUID(), mine: true, text: "写一份本周小结", at: .now), line])
    }
}
