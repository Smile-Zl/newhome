import Testing
import Foundation
@testable import Newhome

/// 表情回应
@MainActor struct ReactTests {
    /// 一段段喂进去，最后合起来
    private func run(_ bits: [String], gate: Bool = false) -> String {
        var o = Reaction.Opening(gate: gate), text = "", faces: [String] = []
        for b in bits { let g = o.feed(b); text += g.text; if let f = g.face { faces.append(f) } }
        let g = o.feed("", final: true)
        if let f = g.face { faces.append(f) }
        return text + g.text + "|" + faces.joined()
    }

    @Test func 从回复里挑出表情() {
        let whole = "<react>😂</react>\n哈哈"
        #expect(run([whole]) == "哈哈|😂")
        #expect(run(whole.map(String.init)) == "哈哈|😂")      // 一个字一个字来也认得
        #expect(run(["<re", "act>❤</rea", "ct>好"]) == "好|❤️")      // 黑白的那个心补成彩色的
        #expect(run(["<react>🌙</react>"]) == "|🌙")
        #expect(run(["1 < 2，<b>粗</b>"]) == "1 < 2，<b>粗</b>|")
        #expect(run(["<react>组件</react> 就行"]) == "<react>组件</react> 就行|")      // 不是表情：照原样
        #expect(run(["这样写：", "<react>😂</react>"]) == "这样写：<react>😂</react>|")      // 不在开头：是在讲代码
        #expect(run(["<react>"]) == "<react>|" && run(["<"]) == "<|")
        #expect(run("SAY\n<react>😂</react>\n我也觉得".map(String.init), gate: true) == "SAY\n我也觉得|😂")
        #expect(run("PASS".map(String.init), gate: true) == "PASS|" && run(["SAY 行"], gate: true) == "SAY 行|")
        #expect(Reaction.face("5") == nil && Reaction.face("#") == nil && Reaction.face("好") == nil && Reaction.face(" 👨‍👩‍👧 ") == "👨‍👩‍👧")
        #expect(Reaction.quick.allSatisfy { Reaction.face($0) == $0 } && Reaction.more.allSatisfy { Reaction.face($0) == $0 })
        #expect(Set(Reaction.more).count == Reaction.more.count)
    }

    @Test func 每一版的表情各归各的() throws {
        let shelf = Shelf(.temporaryDirectory.appending(path: UUID().uuidString)), id = UUID(), said = UUID()
        let her = Page.Line(id: said, mine: true, text: "晚安", at: .now)
        var its = Page.Line(id: UUID(), mine: false, text: "第二版")
        (its.who, its.versions, its.pick) = ("deepseek", ["第一版", "第二版"], 1)
        its.gave = FaceNote(to: said, face: "🌙")
        its.faces = [FaceSet(marks: [FaceMark(face: "❤️")]), FaceSet()]
        try shelf.save(Page(id: id, lines: [her, its], owner: "deepseek"), [Entry(id: id, title: "晚安", date: .now, who: "deepseek")])
        let home = Home(shelf: shelf)
        home.seat([Mind(id: "deepseek", name: "DeepSeek", base: "x", style: .openai, models: ["m"], model: "m")], using: "deepseek")
        home.open(id)
        let b = try #require(home.bubbles.last)
        #expect(b.text == "第二版" && b.marks.isEmpty && b.gave?.face == "🌙")
        home.pick(b, 0)
        #expect(b.text == "第一版" && b.marks.map(\.face) == ["❤️"] && b.gave == nil)
        let again = Bubble(home.line(b))      // 存了再打开也一样
        home.pick(b, 1)
        #expect(b.marks.isEmpty && b.gave?.face == "🌙")
        let kept: [String?] = again.allFaces.map { $0.gave?.face }
        #expect(kept == [nil, "🌙"] && again.marks.count == 1)
    }

    @Test func 分几段说的并成一版表情跟着挪() throws {
        let shelf = Shelf(.temporaryDirectory.appending(path: UUID().uuidString)), id = UUID()
        let her = Page.Line(id: UUID(), mine: true, text: "晚安", at: .now)
        var one = Page.Line(id: UUID(), mine: false, text: "第一条\u{2029}第二条"), two = Page.Line(id: UUID(), mine: false, text: "尾巴\u{2029}最后")
        (one.who, two.who) = ("deepseek", "deepseek")
        one.marks = [FaceMark(face: "❤️", part: 1)]
        two.marks = [FaceMark(face: "😂"), FaceMark(face: "❤️", part: 1)]
        (two.versions, two.pick, two.kin) = (["旧的", "尾巴\u{2029}最后"], 1, [one.id])
        try shelf.save(Page(id: id, lines: [her, one, two], owner: "deepseek"), [Entry(id: id, title: "晚安", date: .now, who: "deepseek")])
        let home = Home(shelf: shelf)
        home.seat([Mind(id: "deepseek", name: "DeepSeek", base: "x", style: .openai, models: ["m"], model: "m")], using: "deepseek")
        home.open(id)
        let b = try #require(home.bubbles.last)
        home.pick(b, 0)
        #expect(b.text == "旧的" && b.marks.isEmpty && home.bubbles[1].marks.isEmpty)
        home.pick(b, 1)
        #expect(b.text == "第一条\u{2029}第二条\n\n尾巴\u{2029}最后")
        let at: [Int] = b.marks.map { $0.part ?? 0 }
        #expect(at == [1, 2])      // 第二条和「尾巴」并在同一条里：同一条只留先贴的那个
    }

