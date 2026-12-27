import Foundation
import Testing
import UIKit
@testable import Newhome

/// 从别的 App 分享进来：单子写好才认、没写话的放进输入框、写了话的直接发、外面的文件碰不到
@MainActor struct ShareTests {
    private func box() -> URL { .temporaryDirectory.appending(path: UUID().uuidString) }
    private static let stage = Home.Stage()      // 当作输入框正开着
    private func home() -> Home { let h = Home(shelf: Shelf(.temporaryDirectory.appending(path: UUID().uuidString))); h.fresh(); h.stage = Self.stage; return h }

    @Test func 单子写好才认() throws {
        let b = box()
        var p = Parcel(text: "一段话")
        p.at = .now.addingTimeInterval(-10)
        let old = Inbox.number(.now.addingTimeInterval(-2 * 86_400)), new = Inbox.number()
        for n in [old, new] { try FileManager.default.createDirectory(at: Inbox.files(n, in: b), withIntermediateDirectories: true) }
        #expect(Inbox.waiting(in: b).isEmpty)
        let left = try FileManager.default.contentsOfDirectory(atPath: b.path(percentEncoded: false))
        #expect(left == [new])      // 半路关掉的：放了一天的清掉，刚放的留着
        try Inbox.post(p, in: b)
        let q = Parcel(text: "后来的")
        try Inbox.post(q, in: b)
        #expect(Inbox.waiting(in: b).map(\.text) == ["一段话", "后来的"])
        Inbox.clear(p.id, in: b)
        #expect(Inbox.waiting(in: b) == [q])
    }

    @Test func 名字放得下() {
        #expect(Inbox.name("报告.pdf", "pdf", taken: []) == "报告.pdf" && Inbox.name("报告", "pdf", taken: ["报告.pdf"]) == "报告 2.pdf")
        #expect(Inbox.name("../../a/b", "txt", taken: []) == "ab.txt" && Inbox.name("", "", taken: []) == String(localized: "分享的文件"))
    }

    @Test func 没写话的放进输入框() async throws {
        let b = box(), h = home()
        let p = Parcel(text: "一篇文章\nhttps://example.com/a", files: ["图.jpg", "说明.txt", "../../偷看.txt"])
        try FileManager.default.createDirectory(at: Inbox.files(p.id, in: b), withIntermediateDirectories: true)
        let img = UIGraphicsImageRenderer(size: .init(width: 40, height: 30)).image { c in UIColor.red.setFill(); c.fill(.init(x: 0, y: 0, width: 40, height: 30)) }
        try img.jpegData(compressionQuality: 0.8)!.write(to: Inbox.files(p.id, in: b).appending(path: "图.jpg"))
        try Data("正文".utf8).write(to: Inbox.files(p.id, in: b).appending(path: "说明.txt"))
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
        h.stage = nil      // 图还在导就回了首页：不等聊天页，接在一起先进草稿
        h.lay(.init(chat: was, text: "", pictures: [Data([1])], files: ["说明.txt"]))
        #expect(h.drop == nil && Home.draft(was) == p.text + "\n再来一段")
        #expect(h.typedPictures[was]?.count == 2)
        #expect(h.typedFiles[was]?.first == "说明.txt")
        h.leaveBlank()      // 再点进旧对话：这段新的还没说话，也记着
        #expect(h.blankDraft == was)
        h.lay(.init(chat: was, text: "", pictures: [], files: ["说明.txt"]))
        #expect(h.typedFiles[was] == ["说明.txt"])      // 同一个文件不挂两回
        let nine = Home.join((0..<8).map { Data([UInt8($0)]) }, [], [Data([8]), Data([9])], [])
        #expect(nine.pictures.count == 9 && nine.over != nil && Home.join([], ["a"], [], ["a"]).over == nil)
        Home.setDraft(was, "")
        let ask = Bubble(mine: true, text: "二十分钟后提醒我")      // 断网隔了一小时才重试：告诉它现在几点；刚发的不用
        let t = Date.now
        ask.at = t.addingTimeInterval(-3_600)
        #expect(Home.hourNow(ask, now: t) == Home.stamp(t))
        #expect(Cloud.due(nil) && Cloud.due(t.addingTimeInterval(3_600), now: t) && !Cloud.due(t.addingTimeInterval(-3_600), now: t))      // 日期调快过又调回来：也备份
        ask.at = .now
        #expect(Home.hourNow(ask) == nil)
    }

