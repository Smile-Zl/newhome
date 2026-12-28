import Foundation
import JavaScriptCore
import Testing
import UIKit
@testable import Newhome

/// 带过来、还没地方放的数据
@MainActor struct CarriedTests {
    private func tmp() -> URL { URL.temporaryDirectory.appending(path: UUID().uuidString) }

    /// 上回剩在临时文件夹里的清掉；没发出去的录音、别人的东西不动
    @Test func 临时的下次打开清掉() throws {
        let dir = tmp(), fm = FileManager.default
        for n in ["preview", "export", "web", "share-3", "备份-abc", UUID().uuidString, "voice-drafts", "别的"] {
            try fm.createDirectory(at: dir.appending(path: n), withIntermediateDirectories: true)
        }
        Crumbs.sweep(dir)
        #expect(Set(try fm.contentsOfDirectory(atPath: dir.path(percentEncoded: false)).filter { !$0.hasPrefix("旧-") }) == ["voice-drafts", "别的"])
    }

    /// AI 改应用数据留的底：一个应用只留最近二十次，别的应用的不碰
    @Test func 改数据留的底有个数() throws {
        let dir = tmp(), fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for i in 10..<35 {
            for end in [".json", ".after.json"] { try Data("{}".utf8).write(to: dir.appending(path: "data-1-2026-12-\(i)T000000Z-ab12\(end)")) }
        }
        try Data("{}".utf8).write(to: dir.appending(path: "data-12-2026-01-01T000000Z-ab12.json"))
        Stash.thin(dir, 1)
        let left = try fm.contentsOfDirectory(atPath: dir.path(percentEncoded: false))
        #expect(left.filter { $0.hasPrefix("data-1-") }.count == 40)
        #expect(!left.contains { $0.hasPrefix("data-1-2026-12-14T") } && left.contains { $0.hasPrefix("data-1-2026-12-15T") })
        #expect(left.contains { $0.hasPrefix("data-12-") })
    }

