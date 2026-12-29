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

/// 一份文档拆成什么样来画：在后台拆，几十万字的也不卡
nonisolated enum DocBody: Sendable {
    case pieces([Piece]), rows([[String]]), lines([String], mono: Bool), system(URL)

    /// 网页、矢量图、PDF、Office、视频交给系统；Markdown、表格、纯文字、代码自己画（系统画表格要转好几秒，还写着英文的 Loading）
    static func read(_ u: URL) -> DocBody {
        let kind = u.pathExtension.lowercased()
        if kind == "html" || kind == "htm" { return .system(web(u)) }
        guard kind != "svg", kind == "markdown" || Home.fileKinds.contains(kind) || FileText.wordy.contains(kind),
              let d = try? Data(contentsOf: u), let raw = FileText.plain(d) else { return .system(u) }
        let text = Home.unpack(Data(raw.utf8))
        switch kind {
        case "md", "markdown": return .pieces(Piece.split(text))
        case "csv", "tsv": return .rows(table(text, kind == "tsv" ? "\t" : ","))
        default: return .lines(slabs(text), mono: kind != "txt")
        }
    }

    /// 切成一截一截，露出来的才排：最多四十行，字多的更短。几万字挤在一行的（压缩过的代码）从中间断开，不然一整行要排好几秒
    static func slabs(_ s: String) -> [String] {
        var out: [String] = [], now: [Substring] = [], n = 0
        func end() { if !now.isEmpty { out.append(now.joined(separator: "\n")) }; (now, n) = ([], 0) }
        for row in s.split(separator: "\n", omittingEmptySubsequences: false) {
            if row.utf8.count > 6000 {
                end()
                var rest = row
                while !rest.isEmpty { out.append(String(rest.prefix(1500))); rest = rest.dropFirst(1500) }
                continue
            }
            now.append(row)
            n += row.utf8.count + 1
            if now.count == 40 || n > 4000 { end() }
        }
        end()
        return out
    }

    /// 网页没写明自己用的什么编码，系统会当成西文，中文全是乱码：抄一份带记号的给它看，原来那份不动
    static func web(_ u: URL) -> URL {
        guard let d = try? Data(contentsOf: u), !d.starts(with: [0xEF, 0xBB, 0xBF]), !named(String(decoding: d.prefix(1024), as: UTF8.self)), let text = FileText.plain(d) else { return u }
        let fm = FileManager.default, all = URL.temporaryDirectory.appending(path: "web")
        for old in (try? fm.contentsOfDirectory(at: all, includingPropertiesForKeys: [.creationDateKey])) ?? [] {      // 一个钟头以前抄的早看完了
            if let at = try? old.resourceValues(forKeys: [.creationDateKey]).creationDate, at < .now.addingTimeInterval(-3600) { try? fm.removeItem(at: old) }
        }
        let room = all.appending(path: UUID().uuidString), copy = room.appending(path: u.lastPathComponent)      // 各抄各的，不顶掉正在看的那份；下次打开 App 时也清（Crumbs）
        do {
            try FileManager.default.createDirectory(at: room, withIntermediateDirectories: true)
            try Home.pack(text, "html").write(to: copy, options: .atomic)
            return copy
        } catch { return u }
    }

    /// 网页开头有没有写明编码。引号里的 > 不算标签写完了
    static func named(_ head: String) -> Bool {
        head.matches(of: /<meta(?:[^>"']|"[^"]*"?|'[^']*'?)*/.ignoresCase()).contains { $0.output.range(of: "charset", options: .caseInsensitive) != nil }
    }

    /// 表格文件拆成一格一格：引号里的逗号、换行不算分隔，两个引号是一个引号
    static func table(_ s: String, _ mark: Character) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], cell = "", quoted = false, chars = Array(s)[...]
        func end() { row.append(cell); cell = "" }
        while let c = chars.popFirst() {
            if quoted {
                if c != "\"" { cell.append(c) } else if chars.first == "\"" { cell.append("\""); chars.removeFirst() } else { quoted = false }
            } else if c == "\"", cell.isEmpty { quoted = true }
            else if c == mark { end() }
            else if c.isNewline { end(); rows.append(row); row = [] }
            else { cell.append(c) }
        }
        if !cell.isEmpty || !row.isEmpty { end(); rows.append(row) }
        return rows.filter { $0 != [""] }
    }
}

/// 表格：每列按里面最长的那格定宽，能横着竖着滑，露出来的行才排
private struct RowsView: View {
    let rows: [[String]]
    let widths: [CGFloat]

    init(rows: [[String]]) {
        self.rows = rows
        let columns = rows.map(\.count).max() ?? 0
        var longest = [Double](repeating: 0, count: columns)
        for r in rows.prefix(400) {
            for (i, cell) in r.enumerated() {
                var n = 0.0
                for c in cell { n += c.isASCII ? 0.6 : 1 }
                longest[i] = max(longest[i], n)
            }
        }
        widths = longest.map { CGFloat(min(max($0 * 16 + 8, 44), 260)) }
    }

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        ForEach(Array(widths.enumerated()), id: \.offset) { k, w in
                            Text(verbatim: k < r.count ? r[k] : "").font(i == 0 ? Font.ui(.subheadline).bold() : Font.ui(.subheadline)).frame(width: w, alignment: .leading)
                        }
                    }
                    .padding(.vertical, 10)
                    .overlay(alignment: .bottom) { Divider() }
                    .accessibilityElement(children: .combine)
                }
            }
            .textSelection(.enabled)
            .padding(20)
        }
        .defaultScrollAnchor(.topLeading)
    }
}