    @Test func 带到说好的那段() async throws {
        let b = box(), s = Shelf(.temporaryDirectory.appending(path: UUID().uuidString)), one = UUID(), two = UUID()
        let all = [Entry(id: one, title: "新的", date: .now, who: nil), Entry(id: two, title: "旧的", date: .now.addingTimeInterval(-9000), who: nil)]
        for c in [one, two] { var l = Page.Line(id: UUID(), mine: true, text: "在"); l.at = .now.addingTimeInterval(c == one ? -60 : -9000); try s.save(Page(id: c, lines: [l]), all) }
        let h = Home(shelf: s)
        h.stage = Self.stage
        #expect(h.id == one)
        try Inbox.post(Parcel(text: "给旧的", chat: two.uuidString), in: b)
        await h.takeShared(from: b)
        #expect(h.id == two && h.drop?.chat == two && h.drop?.text == "给旧的")
        // 那段已经没了：不替人发，放在眼前这段的输入框里
        h.drop = nil
        try Inbox.post(Parcel(note: "帮我看看", text: "没处去的", chat: UUID().uuidString), in: b)
        await h.takeShared(from: b)
        #expect(h.drop?.text == "帮我看看\n\n没处去的" && h.bubbles.count == 1 && Inbox.waiting(in: b).isEmpty)
        // 说好的那家断开了：也不发
        h.drop = nil
        try Inbox.post(Parcel(note: "帮我看看", text: "那家没了", ai: "没有这家"), in: b)
        await h.takeShared(from: b)
        #expect(h.drop?.text.contains("那家没了") == true && h.bubbles.count == 1)
    }

    @Test func 没接AI写了话也不丢() async throws {
        let b = box(), h = home()
        guard h.minds.isEmpty else { return }      // 测试机上接过的就不测这条
        try Inbox.post(Parcel(note: "帮我看看", text: "一段话"), in: b)
        await h.takeShared(from: b)
        #expect(h.drop?.text == "帮我看看\n\n一段话" && h.bubbles.isEmpty)
    }

    @Test func 快捷指令拿来的图放进输入框不替人发() async throws {
        let b = URL.temporaryDirectory.appending(path: UUID().uuidString), h = home()
        let png = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { c in UIColor.red.setFill(); c.fill(CGRect(x: 0, y: 0, width: 40, height: 40)) }.pngData()!
        try AskPictureIntent.post([("截屏.png", png), ("没写后缀", png)], "这是什么\n", ai: nil, in: b)      // 末尾带着换行也不当成按了发送
        #expect(Inbox.waiting(in: b).first.map { $0.files.count == 2 && $0.note.isEmpty && $0.files.allSatisfy { $0.hasSuffix(".png") } } == true)
        await h.takeShared(from: b)
        #expect(h.drop?.text == "这是什么" && h.drop?.pictures.count == 2 && h.bubbles.isEmpty && Inbox.waiting(in: b).isEmpty)
        try AskPictureIntent.post([], "没有图", ai: nil, in: b)
        #expect(Inbox.waiting(in: b).isEmpty)
        h.open(URL(string: "newhome://camera")!)      // 控制中心的拍照提问
        #expect(h.cameraWaiting && h.cameraNow == 1)
    }

