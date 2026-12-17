import Foundation
import Testing
@testable import Newhome

/// 每句自动带的记忆、记的时候怎么对原话和旧的
@MainActor struct MemoTests {
    private func home() -> Home { Home(shelf: Shelf(.temporaryDirectory.appending(path: UUID().uuidString))) }
    private func lines(_ s: String) -> Set<String> { Set(s.split(separator: "\n").filter { $0.hasPrefix("- #") }.map(String.init)) }

    @Test func 带过的不再带一遍() async throws {
        let h = home(), v = try #require(h.vault)
        for i in 0..<120 { _ = try await v.add(.init(text: "第 \(i) 件平常的事，写长一点好占地方，跟别的都不一样\(i * 7)", subject: .user, kind: .event, proof: .selfSaid), ai: "main", project: nil, by: "ai", at: .now.addingTimeInterval(Double(-i) * 3600)) }
        _ = try await v.add(.init(text: "对花生过敏，碰一点就起疹子", subject: .user, kind: .boundary, proof: .selfSaid), ai: "main", project: nil, by: "ai", at: .now.addingTimeInterval(-400 * 86_400))
        _ = try await v.add(.init(text: "团团是只橘猫，" + String(repeating: "圆滚滚的很能吃", count: 16), subject: .user, kind: .fact, proof: .selfSaid, cues: "宠物 喂食"), ai: "main", project: nil, by: "ai", at: .now.addingTimeInterval(-300 * 86_400))
        let first = await h.memoryBlock("在吗")
        #expect(first.contains("你记得的（") && first.contains("对花生过敏"))      // 碰不得的：一年多以前记的也带
        #expect(!first.contains("团团") && first.count > 2500)
        let one = Bubble(mine: true, text: "在吗"), reply = Bubble(mine: false, text: "在"), two = Bubble(mine: true, text: "猫又把水打翻了")
        (one.memo, one.memoAt, one.memoBy) = (first, h.memoEdits, h.memoryOwner)
        h.bubbles = [one, reply, two]
        #expect(h.pasted() == [first])
        let next = await h.memoryBlock("猫又把水打翻了", before: h.pasted())
        #expect(next.contains("团团") && !next.contains("你记得的（") && next.count < 1400)
        #expect(lines(first).isDisjoint(with: lines(next)))
        h.memoEdits += 1      // 记忆改过：以前贴的都不算了，重新带全
        #expect(h.pasted().isEmpty)
        let again = await h.memoryBlock("猫又把水打翻了", before: h.pasted())
        #expect(again.contains("你记得的（") && again.contains("团团"))
    }

    @Test func 老的让位给要紧的() {
        func m(_ k: Memo.Kind, _ l: Memo.Lasting = .unknown, days: Double) -> Memo {
            Memo(id: "x", n: 1, ai: "main", scope: Vault.daily, project: nil, path: nil, legacy: nil,
                 head: .init(rev: 1, action: .create, status: .active, facts: .init(text: "x", kind: k, lasting: l, proof: .selfSaid), by: "ai", reason: nil, at: .now.addingTimeInterval(-days * 86_400)))
        }
        #expect(Home.weight(m(.preference, days: 100)) > Home.weight(m(.event, days: 20)))
        #expect(Home.weight(m(.event, days: 1)) > Home.weight(m(.fact, days: 60)))      // 刚发生的还是在前面
        #expect(Home.weight(m(.state, days: 60)) < 0.1 && Home.weight(m(.fact, .once, days: 60)) < 0.1)
    }

