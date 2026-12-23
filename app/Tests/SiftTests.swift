import Foundation
import Testing
@testable import Newhome

/// 聊完自动整理、手记
@MainActor struct SiftTests {
    private func home() -> Home { Home(shelf: Shelf(.temporaryDirectory.appending(path: UUID().uuidString))) }

    @Test func 挑出来的读得懂() {
        let said = """
        好的，整理如下：
        ```json
        [{"t":"对方对虾过敏，连虾汤也不能喝","q":"我对虾过敏，汤都不行","kind":"boundary","about":"user","cues":["海鲜","点菜"],"happened":"","until":"","replaces":0},
         {"t":"","q":"没写"},
         {"t":"从周三改到周五休息","q":"以后改周五休息了","kind":"fact","cues":"排班 上班","replaces":"#12"}]
        ```
        """
        let got = Sift.read(said) ?? []
        #expect(got.count == 2 && got[0].kind == "boundary" && got[0].cues == "海鲜 点菜" && got[0].happened == nil && got[0].replaces == 0)
        #expect(got[1].replaces == 12 && got[1].cues == "排班 上班" && got[1].about == "user")
        #expect(Sift.read("没有值得记的") == nil && Sift.read("[]") == [] && Sift.read("[1, null]") == nil)
        #expect(Sift.secret("银行卡 6222020200112233445") && Sift.secret("wifi 密码是 abc") && !Sift.secret("小李电话 13800001111") && Sift.secret("3301 0619 9001 0112 34"))
        #expect(Sift.turned("我对花生过敏") != Sift.turned("对花生不过敏") && Sift.turned("汤都不行") == Sift.turned("虾汤不能喝") && Sift.turned("我受不了香菜") == Sift.turned("讨厌香菜"))
    }

    @Test func 从上回那句接着() {
        let t = Date.now
        let all = (0..<100).map { Sift.Line(id: UUID(), mine: $0 % 2 == 0, text: "第 \($0) 句", at: t.addingTimeInterval(Double($0))) }
        let first = Sift.batch(all, after: t.timeIntervalSince1970 + 9.5)
        #expect(first.first?.text == "第 10 句" && first.count == 80)
        #expect(Sift.batch(all, after: first.last!.at.timeIntervalSince1970).map(\.text).first == "第 90 句")
        #expect(Sift.batch([Sift.Line(id: UUID(), mine: true, text: String(repeating: "长", count: 5000), at: t)], after: 0).count == 1)
        let ask = Sift.ask([first[0]], known: ["#7 喜欢喝茶"])
        #expect(ask.contains("对方：第 10 句") && ask.contains("#7 喜欢喝茶"))
    }

