import Foundation
import Testing
@testable import Newhome

/// 打字和通知：写着的不丢，点了通知不把正在做的事打断
@MainActor struct TypeTests {
    private func home() -> Home { Home(shelf: Shelf(.temporaryDirectory.appending(path: UUID().uuidString))) }

    @Test func 写满了只截刚放进去的() {
        #expect(Home.fit("0123456789", "01234AB56789", 12) == "01234AB56789")
        #expect(Home.fit("0123456789", "01234ABCD56789", 12) == "01234AB56789")      // 从中间贴：结尾原来的字还在
        #expect(Home.fit("0123456789", "01234A56789", 10) == "0123456789")
        #expect(Home.fit("0123456789", "0123456789ABC", 12) == "0123456789AB")
        #expect(Home.fit("0123456789", "01ABCDEFGH89", 10) == "01ABCDEF89")      // 选中一段换掉
        #expect(Home.fit("", "0123456789", 4) == "0123" && Home.fit("aaaa", "aaaaaaaa", 6) == "aaaaaa")
        #expect(Home.fit("0123456789", "0123456789A", 6) == "012345")      // 本来就超了的（以前存的）
    }

    @Test func 忙着的时候点了通知先不走() {
        let h = home()
        var went = 0
        h.whenFree { went += 1 }
        #expect(went == 1)
        h.unsaved = 1
        h.whenFree { went += 10 }
        #expect(went == 1 && h.jump != nil)
        h.unsaved = 0
        h.jump?()
        #expect(went == 11)
        h.calling = true
        h.whenFree { went += 100 }
        #expect(went == 11)
        h.calling = false
        h.afterCall?()
        #expect(went == 111)
    }

