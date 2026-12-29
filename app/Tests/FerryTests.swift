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

    /// 电脑上的一来一回；after：说的时候前面最后是哪句
    private static func r(_ q: String, _ a: String, _ at: Double, after: Page.Line? = nil) -> Ferry.Round {
        Ferry.Round(after: after?.id, lines: [l(q, mine: true, at), l(a, mine: false, at + 5)])
    }

    @Test func weavesByPlace() {
        let old = [Self.l("问1", mine: true, 100), Self.l("答1", mine: false, 160), Self.l("问2", mine: true, 300), Self.l("答2", mine: false, 320)]
        #expect(Self.said(Ferry.weave([Self.r("电问", "电答", 400, after: old[3])], into: old)) == "问1 答1 问2 答2 电问 电答")
        let pcLines = Self.r("电问", "电答", 900).lines
        // 照「当时前面是哪句」放，不管电脑的钟准不准
        #expect(Self.said(Ferry.weave([Self.r("电问", "电答", 9000, after: old[1])], into: old)) == "问1 答1 电问 电答 问2 答2")
        // 手机上那句还没答完时在电脑上说的：放到它答完以后，不插进一问一答中间
        #expect(Self.said(Ferry.weave([Self.r("电问", "电答", 120, after: old[0])], into: old)) == "问1 答1 电问 电答 问2 答2")
        // 前面那句不在眼前了：照时间
        #expect(Self.said(Ferry.weave([Self.r("甲", "乙", 200), Self.r("丙", "丁", 500)], into: old)) == "问1 答1 甲 乙 问2 答2 丙 丁")
        // 提要压过的那截不往里插：插进去 AI 看不到
        #expect(Self.said(Ferry.weave([Self.r("早", "早答", 50)], into: old, floor: 2)) == "问1 答1 早 早答 问2 答2")
        // 两回都得放到同一个地方：先说的还在前面
        #expect(Self.said(Ferry.weave([Self.r("早", "早答", 50), Self.r("晚", "晚答", 60)], into: old, floor: 2)) == "问1 答1 早 早答 晚 晚答 问2 答2")
        // 前面那句早收起来了：放到眼前这截最前面
        let far = UUID()
        #expect(Self.said(Ferry.weave([Ferry.Round(after: far, lines: pcLines)], into: old, early: [far])) == "电问 电答 问1 答1 问2 答2")
        // 已经收过的不再放第二遍；上回只收进来一半的，补在那一半后面
        let pc = Self.r("电问", "电答", 400, after: old[3]), once = Ferry.weave([pc], into: old)
        #expect(Ferry.weave([pc, pc], into: once) == once)
        #expect(Ferry.weave([pc], into: once.dropLast() + [Self.l("问3", mine: true, 500), Self.l("答3", mine: false, 510)]).map(\.text) == ["问1", "答1", "问2", "答2", "电问", "电答", "问3", "答3"])
        #expect(Ferry.weave([], into: old) == old && Ferry.weave([pc], into: []) == pc.lines)
    }

    /// 电脑交来的一串，分成几个来回：连着问两句的算一回
    @Test func splitsIntoRounds() throws {
        let c = UUID().uuidString, first = UUID().uuidString
        func f(_ s: String, _ mine: Bool, _ after: String = "") throws -> Ferry.Fresh {
            try #require(Ferry.Fresh(["chat": c, "id": UUID().uuidString, "after": after, "mine": mine, "text": s, "at": "2026-12-29T10:20:30.500Z"]))
        }
        let two = try f("二", true), out = Ferry.rounds([try f("一", true, first), try f("答一", false), two, try f("三", true, two.id.uuidString), try f("答三", false)], title: "", phone: "")
        #expect(out.map { Self.said($0.lines) } == ["一 答一", "二 三 答三"] && out[0].after?.uuidString == first && out[1].after == nil)
        // 两句中间手机上又说过话：各归各的位置
        #expect(Ferry.rounds([two, try f("三", true, first), try f("答三", false)], title: "", phone: "").map { Self.said($0.lines) } == ["二", "三 答三"])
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
        let from = "我的密码是 ".utf8.count, masks = [secret.id.uuidString: [from..<(from + 4)]], page = Page(id: UUID(), lines: [secret, cue, call, pic])
        func sheet(_ p: Page, name: String? = nil, _ m: [String: [Range<Int>]] = [:]) -> Ferry.Sheet { Ferry.sheet(p, name: name, who: "乙", at: .now, masks: m) }
        let s = sheet(page, masks)
        #expect(s.rows.count == 2 && !s.rows[0].text.contains("1234") && s.rows[0].text.contains("别告诉别人") && s.rows[1].text.contains("图片") && s.rows[1].text.hasSuffix("看这个"))
        #expect(!s.title.contains("1234") && s.title.contains("别告诉别人"), "标题照头一句来的，也得盖住")
        #expect(sheet(page, name: "周末", masks).title == "周末" && !s.more && !s.hid.isEmpty && sheet(page).hid.isEmpty)
        var other = s
        other.at = .distantPast
        #expect(other.hash == s.hash, "只是时间变了，不用重送")
        other.rows[0].text += "。"
        #expect(other.hash != s.hash)
        // 特别长的只带后面的
        let long = sheet(Page(id: UUID(), lines: (0..<900).map { Page.Line(id: UUID(), mine: $0 % 2 == 0, text: "第 \($0) 句") }))
        #expect(long.rows.count == Ferry.lines && long.rows.last?.text == "第 899 句" && long.more && long.title == "第 0 句")
        // 还在群里时说的不带，标题也不拿群里问的那句：那时候别的 AI 在场
        var all = [Self.l("群里问", mine: true, 1), Self.l("群里答", mine: false, 2), Self.l("单聊问", mine: true, 3), Self.l("单聊答", mine: false, 4)]
        all[0].ears = ["a", "b"]
        let solo = sheet(Page(id: UUID(), lines: all))
        #expect(solo.rows.map(\.text) == ["单聊问", "单聊答"] && solo.title == "单聊问")
    }

    /// 没开着的那段直接改盘上的；收了两遍也只有一份
    @Test func shelfTakesThemIn() throws {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString), shelf = Shelf(dir), id = UUID()
        defer { try? FileManager.default.removeItem(at: dir) }
        try shelf.save(Page(id: id, lines: [Self.l("问", mine: true, 1), Self.l("答", mine: false, 2)]), [Entry(id: id, title: "甲", date: .now)])
        let pc = Self.r("电问", "电答", 10), other = UUID()
        #expect(shelf.weave(id, [pc])?.text == "电答" && shelf.weave(id, [pc])?.text == "电答")
        #expect(Self.said(shelf.page(id)?.lines ?? []) == "问 答 电问 电答" && shelf.lacks(id, Set(pc.lines.map(\.id))) == [] && shelf.lacks(id, [other]) == [other])
        #expect(shelf.weave(other, [pc]) == nil && shelf.lacks(other, [other]) == nil && !shelf.gone(id) && shelf.gone(other))
        try FileManager.default.removeItem(at: dir)
        #expect(!shelf.gone(id), "整个地方都没了、读不到，不能当成删了一段")
    }

    /// 接在早收起来的那截后面：放到眼前这截最前面，不往里插，也不放两遍；有一截读不出来就先不动
    @Test func shelfKeepsOldSlices() throws {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString), shelf = Shelf(dir), id = UUID()
        defer { try? FileManager.default.removeItem(at: dir) }
        let old = [Self.l("早问", mine: true, 1), Self.l("早答", mine: false, 2)], now = [Self.l("问", mine: true, 100), Self.l("答", mine: false, 101)]
        try shelf.save(Page(id: id, lines: now, parts: [Page.Part(name: "a", count: 2, last: old[1].id)]), [Entry(id: id, title: "甲", date: .now)], fresh: [Page.Slice(name: "a", lines: old)])
        let pc = Self.r("电问", "电答", 50, after: old[1])
        #expect(shelf.weave(id, [pc]) != nil && shelf.weave(id, [pc, Ferry.Round(after: nil, lines: old)]) != nil)
        #expect(Self.said(shelf.whole(id)?.lines ?? []) == "早问 早答 电问 电答 问 答")
        try FileManager.default.removeItem(at: dir.appending(path: "\(id.uuidString)/a.json"))
        #expect(shelf.whole(id) == nil && shelf.weave(id, [Self.r("又问", "又答", 60)]) == nil)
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
    private func json(_ s: String) throws -> [String: Any] { try JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] ?? [:] }
    /// 电脑上那段的编号；没有就是空的
    private func key(_ chat: UUID) async throws -> String {
        (try json(try await ask("isle"))["chats"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }.first { $0.hasPrefix(chat.uuidString) } ?? ""
    }
    private func onPC(_ chat: UUID) async throws -> [String] {
        let k = try await key(chat)
        guard !k.isEmpty else { return [] }
        let d: [String: Any]? = try json(try await ask("isle_chat", ["chat": k]))
        return (d?["lines"] as? [[String: Any]] ?? []).map { ($0["text"] as? String ?? "") + ($0["pending"] as? Bool == true ? "（等）" : "") }
    }

    @MainActor @Test(.enabled(if: !host.isEmpty), .timeLimit(.minutes(3))) func bothEnds() async throws {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString), wasLink = Backstage.link
        defer { Ferry.close(nil); (Backstage.link, Ferry.debts) = (wasLink, []); try? FileManager.default.removeItem(at: dir) }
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
        #expect(try await onPC(open).isEmpty)
        Ferry.open()
        await home.ferry()
        let first = [try await onPC(open), try await onPC(shut)]
        #expect(first == [["开着的问", "开着的答"], ["没开的问", "没开的答"]])
        // 电脑上在两段里各说一句，等它答完
        for c in [open, shut] { try await ask("isle_chat_say", ["chat": try await key(c), "text": "现在几点", "provider": "", "key": "k"]) }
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
        #expect(try await onPC(shut).isEmpty)
        #expect(try await onPC(open).count == 4)
        // 关掉开关：电脑上一段不留，手机上的都在
        Ferry.close(Backstage.link)
        #expect(!Ferry.on && Ferry.debts.count == 1)
        await home.ferry()
        #expect(try await onPC(open).isEmpty)
        #expect(home.bubbles.count == 4 && Ferry.debts.isEmpty)
        // 又打开：重新送过去
        Ferry.open()
        await home.ferry()
        #expect(try await onPC(open).count == 4)
        // 走之前收拾好：旁边那个后台一会儿还要给模拟点屏幕的用
        Ferry.close(Backstage.link)
        await home.ferry()
        #expect(try await onPC(open).isEmpty)
    }
}
