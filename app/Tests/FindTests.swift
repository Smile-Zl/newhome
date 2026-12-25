import Foundation
import Testing
@testable import Newhome

/// 找东西找得到、断开的那家还是它自己
@MainActor struct FindTests {
    private func shelf() -> Shelf { Shelf(.temporaryDirectory.appending(path: UUID().uuidString)) }

    @Test func 搜得到附件和隔着记号的字() {
        var l = Page.Line(id: UUID(), mine: true, text: "看下这个")
        l.files = ["旅行预算.xlsx"]
        l.sight = "图里的字：海底捞 桌号 27"
        #expect(Finder.found(l, "预算")?.text == "旅行预算.xlsx" && Finder.found(l, "预算")?.said == false)
        #expect(Finder.found(l, "海底捞")?.said == false && Finder.found(l, "这个")?.said == true && Finder.found(l, "没有的") == nil)
        l = Page.Line(id: UUID(), mine: false, text: "请带上**护照**原件")
        #expect(Finder.found(l, "带上护照")?.text == "请带上护照原件")
        l.sight = "（手机没看出什么）"
        #expect(Finder.found(l, "手机") == nil)
    }

    @Test func 眼前这段的不被挤光() async throws {
        let s = shelf(), old = UUID(), new = UUID()
        let mine = (0..<40).map { Page.Line(id: UUID(), mine: true, text: "晚饭 \($0)", at: .now.addingTimeInterval(-90_000 + Double($0))) }
        let other = (0..<80).map { Page.Line(id: UUID(), mine: true, text: "晚饭 \($0)", at: .now.addingTimeInterval(-900 + Double($0))) }
        let list = [Entry(id: new, title: "新", date: .now), Entry(id: old, title: "旧", date: .now.addingTimeInterval(-89_000))]
        try s.save(Page(id: old, lines: mine), list)
        try s.save(Page(id: new, lines: other), list)
        let h = Home(shelf: s)
        let all = await h.findLines("晚饭"), here = await h.findLines("晚饭", here: old)
        #expect(all.count == 60 && all.allSatisfy { $0.chat == new })
        #expect(here.count == 60 && here.filter { $0.chat == old }.count == 30 && here.first?.chat == new)
        // 翻某一天、只要提到这个的：字在很后面也找得到
        let far = Page.Line(id: UUID(), mine: false, text: String(repeating: "很长的一段话。", count: 60) + "记得买猫粮", at: .now)
        try s.save(Page(id: new, lines: [far]), list)
        let day = Recall.day(far.at!), hit = await h.rangeLines(day, day, words: "猫粮")
        #expect(hit.count == 1 && hit.first?.text == far.text)      // 给整句：忘掉的字按整句的位置盖，盖完再截
    }

    /// 忘掉的字：不能因为只截一段就漏给 AI
    @Test func 盖住的字截了也不漏() {
        let head = String(repeating: "很长的一段话。", count: 40), text = head + "密码是 8848，记得买猫粮"
        let from = head.utf8.count, cut = from..<(from + "密码是 8848".utf8.count)
        let got = Finder.veiled(text, [cut], "猫粮")
        #expect(got?.contains("8848") == false && got?.contains("记得买猫粮") == true)
        #expect(Finder.veiled(text, [cut], "8848") == nil && Finder.veiled(text, [], nil) == text)
    }

    @Test func 断开的那家还是它自己() {
        let h = Home(shelf: shelf()), was = h.minds, used = h.using, d = UserDefaults.standard
        defer { h.seat(was, using: used) }
        func m(_ id: String, _ name: String) -> Mind { Mind(id: id, name: name, base: "http://127.0.0.1:9/v1", style: .openai, models: ["demo"], model: "demo") }
        let a = m("find-a", "阿甲"), b = m("find-b", "阿乙")
        h.seat([a, b], using: "find-b")
        d.set((d.stringArray(forKey: "painters") ?? []) + [Home.eye(a), Home.eye(b)], forKey: "painters")
        h.cut(a)
        let x = Bubble(mine: false, text: "我说的")
        x.who = "find-a"
        #expect(h.said(x)?.name == "阿甲" && h.author(x) == "阿甲")
        let left = d.stringArray(forKey: "painters") ?? []
        #expect(!left.contains(Home.eye(a)) && left.contains(Home.eye(b)))      // 花钱的许可一起收回，别家的不动
        d.set(left.filter { $0 != Home.eye(b) }, forKey: "painters")
        Home.partings["find-a"] = nil

        var g = Glance()
        g.minds = [.init(id: "find-b", name: "阿乙", mark: nil)]
        #expect(g.mind("find-a") == nil && g.mind("find-b")?.name == "阿乙" && g.mind(nil)?.name == "阿乙")      // 小组件上选的那家断开了：不拿别家顶上
    }
}