    @Test func 对得上原话才收() async throws {
        let h = home(), v = try #require(h.vault), chat = UUID(), a = UUID(), b = UUID(), c = UUID()
        let lines = [(id: a, mine: true, text: "我对虾过敏，汤都不行。"), (id: b, mine: false, text: "你应该很喜欢跑步吧"), (id: c, mine: true, text: "以后改成每周五休息了，我不喝无糖茶")]
        func put(_ t: String, _ q: String, _ kind: String = "fact", replaces: Int = 0, near: [Memo] = []) async throws -> Home.Kept {
            try await h.keep(Sift.Pick(text: t, quote: q, kind: kind, replaces: replaces), owner: "x", chat: chat, lines: lines, near: near, vault: v)
        }
        #expect(try await put("对虾过敏，虾汤也不行", "我对虾过敏，汤都不行", "boundary") == .added)
        #expect(try await put("喜欢跑步", "你应该很喜欢跑步吧") == .no)      // AI 说的不算
        #expect(try await put("喜欢游泳", "我喜欢游泳") == .no)      // 没说过
        #expect(try await put("喜欢喝无糖茶", "喝无糖茶") == .no)      // 抄了半句，意思反了
        #expect(try await put("对虾过敏，虾汤也不行", "我对虾过敏") == .no)      // 一样的不再记
        let old = try await v.add(.init(text: "每周三休息", subject: .user, kind: .fact, proof: .selfSaid, cues: "排班"), ai: "x", project: nil, by: "ai")
        #expect(try await put("每周五休息", "以后改成每周五休息了", replaces: old.n, near: [old]) == .replaced)
        let now = try #require(try await v.memo(old.id))
        #expect(now.text == "每周五休息" && now.rev == 2 && now.head.facts.cues == "排班" && now.head.by == "sift")
        #expect(try await v.formerly([old.id])[old.id]?.first?.text == "每周三休息")
        // 字面像、可是两件事：都留着。意思说反了：换掉
        _ = try await v.add(.init(text: "每周三晚上在学校食堂吃晚饭", subject: .user, kind: .fact, proof: .selfSaid), ai: "x", project: nil, by: "ai")
        let more = [(id: a, mine: true, text: "每周五晚上在学校食堂吃晚饭"), (id: c, mine: true, text: "我现在不喜欢喝燕麦拿铁了")]
        #expect(try await h.keep(Sift.Pick(text: "每周五晚上在学校食堂吃晚饭", quote: "每周五晚上在学校食堂吃晚饭"), owner: "x", chat: chat, lines: more, near: [], vault: v) == .added)
        let latte = try await v.add(.init(text: "喜欢喝燕麦拿铁", subject: .user, kind: .preference, proof: .selfSaid), ai: "x", project: nil, by: "ai")
        #expect(try await h.keep(Sift.Pick(text: "现在不喜欢喝燕麦拿铁了", quote: "我现在不喜欢喝燕麦拿铁了"), owner: "x", chat: chat, lines: more, near: [], vault: v) == .replaced)
        #expect(try await v.memo(latte.id)?.text == "现在不喜欢喝燕麦拿铁了")
        // 记反了的放着等确认
        let late = [(id: a, mine: true, text: "我现在每天晚上都是八点钟开始在家里的书房写作业")]
        _ = try await v.add(.init(text: "每天晚上都是七点钟开始在家里的书房写作业", subject: .user, kind: .fact, proof: .selfSaid), ai: "x", project: nil, by: "ai")
        #expect(try await h.keep(Sift.Pick(text: "每天晚上都是八点钟开始在家里的书房写作业", quote: "每天晚上都是八点钟开始在家里的书房写作业"), owner: "x", chat: chat, lines: late, near: [], vault: v) == .added)      // 只差一个数：不当成记过了
        let thunder = [(id: a, mine: true, text: "我从小就怕打雷")]
        #expect(try await h.keep(Sift.Pick(text: "喜欢听打雷", quote: "我从小就怕打雷"), owner: "x", chat: chat, lines: thunder, near: [], vault: v) == .added)
        #expect(try await v.all(nil).first { $0.text == "喜欢听打雷" }?.head.facts.review == .pending)
        // 对方亲手写的，后台不改：另记一条
        let hand = try await v.change(old.id, expect: 2, .edit, .init(text: "每周二休息", subject: .user, kind: .fact), by: "user")
        #expect(try await put("改成每周五休息", "以后改成每周五休息了", replaces: hand.n, near: [hand]) == .added)
        #expect(try await v.memo(old.id)?.text == "每周二休息")
        let all = try await v.usable(Vault.daily)
        #expect(h.note(["title": "旅行计划"]).hasPrefix("没写 text"))
        #expect(all.filter { $0.head.facts.kind == .boundary }.count == 1 && all.allSatisfy { $0.head.facts.review == .accepted })
    }