    /// 两头同时收文件：一份不少，名字各是各的
    @Test func 同时收不丢不重名() async throws {
        let src = tmp(), hold = Hold(home: tmp().appending(path: "carried"))
        for i in 0..<8 {
            let dir = src.appending(path: "\(i)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data("第 \(i) 份".utf8).write(to: dir.appending(path: "账单.txt"))
        }
        await withTaskGroup(of: Void.self) { g in
            for i in 0..<8 { g.addTask { _ = try? hold.take(src.appending(path: "\(i)/账单.txt"), from: "测试") } }
        }
        #expect(hold.all().count == 8 && Set(hold.all().map(\.name)).count == 8 && hold.find("账单.txt") != nil && hold.find("账单 8.txt") != nil)
        let one = try #require(hold.find("账单 2.txt"))
        let shown = try #require(hold.named(one))
        try hold.drop(one)
        #expect(hold.named(one) == nil && hold.all().count == 7 && !FileManager.default.fileExists(atPath: shown.path))      // 预览抄的那份也没了
        try Data("后来的".utf8).write(to: src.appending(path: "0/账单.txt"))
        #expect(try hold.take(src.appending(path: "0/账单.txt"), from: "测试").name == "账单 9.txt")      // 删掉的名字不给别的用
    }

    @Test func 收不下的说得出来() async throws {
        let src = tmp(), home = Home(shelf: Shelf(tmp()))
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        let files = (0..<52).map { src.appending(path: "便签\($0).txt") }
        for (i, u) in files.enumerated() { try Data("第 \(i) 张".utf8).write(to: u) }
        let got = await home.carryFiles(files)
        #expect(got.took.count == 50 && got.missed.count == 1 && got.missed.first?.contains("2") == true)      // 第 51 个起没收：说一声
    }

    @Test func 本来就没几个字的页照原来的字() throws {
        let page = CGRect(x: 0, y: 0, width: 400, height: 560)
        let d = UIGraphicsPDFRenderer(bounds: page).pdfData { c in
            c.beginPage()
            ("Chapter 12 Thank you" as NSString).draw(at: CGPoint(x: 40, y: 60), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
        }
        #expect(FileText.pdf(d)?.split(whereSeparator: \.isWhitespace) == ["Chapter", "12", "Thank", "you"])      // 认图认出来的差不多长，不拿它换
    }

    @Test func 没翻译的语言看英文() {
        #expect(Bundle.main.developmentLocalization == "en")      // 法语、日语手机：垫底的是英文，不是中文
        #expect(ActBlocks.shown(Act(id: "1", name: "remind_at", input: "{}", result: "定好了：明天 09:00 提醒「取快递」"), chinese: false) == String(localized: "已完成"))
        for bad in ["这个时间已经过了", "只能定一年以内的", "due 认不出是什么时候，写成 2026-12-08 15:00", "action 只能写 list、cancel、move", "闹钟不能每月重复。每月的用 remind_at 定提醒"] {      // 没定成的不写成做好了
            #expect(ActBlocks.shown(Act(id: "2", name: "remind_at", input: "{}", result: bad), chinese: false) == String(localized: "未完成"), "\(bad)")
        }
        #expect(ActBlocks.shown(Act(id: "5", name: "weather", input: "{}", result: "地点：杭州"), chinese: false) == "地点：杭州")
        #expect(ActBlocks.shown(Act(id: "3", name: "web_search", input: "{}", result: "杭州天气"), chinese: false) == "杭州天气")      // 读回来的原文照给
        #expect(ActBlocks.shown(Act(id: "4", name: "remind_at", input: "{}", result: "定好了"), chinese: true) == "定好了")
    }

    /// 权限弹窗里的说明：英文手机上要是英文（系统按编号找，存错了键会一直显示中文）
    @Test func 权限说明有英文() throws {
        let path = try #require(Bundle.main.path(forResource: "InfoPlist", ofType: "strings", inDirectory: nil, forLocalization: "en"))
        let en = try #require(NSDictionary(contentsOfFile: path) as? [String: String])
        let asked = (Bundle.main.infoDictionary ?? [:]).keys.filter { $0.hasSuffix("UsageDescription") }
        let bare = asked.filter { k in (en[k] ?? "没有").unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) } }      // 没写的、还是中文的
        #expect(asked.count > 12 && bare.isEmpty, "\(bare)")
    }

