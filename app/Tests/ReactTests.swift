import Testing
import Foundation
@testable import Newhome

/// 表情回应
@MainActor struct ReactTests {
    /// 一段段喂进去，最后合起来
    private func run(_ bits: [String]) -> String {
        var held = "", text = "", faces: [String] = []
        for b in bits { let g = Reaction.sift(&held, b); text += g.text; faces += g.faces }
        let g = Reaction.sift(&held, "", final: true)
        return text + g.text + "|" + (faces + g.faces).joined()
    }

    @Test func 从回复里挑出表情() {
        let whole = "<react>😂</react>\n哈哈"
        #expect(run([whole]) == "\n哈哈|😂")
        #expect(run(whole.map(String.init)) == "\n哈哈|😂")      // 一个字一个字来也认得
        #expect(run(["<re", "act>❤</rea", "ct>好"]) == "好|❤️")      // 黑白的那个心补成彩色的
        #expect(run(["1 < 2，<b>粗</b>"]) == "1 < 2，<b>粗</b>|")
        #expect(run(["写 <react>组件</react> 就行"]) == "写 <react>组件</react> 就行|")      // 不是表情：照原样
        #expect(run(["说到一半 <react>"]) == "说到一半 <react>|")
        #expect(run(["结尾是 <"]) == "结尾是 <|")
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
        home.react(reply, "👍", part: 1)
        home.react(reply, "❤️", part: 1)      // 换一个：只留新的
        home.react(reply, "😂", part: 0)
        home.react(reply, "😂", part: 0)      // 同一个再点一下：拿掉
        #expect(reply.marks == [FaceMark(face: "❤️", part: 1)])
        home.pinned("🫶", from: reply)
        home.pinned("🌙", from: reply)      // 一家一句只留一个
        #expect(home.bubbles[0].marks == [FaceMark(face: "🌙", by: "deepseek")])
        // 跟着下一句带过去，只带一回
        let next = Bubble(mine: true, text: "好")
        next.felt = home.untold()
        #expect(next.felt == [FaceNote(to: reply.id, face: "❤️", part: 1)] && home.untold().isEmpty)
        home.place(next)
        let turns = try await home.turnsForModel(me: "deepseek x m")
        #expect(turns.count == 3 && turns[1].text.hasPrefix("<react>🌙</react>\n抱抱。"))
        #expect(turns[2].text.contains("〔对方给你说的“明天的事明天再说。”贴了 ❤️〕\n好"))
        // 只贴了个表情、没说话的那一回：它也看得到自己贴过
        next.marks = [FaceMark(face: "👍", by: "deepseek")]
        home.place(Bubble(mine: true, text: "在吗"))
        let more = try await home.turnsForModel(me: "deepseek x m")
        #expect(more.map(\.mine) == [true, false, true, false, true] && more[3].text == "<react>👍</react>")
        // 存了再打开还在
        home.flush()
        let again = Home(shelf: shelf)
        again.open(id)
        #expect(again.bubbles[1].marks.map(\.face) == ["❤️"] && again.bubbles[2].felt.count == 1 && again.bubbles[0].marks.first?.by == "deepseek")
    }
}
