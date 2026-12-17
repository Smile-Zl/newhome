import Foundation
import Testing
@testable import Newhome

/// 翻以前的原话、说到日子、遗忘
@MainActor struct SaidTests {
    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date { Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }
    private func shelf() -> Shelf { Shelf(.temporaryDirectory.appending(path: UUID().uuidString)) }
    private func line(_ mine: Bool, _ t: String, _ at: Date) -> Page.Line { var l = Page.Line(id: UUID(), mine: mine, text: t); l.at = at; return l }

    @Test func 原话翻得到跟着改跟着删() async throws {
        let s = shelf(), chat = UUID(), other = UUID(), d = day(2026, 12, 7)
        var page = Page(id: chat, lines: [line(true, "昨天去的那家店真不错，下次还想去", d), line(false, "叫什么名字呀", d), line(true, "叫莫干小馆，招牌是笋干老鸭煲", d), line(false, "记住啦", d)])
        let all = [Entry(id: chat, title: "吃饭", date: d, who: "kimi"), Entry(id: other, title: "别的", date: d, who: "deepseek")]
        try s.save(page, all)
        try s.save(Page(id: other, lines: [line(true, "今天开会开了一天", d)]), all)
        let said = try SaidIndex(at: URL.temporaryDirectory.appending(path: UUID().uuidString), protect: false)
        let ids = all.map { (id: $0.id, owner: $0.who) }
        try await said.sync(s, ids)
        #expect(try await said.count() == 5)
        let hit = try #require(try await said.find("那家店叫什么").first)
        #expect(hit.chat == chat && hit.mine)
        let beside = try await said.beside(try #require(try await said.find("老鸭煲").first))
        #expect(beside.map(\.text) == ["叫什么名字呀", "记住啦"] && beside.first?.who == "kimi")
        #expect(try await said.find("老鸭煲", only: [other]).isEmpty)
        #expect(try await said.find("老鸭煲", skip: [page.lines[2].id]).first?.line != page.lines[2].id)
        #expect(try await said.find("老鸭煲", days: day(2026, 12, 1)...day(2026, 12, 2)).isEmpty)
        #expect(try await said.during(day(2026, 12, 7, 0)...day(2026, 12, 8, 0)).count == 3)
        // 改了一句、删了一段：目录跟着变
        page.lines[2].text = "叫山里人家，招牌是酸菜鱼"
        try await Task.sleep(for: .milliseconds(20))
        try s.save(page, all)
        try await said.sync(s, ids)
        #expect(try await said.find("老鸭煲").isEmpty)
        #expect(try await said.find("酸菜鱼").count == 1)
        try await said.sync(s, [ids[1]])
        #expect(try await said.find("酸菜鱼").isEmpty)
        #expect(try await said.count() == 1)
    }

    @Test func 说到的日子认得出() {
        let now = day(2026, 12, 17)      // 周四
        func d(_ s: String) -> String? { Recall.span(s, now: now).map { Recall.day($0.lowerBound) + "~" + Recall.day($0.upperBound) } }
        #expect(d("我昨天说的那个") == "2026-12-16~2026-12-16" && d("三天前我去哪了") == "2026-12-14~2026-12-14")
        #expect(d("上周三我们聊了什么") == "2026-12-09~2026-12-09" && d("上周我都干嘛了") == "2026-12-07~2026-12-13" && d("上周末去哪了") == "2026-12-12~2026-12-13")
        #expect(d("12月5号那天") == "2026-12-05~2026-12-05" && d("上个月花了多少") == "2026-11-01~2026-11-30" && d("10月我去过哪") == "2026-10-01~2026-10-31")
        #expect(d("去年12月5号") == "2025-12-05~2025-12-05" && d("上上周末") == "2026-12-05~2026-12-06" && d("上个月底") == "2026-11-24~2026-11-30" && d("明天12月18号去哪") == nil)
        #expect(d("去年冬天") == "2025-01-01~2025-12-31" && d("今天好累") == nil && d("你在干嘛") == nil && d("明年三月去玩") == nil)
        #expect(Recall.topic("上次那家店叫什么来着") == "那家店" && Recall.topic("昨天我们聊了什么？").count <= 4 && Recall.dangling("那她呢") && !Recall.dangling("帮我看看下个月去大理的机票"))
        #expect(Recall.past("上次那家店叫什么来着") && Recall.past("昨天我说几点走？") && !Recall.past("昨天没睡好") && !Recall.past("帮我写个请假条"))
        #expect(!Recall.past("之前的先不说，明天去哪家店？") && Recall.past("我们以前去过的那家店，叫什么？") && !Recall.past("我以前住在北京"))
        #expect(Recall.thin(Recall.topic("那她呢")) && Recall.thin(Recall.topic("她昨天去哪了")) && !Recall.thin(Recall.topic("昨天钥匙放哪了")))
    }

    @Test func 小事慢慢淡反复提的记得牢() async throws {
        let v = try Vault(at: URL.temporaryDirectory.appending(path: UUID().uuidString), protect: false)
        func add(_ t: String, _ k: Memo.Kind, days: Double) async throws -> Memo { try await v.add(.init(text: t, subject: .user, kind: k, proof: .selfSaid), ai: "main", project: nil, by: "ai", at: .now.addingTimeInterval(-days * 86_400)) }
        let nap = try await add("下午在公园长椅上睡着了", .event, days: 90), hike = try await add("周末去公园跑步", .event, days: 3), shrimp = try await add("对虾过敏", .boundary, days: 900), tea = try await add("喜欢去公园喝茶", .preference, days: 90)
        #expect(nap.faded && !hike.faded && !shrimp.faded && !tea.faded && shrimp.strength() == 1)
        for i in 0..<12 { _ = try await add("公园里的第 \(i) 件新鲜事", .event, days: Double(i)) }
        let now = try await v.blend("想去公园走走", scopes: [Vault.daily], limit: 40, semantic: false, fade: true).map(\.text)
        #expect(now.contains("周末去公园跑步") && !now.contains("下午在公园长椅上睡着了"))      // 三个月前的小事不自己冒出来
        #expect(try await v.blend("想去公园走走", scopes: [Vault.daily], limit: 40, semantic: false).contains { $0.id == nap.id })      // 问以前的事：还在
        try await v.again(nap.id)
        try await v.again(nap.id)
        let warm = try #require(try await v.memo(nap.id))
        #expect(warm.times == 1 && !warm.faded && warm.strength() > 0.9)      // 又说起了：新鲜了；同一天说两回只算一次
        let around = try await v.within(Date.now.addingTimeInterval(-4 * 86_400)...Date.now.addingTimeInterval(-2 * 86_400))
        #expect(around.contains { $0.id == hike.id } && !around.contains { $0.id == tea.id })
    }

    @Test func 问以前的事连原话一起带() async throws {
        let s = shelf(), chat = UUID(), d = Date.now.addingTimeInterval(-40 * 86_400), me = UUID().uuidString
        try s.save(Page(id: chat, lines: [line(true, "昨天去的那家店真不错，叫莫干小馆", d), line(false, "记住啦", d)], owner: me), [Entry(id: chat, title: "吃饭", date: d, who: nil)])
        let h = Home(shelf: s)
        h.fresh()
        h.bubbles = [Bubble(mine: true, text: "上次那家店叫什么来着")]
        let got = await h.memoryBlock("上次那家店叫什么来着", latest: "上次那家店叫什么来着")
        #expect(got.contains("莫干小馆") && got.contains("以前聊天里的原话"))
        #expect(await h.memoryBlock("帮我写个请假条", latest: "帮我写个请假条").contains("莫干小馆") == false)
    }
}
