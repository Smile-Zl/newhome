import Foundation
import JavaScriptCore
import Testing
@testable import Newhome

/// 小程序里替掉的 localStorage：拿 JavaScriptCore 当一个小浏览器跑
struct PlugTests {
    /// 一个假的「网页」：有旧的浏览器存储，有 app 收消息的口子
    private func page(_ data: [String: String], keep: Bool = true, move: Bool = false, old: [String: String] = [:]) -> (JSContext, () -> [String]) {
        let c = JSContext()!
        c.exceptionHandler = { _, e in Issue.record("小程序里报错：\(e?.toString() ?? "")") }
        let oldJSON = String(decoding: try! JSONEncoder().encode(old), as: UTF8.self)
        c.evaluateScript("""
        var window = this, posted = [];
        var webkit = { messageHandlers: { store: { postMessage: function (s) { posted.push(s) } } } };
        function DOMException(m, n) { this.message = m; this.name = n }
        var oldData = \(oldJSON);
        Object.defineProperty(window, 'localStorage', { configurable: true, get: function () { return {
          get length() { return Object.keys(oldData).length },
          key: function (i) { return Object.keys(oldData)[i] },
          getItem: function (k) { return k in oldData ? oldData[k] : null } } } });
        """)
        c.evaluateScript(Plug.store(data, keep: keep, move: move))
        return (c, { c.objectForKeyedSubscript("posted").toArray().compactMap { $0 as? String } })
    }

    private func last(_ posted: [String]) -> [String: String]? {
        posted.last.flatMap { try? JSONDecoder().decode([String: String].self, from: Data($0.utf8)) }
    }

    @Test func 用法跟浏览器的一样() {
        let (c, posted) = page(["账": "[1,2]"])
        #expect(c.evaluateScript("localStorage.getItem('账')").toString() == "[1,2]")
        #expect(c.evaluateScript("localStorage['账']").toString() == "[1,2]")
        c.evaluateScript("localStorage.setItem('生日', '3-8'); localStorage.次数 = 5")
        #expect(c.evaluateScript("localStorage.length").toInt32() == 3)
        #expect(c.evaluateScript("localStorage.getItem('次数')").toString() == "5")
        #expect(c.evaluateScript("localStorage.getItem('没有')").isNull)
        #expect(c.evaluateScript("'生日' in localStorage").toBool())
        #expect(c.evaluateScript("Object.keys(localStorage).sort().join(',')").toString() == "次数,生日,账")
        #expect(c.evaluateScript("JSON.parse(JSON.stringify(localStorage)).生日").toString() == "3-8")
        c.evaluateScript("localStorage.removeItem('账'); delete localStorage.次数")
        #expect(last(posted()) == ["生日": "3-8"])
        c.evaluateScript("localStorage.clear()")
        #expect(last(posted()) == [:])
        #expect(c.evaluateScript("localStorage.key(0)").isNull)
    }

    @Test func 头一回打开把旧的搬过来() {
        let (c, posted) = page([:], move: true, old: ["账": "旧的", "主题": "暗"])
        #expect(last(posted()) == ["账": "旧的", "主题": "暗"])
        #expect(c.evaluateScript("localStorage.getItem('主题')").toString() == "暗")
    }

    @Test func 试跑看得见存不下() {
        let (c, posted) = page(["账": "1"], keep: false)
        c.evaluateScript("localStorage.setItem('账', '2')")
        #expect(c.evaluateScript("localStorage.getItem('账')").toString() == "2")
        #expect(posted().isEmpty)
    }

    @Test func 太大存不下会报错() {
        let (c, _) = page([:])
        c.exceptionHandler = { _, _ in }
        let r = c.evaluateScript("try { localStorage.setItem('大', 'x'.repeat(6e6)); 'ok' } catch (e) { e.name }")
        #expect(r?.toString() == "QuotaExceededError")
        #expect(c.evaluateScript("localStorage.getItem('大')").isNull)
    }

    @Test func 文件读写() {
        let box = Box(home: URL.temporaryDirectory.appending(path: UUID().uuidString))
        #expect(box.load(7) == nil)
        box.save(7, Data(#"{"账":"1"}"#.utf8))
        Box.disk.sync {}
        #expect(box.load(7) == ["账": "1"])
        try? Data("坏了".utf8).write(to: box.data(7))
        #expect(box.load(7) == nil)      // 读不懂的挪开，不当成空的盖掉
        #expect(FileManager.default.fileExists(atPath: box.data(7).appendingPathExtension("bad").path(percentEncoded: false)))
    }
}
