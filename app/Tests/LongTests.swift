import Testing
import Foundation
@testable import Newhome

/// 一段对话聊得很长：分几截存、打开只拿最近的、翻上去再接
@MainActor struct LongTests {
    private func talk(_ n: Int) -> [Page.Line] {
        (0..<n).map { i in Page.Line(id: UUID(), mine: i % 2 == 0, text: "第\(i)句", at: Date(timeIntervalSince1970: 1_790_000_000 + Double(i) * 60)) }
    }

    private func room() -> Shelf { Shelf(.temporaryDirectory.appending(path: UUID().uuidString)) }

    /// 存好一段长的（早的分开放），提要压到第 upTo 句
    private func put(_ all: [Page.Line], in shelf: Shelf, upTo: Int?, forgets: Int) throws -> UUID {
        let id = UUID(), cut = Page.cut(all, parts: [], skip: 0, from: 0)
        let recap = upTo.map { Recap(text: "前面聊过的", upTo: all[$0].id, masks: "", at: forgets) }
        try shelf.save(Page(id: id, lines: cut.tail, recap: recap, parts: cut.parts), [Entry(id: id, title: "第0句", date: .now)], fresh: cut.fresh)
        return id
    }

    private var forgets: Int { UserDefaults.standard.integer(forKey: "forgets") }

    @Test func 长的分成几截() {
        let all = talk(1000), c = Page.cut(all, parts: [], skip: 0, from: 0)
        #expect(c.fresh.flatMap(\.lines) + c.tail == all)
        #expect(c.tail.count <= 300 && c.tail.count > 100 && c.fresh.allSatisfy { (150...200).contains($0.lines.count) })
        #expect(zip(c.parts, c.fresh).allSatisfy { $0.name == $1.name && $0.count == $1.lines.count && $0.last == $1.lines.last?.id })
        #expect(c.fresh.dropFirst().allSatisfy { $0.lines[0].mine } && c.tail[0].mine)      // 断在对方开口的地方
        // 末尾多一句：前面的一截都不动
        let more = all + talk(1), d = Page.cut(more, parts: c.parts, skip: 0, from: 1000)
        #expect(d.parts == c.parts && d.fresh.isEmpty && d.tail.count == c.tail.count + 1)
        // 动了第二截里的一句：第一截不动，从第二截起换名字重写
        let e = Page.cut(all, parts: c.parts, skip: 0, from: c.parts[0].count + 3)
        #expect(e.parts[0] == c.parts[0] && e.parts.count > 1 && !e.parts.dropFirst().contains { c.parts.contains($0) })
        #expect(e.fresh.flatMap(\.lines) + e.tail == Array(all.dropFirst(c.parts[0].count)))
        // 眼前只有后面两截起的：没拿出来的照样挂着
        let k = c.parts.count - 1, from = c.parts.prefix(k).reduce(0) { $0 + $1.count }, f = Page.cut(Array(all.dropFirst(from)), parts: c.parts, skip: k, from: 0)
        #expect(Array(f.parts.prefix(k)) == Array(c.parts.prefix(k)))
        #expect(Page.cut(talk(20), parts: [], skip: 0, from: 0).parts.isEmpty)
    }

    @Test func 以前的一整个文件存一次就分开() throws {
        let shelf = room(), id = UUID(), all = talk(900)
        try shelf.save(Page(id: id, lines: all), [Entry(id: id, title: "第0句", date: .now)])
        let home = Home(shelf: shelf)
        #expect(home.bubbles.count == 900 && home.skip == 0)
        home.place(Bubble(mine: true, text: "新的一句"))
        home.flush()
        let tail = try #require(shelf.tail(id))
        #expect((tail.parts?.count ?? 0) > 2 && tail.lines.count <= 300)
        #expect(shelf.page(id)?.lines.map(\.text) == all.map(\.text) + ["新的一句"])
        #expect(home.entries.first?.title == "第0句")
        // 再说一句：早的几截原样，不重写
        home.place(Bubble(mine: true, text: "又一句"))
        home.flush()
        #expect(shelf.tail(id)?.parts == tail.parts)
        try shelf.drop(id, [])
        #expect(shelf.page(id) == nil && !FileManager.default.fileExists(atPath: shelf.home.appending(path: id.uuidString).path(percentEncoded: false)))
    }

