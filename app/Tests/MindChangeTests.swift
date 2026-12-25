import Foundation
import ImageIO
import Testing
import UIKit
@testable import Newhome

/// 发出去又改主意、发图：删掉的不多删，撤销都回得来，长截图看得清
@MainActor struct MindChangeTests {
    private func home() -> Home { Home(shelf: Shelf(.temporaryDirectory.appending(path: UUID().uuidString))) }
    private func mind(_ id: String, _ name: String) -> Mind { Mind(id: id, name: name, base: "http://127.0.0.1:9/v1", style: .openai, models: ["m"], model: "m") }
    private func made(_ w: Int, _ h: Int) -> Data {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: f).jpegData(withCompressionQuality: 0.8) { c in
            UIColor.systemTeal.setFill()
            c.fill(CGRect(x: 0, y: 0, width: w, height: h / 2))
        }
    }
    private func size(_ d: Data) -> [Int] {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil), let z = Home.pixels(s) else { return [] }
        return [z.w, z.h]
    }

    @Test func 长截图不压成一条() throws {
        let raw = made(1200, 9000), kept = try #require(Home.slim(raw)), flat = try #require(Home.slim(raw, side: 1600))
        #expect(size(kept) == [1080, 8100] && Home.slim(kept) == kept)      // 存第二回不再压
        #expect(size(flat).last == 1600)
        let cut = Home.cutUp(kept)
        #expect(cut.count == 5 && cut.allSatisfy { size($0).first == 1080 && (size($0).last ?? 0) <= 1668 })
        // 一屏的截图、横着的全景照旧
        let one = try #require(Home.slim(made(1179, 2556))), wide = try #require(Home.slim(made(4000, 1000)))
        #expect(size(one).last == 1600 && Home.cutUp(one).count == 1 && size(wide).first == 1600)
        #expect(Home.pieces(400, 9000) == 8 && Home.pieces(160, 1600) == 1 && Home.pieces(0, 9000) == 1)
        let h = home(), n = try #require(h.keepPicture(kept)), m = try #require(h.keepPicture(one))
        defer { h.dropPicture(n); h.dropPicture(m) }
        #expect(h.pieces(n) == 5 && h.strips([n]).count == 5 && h.strips([m]).count == 1)
        #expect(h.shares([n, m]) == [5, 1] && h.shares(Array(repeating: n, count: 9)) == Array(repeating: 2, count: 9))      // 一条里好几张长的：分着来
        #expect(h.shares([n] + Array(repeating: m, count: 8)) == [5] + Array(repeating: 1, count: 8))
        #expect(h.strips(Array(repeating: n, count: 9)).count == 18 && h.strips(Array(repeating: n, count: 9)).allSatisfy { (size($0).last ?? 0) <= 1700 })
    }

    @Test func 嫌一张图不等于看不了图() {
        #expect(Client.oddPicture("Invalid image_url: image too large, maximum is 5MB") && Client.oddPicture("image_url: failed to decode base64"))
        #expect(Client.oddPicture("image input exceeds maximum dimensions"))
        #expect(!Client.oddPicture("This model does not support image input") && !Client.oddPicture("unknown variant `image_url`, expected `text`"))
        #expect(!Client.oddPicture("No endpoints found that support image input"))
    }

    @Test func 只选文字不带走旁边画的图() {
        let h = home(), ask = Bubble(mine: true, text: "画只猫"), drew = Bubble(mine: false), said = Bubble(mine: false, text: "画好了")
        drew.acts = [Act(id: "1", name: "draw", input: "{}", result: "画好了，已经摆在聊天里", shot: "甲.jpg")]
        h.bubbles = [ask, drew, said]
        #expect(h.pickable(drew) && h.pickGroup(said) == [said.id])
        drew.acts = [Act(id: "1", name: "recall", input: "{}", result: "没有")]      // 只动了手的照旧跟着走
        #expect(!h.pickable(drew) && h.pickGroup(said) == [drew.id, said.id])
    }

    @Test func 撤销以后提要也回来() {
        let h = home(), all = (0..<8).map { Bubble(mine: $0 % 2 == 0, text: "第\($0)句") }
        h.bubbles = all
        h.recap = Recap(text: "前面聊了点事", upTo: all[5].id, masks: "")
        h.remove([all[0]])
        #expect(h.recap == nil && h.bubbles.count == 6)
        h.undoRemove()
        #expect(h.recap?.text == "前面聊了点事" && h.bubbles.count == 8)
        h.remove([all[0]])
        h.edit(all[2], to: "改过的", again: false)      // 这几秒里又改了里面一句：提要对不上了，不放回来
        h.undoRemove()
        #expect(h.recap == nil && h.bubbles.count == 8)
        h.recap = Recap(text: "前面聊了点事", upTo: all[5].id, masks: "")
        h.remove([all[0]])
        h.edit(all[6], to: "后面那句改了", again: false)      // 改的是提要没盖到的：照样放回来
        h.undoRemove()
        #expect(h.recap != nil)
    }

    @Test func 重新说以后删掉的不进记忆() {
        let h = home(), all = (0..<4).map { Bubble(mine: $0 % 2 == 0, text: "第\($0)句") }
        h.bubbles = all
        h.edit(all[0], to: "换个说法", again: true)
        h.stop()
        #expect(all.dropFirst().allSatisfy { h.erased.contains($0.id) })
    }

    @Test func 引用别家的话写它的名字() {
        let h = home(), a = Bubble(mine: false, text: "我觉得行"), b = Bubble(mine: false, text: "我也觉得")
        h.seat([mind("a", "甲"), mind("b", "乙：二号")], using: "a")
        (a.who, b.who) = ("a", "b")
        h.bubbles = [a, b]
        #expect(h.cited(a.id, mine: false) == "你说的：" && h.cited(b.id, mine: false) == "「乙 二号」说的：")
        #expect(h.cited(UUID(), mine: false) == "前面说过的：" && h.cited(a.id, mine: true) == "我自己说的：")
    }

    @Test func 以前摆的样子照那时候的图() {
        let h = home(), old = Bubble(mine: true, text: "用这张"), show = Bubble(mine: false, text: "选一个"), new = Bubble(mine: true, text: "看这个")
        (old.pictures, new.pictures) = (["甲.jpg"], ["乙.jpg"])
        h.bubbles = [old, show, new]
        var l = Look()
        l.photo = "last"
        #expect(h.fixed(l, copy: false, at: show).photo == "甲.jpg" && h.fixed(l, copy: false).photo == "乙.jpg")
    }
}
