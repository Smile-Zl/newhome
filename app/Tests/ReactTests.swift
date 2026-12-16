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
