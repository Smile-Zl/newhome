import Foundation
import Testing
import UIKit
@testable import Newhome

/// 从别的 App 分享进来：单子写好才认、没写话的放进输入框、写了话的直接发、外面的文件碰不到
@MainActor struct ShareTests {
    private func box() -> URL { .temporaryDirectory.appending(path: UUID().uuidString) }
    private func home() -> Home { let h = Home(shelf: Shelf(.temporaryDirectory.appending(path: UUID().uuidString))); h.fresh(); return h }

    @Test func 单子写好才认() throws {
        let b = box()
        var p = Parcel(text: "一段话")
        p.at = .now.addingTimeInterval(-10)
        try FileManager.default.createDirectory(at: Inbox.folder("半路关掉的", in: b), withIntermediateDirectories: true)
        #expect(Inbox.waiting(in: b).isEmpty)
        try Inbox.post(p, in: b)
        let q = Parcel(text: "后来的")
        try Inbox.post(q, in: b)
        #expect(Inbox.waiting(in: b).map(\.text) == ["一段话", "后来的"])
        Inbox.clear(p.id, in: b)
        #expect(Inbox.waiting(in: b) == [q])
    }

    @Test func 名字放得下() {
        #expect(Inbox.name("报告.pdf", "pdf", taken: []) == "报告.pdf" && Inbox.name("报告", "pdf", taken: ["报告.pdf"]) == "报告 2.pdf")
        #expect(Inbox.name("../../a/b", "txt", taken: []) == "ab.txt" && Inbox.name("", "", taken: []) == "分享的文件" && Inbox.name("parcel", "json", taken: []) == "分享的文件.json")
    }

    @Test func 没写话的放进输入框() async throws {
        let b = box(), h = home()
        let p = Parcel(text: "一篇文章\nhttps://example.com/a", files: ["图.jpg", "说明.txt", "../../偷看.txt"])
        try FileManager.default.createDirectory(at: Inbox.folder(p.id, in: b), withIntermediateDirectories: true)
        let img = UIGraphicsImageRenderer(size: .init(width: 40, height: 30)).image { c in UIColor.red.setFill(); c.fill(.init(x: 0, y: 0, width: 40, height: 30)) }
        try img.jpegData(compressionQuality: 0.8)!.write(to: Inbox.folder(p.id, in: b).appending(path: "图.jpg"))
        try Data("正文".utf8).write(to: Inbox.folder(p.id, in: b).appending(path: "说明.txt"))
        try Inbox.post(p, in: b)
        let was = h.id
        await h.takeShared(from: b)
        let d = try #require(h.drop)
        #expect(d.chat == was && d.text == p.text && d.pictures.count == 1 && d.files == ["说明.txt"])
        #expect(h.bubbles.isEmpty && Inbox.waiting(in: b).isEmpty)      // 没替人发；取过的不再取
        await h.takeShared(from: b)
        #expect(h.drop?.text == p.text)
        try Inbox.post(Parcel(text: "再来一段"), in: b)
        await h.takeShared(from: b)
        #expect(h.drop?.text == p.text + "\n再来一段" && h.drop?.pictures.count == 1)
    }

    @Test func 没接AI写了话也不丢() async throws {
        let b = box(), h = home()
        guard h.minds.isEmpty else { return }      // 测试机上接过的就不测这条
        try Inbox.post(Parcel(note: "帮我看看", text: "一段话"), in: b)
        await h.takeShared(from: b)
        #expect(h.drop?.text == "帮我看看\n\n一段话" && h.bubbles.isEmpty)
    }
}