    @Test func 话中间补的提及() {
        #expect(Crowd.caret("你好世界", "你好@世界") == 3 && Crowd.caret("", "@") == 1 && Crowd.caret("a@b", "a@") == 2 && Crowd.caret("一样", "一样") == 2)
        #expect(Crowd.calling("你好@世界", 3) == "" && Crowd.calling("你好@Ki 世界", 5) == "Ki" && Crowd.calling("@Kimi 你好", 8) == nil && Crowd.calling("你好", 2) == nil && Crowd.calling("你好@世界", 1) == nil)
    }

    @Test func 编辑时AI也改了同一块() {
        var old = Slab(kind: .note)
        old.text = "买菜"
        var mine = old, now = old
        mine.turn = 5
        (now.text, now.paper) = ("买菜、买奶", "#FFEEAA")
        let m = Slab.merge(old, mine, now)
        #expect(m.turn == 5 && m.text == "买菜、买奶" && m.paper == "#FFEEAA" && m.id == old.id)
        var (big, tall, small) = (Slab(kind: .photo, w: 4, h: 2), Slab(kind: .photo, w: 4, h: 4), Slab(kind: .photo, w: 2, h: 2))
        (big.id, tall.id, small.id) = ("a", "a", "a")
        (big.photo, tall.photo, small.photo) = ("1.jpg", "1.jpg", "2.jpg")
        tall.zoom = 2
        let both = Slab.merge(big, tall, small)
        #expect(both.w == 4 && both.h == 4 && both.photo == "2.jpg" && both.zoom == nil)      // 大小照自己的一整套；换了的照片不套旧取景
        mine.text = nil      // 自己删空的，不让它又冒出来
        #expect(Slab.merge(old, mine, now).text == nil && Slab.merge(old, mine, old) == mine)
    }

    @Test func 贴了什么它看得到() async throws {
        let shelf = Shelf(.temporaryDirectory.appending(path: UUID().uuidString)), id = UUID()
        let her = Page.Line(id: UUID(), mine: true, text: "今天有点累", at: .now)
        var its = Page.Line(id: UUID(), mine: false, text: "抱抱。\u{2029}明天的事明天再说。")
        its.who = "deepseek"
        try shelf.save(Page(id: id, lines: [her, its], owner: "deepseek"), [Entry(id: id, title: "今天有点累", date: .now, who: "deepseek")])
        let home = Home(shelf: shelf)
        home.seat([Mind(id: "deepseek", name: "DeepSeek", base: "x", style: .openai, models: ["m"], model: "m")], using: "deepseek")
        home.open(id)
        let reply = try #require(home.bubbles.last)
        func tap(_ face: String, _ part: Int) { home.react(reply, face, part: part, old: reply.marks.filter { $0.part == part }) }
        tap("👍", 1)
        tap("❤️", 1)      // 换一个：只留新的
        tap("😂", 0)
        tap("😂", 0)      // 同一个再点一下：拿掉
        #expect(reply.marks == [FaceMark(face: "❤️", part: 1)])
        reply.gave = FaceNote(to: her.id, face: "🌙")
        // 跟着下一句带过去，只带一回；带着的那句没了，就还算没告诉
        let next = Bubble(mine: true, text: "好")
        next.felt = home.untold()
        #expect(next.felt == [FaceNote(to: reply.id, face: "❤️", part: 1, words: "明天的事明天再说。")] && home.untold() == next.felt)
        home.place(next)
        #expect(home.untold().isEmpty)
        let turns = try await home.turnsForModel(me: "deepseek x m")
        #expect(turns.count == 3 && turns[1].text.hasPrefix("<react>🌙</react>\n抱抱。"))
        #expect(turns[2].text.contains("〔对方给你说的“明天的事明天再说。”贴了 ❤️〕\n好"))
        // 只贴了个表情、没说话的那一回：它也看得到自己贴过，聊天里不占一行
        let nod = Bubble(mine: false)
        (nod.who, nod.gave) = ("deepseek", FaceNote(to: next.id, face: "👍"))
        home.place(nod)
        home.place(Bubble(mine: true, text: "在吗"))
        #expect(nod.nod && !nod.empty)
        let more = try await home.turnsForModel(me: "deepseek x m")
        #expect(more.map(\.mine) == [true, false, true, false, true] && more[3].text == "<react>👍</react>")
        // 改了它那句：贴着的还在，也不会再告诉一遍；原来那几个字没了，就不再发给它
        home.edit(reply, to: "抱抱。", again: false)
        #expect(home.bubbles[1].marks.count == 1 && home.bubbles[1].gave?.to == her.id && home.untold().isEmpty)
        let late = try await home.turnsForModel(me: "deepseek x m")
        #expect(late[2].text.contains("〔对方给你的一句话贴了 ❤️〕") && !late[2].text.contains("明天的事"))
        // 存了再打开还在
        home.flush()
        let again = Home(shelf: shelf)
        again.open(id)
        #expect(again.bubbles.count == 5 && again.bubbles[1].marks.map(\.face) == ["❤️"] && again.bubbles[2].felt.count == 1 && again.bubbles[3].nod)
    }
}
