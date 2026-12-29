import Foundation
import Testing
@testable import Newhome

/// 真 App 放东西的那个文件夹（Application Support）里跑一遍：别的测试都在临时文件夹里，路径的写法不一样。
/// 12-28 她手机上聊天里一直没有文件卡、AI 改不了自己写的文档，临时文件夹里的测试全是过的
struct FolderTests {
    static let room = URL.applicationSupportDirectory.appending(path: "测试 folder")

    @MainActor @Test func docsInTheRealFolder() throws {
        let dir = Self.room.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let home = Home(shelf: Shelf(dir))
        for name in ["周报.md", "a b (2).csv", "100%.txt"] {
            #expect(home.makeFile(["name": name, "content": "一\n二"]).hasPrefix("存好了「\(name)」"))
            #expect(home.fileURL(name) != nil, "聊天里认不出「\(name)」，文件卡摆不出来")
            #expect(home.makeFile(["name": name, "edits": [["old": "二", "new": "三"]]]).hasPrefix("存好了「\(name)」"), "改不了「\(name)」")
            #expect(home.readFile(name, from: 1, count: 10)?.contains("三") == true)
            #expect(home.makeFile(["name": name, "back": true]).hasPrefix("存好了"), "换不回「\(name)」的上一份")
        }
        #expect(home.fileURL("没有的.md") == nil && home.fileURL("../index.json") == nil && home.fileURL(".past") == nil)
        // 指到外面去的替身不认
        let out = dir.appending(path: "secret.md")
        try Data("x".utf8).write(to: out)
        try FileManager.default.createSymbolicLink(at: home.fileDir.appending(path: "link.md"), withDestinationURL: out)
        #expect(home.fileURL("link.md") == nil)
    }

    @Test func readsDocs() throws {
        #expect(DocBody.table("项目,金额,备注\n房租,3200,\"含水电, 不含\"\"网\"\"\n第二行\"\n\n吃饭,,\n", ",") == [["项目", "金额", "备注"], ["房租", "3200", "含水电, 不含\"网\"\n第二行"], ["吃饭", "", ""]])
        #expect(DocBody.table("a\tb", "\t") == [["a", "b"]] && DocBody.table("", ",").isEmpty)
        // 切成一截截：一个字不少；一整行几万字的也切得开
        let short = (1...95).map { "第\($0)行" }.joined(separator: "\n"), wide = String(repeating: "var a=1;", count: 5000)
        #expect(DocBody.slabs(short).count == 3 && DocBody.slabs(short).joined(separator: "\n") == short && DocBody.slabs("a\n\nb") == ["a\n\nb"])
        #expect(DocBody.slabs(wide).joined() == wide && DocBody.slabs(wide).allSatisfy { $0.count <= 1500 } && DocBody.slabs("头\n" + wide + "\n尾").first == "头" && DocBody.slabs("头\n" + wide + "\n尾").last == "尾")
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func body(_ name: String, _ d: Data) throws -> DocBody { let u = dir.appending(path: name); try d.write(to: u); return DocBody.read(u) }
        if case .rows(let r) = try body("a.csv", Home.pack("项目,金额\n房租,1", "csv")) { #expect(r == [["项目", "金额"], ["房租", "1"]]) } else { Issue.record("表格没拆开") }      // 开头那个记号不能混进第一格
        if case .lines(let l, let mono) = try body("a.py", Data("print(1)\n".utf8)) { #expect(l.joined().contains("print(1)") && mono) } else { Issue.record("代码没自己画") }
        // 网页没写编码：给系统看的那份带上记号，原来的不动；写明了的、本来就带着的不抄
        let bare = Data("<p>周末来玩</p>".utf8), said = Data("<meta charset=\"utf-8\"><p>周末</p>".utf8)
        #expect(DocBody.named("<META data-note=\">\" charset=windows-1252>") && DocBody.named("<head><meta name=\"a\"><meta http-equiv='x' content=\"text/html; charset=gb") && !DocBody.named("<meta name=\"a\"><p>charset</p>"))      // 引号里的 > 不算写完
        if case .system(let u) = try body("d.html", Data("<!-- charset --><p>周末</p>".utf8)) { #expect(u != dir.appending(path: "d.html")) }      // 只是提到这个词，不算写明了
        if case .system(let u) = try body("a.html", bare) {
            let seen = try Data(contentsOf: u), kept = try Data(contentsOf: dir.appending(path: "a.html"))
            #expect(seen == Data("\u{FEFF}<p>周末来玩</p>".utf8) && kept == bare)
        } else { Issue.record("网页该交给系统") }
        for (n, d) in [("b.html", said), ("c.htm", Home.pack("<p>周末</p>", "htm"))] {
            if case .system(let u) = try body(n, d) { #expect(u == dir.appending(path: n)) } else { Issue.record("网页该交给系统") }
        }
        if case .system = try body("a.pdf", Data("%PDF".utf8)) {} else { Issue.record("PDF 该交给系统") }
    }

    /// 备份列文件靠去掉前面那截路径：少一份就是丢东西
    @Test func backupListsTheRealFolder() throws {
        let dir = Self.room.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let names = ["index.json", "files/周报 (2).md", "files/100%.txt", "pictures/a b.jpg"]
        for n in names {
            let u = dir.appending(path: n)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(n.utf8).write(to: u)
        }
        #expect(Backup.files(dir) == names.sorted())
    }
}