    @Test func 原样收着同样的不收两遍() throws {
        let src = tmp(), hold = Hold(home: tmp().appending(path: "carried"))
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        let csv = "日期,开始,结束\n2026-10-03,是,\n2026-10-08,,是\n"
        try Data(csv.utf8).write(to: src.appending(path: "经期.csv"))
        try Data([0xFF, 0xFE, 0x00, 0x01]).write(to: src.appending(path: "图.bin"))
        try Data("{}".utf8).write(to: src.appending(path: "manifest.json"))

        let (took, missed) = hold.takeAll(src, abouts: ["经期.csv": "经期记录"], from: "别的app", skip: ["manifest.json"])
        #expect(missed.isEmpty && took.count == 2)
        let c = try #require(hold.find("经期记录"))
        #expect(c.name == "经期.csv" && c.text && c.lines == 3 && c.used.isEmpty)
        #expect(hold.read(c) == csv)      // 一个字不改
        #expect(hold.find("图.bin")?.text == false)
        #expect(hold.near(" 图 ")?.name == "图.bin" && hold.near("图.BIN")?.name == "图.bin" && hold.near("没这份") == nil && hold.find("图") == nil)      // 差个后缀、大小写、空格也认
        #expect(hold.near("经期记录.pdf") == nil && hold.near("经期.CSV")?.name == "经期.csv")      // 要的是另一种格式：不拿这份顶
        let far = tmp()
        try FileManager.default.createDirectory(at: far, withIntermediateDirectories: true)
        let long = far.appending(path: String(repeating: "a", count: 200) + ".csv")
        try Data(csv.utf8).write(to: long)
        let kept = try hold.take(long, from: "别的app")
        #expect(kept.name.count == 120 && kept.name.hasSuffix(".csv"))
        try hold.drop(kept)

        _ = hold.takeAll(src, from: "别的app", skip: ["manifest.json"])
        #expect(hold.all().count == 2)      // 再放一遍不重复

        // 指到别处的替身不收；怪名字只当显示用，磁盘上一律叫 data
        let outside = tmp()
        try Data("别处的".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(at: src.appending(path: "替身.txt"), withDestinationURL: outside)
        let (_, missed2) = hold.takeAll(src, from: "别的app", skip: ["manifest.json"])
        #expect(!missed2.contains { $0 != "替身.txt" } && hold.find("替身.txt") == nil)      // 替身不收（列不列进没收的都行）
        #expect(hold.file(c)?.lastPathComponent == "data")

        hold.mark(c, used: "经期")
        #expect(hold.find("经期.csv")?.used == ["经期"])
        try hold.drop(c)
        #expect(hold.find("经期.csv") == nil)
        let trash = hold.home.deletingLastPathComponent().appending(path: "trash/carried-\(c.id)/data")
        #expect(FileManager.default.fileExists(atPath: trash.path(percentEncoded: false)))      // 删了能找回来
    }

    @Test func 一段段给AI看() {
        let text = (1...10).map { "第\($0)行" }.joined(separator: "\n")
        #expect(Hold.slice(text, from: 3, count: 2) == "第 3–4 行，一共 10 行：\n第3行\n第4行")
        #expect(Hold.slice(text, from: 20, count: 2).contains("到底了"))
        #expect(Hold.slice(text, from: Int.max, count: Int.max).contains("到底了"))      // 乱填的数不崩
        #expect(Hold.slice(text, from: Int.min, count: Int.min).hasPrefix("第 1–1 行"))
        #expect(Hold.slice("甲\r\n乙\r\n丙", from: 2, count: 1) == "第 2–2 行，一共 3 行：\n乙")      // Windows 换行也认
        #expect(Hold.cut("一二三", 4) == "一")      // 按字节截，不截半个字
        // 一行很宽的表：放不下的不算进「第几行」，写着从哪一行接着读，接上去一行不漏
        let wide = (1...100).map { "\($0)," + String(repeating: "宽", count: 200) }.joined(separator: "\n")
        let first = Hold.slice(wide, from: 1, count: 100), last = first.components(separatedBy: "\n").last ?? ""
        let end = Int(last.prefix { $0 != "," }) ?? 0
        #expect(end > 10 && end < 100 && first.hasPrefix("第 1–\(end) 行，一共 100 行（一次放不下，后面的从第 \(end + 1) 行接着读）"))
        #expect(Hold.slice(wide, from: end + 1, count: 100).components(separatedBy: "\n")[1].hasPrefix("\(end + 1),"))
    }

    @Test func 小程序拿得到原文() {
        let html = Plug.wrap("<p>经期</p>", Paint(Look(), dark: false), data: [:], keep: false, carried: ("经期.csv", "经期记录", "日期\n</script>2026"))
        let script = html.components(separatedBy: "<script>")[1].components(separatedBy: "</script>")[0]
        let c = JSContext()!
        c.evaluateScript("var window = this; Object.defineProperty(window, 'localStorage', { configurable: true, get: function () { return null } }); function queueMicrotask() {}")
        c.evaluateScript(script)
        #expect(c.evaluateScript("window.carried.text").toString() == "日期\n</script>2026")
        #expect(c.evaluateScript("window.carried.about").toString() == "经期记录")
        #expect(c.evaluateScript("Object.isFrozen(window.carried)").toBool())
    }
}