    @Test func 改着消息时小组件带不走() throws {
        let h = home(), was = h.id
        h.unsaved = 1
        h.open(try #require(URL(string: "newhome://chat")))
        #expect(h.goChat == 0 && h.id == was && h.jump != nil)
        h.unsaved = 0
        h.jump?()
        #expect(h.goChat == 1)
    }

    @Test func 不显示的动作不露到通知上() {
        let h = home()
        var l = Look(), pushed = false      // 只改手上这一份，不存进手机
        l.act = "small"
        h.setLook(l, pushed: &pushed)
        #expect(h.oneLine("（低头笑了）\n早呀").contains("低头"))
        l.act = "hide"
        h.setLook(l, pushed: &pushed)
        #expect(h.oneLine("（低头笑了）\r\n早呀") == "早呀")
        #expect(h.oneLine("（低头笑了）\n早呀") == "早呀")
        #expect(!h.oneLine("（低头笑了）").contains("低头") && !h.oneLine("（低头笑了）").isEmpty)
        #expect(h.inWords(Bubble(mine: false, text: "（低头笑了）\n早呀")) == "早呀")      // 导出、多选复制也不带
        #expect(h.inWords(Bubble(mine: true, text: "（低头笑了）\n早呀")).contains("低头"))      // 自己写的原样
        #expect(Home.unact("（低头笑了） 早呀") == "早呀" && Home.unact("（仅周末）营业") == "（仅周末）营业")      // 以前存给小组件的
        #expect(!Home.unact("（低头笑了）").contains("低头"))
    }

    @Test func 不是今年的写上年份() throws {
        func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) throws -> Date { try #require(Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))) }
        let old = try at(2026, 12, 31, 21, 5), new = try at(2027, 1, 1, 0, 10)
        #expect(old.moment(new).contains("2026") && !old.moment(old).contains("2026") && !new.moment(new).contains("2027"))
        #expect(Backup.stamp(new) == "2027-01-01 0010" && Backup.stamp(old) == "2026-12-31 2105")      // 日子和钟点都是手机这里的
    }

    @Test func 实时通话知道今天几号() async {
        let h = crowd(), said = await h.callBrief(h.minds[0])
        #expect(said.contains("电话接通时是 " + Date.now.formatted(.ai.year().month().day())))
    }

    private func crowd() -> Home {
        let h = home()
        h.seat([Mind(id: "a", name: "甲", base: "https://a.test/v1", style: .openai, models: ["m"], model: "m"), Mind(id: "b", name: "乙", base: "https://b.test/v1", style: .openai, models: ["m"], model: "m")], using: "a")
        h.toggleMember("b")
        UserDefaults.standard.removeObject(forKey: "crowdNews.b")
        return h
    }

    @Test func 群里正在念的是哪一家() {
        let h = crowd(), mine = Bubble(mine: true, text: "你们好"), one = Bubble(mine: false, text: "我是甲"), two = Bubble(mine: false, text: "我是乙")
        (one.who, two.who) = ("a", "b")
        h.bubbles = [mine, one, two]
        #expect(h.isGroup && Call.reply(h, after: mine) == "我是甲\n我是乙")
        #expect(Call.voice(h, after: mine, at: 0) == "a" && Call.voice(h, after: mine, at: 2) == "a")
        #expect(Call.voice(h, after: mine, at: 3) == "b" && Call.voice(h, after: mine, at: 4) == "b" && Call.voice(h, after: mine, at: 20) == nil)
    }

    @Test func 后一家只贴了表情_重说的是前一家那句() {
        let h = crowd(), mine = Bubble(mine: true, text: "你们好"), one = Bubble(mine: false, text: "我是甲"), nod = Bubble(mine: false)
        (one.who, nod.who, nod.gave) = ("a", "b", .init(to: mine.id, face: "👍"))
        h.bubbles = [mine, one, nod]
        #expect(nod.nod)
        h.again()
        #expect(!h.bubbles.contains { $0 === one } && h.bubbles.contains { $0 === nod })      // 甲那句收起来重说，乙贴的表情还在
        h.stop()
    }

    @Test func 允许过帮忙的看得见收得回() {
        let h = crowd(), d = UserDefaults.standard, was = d.stringArray(forKey: "lookers")
        defer { d.set(was, forKey: "lookers") }
        let eye = Home.eye(h.minds[1])
        d.set([eye, "没有这家|0000"], forKey: "lookers")
        let mine = h.aids.filter { $0.key == "lookers" }
        #expect(mine.map(\.who) == ["乙"])
        if let one = mine.first { h.revoke(one) }
        #expect(d.stringArray(forKey: "lookers") == ["没有这家|0000"])
    }

    @Test func 没办成的提示不打勾() {
        let h = home()
        h.flash("未能更换照片")
        #expect(h.toast == "未能更换照片" && !h.toastOK)      // 没办成的不打勾
        h.flash("已复制", ok: true)
        #expect(h.toast == "已复制" && h.toastOK)
    }

    @Test func 用满了一阵不说成没钱() {
        let gemini = #"[{"error":{"code":429,"message":"You exceeded your current quota, please check your plan and billing details. Please retry in 34.07s.","status":"RESOURCE_EXHAUSTED","details":[{"violations":[{"quotaId":"GenerateRequestsPerDayPerProjectPerModel-FreeTier"}]},{"retryDelay":"34s"}]}}]"#
        #expect(Trouble(status: 429, body: gemini) == .other(Trouble.limited))
        #expect(Trouble(status: 429, body: #"{"error":{"message":"You exceeded your current quota, please check your plan and billing details.","code":"insufficient_quota"}}"#) == .money)
        #expect(Trouble(status: 429, body: #"{"error":{"message":"Rate limit reached for requests"}}"#) == .busy)
    }

    @Test func 点下去到对的地方() {
        func urls(_ a: AttributedString) -> [String] { a.runs.compactMap { $0.link?.absoluteString } }
        #expect(urls(Inline.text("看[官网](www.example.com/a)")) == ["https://www.example.com/a"])      // 没写 https:// 的也点得开
        #expect(urls(Inline.text("[官网](https://www.example.com)")) == ["https://www.example.com"])
        #expect(Inline.schemed("写成 `[字](www.a.com)` 这样").contains("](www."))      // 代码里的不动
        #expect(urls(Inline.text("看 https://例子.中国/")).count == 1 && !urls(Inline.text("看 https://例子.中国/"))[0].hasSuffix("例子"))      // 中文域名不在点那儿断
        #expect(urls(Inline.text("去https://a.com.看看")) == ["https://a.com"])
        func hit(_ t: String, mine: Bool = false) -> String { String(Finder.mark(Finder.Hit(chat: UUID(), line: UUID(), title: "", text: t, mine: mine, at: nil), "example").characters) }
        #expect(hit("看[产品手册](https://example.com/manual)").contains("example.com"))      // 搜的是网址里的字：露出来
        #expect(hit("**example** 和[手册](https://a.com)") == "example 和手册")
    }

    @Test func 卡片认得是哪一个() throws {
        var a = Act(id: "1", name: "make", input: "{}")
        a.root = 7
        #expect(try JSONDecoder().decode(Act.self, from: JSONEncoder().encode(a)).root == 7)
        #expect(try JSONDecoder().decode(Act.self, from: Data(#"{"id":"1","name":"make","input":"{}","result":"做好了"}"#.utf8)).root == nil)      // 以前存的没有这一格
    }

    @Test func 点了停止就停下() {
        let h = home()
        h.bubbles = [Bubble(mine: true, text: "在吗")]
        h.halt()
        #expect(h.halted.isEmpty && !h.writing && h.bubbles.count == 1)
    }

    @Test func 网页出处收得到() throws {
        func said(_ style: Provider.Style, _ lines: [String]) throws -> Said {
            var r = Reader(style)
            for l in lines { _ = try r.take("data: " + l) }
            return try r.end()
        }
        // Claude：说一处标一处，同一个网页只留一回；不是网页的不要
        let c = try said(.claude, [
            #"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"下周降温"}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"citations_delta","citation":{"type":"web_search_result_location","url":"https://www.a.com/1","title":"天气\n预报","cited_text":"降温"}}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"citations_delta","citation":{"type":"web_search_result_location","url":"https://www.a.com/1","title":"天气预报"}}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"citations_delta","citation":{"type":"char_location","document_title":"资料"}}}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#])
        #expect(c.text == "下周降温" && c.sources.map(\.url) == ["https://www.a.com/1"])
        #expect(c.sources.first?.title == "天气 预报" && c.sources.first?.host == "a.com")
        // OpenAI 新接口、老接口，智谱
        let n = try said(.openai, [
            #"{"type":"response.output_text.delta","output_index":0,"delta":"好"}"#,
            #"{"type":"response.output_item.done","output_index":0,"item":{"type":"message","content":[{"type":"output_text","text":"好","annotations":[{"type":"url_citation","url":"https://b.com/x","title":"B"}]}]}}"#,
            #"{"type":"response.completed","response":{"output":[]}}"#])
        #expect(n.sources.map(\.url) == ["https://b.com/x"])
        let o = try said(.openai, [#"{"choices":[{"delta":{"content":"好","annotations":[{"type":"url_citation","url_citation":{"url":"https://c.com","title":"C"}}]},"finish_reason":"stop"}]}"#])
        #expect(o.sources.map(\.title) == ["C"] && o.searched)
        let g = try said(.openai, [#"{"web_search":[{"title":"D","link":"https://d.com"},{"title":"坏的","link":"javascript:1"}],"choices":[{"delta":{"content":"好"},"finish_reason":"stop"}]}"#])
        #expect(g.sources.map(\.url) == ["https://d.com"])
        let q = try said(.openai, [#"{"choices":[{"delta":{"content":"好"},"finish_reason":"stop"}]}"#])
        #expect(q.sources.isEmpty && !q.searched)
    }

    @Test func 出处跟着那一版走() throws {
        let h = home(), one = try #require(Source(title: "旧", url: "https://a.com")), two = try #require(Source(title: "新", url: "https://b.com"))
        let b = Bubble(mine: false, text: "新的")
        (b.versions, b.pick, b.faces, b.sources) = (["旧的", "新的"], 1, [FaceSet(sources: [one]), FaceSet()], [two])
        h.bubbles = [Bubble(mine: true, text: "查一下"), b]
        #expect(Bubble(h.line(b)).sources == [two])      // 存了再打开还在
        h.pick(b, 0)
        #expect(b.text == "旧的" && b.sources == [one])
        h.pick(b, 1)
        #expect(b.text == "新的" && b.sources == [two])
        #expect(try JSONDecoder().decode(FaceSet.self, from: Data(#"{"marks":[]}"#.utf8)).sources == nil)      // 以前存的没有这一格
    }
}
