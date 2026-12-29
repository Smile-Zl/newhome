import Foundation
import Testing
@testable import Newhome

/// 手机上的对话在电脑上接着聊（Ferry）：怎么插、怎么抄、两头真对一遍
struct FerryTests {
    private static func l(_ s: String, mine: Bool, _ at: Double) -> Page.Line {
        var x = Page.Line(id: UUID(), mine: mine, text: s)
        x.at = Date(timeIntervalSince1970: at)
        return x
    }
    private static func said(_ all: [Page.Line]) -> String { all.map(\.text).joined(separator: " ") }

    @Test func weavesByTurn() {
        let l = Self.l
        let old = [l("问1", mine: true, 100), l("答1", mine: false, 160), l("问2", mine: true, 300), l("答2", mine: false, 320)]
        #expect(Self.said(Ferry.weave([l("电问", mine: true, 400), l("电答", mine: false, 410)], into: old)) == "问1 答1 问2 答2 电问 电答")
        // 手机上那句还没答完时在电脑上说的：放到它答完以后，不插进一问一答中间；自己的一来一回也不拆开
        #expect(Self.said(Ferry.weave([l("电问", mine: true, 120), l("电答", mine: false, 310)], into: old)) == "问1 答1 电问 电答 问2 答2")
        // 两回各归各的位置
        #expect(Self.said(Ferry.weave([l("甲", mine: true, 200), l("乙", mine: false, 210), l("丙", mine: true, 500), l("丁", mine: false, 510)], into: old)) == "问1 答1 甲 乙 问2 答2 丙 丁")
        // 提要压过的那截不往里插：插进去 AI 看不到
        #expect(Self.said(Ferry.weave([l("早", mine: true, 50), l("早答", mine: false, 60)], into: old, floor: 2)) == "问1 答1 早 早答 问2 答2")
        // 已经收过的不再放第二遍
        let pc = [l("电问", mine: true, 400), l("电答", mine: false, 410)], once = Ferry.weave(pc, into: old)
        #expect(Ferry.weave(pc, into: once) == once)
        #expect(Ferry.weave([], into: old) == old && Ferry.weave(pc, into: []) == pc)
    }

    @Test func readsWhatTheComputerSends() throws {
        let c = UUID(), i = UUID()
        let f = try #require(Ferry.Fresh(["chat": c.uuidString, "id": i.uuidString, "mine": false, "text": "好", "at": "2026-12-29T10:20:30.500Z", "by": "Codex", "task": "t", "run": "t.1", "files": ["周报.md"], "trouble": ""]))
        #expect(abs(f.at.timeIntervalSince1970 - 1_798_539_630.5) < 0.01)
        let l = f.line(title: "周末", phone: "p1")
        #expect(l.id == i && !l.mine && l.model == "Codex" && l.acts?.first?.job?.files == ["周报.md"] && l.acts?.first?.job?.over == true && l.acts?.first?.job?.phone == "p1")
        #expect(Ferry.Fresh(["chat": "乱写", "id": i.uuidString, "at": "2026-12-29T10:20:30Z"]) == nil)
        let bad = try #require(Ferry.Fresh(["chat": c.uuidString, "id": i.uuidString, "text": "", "at": "2026-12-29T10:20:30Z", "trouble": "已停止", "files": NSNull()]))
        #expect(bad.line(title: "", phone: "").trouble != nil)
    }

    /// 送出去的抄本：忘掉的字不在里面；自己起的头、通话记录、空的不带
    @Test func sheetHidesWhatWasForgotten() {
        var secret = Page.Line(id: UUID(), mine: true, text: "我的密码是 1234 别告诉别人"), cue = Page.Line(id: UUID(), mine: true, text: "起头"), call = Page.Line(id: UUID(), mine: false, text: ""), pic = Page.Line(id: UUID(), mine: true, text: "看这个")
        (cue.cue, call.log, pic.pictures) = (true, "通话时长 03:12", ["a.jpg"])
        secret.at = Date(timeIntervalSince1970: 1)
        let p = Page(id: UUID(), lines: [secret, cue, call, pic]), from = "我的密码是 ".utf8.count
        let s = Ferry.sheet(p, title: "甲", who: "乙", at: .now, masks: [secret.id.uuidString: [from..<(from + 4)]])
        #expect(s.rows.count == 2 && !s.rows[0].text.contains("1234") && s.rows[0].text.contains("别告诉别人") && s.rows[1].text.contains("图片") && s.rows[1].text.hasSuffix("看这个"))
        var other = s
        other.at = .distantPast
        #expect(other.hash == s.hash, "只是时间变了，不用重送")
        other.rows[0].text += "。"
        #expect(other.hash != s.hash)
        // 特别长的只带后面的
        let long = Page(id: UUID(), lines: (0..<900).map { Page.Line(id: UUID(), mine: $0 % 2 == 0, text: "第 \($0) 句") })
        let t = Ferry.sheet(long, title: "", who: "", at: .now, masks: [:])
        #expect(t.rows.count == Ferry.lines && t.rows.last?.text == "第 899 句")
    }

