import Foundation
import Testing
import UIKit
import WebKit
@testable import Newhome

/// 网页自己弹的「确定吗」、复制、存文件
@MainActor struct PopupTests {
    /// 名字对不上系统不会报错，只是永远不来叫：拿系统认的名字查一遍
    @Test func 三种弹窗都接着() {
        let plug = Plug(Thing(id: 1, root: 1, name: "记账", scene: false, date: .now), Paint(Look(), dark: false), Stash(Box(home: URL.temporaryDirectory.appending(path: UUID().uuidString))))
        for n in ["runJavaScriptAlertPanelWithMessage:initiatedByFrame:completionHandler:", "runJavaScriptConfirmPanelWithMessage:initiatedByFrame:completionHandler:", "runJavaScriptTextInputPanelWithPrompt:defaultText:initiatedByFrame:completionHandler:"] {
            #expect(plug.responds(to: NSSelectorFromString("webView:" + n)))
            #expect(WebDesk.shared.responds(to: NSSelectorFromString("webView:" + n)))
        }
    }

    @Test func 页面关了就当没同意() async {
        let p = Popup()
        let wait = Task { await p.ask(.sure, "记账", "清空所有记录？") }
        try? await Task.sleep(for: .milliseconds(600))
        p.drop()
        #expect(await wait.value == nil)
    }

    @Test func 存出来的文件名和表格() {
        #expect(Plug.file("a/b:账单.csv", "记账") == "ab账单.csv")
        #expect(Plug.file("", "记账") == "记账")
        #expect(Plug.file("..", "/") == "export")
        #expect(Plug.bytes(Data("日期,钱".utf8), "csv") == Data("\u{FEFF}日期,钱".utf8))
        #expect(Plug.bytes(Data("\u{FEFF}日期".utf8), "csv") == Data("\u{FEFF}日期".utf8))
        #expect(Plug.bytes(Data("{}".utf8), "json") == Data("{}".utf8))
        #expect(Plug.bytes(Data([0xFF, 0xD8]), "csv") == Data([0xFF, 0xD8]))
    }

    private final class Ear: NSObject, WKScriptMessageHandler {
        var got: [[String: Any]] = []
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { if let d = m.body as? [String: Any] { got.append(d) } }
    }

    /// 真开一个网页：没挂在页面上的下载链接点一下、连着就把地址作废，文件也要到手
    @Test func 网页里存文件和复制() async {
        let ear = Ear(), c = WKWebViewConfiguration()
        c.userContentController.add(ear, name: "home")
        c.userContentController.addUserScript(WKUserScript(source: Plug.reach, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 100, height: 100), configuration: c)
        w.loadHTMLString("""
        <a id=x download="图.txt" href="data:text/plain,%E4%BD%A0">存</a><script>
        const n=document.createElement('a');n.download='别.txt';n.href='data:,x';n.addEventListener('click',e=>e.preventDefault());n.click();
        const a=document.createElement('a');a.download='账.json';a.href=URL.createObjectURL(new Blob(['[1]']));a.click();URL.revokeObjectURL(a.href);
        document.getElementById('x').click();
        document.body.requestFullscreen();window.print();navigator.clipboard.writeText('复制我');
        webkit.messageHandlers.home.postMessage({ id: crypto.randomUUID(), full: document.fullscreenElement === document.body });
        </script>
        """, baseURL: nil)
        for _ in 0..<300 where ear.got.count < 6 { try? await Task.sleep(for: .milliseconds(100)) }
        let files = Dictionary(ear.got.compactMap { d in (d["name"] as? String).map { ($0, d["data"] as? String ?? "") } }) { a, _ in a }
        #expect(files == ["账.json": Data("[1]".utf8).base64EncodedString(), "图.txt": Data("你".utf8).base64EncodedString()])
        #expect(ear.got.contains { ($0["id"] as? String).flatMap(UUID.init(uuidString:)) != nil })
        #expect(ear.got.contains { $0["full"] as? Bool == true && $0["id"] != nil } && ear.got.contains { $0["op"] as? String == "print" })
        c.userContentController.removeAllScriptMessageHandlers()
    }
}
