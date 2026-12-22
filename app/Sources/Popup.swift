import UIKit
import WebKit

/// 网页自己弹的「好」「确定吗」「填一句」（alert、confirm、prompt），用系统的弹窗问。
/// 不接的话，网页里「清空」「删除」这些要确认的按钮，点了等于没点
final class Popup {
    enum Kind { case tell, sure, type }

    private var box: UIAlertController?
    private var answer: ((String?) -> Void)?
    private var quick = 0      // 一个接一个弹了几个
    private var last = Date.distantPast
    private var gone = false      // 页面关了：之后的都不弹

    /// 点了确定回填的字（没有框的回空字），没点、问不出来回 nil
    func ask(_ kind: Kind, _ title: String, _ words: String, preset: String = "") async -> String? {
        quick = Date.now.timeIntervalSince(last) < 1 ? quick + 1 : 0
        defer { last = .now }
        guard quick < 6, box == nil, !gone, let top = await top(), box == nil, !gone else { return nil }      // 弹个没完的（写成了死循环）：不弹了，不然人关都关不掉
        return await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            answer = { c.resume(returning: $0) }
            let a = UIAlertController(title: title, message: String(words.prefix(1000)), preferredStyle: .alert)
            if kind == .type { a.addTextField { $0.text = preset } }
            if kind != .tell { a.addAction(UIAlertAction(title: String(localized: "取消"), style: .cancel) { [weak self] _ in self?.end(nil) }) }
            a.addAction(UIAlertAction(title: kind == .tell ? String(localized: "好") : String(localized: "确定"), style: .default) { [weak self, weak a] _ in self?.end(a?.textFields?.first?.text ?? "") })
            box = a
            top.present(a, animated: true)
            watch(a)
        }
    }

    /// 页面关了：弹着的也收掉，当没同意
    func drop() {
        let a = box
        gone = true
        end(nil)
        a?.dismiss(animated: false)
    }

    private func end(_ v: String?) {
        let f = answer
        (box, answer) = (nil, nil)
        f?(v)
    }

    /// 没弹出来、或者底下那一页被收走带着它一起没了：没人能点了，当没同意（一直不回，网页就一直卡着）
    private func watch(_ a: UIAlertController) {
        Task { [weak self] in
            var lost = 0
            while let self, box === a, lost < 2 {
                try? await Task.sleep(for: .milliseconds(400))
                lost = a.presentingViewController == nil ? lost + 1 : 0
            }
            if let self, box === a { end(nil) }
        }
    }

    /// 上面那一页还在进场、菜单还没收完：等一下。正弹着别的（AI 在问「可以吗」）：等它点完
    private func top() async -> UIViewController? {
        var n = 0
        while n < 15, !gone {
            if let t = Share.ready() { if !(t is UIAlertController) { return t } } else { n += 1 }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }
}

extension Plug: WKUIDelegate {
    var mute: Bool { trying || thing.scene || closed }      // 试跑、动态背景：没人在看，不弹