    @Test func 原话差个标点也认() {
        let chat = UUID(), a = UUID(), b = UUID(), c = UUID()
        let said = [(id: a, mine: true, text: "我最近在减肥，晚上就不吃米饭了"), (id: b, mine: false, text: "好，记住了"), (id: c, mine: true, text: "对了 妈妈 下周二 做白内障手术！")]
        let s = Recall.locate("我最近在减肥 晚上就不吃米饭了。", chat: chat, in: said)
        #expect(s?.mine == true && s?.quote.message == a.uuidString && s?.quote.start == 0 && s?.quote.end == "我最近在减肥，晚上就不吃米饭了".utf8.count)
        #expect(Recall.locate("妈妈下周二做白内障手术", chat: chat, in: said)?.quote.message == c.uuidString)
        let both = Recall.locate("我最近在减肥……妈妈下周二做白内障手术", chat: chat, in: said)
        #expect(both?.mine == true && both?.all.count == 2 && Set(both?.all.map(\.message) ?? []) == [a.uuidString, c.uuidString])
        #expect(Recall.locate("我最近在减肥……妈妈下周三做白内障手术", chat: chat, in: said) == nil)      // 有一段没说过：不认
        #expect(Recall.locate("减肥!", chat: chat, in: said) == nil)      // 太短，怕碰巧
        let no = "对，我不喝无糖茶，喝了胃疼"
        func half(_ s: String, _ from: String) -> Bool? { Recall.locate(s, chat: chat, in: [(id: a, mine: true, text: from)]).map { Recall.halved($0, in: [(id: a, mine: true, text: from)]) } }
        #expect(half("喝无糖茶", no) == true && half("我不喝无糖茶", no) == false && half("喝了胃疼", no) == false && half("吃花生", "我不 吃花生") == true)
        let twice = [(id: a, mine: true, text: "我怕打雷"), (id: c, mine: true, text: "说过了我怕打雷")]
        #expect(Recall.locate("我怕打雷", chat: chat, in: twice)?.quote.message == c.uuidString)
    }

    @Test func 找的词一个不漏() {
        #expect(Cut.pick(["猫", "打翻", "猫", "然后", "水"], 3) == ["猫", "打翻", "水"])
        #expect(Cut.loose("猫打翻了水杯", scopes: ["s1"])?.contains("uni:(") == true)
        #expect(Cut.ask("老鸭煲")?.contains("老鸭") == true)
    }

    @Test func 差不多的和说反了的认得出() async throws {
        let v = try Vault(at: URL.temporaryDirectory.appending(path: UUID().uuidString), protect: false)
        _ = try await v.add(.init(text: "喜欢喝燕麦拿铁", proof: .selfSaid), ai: "main", project: nil, by: "ai")
        _ = try await v.add(.init(text: "周末想去爬莫干山", proof: .selfSaid), ai: "main", project: nil, by: "ai")
        let near = try await v.similar("现在不喜欢喝燕麦拿铁了", scope: Vault.daily)
        #expect(near.first?.memo.text == "喜欢喝燕麦拿铁" && (near.first?.short ?? 0) >= 0.8)
        #expect(try await v.similar("对花生过敏", scope: Vault.daily).isEmpty)
        #expect(Recall.cues(["点菜", "外卖、面", "点菜", "长到不像一个词的东西"]) == "点菜 外卖 面" && Recall.cues(nil) == nil && Recall.cues([Any]()) == nil)
    }

    @Test func 以前的库能接着用() async throws {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // 照 12-17 以前的样子：versions 没有 cues，检索表没有单字和联想词
        do {
            let v = try Vault(at: dir, protect: false)
            _ = try await v.add(.init(text: "养了一只橘猫", proof: .selfSaid), ai: "main", project: nil, by: "ai")
        }
        do {
            let db = try Db(path: dir.appending(path: "vault.sqlite").path(percentEncoded: false), protect: false)
            try db.exec("DROP TABLE heard; ALTER TABLE items DROP COLUMN room; ALTER TABLE versions DROP COLUMN cues; PRAGMA user_version=1; DROP TABLE memo_fts;")
            try db.exec("CREATE VIRTUAL TABLE memo_fts USING fts5(scope_key, words, grams, fold, \(Vault.tokenizer))")
        }
        let v = try Vault(at: dir, protect: false)
        #expect(try await v.hunt("橘猫", scopes: [Vault.daily]).count == 1)      // 检索表还没补完：先一条条对，也找得到
        try await v.reindexIfNeeded()
        #expect(try await v.hunt("猫呢", scopes: [Vault.daily]).map(\.text) == ["养了一只橘猫"])
        #expect(try await v.all(nil).first?.head.facts.cues == nil)
    }
}