    /// 没开着的那段直接改盘上的；收了两遍也只有一份
    @Test func shelfTakesThemIn() throws {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString), shelf = Shelf(dir), id = UUID()
        defer { try? FileManager.default.removeItem(at: dir) }
        try shelf.save(Page(id: id, lines: [Self.l("问", mine: true, 1), Self.l("答", mine: false, 2)]), [Entry(id: id, title: "甲", date: .now)])
        let pc = [Self.l("电问", mine: true, 10), Self.l("电答", mine: false, 11)]
        #expect(shelf.weave(id, pc)?.text == "电答" && shelf.weave(id, pc)?.text == "电答")
        #expect(Self.said(shelf.page(id)?.lines ?? []) == "问 答 电问 电答" && shelf.holds(id, Set(pc.map(\.id))) && !shelf.holds(id, [UUID()]))
        #expect(shelf.weave(UUID(), pc) == nil)
    }

    /// 两头真对一遍：旁边开着一个真的电脑后台（check.yml 里起的）。没开就不跑
    static let host = ProcessInfo.processInfo.environment["YOWO_HOST"] ?? "", admin = ProcessInfo.processInfo.environment["YOWO_ADMIN"] ?? ""

    @discardableResult private func ask(_ op: String, _ body: [String: String] = [:]) async throws -> String {
        var r = URLRequest(url: try #require(URL(string: "http://\(Self.host)/admin/\(op)")))
        r.httpMethod = "POST"
        r.setValue(Self.admin, forHTTPHeaderField: "X-Admin")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (d, resp) = try await URLSession.shared.data(for: r)
        let s = String(decoding: d, as: UTF8.self)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw Backstage.Trouble.refused(s) }
        return s
    }
    private func onPC(_ chat: UUID) async throws -> [String] {
        let d = try JSONSerialization.jsonObject(with: Data(try await ask("isle_chat", ["chat": chat.uuidString]).utf8)) as? [String: Any]
        return (d?["lines"] as? [[String: Any]] ?? []).map { ($0["text"] as? String ?? "") + ($0["pending"] as? Bool == true ? "（等）" : "") }
    }

    @MainActor @Test(.enabled(if: !host.isEmpty), .timeLimit(.minutes(3))) func bothEnds() async throws {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString), wasLink = Backstage.link
        defer { Backstage.link = wasLink; Ferry.reset(); try? FileManager.default.removeItem(at: dir) }
        let port = Self.host.split(separator: ":").last.map(String.init) ?? ""
        _ = try await Backstage.pair(try await ask("invite", ["port": port]), extra: Self.host, name: "测试手机")
        let open = UUID(), shut = UUID(), shelf = Shelf(dir), now = Date.now.timeIntervalSince1970
        for (id, t, w) in [(open, "开着的", now - 600), (shut, "没开的", now - 900)] {
            try shelf.save(Page(id: id, lines: [Self.l("\(t)问", mine: true, w), Self.l("\(t)答", mine: false, w + 5)]), [Entry(id: shut, title: "没开的", date: Date(timeIntervalSince1970: now - 895)), Entry(id: open, title: "开着的", date: Date(timeIntervalSince1970: now - 595))])
        }
        let home = Home(shelf: shelf)
        home.open(open)
        #expect(home.bubbles.count == 2)
        // 没开开关：一句都不送
        await home.ferry()
        await #expect(throws: (any Error).self) { _ = try await onPC(open) }
        Ferry.on = true
        await home.ferry()
        let first = [try await onPC(open), try await onPC(shut)]
        #expect(first == [["开着的问", "开着的答"], ["没开的问", "没开的答"]])
        // 电脑上在两段里各说一句，等它答完
        for c in [open, shut] { try await ask("isle_chat_say", ["chat": c.uuidString, "text": "现在几点", "provider": ""]) }
        for _ in 0..<80 {
            let a = try await onPC(open).count, b = try await onPC(shut).count
            if a >= 4, b >= 4 { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        await home.ferry()
        #expect(home.bubbles.map(\.text).prefix(3) == ["开着的问", "开着的答", "现在几点"] && home.bubbles.count == 4 && home.bubbles.last?.mine == false && home.bubbles.last?.text.isEmpty == false)
        #expect(shelf.page(shut)?.lines.count == 4 && home.entries.first { $0.id == shut }?.last?.isEmpty == false)
        // 再对两遍：两头都还是四句，一句不多
        for _ in 0..<2 { await home.ferry() }
        #expect(home.bubbles.count == 4 && shelf.page(shut)?.lines.count == 4 && Ferry.got.isEmpty)
        let last = [try await onPC(open).count, try await onPC(shut).count]
        #expect(last == [4, 4])
        // 手机上删了一段：电脑上也没了
        home.drop(shut)
        await home.ferry()
        await #expect(throws: (any Error).self) { _ = try await onPC(shut) }
        // 关掉开关：电脑上一段不留，手机上的都在
        Ferry.on = false
        await home.ferry()
        await #expect(throws: (any Error).self) { _ = try await onPC(open) }
        #expect(home.bubbles.count == 4 && !Ferry.clearing)
    }
}