/// 一份文档：能自己画的自己画，别的交给系统。编辑、分享都在右上角，只有这一处
/// （以前整页用系统的快速查看：Markdown 露着井号星号，标题里和右下角各有一个一样的分享，编辑又藏在列表的左滑里）
struct DocPage: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    let url: URL
    let own: Bool
    @State private var content: DocBody?
    @State private var stamp: Date?      // 现在画的是哪一版：别的文件变了不重画，视频不从头放
    @State private var gone = false
    @State private var editing = false

    private var kind: String { url.pathExtension.lowercased() }

    var body: some View {
        NavigationStack {
            ZStack {      // 不能用 Group：内容读出来那一下标题栏会跟着拆了重装，正好点在上面的「编辑」就没反应；底色也套在外面，不然升上来先是灰的
                if gone {
                    ContentUnavailableView("文件已移除", systemImage: "doc")
                } else {
                    switch content {
                    case .pieces(let all): page(all, 11) { PieceView(piece: $0) }
                    case .lines(let all, let mono): page(all, 0) { Text(verbatim: $0).font(mono ? Font.ui(.callout).monospaced() : Font.ui(.body)).lineSpacing(4) }
                    case .rows(let all): RowsView(rows: all)
                    case .system(let u): QuickView(url: u).id(stamp).ignoresSafeArea(edges: .bottom)
                    case nil: ProgressView()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(Floor())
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
            let got = await Task.detached { DocBody.read(u) }.value
            guard !Task.isCancelled else { return }      // 读的时候又改了一版：旧的这份晚到，不盖新的
            (content, stamp) = (got, now)
        }
        .sheet(isPresented: $editing) { DocEditor(url: url).modifier(Follow()) }
    }

    /// 从上往下一段一段的：露出来的才排，几万字的也打得开
    private func page<T, V: View>(_ all: [T], _ gap: CGFloat, @ViewBuilder one: @escaping (T) -> V) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: gap) { ForEach(all.indices, id: \.self) { one(all[$0]) } }
                .textSelection(.enabled)
                .frame(maxWidth: 680, alignment: .leading).frame(maxWidth: .infinity).padding(20)
        }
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
                   "预算.csv": "项目,金额,备注\n房租,3200,\"含水电, 不含网\"\n吃饭,1500,\n", "说明.txt": "这是一份纯文字。\n第二行。\n", "邀请.html": "<!doctype html><meta name=viewport content='width=device-width'><h1>周末来玩</h1><p>星期六下午三点。</p>"]
        try? FileManager.default.createDirectory(at: fileDir, withIntermediateDirectories: true)
        for (n, t) in all { try? Home.pack(t, (n as NSString).pathExtension).write(to: fileDir.appending(path: n), options: .atomic) }
        filesVersion += 1
        // 没写成的把原因露在截图上
        var line = Page.Line(id: UUID(), mine: false, text: fileURL("周报.md") == nil ? "没写成：\(files().map(\.lastPathComponent)) \(fileDir.path(percentEncoded: false))" : "写好了。", at: .now)
        line.acts = [Act(id: "f", name: "make_file", input: "{}", result: "存好了「周报.md」")]
        seat("文档", [Page.Line(id: UUID(), mine: true, text: "写一份本周小结", at: .now), line])
    }
}