    func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        if !mute { _ = await popup.ask(.tell, thing.name, message) }
    }
    func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        if mute { return false }
        return await popup.ask(.sure, thing.name, message) != nil
    }
    func webView(_ w: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? {
        if mute { return nil }
        return await popup.ask(.type, thing.name, prompt, preset: defaultText ?? "")
    }

    /// 点了通往外面的链接：摆出网址问一声，交给系统去开（网页自己也能「点」，所以每次都问）
    func leave(_ u: URL) {
        guard !mute, ["http", "https", "mailto", "tel", "sms"].contains(u.scheme?.lowercased() ?? "") else { return }
        Task {
            guard await popup.ask(.sure, String(localized: "打开链接？"), String(u.absoluteString.prefix(300))) != nil else { return }
            await UIApplication.shared.open(u)
        }
    }

    /// 应用里点「导出」存出来的文件：升起系统的分享，存到「文件」、发给别人都行
    func save(_ d: [String: Any]) {
        guard !mute, saved.count < 20, let s = d["data"] as? String, s.utf8.count <= 60_000_000, let data = Data(base64Encoded: s) else { return }
        let u = URL.temporaryDirectory.appending(path: "export").appending(path: Plug.file(d["name"] as? String ?? "", thing.name))
        do {
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Plug.bytes(data, u.pathExtension).write(to: u, options: .atomic)
        } catch { home?.flash(String(localized: "保存失败")); return }
        saved.removeAll { $0 == u }
        saved.append(u)
        guard saved.count == 1 else { return }
        Task {      // 一下子导出好几个的：攒齐了一起给
            try? await Task.sleep(for: .milliseconds(600))
            let all = saved
            saved = []
            if !mute { Share.present(all) }
        }
    }

    /// 应用里点「打印」：系统的打印面板
    func printOut() {
        guard !mute, let view else { return }
        let p = UIPrintInteractionController.shared, info = UIPrintInfo.printInfo()
        info.jobName = thing.name
        p.printInfo = info
        p.printFormatter = view.viewPrintFormatter()
        if UIDevice.current.userInterfaceIdiom == .pad { p.present(from: CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1), in: view, animated: true) } else { p.present(animated: true) }
    }

    /// 存出来叫什么：不能当文件名的字去掉，没写就用应用的名字
    nonisolated static func file(_ name: String, _ app: String) -> String {
        func clean(_ s: String) -> String { String(s.filter { !"/\\:*?\"<>|".contains($0) && !$0.isNewline }.prefix(80)).trimmingCharacters(in: CharacterSet(charactersIn: ". ")) }
        let n = clean(name)
        return n.isEmpty ? (clean(app).isEmpty ? "export" : clean(app)) : n
    }

    /// 表格开头补上记号，电脑上的 Excel 打开中文才不乱
    nonisolated static func bytes(_ d: Data, _ ext: String) -> Data {
        let mark = Data("\u{FEFF}".utf8)
        guard ["csv", "tsv"].contains(ext.lowercased()), !d.starts(with: mark), String(data: d, encoding: .utf8) != nil else { return d }
        return mark + d
    }

    /// 编号（crypto.randomUUID）浏览器只给安全网页用，这里补上：AI 写的应用爱拿它给每一条编号，没有的话点「添加」就没反应
    nonisolated static let ids = #"if(window.crypto&&!crypto.randomUUID)try{Object.defineProperty(crypto,'randomUUID',{configurable:true,value:()=>{const b=crypto.getRandomValues(new Uint8Array(16));b[6]=b[6]&15|64;b[8]=b[8]&63|128;return[...b].map((x,i)=>([4,6,8,10].includes(i)?'-':'')+x.toString(16).padStart(2,'0')).join('')}})}catch(e){};"#

    /// 复制、存文件、打印、全屏：浏览器里能用的这几样，在这里的网页里没处去，交给手机来做
    nonisolated static let reach = "\n;" + ids + #"""
    ;(()=>{
      const post=o=>{try{webkit.messageHandlers.home.postMessage(o);return true}catch(e){return false}};
      const copy=t=>post({op:'copy',text:String(t??'')})?Promise.resolve():Promise.reject(new Error('这里用不了'));
      if(!navigator.clipboard)try{Object.defineProperty(navigator,'clipboard',{configurable:true,value:Object.freeze({writeText:copy,readText:()=>Promise.reject(new Error('这里用不了')),write:async l=>{for(const i of l||[])if(i.types&&i.types.includes('text/plain'))return copy(await (await i.getType('text/plain')).text());throw new Error('这里用不了')}})})}catch(e){}
      const held=new Map(),mk=URL.createObjectURL.bind(URL),rm=URL.revokeObjectURL.bind(URL);
      URL.createObjectURL=o=>{const u=mk(o);if(o instanceof Blob)held.set(u,o);return u};
      URL.revokeObjectURL=u=>{held.delete(String(u));rm(u)};
      const blob=h=>{if(held.has(h))return held.get(h);const m=/^data:([^,]*),/.exec(h);if(!m)return null;const s=decodeURIComponent(h.slice(m[0].length));
        return new Blob([/;base64$/i.test(m[1])?Uint8Array.from(atob(s),c=>c.charCodeAt(0)):s])};
      const grab=a=>{if(!a.hasAttribute('download')||!/^(blob|data):/i.test(a.href))return false;let b=null;try{b=blob(a.href)}catch(e){}if(!b)return false;
        const r=new FileReader();r.onload=()=>post({op:'save',name:a.download,data:String(r.result).split(',')[1]||''});r.readAsDataURL(b);return true};
      addEventListener('click',e=>{if(e.defaultPrevented)return;const a=e.target&&e.target.closest&&e.target.closest('a[download]');if(a&&grab(a))e.preventDefault()});
      const A=HTMLAnchorElement.prototype,go=HTMLElement.prototype.click,say=EventTarget.prototype.dispatchEvent;
      const out=(a,f)=>{if(a.isConnected)return f();const h=e=>{if(!e.defaultPrevented&&grab(a))e.preventDefault()};a.addEventListener('click',h);try{return f()}finally{a.removeEventListener('click',h)}};
      A.click=function(){out(this,()=>go.call(this))};
      window.print=()=>{post({op:'print'})};
      if(!document.fullscreenEnabled){let big=null;const E=Element.prototype,turn=el=>{big=el;post({op:'screen',orient:'',full:!!el});document.dispatchEvent(new Event('fullscreenchange'));return Promise.resolve()};
        for(const k of ['requestFullscreen','webkitRequestFullscreen','webkitRequestFullScreen'])E[k]=function(){return turn(this)};
        for(const k of ['exitFullscreen','webkitExitFullscreen','webkitCancelFullScreen'])document[k]=()=>turn(null);
        for(const[k,v]of[['fullscreenElement',()=>big],['webkitFullscreenElement',()=>big],['fullscreenEnabled',()=>true],['webkitFullscreenEnabled',()=>true]])try{Object.defineProperty(document,k,{configurable:true,get:v})}catch(e){}}
      A.dispatchEvent=function(e){return e&&e.type==='click'?out(this,()=>say.call(this,e)):say.call(this,e)};
    })()
    """#
}