    @Test func 打开只拿最近的翻上去再接() throws {
        let shelf = room(), all = talk(1000), id = try put(all, in: shelf, upTo: 900, forgets: forgets)
        let home = Home(shelf: shelf)
        #expect(home.id == id && home.skip > 1 && home.bubbles.count < 400 && home.bubbles.last?.text == "第999句")
        #expect(home.live().first?.text == "第901句" && home.recap != nil)      // 发给 AI 的：提要后面的原话一句不少
        home.place(Bubble(mine: true, text: "新的一句"))
        home.flush()
        #expect(home.entries.first?.title == "第0句")      // 头一句没拿出来，标题还是原来的
        #expect(shelf.page(id)?.lines.count == 1001)
        let first = home.bubbles[0].id, count = home.bubbles.count, left = home.skip
        #expect(home.earlier() == first && home.skip == left - 1)
        let more = home.bubbles.count - count
        #expect(more >= 150 && home.bubbles[more].id == first)
        #expect(home.shown.last?.text == "新的一句" && home.shown.count < 90)      // 拿出来了，先不画
        while home.earlier() != nil {}
        #expect(home.skip == 0 && home.bubbles.map(\.text) == all.map(\.text) + ["新的一句"])
        #expect(home.live().first?.text == "第901句")      // 翻上去看，不会多发给 AI
    }

    @Test func 改早的删早的都对得上() throws {
        let shelf = room(), all = talk(1000), id = try put(all, in: shelf, upTo: 900, forgets: forgets)
        let home = Home(shelf: shelf)
        home.earlier()
        let b = try #require(home.bubbles.first { !$0.mine })
        home.edit(b, to: "改过的", again: false)
        home.flush()
        var want = all.map(\.text)
        let i = try #require(all.firstIndex { $0.id == b.id })
        want[i] = "改过的"
        #expect(shelf.page(id)?.lines.map(\.text) == want)
        #expect(home.recap == nil)      // 提要盖过的话改了：提要作废
        // 眼前的全删了：前面的接上来；撤销放得回去
        home.remove(home.bubbles)
        #expect(!home.bubbles.isEmpty && !home.blank)
        home.undoRemove()
        home.flush()
        #expect(shelf.page(id)?.lines.map(\.text) == want)
    }

    @Test func 跳到没拿出来的那句() throws {
        let shelf = room(), all = talk(1000), id = try put(all, in: shelf, upTo: 900, forgets: forgets)
        let home = Home(shelf: shelf)
        home.jump(chat: id, line: all[430].id)
        #expect(home.shown.contains { $0.id == all[430].id } && home.shown.count < 100 && home.foot != nil)      // 只画它前后那一截
        #expect(home.bubbles.last?.text == "第999句")
        while home.foot != nil { home.sink() }      // 往下翻：一截一截接到最后
        #expect(home.shown.last?.text == "第999句")
        home.tuck()
        #expect(home.shown.count == Home.page && home.shown.last?.text == "第999句")
    }

    @Test func 没理过的一截一截往前补() throws {
        let shelf = room(), all = talk(1000), id = try put(all, in: shelf, upTo: nil, forgets: 0), page = try #require(shelf.tail(id)), parts = page.parts ?? []
        func from(_ i: Int) -> [Page.Line] { shelf.since(id, all[i].at!.timeIntervalSince1970, page.lines, parts) }
        #expect(from(990) == page.lines)      // 最后一截就够：不去翻
        let more = from(500)
        #expect(more.count > page.lines.count && more.count < 1000 && more.contains { $0.id == all[501].id } && more == Array(all.suffix(more.count)))
        #expect(from(0) == all)
    }