    /// App 被系统关掉再开：没答的接着答，做到一半的不打勾，首页没发的字还在
    @Test func 关掉再开接得上() throws {
        let h = home(), b = Bubble(mine: true, text: "在吗")
        UserDefaults.standard.removeObject(forKey: "owed")
        b.hearing = true      // 语音条还在转字时退到后台
        h.bubbles = [b]
        h.keepOwed()
        let kept = UserDefaults.standard.dictionary(forKey: "owed") as? [String: String]
        #expect(kept?[h.id.uuidString] == b.id.uuidString)
        b.hearing = false
        h.takeOwed()      // 刚打开：接着答，记的那一笔拿走
        #expect(h.holding && UserDefaults.standard.dictionary(forKey: "owed") == nil)
        h.stop()
        #expect(!h.holding)
        h.keepOwed()      // 自己点了停的不算欠着
        #expect(UserDefaults.standard.dictionary(forKey: "owed") == nil)

        // 真的重开一回：从盘上读回来的那段，最后一句接着答；后面有一条没答成的就不再自己答
        let ask = Page.Line(id: UUID(), mine: true, text: "明天冷吗", at: .now), chat = UUID()
        var bad = Page.Line(id: UUID(), mine: false, text: "")
        bad.trouble = "回复已中断"
        for (lines, wants) in [([ask], true), ([ask, bad], false)] {
            let shelf = Shelf(.temporaryDirectory.appending(path: UUID().uuidString))
            try shelf.save(Page(id: chat, lines: lines), [Entry(id: chat, title: "天气", date: .now)])
            UserDefaults.standard.set([chat.uuidString: ask.id.uuidString], forKey: "owed")
            let again = Home(shelf: shelf)
            again.takeOwed()
            #expect(again.id == chat && again.holding == wants)
            again.stop()
        }
        // 隔了三天才回来：不自己发出去，摆成没回完的；很旧的跟进通知点开也只放进输入框
        let old = Page.Line(id: UUID(), mine: true, text: "二十分钟后提醒我", at: .now.addingTimeInterval(-3 * 86_400)), away = Shelf(.temporaryDirectory.appending(path: UUID().uuidString))
        try away.save(Page(id: chat, lines: [old]), [Entry(id: chat, title: "提醒", date: .now)])
        UserDefaults.standard.set([chat.uuidString: old.id.uuidString], forKey: "owed")
        let late = Home(shelf: away)
        late.stage = Self.stage
        late.takeOwed()
        #expect(late.id == chat && !late.holding && late.bubbles.count == 2 && late.bubbles.last?.trouble != nil)
        late.followed("快递到没到", chat: chat, at: .now.addingTimeInterval(-3 * 86_400))
        #expect(!late.holding && !late.writing && late.drop?.text.contains("快递到没到") == true)

        var l = Page.Line(id: UUID(), mine: false, text: "")
        l.acts = [Act(id: "a", name: "remind", input: "{}", result: "定好了"), Act(id: "b", name: "remind", input: "{}")]
        let back = Bubble(l)
        #expect(!back.acts[0].refused && back.acts[1].refused && back.acts[1].result == Act.lost)

        let was = h.deskText
        h.deskText = "写了一半"
        #expect(home().deskText == "写了一半")
        h.deskText = ""
        #expect(home().deskText.isEmpty)
        h.deskText = was
    }

    /// 编辑到一半 App 被关掉：没存的字留着，拿走就没了
    @Test func 没存的字留得住() {
        let k = "doc/" + UUID().uuidString
        #expect(Halfway.take(k) == nil)
        Halfway.keep(k, .init(was: ["原来"], now: ["改了一半"]))
        Halfway.sweep()      // 刚留的不清
        let h = Halfway.take(k)
        #expect(h?.was == ["原来"] && h?.now == ["改了一半"])
        #expect(Halfway.take(k) == nil)
    }

    /// 手记改了一半没存：点小组件进来不盖上去
    @Test func 改着没存的不被盖掉() throws {
        let shelf = Shelf(.temporaryDirectory.appending(path: UUID().uuidString)), box = Box(home: shelf.home.appending(path: "things"))
        try FileManager.default.createDirectory(at: box.home, withIntermediateDirectories: true)
        try JSONEncoder().encode([Thing(id: 991, root: 991, name: "记账", scene: false, date: .now)]).write(to: box.list)
        let h = Home(shelf: shelf)
        #expect(h.apps.contains { $0.root == 991 })
        (h.unsaved, h.recalling) = (1, true)
        h.open(URL(string: "newhome://app/991")!)
        #expect(h.recalling && h.playing == nil && h.jump != nil)
        h.unsaved = 0      // 存好了：再去刚才点的那个
        h.jump?()
        #expect(!h.recalling)
        h.playWaiting()
        #expect(h.playing?.root == 991)
        h.stopPlaying()
    }
}