    @Test func 改了期的照新的() async throws {
        let h = home(), v = try #require(h.vault), chat = UUID(), a = UUID(), b = UUID()
        let lines = [(id: a, mine: true, text: "我要参加资格考试，周三考"), (id: b, mine: true, text: "资格考试挪了，我要参加资格考试的日子是周五")]
        let old = try await v.add(.init(text: "要参加资格考试", subject: .user, kind: .event, proof: .selfSaid, validTo: "2026-12-23"), ai: "x", project: nil, by: "ai")
        // 积压着的旧话理得晚：不把新日子改回去
        #expect(try await h.keep(Sift.Pick(text: "要参加资格考试", quote: "我要参加资格考试，周三考", kind: "event", until: "2026-12-16"), owner: "x", chat: chat, lines: lines, near: [], vault: v, said: [a.uuidString: .now.addingTimeInterval(-86_400)]) == .no)
        #expect(try await v.memo(old.id)?.head.facts.validTo == "2026-12-23")
        func put(_ q: String, _ until: String?, _ said: [String: Date] = [:]) async throws -> Home.Kept {
            try await h.keep(Sift.Pick(text: "要参加资格考试", quote: q, kind: "event", until: until), owner: "x", chat: chat, lines: lines, near: [], vault: v, said: said)
        }
        #expect(try await put("我要参加资格考试的日子是周五", "2026-12-25") == .replaced)
        #expect(try await v.memo(old.id)?.head.facts.validTo == "2026-12-25")
        #expect(try await put("我要参加资格考试，周三考", nil) == .no)      // 没说日子的：只当又说了一次
        #expect(try await v.memo(old.id)?.head.facts.validTo == "2026-12-25")
        // 「周五」从说那句话的时候算：隔了几天才整理，也不会算到下一个周五去
        let said = Date.now.addingTimeInterval(9 * 86_400), friday = try #require(Recall.date("周五", from: said))
        #expect(try await put("我要参加资格考试的日子是周五", "周五", [b.uuidString: said]) == .replaced)
        #expect(try await v.memo(old.id)?.head.facts.validTo == friday && friday != Recall.date("周五"))
    }

    @Test func 电话里说记住的一句也理() {
        func l(_ t: String, call: Bool = true, mine: Bool = true) -> Sift.Line { .init(id: UUID(), mine: mine, text: t, at: .now, call: call) }
        #expect(Sift.told(l("记住我对花生过敏")) && Sift.told(l("Remember I moved to Perth")))
        #expect(!Sift.told(l("记住我对花生过敏", call: false)) && !Sift.told(l("我记住了", mine: false)) && !Sift.told(l("今天好冷")))
    }

    @Test func 手记各看各的() {
        let all = [Jot(ai: "a", title: "答应过的", text: "周末一起看电影"), Jot(ai: "b", title: "在琢磨的", text: "对方最近好像很累")]
        let a = Jot.brief(all.filter { $0.ai == "a" })
        #expect(a.contains("周末一起看电影") && !a.contains("对方最近好像很累"))
        #expect(Recall.tools.contains("note"))      // 群里别家看得到「谁用了什么」，写手记这一下不在里面
    }

    @Test func 手记写改撕() {
        let h = home()
        #expect(h.note(["title": "旅行计划", "text": "三月去大理，机票还没订"]) == "写好了「旅行计划」")
        #expect(h.note(["title": "旅行计划", "text": "机票订好了"]) == "改好了「旅行计划」" && h.jots.count == 1)
        #expect(h.note(["title": "", "text": "x"]).hasPrefix("没写") && h.note(["title": "长", "text": String(repeating: "字", count: 401)]).contains("没写"))
        #expect(Jot.brief(h.jots).contains("【旅行计划】机票订好了"))
        h.jots = []
        h.loadJots()
        #expect(h.jots.first?.text == "机票订好了")      // 存进手机了
        #expect(h.note(["title": "旅行计划", "text": ""]) == "撕掉了「旅行计划」" && h.jots.isEmpty && Jot.brief(h.jots).isEmpty)
        for i in 0..<Jot.most { _ = h.note(["title": "第 \(i) 页", "text": "x"]) }
        #expect(h.note(["title": "再来一页", "text": "x"]).contains("先把用不着的撕掉"))
    }
}
