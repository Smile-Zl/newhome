import Foundation
import Testing
@testable import Newhome

/// 群里说的：谁在场谁就记得
@MainActor struct CrowdMemoryTests {
    private func vault() throws -> Vault { try Vault(at: URL.temporaryDirectory.appending(path: UUID().uuidString), protect: false) }
    private func who(_ me: String, room: String? = nil) -> Vault.Readable { Vault.Readable(all: [me, Recall.ai], user: [], room: room) }      // 各自保留：别家私下记的都看不到
    private func fact(_ t: String, _ s: Memo.Subject = .user) -> Memo.Facts { Memo.Facts(text: t, subject: s, proof: .selfSaid) }

    @Test func 在场的都知道不在的不知道() async throws {
        let v = try vault()
        let m = try await v.add(fact("对虾过敏"), ai: "kimi", project: nil, by: "ai", room: "g1", heard: ["kimi", "deepseek"])
        #expect(m.room == "g1" && Set(m.heard) == ["kimi", "deepseek"])
        _ = try await v.add(fact("压力有点大"), ai: "kimi", project: nil, by: "ai")      // 单独跟 kimi 说的
        _ = try await v.add(fact("在这个群里输了的要唱歌", .us), ai: "kimi", project: nil, by: "ai", room: "g1")      // 群自己的规矩
        func sees(_ me: String, room: String? = nil) async throws -> Set<String> { Set(try await v.usable(Vault.daily, who: who(me, room: room)).map(\.text)) }
        #expect(try await sees("kimi") == ["对虾过敏", "压力有点大"])
        #expect(try await sees("deepseek") == ["对虾过敏"])
        #expect(try await sees("claude").isEmpty)
        #expect(try await sees("claude", room: "g1") == ["在这个群里输了的要唱歌"])
        #expect(try await sees("deepseek", room: "g1") == ["对虾过敏", "在这个群里输了的要唱歌"])
        #expect(try await v.usable(nil, room: "g1").map(\.text) == ["在这个群里输了的要唱歌"])
        #expect(try await v.hunt("过敏", scopes: [Vault.daily], who: who("deepseek")).count == 1)
        #expect(try await v.hunt("过敏", scopes: [Vault.daily], who: who("claude")).isEmpty)
        #expect(Companion.sees("deepseek", m))
        #expect(!Companion.sees("claude", m))
        try await v.welcome("g1", ["claude"])      // 后来拉进来的：翻得到群里以前的话，也算听见了。群自己的事不变成它私下带着的
        #expect(try await sees("claude") == ["对虾过敏"])
        #expect(Recall.line(m).contains("said_in_group"))
    }

    @Test func 单独说变了别家照旧() async throws {
        let v = try vault()
        let m = try await v.add(fact("每周三休息"), ai: "kimi", project: nil, by: "ai", room: "g1", heard: ["kimi", "deepseek", "claude"])
        // 单独告诉 deepseek：只有它换成新的
        let mine = try await v.renew(m.id, expect: 1, .update, fact("每周五休息"), by: "ai", me: "deepseek", room: nil, heard: [])
        #expect(mine.id != m.id && mine.room == nil && mine.ai == "deepseek")
        #expect(try await v.usable(Vault.daily, who: who("deepseek")).map(\.text) == ["每周五休息"])
        #expect(try await v.usable(Vault.daily, who: who("kimi")).map(\.text) == ["每周三休息"])
        #expect(try await v.usable(Vault.daily, who: who("claude")).map(\.text) == ["每周三休息"])
        // 请出去了 claude 以后在群里又说：在场的换成新的，claude 没听见，还是旧的
        let now = try await v.renew(m.id, expect: 1, .update, fact("每周日休息"), by: "ai", me: "kimi", room: "g1", heard: ["kimi", "deepseek"])
        #expect(now.id != m.id)
        #expect(try await v.usable(Vault.daily, who: who("kimi", room: "g1")).map(\.text) == ["每周日休息"])
        #expect(try await v.usable(Vault.daily, who: who("claude")).map(\.text) == ["每周三休息"])
        // 都在场时说：整条换掉，来历接着
        let all = try await v.renew(now.id, expect: 1, .update, fact("每周一休息"), by: "ai", me: "kimi", room: "g1", heard: ["kimi", "deepseek", "claude"])
        #expect(all.id == now.id && all.rev == 2 && all.heard.count == 3)
    }

    @Test func 私下知道的当着大家说了() async throws {
        let v = try vault()
        let m = try await v.add(fact("养了只橘猫"), ai: "kimi", project: nil, by: "ai")
        #expect(try await v.usable(Vault.daily, who: who("deepseek")).isEmpty)
        try await v.hear(m.id, room: "g1", ["kimi", "deepseek"])
        #expect(try await v.usable(Vault.daily, who: who("deepseek")).map(\.text) == ["养了只橘猫"])
        // 没分 AI 时记的：本来谁都看得到，在群里改了也不收窄
        let old = try await v.add(fact("住在杭州"), ai: Recall.ai, project: nil, by: "ai")
        _ = try await v.renew(old.id, expect: 1, .update, fact("住在上海"), by: "ai", me: "kimi", room: "g1", heard: ["kimi"])
        #expect(try await v.usable(Vault.daily, who: who("claude")).map(\.text) == ["住在上海"])
    }

    @Test func 群聊理一次各归各的() async throws {
        let h = Home(shelf: Shelf(.temporaryDirectory.appending(path: UUID().uuidString))), v = try #require(h.vault), chat = UUID(), a = UUID()
        let crowd = [(id: "kimi", name: "Kimi"), (id: "deepseek", name: "DeepSeek")]
        let lines = [(id: a, mine: true, text: "我下个月要去大理玩。Kimi 你以后叫我小米。这个群里谁迟到谁发红包")]
        func put(_ t: String, _ q: String, _ to: String?, about: String = "user") async throws -> Home.Kept {
            var p = Sift.Pick(text: t, quote: q, about: about)
            p.to = to
            return try await h.keep(p, owner: "deepseek", chat: chat, lines: lines, near: [], vault: v, crowd: crowd, ears: [a.uuidString: ["kimi", "deepseek", "已经请出去的"]])
        }
        #expect(try await put("下个月要去大理", "我下个月要去大理玩", "all") == .added)
        #expect(try await put("让 Kimi 叫对方小米", "Kimi 你以后叫我小米", "Kimi", about: "us") == .added)
        #expect(try await put("群里迟到的人发红包", "这个群里谁迟到谁发红包", "group", about: "us") == .added)
        let all = try await v.all(nil)
        let trip = all.first { $0.text.contains("大理") }, name = all.first { $0.text.contains("小米") }, rule = all.first { $0.text.contains("红包") }
        #expect(trip?.room == chat.uuidString && Set(trip?.heard ?? []) == ["kimi", "deepseek", "已经请出去的"])      // 按说那句话时在场的算
        #expect(name?.ai == "kimi" && name?.room == nil && name?.head.facts.subject == .us)
        #expect(rule?.room == chat.uuidString && rule?.heard.isEmpty == true)
        let ask = Sift.ask([Sift.Line(id: a, mine: false, text: "好呀", at: .now, who: "kimi")], known: [], names: crowd)
        #expect(ask.contains("Kimi：好呀") && ask.contains("\"to\"") && !Sift.ask([], known: []).contains("群聊"))
    }
}