    @Test func 忘掉不相干的事提要还在() async throws {
        let shelf = room(), was = forgets
        let far = try put(talk(1000), in: shelf, upTo: 900, forgets: was)
        var once = talk(1000)
        once[40].text = "我不能吃花生"      // 提要里没写，原话里提过
        let said = try put(once, in: shelf, upTo: 900, forgets: was)
        let near = UUID(), cut = Page.cut(talk(900), parts: [], skip: 0, from: 0)
        try shelf.save(Page(id: near, lines: cut.tail, recap: Recap(text: "说好每年去看一次海。对方怕狗", upTo: cut.tail[0].id, masks: "", at: was), parts: cut.parts),
                       [Entry(id: near, title: "近", date: .now), Entry(id: far, title: "远", date: .distantPast), Entry(id: said, title: "提过", date: .distantPast)], fresh: cut.fresh)
        let home = Home(shelf: shelf)
        #expect(home.id == near && home.recap?.at == was)
        func forget(_ t: String) async {      // 真忘的时候前后各记一次
            let f = Forgot(at: home.forgets, words: Home.telling(t), chats: [])
            home.forgets += 2
            await home.spare(f)
        }
        guard home.forgets == was else { return }      // 别的测试同时忘掉过什么：这一趟量不准（下面几处一样）
        await forget("对方对花生过敏")
        guard home.forgets == was + 2 else { return }
        #expect(home.recap?.at == was + 2)      // 不沾边：接着用
        for _ in 0..<80 where shelf.tail(far)?.recap?.at != was + 2 { try await Task.sleep(for: .milliseconds(100)) }
        #expect(shelf.tail(far)?.recap?.at == was + 2)      // 没开着的那段也是
        #expect(shelf.tail(said)?.recap?.at == was)      // 原话里提过：不留
        guard home.forgets == was + 2 else { return }
        await forget("对方怕狗")
        #expect(home.recap?.at == was + 2)      // 提要里写着：不留，下回作废重压
        #expect(Home.telling("对方喜欢") == [] && Home.telling("对方怕狗").contains { $0.contains("狗") } && Home.telling("likes oat latte") == ["oat", "latte"])
    }

    @Test func 提要正好压到没拿出来的那截() throws {
        let shelf = room(), all = talk(1000), cut = Page.cut(all, parts: [], skip: 0, from: 0), id = UUID()
        let end = cut.parts.reduce(0) { $0 + $1.count }
        try shelf.save(Page(id: id, lines: cut.tail, recap: Recap(text: "前面", upTo: all[end - 1].id, masks: "", at: forgets), parts: cut.parts), [Entry(id: id, title: "", date: .now)], fresh: cut.fresh)
        let home = Home(shelf: shelf)
        #expect(home.skip == cut.parts.count && home.edge == all[end - 1].id)
        #expect(home.live().count == cut.tail.count && home.recap != nil)
    }

    @Test func 没有提要的拿到够发为止() throws {
        let shelf = room(), all = talk(1000)
        _ = try put(all, in: shelf, upTo: nil, forgets: 0)
        #expect(Home(shelf: shelf).skip == 0)      // 一共没多少字：全带着
        let long = (0..<1000).map { i in Page.Line(id: UUID(), mine: i % 2 == 0, text: String(repeating: "长", count: 1200), at: .now) }
        let big = room()
        _ = try put(long, in: big, upTo: nil, forgets: 0)
        let home = Home(shelf: big)
        #expect(home.skip > 0 && home.bubbles.reduce(0) { $0 + $1.text.count } > 100_000)
    }

    @Test func 这段里早先的话翻得到() throws {
        let shelf = room()
        var all = talk(1000)
        all[100].text = "周末想去爬莫干山"
        all[990].text = "莫干山的票买好了"
        let id = try put(all, in: shelf, upTo: 900, forgets: forgets)
        let got = Recall.chats("莫干山", shelf: shelf, except: id, from: all[901].id, masks: [:])
        #expect(got.count == 1 && got[0].contains("周末想去爬莫干山"))      // 还带着的那些不用翻
        #expect(Recall.chats("莫干山", shelf: shelf, except: id, masks: [:]).isEmpty)
    }

    @Test func 早的一截没写成就不换主文件() throws {
        let shelf = room(), all = talk(1000), id = try put(all, in: shelf, upTo: nil, forgets: 0)
        var page = try #require(shelf.tail(id))
        page.parts?[1].name = "没写成的"
        page.lines.append(talk(1)[0])
        #expect(throws: (any Error).self) { try shelf.save(page, []) }
        #expect(shelf.page(id)?.lines == all)      // 原来的还是好的
        // 收起来的那截里改一句（语音后来才转出字）
        shelf.edit(id, line: all[40].id) { $0.text = "转出来了" }
        #expect(shelf.page(id)?.lines[40].text == "转出来了" && shelf.page(id)?.lines.count == 1000)
    }

    @Test func 有一回没存上下回补齐() async throws {
        let shelf = room(), id = UUID(), all = talk(900)
        try shelf.save(Page(id: id, lines: all), [Entry(id: id, title: "第0句", date: .now)])
        let home = Home(shelf: shelf), block = shelf.home.appending(path: id.uuidString)
        try Data("挡住".utf8).write(to: block)      // 放早的那几截的文件夹建不起来
        home.place(Bubble(mine: true, text: "甲"))
        home.flush()
        #expect(shelf.page(id)?.lines == all)      // 没存上，原来的没动
        try FileManager.default.removeItem(at: block)
        try await Task.sleep(for: .milliseconds(200))
        home.place(Bubble(mine: true, text: "乙"))
        home.flush()
        #expect(shelf.page(id)?.lines.map(\.text) == all.map(\.text) + ["甲", "乙"])
    }

