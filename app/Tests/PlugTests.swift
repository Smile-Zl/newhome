import Foundation
import JavaScriptCore
import Testing
@testable import Newhome

/// 小程序里替掉的 localStorage 和 app 这边管数据的 Stash
@MainActor struct PlugTests {
    /// 一个假的「网页」：拿 JavaScriptCore 跑那层壳，记下报给 app 的改动
    private func page(_ data: [String: String], keep: Bool = true) -> (JSContext, () -> [[String: String]]) {
        let c = JSContext()!
        c.exceptionHandler = { _, e in Issue.record("小程序里报错：\(e?.toString() ?? "")") }
        c.evaluateScript("""
        var window = this, posted = [], events = [], tasks = [];
        function queueMicrotask(f) { tasks.push(f) }
        function drain() { tasks.splice(0).forEach(function (f) { f() }) }
        var webkit = { messageHandlers: { store: { postMessage: function (q) { posted.push(JSON.stringify(q)) } } } };
        function DOMException(m, n) { this.message = m; this.name = n }
        function StorageEvent(t, o) { this.type = t; this.key = o.key; this.newValue = o.newValue }
        function dispatchEvent(e) { events.push(e.key + '=' + e.newValue) }
        var location = { href: 'plug://r1/1' };
        Object.defineProperty(window, 'localStorage', { configurable: true, get: function () { return 'browser' } });
        """)
        c.evaluateScript(Plug.shim(data, keep: keep))
        return (c, {
            c.evaluateScript("drain()")
            return c.objectForKeyedSubscript("posted").toArray().compactMap { ($0 as? String).flatMap { try? JSONDecoder().decode([[String: String]].self, from: Data($0.utf8)) } }.flatMap { $0 }
        })
    }

    private func js(_ c: JSContext, _ s: String) -> JSValue { c.evaluateScript(s) }

    @Test func 用法跟浏览器的一样() {
        let (c, sent) = page(["账": "[1,2]", "__proto__": "怪名字也留着"])
        #expect(js(c, "localStorage.getItem('账')").toString() == "[1,2]")
        #expect(js(c, "localStorage['账']").toString() == "[1,2]")
        #expect(js(c, "localStorage.getItem('__proto__')").toString() == "怪名字也留着")
        #expect(js(c, "localStorage.没有 === undefined && localStorage.getItem('没有') === null").toBool())
        c.evaluateScript("localStorage.setItem('生日', '3-8'); localStorage.次数 = 5; localStorage.setItem('生日', '3-8')")
        #expect(js(c, "localStorage.length").toInt32() == 4)
        #expect(js(c, "localStorage.getItem('次数')").toString() == "5")
        #expect(js(c, "'生日' in localStorage").toBool())
        #expect(js(c, "Object.keys(localStorage).sort().join(',')").toString() == "__proto__,次数,生日,账")
        #expect(js(c, "JSON.parse(JSON.stringify(localStorage)).生日").toString() == "3-8")
        #expect(js(c, "Object.entries(localStorage).length").toInt32() == 4)
        c.evaluateScript("localStorage.removeItem('账'); delete localStorage.次数; localStorage.clear()")
        #expect(js(c, "localStorage.key(0)").isNull)
        // 只报改了哪一项，一样的值不报
        #expect(sent().map { $0["op"]! + ($0["k"] ?? "") } == ["set生日", "set次数", "remove账", "remove次数", "clear"])
    }

