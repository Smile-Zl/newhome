import Foundation
import Testing
@testable import Newhome

/// 打字和通知：写着的不丢，点了通知不把正在做的事打断
@MainActor struct TypeTests {
    private func home() -> Home { Home(shelf: Shelf(.temporaryDirectory.appending(path: UUID().uuidString))) }

    @Test func 写满了只截刚放进去的() {
        #expect(Home.fit("0123456789", "01234AB56789", 12) == "01234AB56789")
        #expect(Home.fit("0123456789", "01234ABCD56789", 12) == "01234AB56789")      // 从中间贴：结尾原来的字还在
        #expect(Home.fit("0123456789", "01234A56789", 10) == "0123456789")
        #expect(Home.fit("0123456789", "0123456789ABC", 12) == "0123456789AB")
        #expect(Home.fit("0123456789", "01ABCDEFGH89", 10) == "01ABCDEF89")      // 选中一段换掉
        #expect(Home.fit("", "0123456789", 4) == "0123" && Home.fit("aaaa", "aaaaaaaa", 6) == "aaaaaa")
        #expect(Home.fit("0123456789", "0123456789A", 6) == "012345")      // 本来就超了的（以前存的）
    }

    @Test func 忙着的时候点了通知先不走() {
        let h = home()
        var went = 0
        h.whenFree { went += 1 }
        #expect(went == 1)
        h.unsaved = 1
        h.whenFree { went += 10 }
        #expect(went == 1 && h.jump != nil)
        h.unsaved = 0
        h.jump?()
        #expect(went == 11)
        h.calling = true
        h.whenFree { went += 100 }
        #expect(went == 11)
        h.calling = false
        h.afterCall?()
        #expect(went == 111)
    }

    @Test func 改着消息时小组件带不走() throws {
        let h = home(), was = h.id
        h.unsaved = 1
        h.open(try #require(URL(string: "newhome://chat")))
        #expect(h.goChat == 0 && h.id == was && h.jump != nil)
        h.unsaved = 0
        h.jump?()
        #expect(h.goChat == 1)
    }

    @Test func 不显示的动作不露到通知上() {
        let h = home()
        #expect(h.oneLine("（低头笑了）\n早呀").contains("低头"))
        h.restyle { $0.act = "hide" }
        #expect(h.oneLine("（低头笑了）\n早呀") == "早呀")
        #expect(!h.oneLine("（低头笑了）").contains("低头") && !h.oneLine("（低头笑了）").isEmpty)
    }
}
