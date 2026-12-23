import Testing
import Foundation
@testable import Newhome

/// 跑腿：闹钟、通讯录、地图、打开别的 App、相册、往账本里加一笔
@MainActor struct ErrandTests {
    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int) -> Date { Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }

    @Test func 闹钟响在周几() {
        let fri = day(2026, 12, 18, 7)
        #expect(Ringer.days(Rule(.weekly, fri)) == [.friday] && Ringer.days(Rule(.weekly, day(2026, 12, 20, 7))) == [.sunday])
        #expect(Ringer.days(Rule(.weekdays, fri)) == [.monday, .tuesday, .wednesday, .thursday, .friday] && Ringer.days(Rule(.daily, fri)).count == 7 && Ringer.days(Rule(.monthly, fri)).isEmpty)
        let id = UUID()
        #expect(Ringer.mine(Ringer.head + id.uuidString) && !Ringer.mine("later.x"))
        let q = Queued(id: Ringer.head + id.uuidString, kind: "alarm", text: "起床", at: fri, rule: Rule(.weekdays, fri))
        #expect(q.line.contains("〔闹钟〕工作日 07:00  起床"))
        #expect(Act(id: "1", name: "alarm", input: #"{"minutes":8,"text":"关火"}"#).gist == "关火")
    }

    @Test func 找得对人() {
        let all = [Person(name: "妈妈", phones: [.init(label: "住宅", value: "0571 8888"), .init(label: "手机", value: "+86 138-0000-1111")]),
                   Person(name: "李明", nick: "小李"), Person(name: "李明华"), Person(name: "王小李"), Person(name: "张医生", org: "长生医院")]
        #expect(Person.pick(all, "我妈").map(\.name) == ["妈妈"] && Person.pick(all, "老妈").first?.phone.map { Person.digits($0.value) } == "+8613800001111")
        #expect(Person.pick(all, "小李").map(\.name) == ["李明"])      // 昵称一模一样的排在名字里带着的前面
        #expect(Person.pick(all, "李明").map(\.name) == ["李明"] && Person.pick(all, "李").isEmpty && Person.pick(all, "医院").map(\.name) == ["张医生"])
        #expect(Person.pick(all, "赵六").isEmpty && Person.pick(all, " ").isEmpty)
        #expect(Person.number("138-0000 1111") == "13800001111" && Person.number("+86 10086") == "+8610086" && Person.number("小李2") == nil && Person.number("12") == nil)
        #expect(Person.digits("02 1234 5678 ext 99") == "0212345678" && Person.digits("+86 (571) 8888,12") == "+865718888")
    }

    @Test func 打开的地址() {
        #expect(Door.link("微信") == "weixin://" && Door.link("Apple Music") == "music://" && Door.link("B站") == "bilibili://" && Door.link("没听过") == nil)
        #expect(Door.web("12306.cn") == "https://12306.cn" && Door.web("tel://110") == nil && Door.web("javascript:alert(1)") == nil && Door.web("https://a:b@c.com") == nil && Door.web("weixin://") == nil && Door.web("http://a.com") == nil)
        #expect(Door.apps.allSatisfy { URL(string: $0.link) != nil })
        let s = Door.shortcut("回家 模式", "a&b+c") ?? ""
        #expect(s.hasPrefix("shortcuts://x-callback-url/run-shortcut?name=") && s.contains("a%26b%2Bc") && !s.contains(" "))
        let spot = NearSpot(name: "虹桥火车站", address: "", lat: 31.2, lon: 121.3)
        #expect(Door.route(spot, by: "walk", app: "apple")?.contains("dirflg=w") == true && Door.route(spot, by: "ride", app: "amap")?.contains("t=3") == true && Door.route(spot, by: "drive", app: "baidu")?.hasPrefix("baidumap://map/direction?") == true)
        #expect(["apple", "amap", "baidu"].allSatisfy { Door.route(spot, by: "drive", app: $0).flatMap(URL.init(string:)) != nil })
        let east = NearSpot(name: "杭州东站", address: "", lat: 30.29, lon: 120.21)
        #expect(Door.route(spot, by: "transit", app: "apple", from: east)?.contains("saddr=30.29,120.21") == true && Door.route(spot, by: "transit", app: "amap", from: east)?.contains("slat=30.29") == true && Door.route(spot, by: "transit", app: "baidu", from: east)?.contains("origin=name:") == true)
    }

    @Test func 相册对得上才算() {
        let h = Album.Hit(id: "1", at: .now, screen: false, words: "合 计\n38.00", things: ["receipt", "document"])
        #expect(Album.match(h, words: ["合计"], things: []) && Album.match(h, words: ["发票"], things: ["Receipt"]) && !Album.match(h, words: ["发票"], things: ["cat"]) && Album.match(h, words: [], things: []))
        #expect(h.line(3).hasPrefix("- #3 ") && h.line(3).contains("38.00"))
    }

    @Test func 往数组里加一条() throws {
        let one = try #require(Stash.append(nil, ["t": "now", "d": "2026-12-17", "f": 3800]))
        let two = try #require(Stash.append(one, #"{"t":"now","d":"2026-12-18","f":500}"#))
        let list = try #require(try JSONSerialization.jsonObject(with: Data(two.utf8)) as? [[String: Any]])
        #expect(list.count == 2 && list[0]["f"] as? Int == 3800 && list[1]["d"] as? String == "2026-12-18")
        #expect((list[0]["t"] as? Double ?? 0) > 1_700_000_000_000 && list[0]["t"] as? Double != list[1]["t"] as? Double)
        #expect(Stash.append(one, NSNull()) == nil && Stash.append(one, 3) == nil && Stash.append("[1,2]", 3) == "[1,2,3]")
        #expect(Stash.append(#"{"a":1}"#, ["b": 2]) == nil && Stash.append("", ["b": 2]) == #"[{"b":2}]"#)
    }

    @Test func 写歪的账不收() throws {
        let book = try #require(Preset.all.first { $0.name == "记账" }), habit = try #require(Preset.all.first { $0.name == "习惯打卡" })
        #expect(book.key == "items" && habit.key == "habits")
        #expect(book.fits(["t": 1.5, "d": "2026-12-17", "k": "out", "c": "餐饮", "f": 3800, "n": "午饭"]) && book.fits(book.tidy(["t": 1, "d": "2026-12-17", "k": "in", "c": "工资", "a": 12.5])))
        #expect(!book.fits([String: Any]()) && !book.fits(["t": 1, "d": "12月17日", "k": "out", "c": "餐饮", "f": 1]) && !book.fits(["t": 1, "d": "2026-12-17", "k": "out", "c": "餐饮", "f": "38"]) && !book.fits(NSNull()))
        #expect(habit.fits(["id": 1, "n": "背单词", "days": ["2026-12-17"]]) && !habit.fits(["id": 1, "n": "背单词"]) && !habit.fits(["id": 1, "n": "背单词", "days": ["今天"]]))
    }

    @Test func 倒数日能替人加() throws {
        let days = try #require(Preset.all.first { $0.name == "倒数日" })
        #expect(days.key == "days" && days.fits(["i": 1.5, "n": "生日", "d": "2027-03-08", "y": true]) && days.fits(["i": 1, "n": "考试", "d": "2027-03-08"]))
        #expect(!days.fits(["i": 1, "n": "生日", "d": "2027-13-01"]) && !days.fits(["i": 1, "n": "生日", "d": "2027-02-30"]))      // 没有的日子不收
        #expect(!days.fits(["i": 1, "n": "生日", "d": "3月8日"]) && !days.fits(["n": "生日", "d": "2027-03-08"]))
        #expect(Home.hints("帮我加个倒数日").contains("change_data"))
    }

    /// AI 记了一笔，应用没开着：小组件上那一条、聊天里的封面都要跟着变
    @MainActor @Test func 记了一笔别处跟着变() async throws {
        let home = Home(shelf: Shelf(.temporaryDirectory.appending(path: UUID().uuidString)))
        let book = try #require(Preset.all.first { $0.name == "记账" })
        #expect(await home.install(book).hasPrefix("做好了"))
        let t = try #require(home.apps.first)
        let before = try Data(contentsOf: home.box.shot(t.id)), today = DayKey.key(.now)
        #expect(home.stash.change(t.root, set: ["items": #"[{"t":1,"d":"\#(today)","k":"out","c":"餐饮","f":3800,"n":"午饭"}]"#], remove: [], clear: false).hasPrefix("改好了"))
        let heard = Heard(), root = String(t.root)
        let ear = NotificationCenter.default.addObserver(forName: Board.changed, object: nil, queue: nil) { _ in MainActor.assumeIsolated { heard.all += Board.glance.notes[root]?.value ?? "" } }
        defer { NotificationCenter.default.removeObserver(ear) }
        home.reshoot(t.root)
        await home.shooting[t.root]?.value
        #expect(home.covers == 1 && heard.all.contains("38.00"))
        #expect(try Data(contentsOf: home.box.shot(t.id)) != before)
    }

    @MainActor private func talker(_ base: String = "http://127.0.0.1:8099/v1") -> Mind {
        _ = Keychain.write("kimi", "good")
        return Mind(id: "kimi", name: "Kimi", base: base, style: .openai, models: ["kimi-latest"], model: "kimi-latest")
    }
    /// 等到了才往下；等不到直接算没过，不让后面的断言瞎猜
    @MainActor private func wait(_ what: String, _ seconds: Double = 60, _ done: () -> Bool) async throws {
        let clock = ContinuousClock(), until = clock.now + .seconds(seconds)
        while !done(), clock.now < until { try await Task.sleep(for: .milliseconds(15)) }
        try #require(done(), "没等到：\(what)")
    }

    /// 它正往外写着就去了别的对话：在后面写完，存进原来那段；没写完就回来的，接着看它写
    @MainActor @Test func 切走了在后面写完() async throws {
        let home = Home(shelf: Shelf(.temporaryDirectory.appending(path: UUID().uuidString)))
        home.seat([talker()], using: "kimi")
        #expect(home.say("再讲讲看", quick: true))
        let a = home.id
        try await wait("开始往外写") { home.current?.text.isEmpty == false }
        let b = try #require(home.current)
        home.fresh()
        #expect(home.drifting == 1 && !home.writing && home.bubbles.isEmpty && home.id != a)
        home.open(a)      // 没写完就回来
        #expect(home.drifting == 0 && home.writing && home.bubbles.last === b && home.bubbles.count == 2)
        home.edit(home.bubbles[0], to: "再讲讲看吧", again: false)      // 改前面一句的错字，它照常往下写
        #expect(home.writing && home.bubbles[0].text == "再讲讲看吧")
        home.fresh()
        try await wait("在后面写完") { home.drifting == 0 }
        #expect(home.bubbles.isEmpty && home.unseen.contains(a.uuidString))      // 眼前这段没动，那段有个没看的点
        home.open(a)
        #expect(home.bubbles.count == 2 && home.bubbles.last?.text.contains("写完了") == true && home.bubbles.last?.trouble == nil)
        home.drop(a)
    }

    /// 正画着图就去了别的对话：在后面画完，存进原来那段；回来接着说
    @MainActor @Test func 切走了把图画完() async throws {
        let home = Home(shelf: Shelf(.temporaryDirectory.appending(path: UUID().uuidString))), m = talker()
        home.seat([m], using: "kimi")
        let d = UserDefaults.standard, had = d.stringArray(forKey: "painters")
        d.set([Home.eye(m)], forKey: "painters")      // 问过一次、同意过的
        defer { d.set(had, forKey: "painters") }
        #expect(home.say("画一只在窗台上晒太阳的猫", quick: true))
        let a = home.id
        try await wait("开始画") { !home.brushing.isEmpty }
        home.fresh()
        #expect(home.drifting == 1 && !home.writing && home.bubbles.isEmpty)
        try await wait("画完存进那段") { home.shelf.tail(a)?.lines.contains { $0.acts?.contains { $0.shot != nil } == true } == true }
        #expect(home.bubbles.isEmpty && home.unseen.contains(a.uuidString) && home.drifting == 1)      // 后面的话等回来再说
        home.open(a)
        #expect(home.writing && home.bubbles.contains { $0.acts.contains { $0.shot != nil } })
        try await wait("接着说完") { !home.writing }
        #expect(home.bubbles.last?.text == "画好了，喜欢吗？" && home.bubbles.flatMap(\.acts).filter { $0.name == "draw" }.count == 1)
        home.drop(a)
    }

    /// 画好了、话还没说就断了：再试一次从那儿接着说，图还在，不重画
    @MainActor @Test func 再试一次不丢画好的() async throws {
        let home = Home(shelf: Shelf(.temporaryDirectory.appending(path: UUID().uuidString)))
        home.seat([talker()], using: "kimi")
        let ask = Bubble(mine: true, text: "画一只在窗台上晒太阳的猫"), half = Bubble(mine: false)
        (half.who, half.trouble) = ("kimi", .other("回复已中断"))
        half.acts = [Act(id: "1", name: "draw", input: #"{"prompt":"猫"}"#, result: "画好了，已经摆在聊天里", shot: "甲.jpg"), Act(id: "2", name: "draw", input: #"{"prompt":"狗"}"#)]
        home.bubbles = [ask, half]
        home.again()
        #expect(home.bubbles.count >= 2 && half.acts.map(\.id) == ["1"] && half.trouble == nil)
        try await wait("接着说完") { !home.writing }
        #expect(home.bubbles.contains { $0 === half } && home.bubbles.last?.text == "画好了，喜欢吗？")
        home.drop(home.id)
    }

    @MainActor @Test func 好几张里照着第几张() {
        let home = Home(shelf: Shelf(.temporaryDirectory.appending(path: UUID().uuidString))), b = Bubble(mine: true, text: "把第一张改成水彩")
        b.pictures = ["甲.jpg", "乙.jpg", "丙.jpg"]
        home.bubbles = [b]
        #expect(home.lastPhoto(1) == "甲.jpg" && home.lastPhoto() == "丙.jpg" && home.lastPhoto(4) == nil && home.lastPhoto(0) == nil && home.lastPhoto(.min) == nil)
        #expect(Home.nth(["which": 2]) == 2 && Home.nth(["which": "3"]) == 3 && Home.nth([:]) == nil)
    }

    /// 断在半截再试一次：没成的话，已经看得见的半截还在；成了就只剩新的
    @MainActor @Test func 再试一次不丢半截() async throws {
        let home = Home(shelf: Shelf(.temporaryDirectory.appending(path: UUID().uuidString)))
        home.seat([talker("http://127.0.0.1:9/v1")], using: "kimi")
        let ask = Bubble(mine: true, text: "说说看"), half = Bubble(mine: false, text: "写了一半")
        (half.who, half.trouble) = ("kimi", .offline)
        home.bubbles = [ask, half]
        home.again()
        #expect(home.writing)
        try await wait("连不上，这回没成", 100) { !home.writing }
        #expect(home.bubbles.count == 2 && home.bubbles.last?.text == "写了一半" && home.bubbles.last?.trouble != nil)
        home.seat([talker()], using: "kimi")
        home.again()
        #expect(home.writing)
        try await wait("这回写成了") { !home.writing }
        #expect(home.bubbles.count == 2 && home.bubbles.last?.text.contains("写完了") == true && home.bubbles.last?.trouble == nil && (home.bubbles.last?.versions.count ?? 0) < 2)
        home.drop(home.id)
    }

    @Test func 长回复里搜到的在几分之几() {
        let long = String(repeating: "一二三四五六七八九十", count: 30) + "在最后"
        #expect((Finder.spot(long, "在最后") ?? 0) > 0.95 && Finder.spot("短短一句", "一句") == nil)
    }

    @Test func 没给本地网络认得出来() {
        let deep = NSError(domain: "kCFErrorDomainCFNetwork", code: -1009, userInfo: ["_NSURLErrorNWPathKey": "unsatisfied (Local network prohibited), interface: en0[802.11]"])
        let shut = URLError(.notConnectedToInternet, userInfo: [NSUnderlyingErrorKey: deep])
        #expect(Lan.shut(shut) && Trouble(shut) == .other(Lan.words))
        #expect(!Lan.shut(URLError(.notConnectedToInternet)) && Trouble(URLError(.notConnectedToInternet)) == .offline)      // 真没网的照旧
    }

    @MainActor @Test func 删掉的话记着是哪几句() async {
        let home = Home(shelf: Shelf(.temporaryDirectory.appending(path: UUID().uuidString)))
        let a = Bubble(mine: true, text: "第一句"), b = Bubble(mine: false, text: "回第一句"), c = Bubble(mine: true, text: "第二句")
        home.bubbles = [a, b, c]
        home.remove([a])
        #expect(home.erased == [a.id, b.id])
        home.undoRemove()
        #expect(home.erased.isEmpty && home.bubbles.map(\.id) == [a.id, b.id, c.id])
    }

    @Test func 新本事都接上了() {
        let names = Set(Tool.all.map(\.name)), new = ["alarm", "contact", "maps", "open_app", "photos", "device"]
        #expect(names.isSuperset(of: new))
        for n in new { #expect(!Act.doing(n).isEmpty) }
        #expect(Home.hints("明早七点叫我起床") == ["alarm"] && Home.hints("附近有没有药店").contains("maps") && Home.hints("中午花了三十八").contains("change_data"))
        var a = Act(id: "1", name: "contact", input: "{}", result: "给「妈妈」：对方没发，关掉了")
        #expect(Home.sent(a))
        a.result = "- 妈妈\n  电话：1"
        #expect(!Home.sent(a))
    }
}

/// 听到过什么：通知来一次记一次
@MainActor private final class Heard { var all = "" }