    @Test func 别的页面改了跟着变() {
        let (c, _) = page(["账": "1"])
        c.evaluateScript(#"__stash('[{"op":"set","k":"账","v":"2"},{"op":"remove","k":"没有"},{"op":"set","k":"新","v":"x"}]')"#)
        #expect(js(c, "localStorage.getItem('账') + localStorage.getItem('新')").toString() == "2x")
        #expect(js(c, "events.join(';')").toString() == "账=2;新=x")
    }

    @Test func 试跑看得见存不下() {
        let (c, sent) = page(["账": "1"], keep: false)
        c.evaluateScript("localStorage.setItem('账', '2')")
        #expect(js(c, "localStorage.getItem('账')").toString() == "2")
        #expect(sent().isEmpty)
    }

    @Test func 太大存不下会报错() {
        let (c, _) = page([:])
        c.exceptionHandler = { _, _ in }
        #expect(js(c, "try { localStorage.setItem('大', 'x'.repeat(6e6)); 'ok' } catch (e) { e.name }").toString() == "QuotaExceededError")
        #expect(js(c, "localStorage.getItem('大')").isNull)
    }

    @Test func 放进网页断不了() {
        #expect(!Plug.literal("</script><script>坏").contains("</script"))
        let (c, _) = page(["坏": "</script>\u{2028}"])
        #expect(js(c, "localStorage.getItem('坏')").toString() == "</script>\u{2028}")
    }

    private func stash() -> Stash {
        let d = UserDefaults(suiteName: UUID().uuidString)!
        d.set(Date.now.addingTimeInterval(3600), forKey: "stashSince")      // 一小时后才开始：现在做的都算「早先的」
        return Stash(Box(home: URL.temporaryDirectory.appending(path: UUID().uuidString)), defaults: d)
    }

    @Test func app这边按先后改再落盘() {
        let s = stash()
        s.apply(7, [["op": "set", "k": "a", "v": "1"], ["op": "set", "k": "b", "v": "2"]], from: nil)
        s.apply(7, [["op": "remove", "k": "a"], ["op": "set", "k": "c"], ["op": "怪"]], from: nil)      // 缺值的、不认得的跳过
        #expect(s.state(7) == ["b": "2"])
        s.flush()
        #expect(Stash(s.box).state(7) == ["b": "2"])      // 重开读得回来
        s.apply(7, [["op": "set", "k": "big", "v": String(repeating: "x", count: Stash.limit)]], from: nil)
        #expect(s.state(7)["big"] == nil)                  // 超了不收
        s.drop(7)
        s.apply(7, [["op": "set", "k": "z", "v": "1"]], from: nil)
        Box.disk.sync {}
        #expect(!FileManager.default.fileExists(atPath: s.box.data(7).path(percentEncoded: false)))
    }

    @Test func AI改要么全改要么不改() {
        let s = stash()
        s.apply(8, [["op": "set", "k": "旧", "v": "1"]], from: nil)
        let r = s.change(8, set: ["新": String(repeating: "x", count: Stash.limit)], remove: ["旧"], clear: false)
        #expect(r.contains("一项都没改") && s.state(8) == ["旧": "1"])      // 写不下：连删的那项也不删
        #expect(s.change(8, set: ["新": "2"], remove: ["旧"], clear: false).hasPrefix("改好了"))
        #expect(s.state(8) == ["新": "2"])
        #expect(Stash(s.box).state(8) == ["新": "2"])      // 真落了盘
    }

    @Test func 小组件上那一条到点自己换() throws {
        let now = Date.now, ms = now.timeIntervalSince1970 * 1000
        let l = Plug.later([["at": ms + 7_200_000, "value": "后天的", "title": "生日"], ["at": ms + 3_600_000, "value": "明天的", "title": ""], ["value": "没写时间"], ["at": Double.nan, "value": "坏"]])
        #expect(l.map(\.value) == ["明天的", "后天的"])      // 先后排好，写坏的不要
        let n = Glance.Note(title: "考试", value: "今天的", at: now, later: l)
        #expect([now, now + 3_700, now + 9_000].map { n.shown($0).title + n.shown($0).value } == ["考试今天的", "考试明天的", "生日后天的"])
        let old = try JSONDecoder().decode(Glance.Note.self, from: Data(#"{"title":"本月支出","value":"¥1","at":0}"#.utf8))      // 以前存的没有以后几条
        #expect(old.shown().title == "本月支出" && old.shown().value == "¥1")
    }

    @Test func 页面自己改过才算改过() {
        let s = stash()
        _ = s.change(5, set: ["a": "1"], remove: [], clear: false)
        #expect(s.edits[5, default: 0] == 0)      // AI 改的另外重拍
        s.apply(5, [["op": "set", "k": "a", "v": "1"]], from: nil)
        #expect(s.edits[5, default: 0] == 0)      // 写了一样的：没变
        s.apply(5, [["op": "set", "k": "a", "v": "2"]], from: nil)
        #expect(s.edits[5, default: 0] == 1)
    }

    @Test func 撤销只写这一个() {
        let s = stash()
        s.apply(9, [["op": "set", "k": "a", "v": "改过"]], from: nil)
        s.apply(10, [["op": "set", "k": "别的", "v": "1"]], from: nil)
        #expect(s.restore(9, ["a": "原来"]))
        #expect(s.state(9) == ["a": "原来"] && Stash(s.box).state(9) == ["a": "原来"])
        #expect(s.state(10) == ["别的": "1"] && Stash(s.box).state(10).isEmpty)      // 别的小程序没跟着落盘
    }

    @Test func 问的是哪个AI认得出来() {
        let w = Home.asked("对方还没同意……再读一次〔carried:ab-12:claude|https://x.com:8443/v1〕")
        #expect(w?.kind == "carried" && w?.id == "ab-12" && w?.ai == "claude|https://x.com:8443/v1")
        #expect(Home.asked("没有记号") == nil)
    }

    @Test func 读不懂的挪开不盖掉() throws {
        let s = stash()
        try FileManager.default.createDirectory(at: s.box.data(3).deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("坏了".utf8).write(to: s.box.data(3))
        #expect(s.peek(3) == [:])
        #expect(FileManager.default.fileExists(atPath: s.box.data(3).path(percentEncoded: false)))      // 试跑只看不动
        #expect(s.state(3) == [:])
        let left = try FileManager.default.contentsOfDirectory(atPath: s.box.data(3).deletingLastPathComponent().path(percentEncoded: false))
        #expect(left.contains { $0.hasPrefix("3.json.bad") })
    }

    @Test func 早先的小程序先搬一次() async {
        let s = stash()
        var reads = 0
        s.readOld = { _ in reads += 1; return ["账": "旧的", "主题": "暗"] }
        s.apply(5, [["op": "set", "k": "主题", "v": "亮"]], from: nil)      // 搬之前已经改过的不盖
        #expect(await s.prepare(5, first: .now))
        #expect(s.state(5) == ["账": "旧的", "主题": "亮"])
        #expect(await s.prepare(5, first: .now))
        #expect(reads == 1)      // 搬成了就不再搬

        s.readOld = { _ in nil }      // 读不出来：不算搬完，下回再搬
        #expect(!(await s.prepare(6, first: .now)))
        s.readOld = { _ in ["生日": "3-8"] }
        await s.prepare(6, first: .now)
        #expect(s.state(6) == ["生日": "3-8"])

        s.readOld = { _ in Issue.record("新做的不该去浏览器里搬"); return nil }
        await s.prepare(11, first: .now.addingTimeInterval(7200))
    }
}