    @Test func 往上翻一截一截画() throws {
        let shelf = room(), all = talk(1000)
        _ = try put(all, in: shelf, upTo: 900, forgets: forgets)
        let home = Home(shelf: shelf)
        #expect(home.shown.count == Home.page && home.above)
        var seen = home.shown.first?.id, pulls = 0
        while let was = home.rise() {
            #expect(was == seen && home.shown.contains { $0.id == was } && home.shown.count <= Home.page * 6)      // 原来那句还在，画着的不会越来越多
            seen = home.shown.first?.id
            pulls += 1
            if pulls > 40 { break }
        }
        #expect(home.shown.first?.text == "第0句" && !home.above && pulls < 40)
    }

    @Test func 删了撤销了画到哪不乱() throws {
        let shelf = room(), all = talk(1000)
        _ = try put(all, in: shelf, upTo: 900, forgets: forgets)
        let home = Home(shelf: shelf)
        _ = home.rise()
        let was = home.shown.map(\.id)
        home.remove([home.bubbles[0]])      // 删的是没画着的：画着的一句不动
        #expect(home.shown.map(\.id) == was)
        home.undoRemove()
        #expect(home.shown.map(\.id) == was)
        home.remove([home.shown[home.shown.startIndex + 2]])      // 删画着的一句自己说的，连着它回的那句
        #expect(home.shown.count == was.count - 2)
        home.undoRemove()
        #expect(home.shown.map(\.id) == was)
        // 正看着以前那一截，删的是画着的最后两句：撤销以后还画着
        home.jump(chat: home.id, line: all[430].id)
        let old = home.shown.map(\.id), end = home.shown.endIndex
        #expect(home.foot == end)
        let near = try #require(home.shown.last { $0.mine })
        home.remove([near])
        home.undoRemove()
        #expect(home.shown.map(\.id) == old)
        // 从以前那句重新说：后面的没了，窗口一直画到最后
        let b = try #require(home.shown.first { $0.mine })
        home.edit(b, to: "换个说法", again: true)
        #expect(home.foot == nil && home.shown.contains { $0.text == "换个说法" })
    }

    @Test func 备份带着早的那几截() async throws {
        let shelf = room(), all = talk(1000), id = try put(all, in: shelf, upTo: nil, forgets: 0)
        let out = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try await Backup.pack(chats: shelf.home, vault: nil, settings: PropertyListSerialization.data(fromPropertyList: [String: Any](), format: .binary, options: 0), to: out)
        #expect(Shelf(out.appending(path: "chats")).page(id)?.lines == all)
        try Backup.check(out)
    }

    @Test func 提要记着盖过的字() {
        let a = UUID().uuidString, b = UUID().uuidString
        let s = Home.print([a: [0..<5, 8..<9], "别的": [1..<2]], [a, b])
        #expect(s == a + ":0-5,8-9")
        #expect(Home.masked(Recap(text: "", upTo: UUID(), masks: s)) == [a] && Home.masked(nil).isEmpty)
    }
}

/// 对话列表用哪张底：自己设过的、首页的、整体的
struct ListGroundTests {
    @Test func 没单独设就跟首页() {
        var l = Look()
        #expect(Poster.own(Paint(l, dark: false)) == nil)      // 都没设：用整体那张
        l.decor = ["home": PageLook(photo: "home.jpg")]
        #expect(Poster.own(Paint(l, dark: false))?.photo == "home.jpg")
        l.decor?["past"] = PageLook(photo: nil, stickers: [Sticker(mark: "🌙", x: 0.5, y: 0.5, size: 60)])
        #expect(Poster.own(Paint(l, dark: false))?.photo == "home.jpg")      // 只贴了贴纸不算设过底
        l.decor?["past"] = PageLook(photo: "mine.jpg")
        #expect(Poster.own(Paint(l, dark: false))?.photo == "mine.jpg")
        l.decor?["past"] = PageLook(colors: ["#EEEEEE"])
        #expect(Poster.own(Paint(l, dark: false))?.photo == nil && Poster.own(Paint(l, dark: false))?.colors == ["#EEEEEE"])
    }
}
