import SwiftUI
import WebKit

/// AI 做的一个东西：会动的背景，或者点开就能用的小程序。改一次留一版，改回去才有得回。
nonisolated struct Thing: Codable, Identifiable, Hashable, Sendable {
    var id: Int
    var root: Int          // 头一版的编号，它存的数据归在这儿
    var name: String
    var scene: Bool        // 是背景
    var date: Date
}

nonisolated struct Box: Sendable {
    let home: URL
    var list: URL { home.appending(path: "things.json") }
    func page(_ id: Int) -> URL { home.appending(path: "\(id).html") }
    func shot(_ id: Int) -> URL { home.appending(path: "\(id).png") }
    /// 小程序存的数据：一个小程序（连同它改过的每一版）一个文件，跟着备份走
    func data(_ root: Int) -> URL { home.appending(path: "data/\(root).json") }

    /// 读出来；没有文件（还没从浏览器里搬过来）回 nil
    func load(_ root: Int) -> [String: String]? {
        guard let d = try? Data(contentsOf: data(root)) else { return nil }
        if let o = try? JSONDecoder().decode([String: String].self, from: d) { return o }
        try? FileManager.default.moveItem(at: data(root), to: data(root).appendingPathExtension("bad"))      // 读不懂的挪开留着，不盖掉
        return nil
    }

    /// 排着队在后台写，后写的盖先写的
    nonisolated static let disk = DispatchQueue(label: "things-data")
    func save(_ root: Int, _ json: Data) {
        let to = data(root)
        Box.disk.async {
            try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? json.write(to: to, options: .atomic)
        }
    }
}

/// 插座：AI 写的网页插在这上面跑。没有网，碰不到聊天和密钥，各存各的。
final class Plug: NSObject, WKURLSchemeHandler, WKNavigationDelegate, WKScriptMessageHandler {
    private let thing: Thing
    private let paint: Paint
    private let box: Box
    private weak var view: WKWebView?
    private(set) var oops: [String] = []
    private(set) var ready = false
    private var died = 0
    private var url: URL { URL(string: "plug://r\(thing.root)/\(thing.id)")! }

    init(_ thing: Thing, _ paint: Paint, _ box: Box) {
        self.thing = thing
        self.paint = paint
        self.box = box
    }

    func make(trial: Bool = false) -> WKWebView {
        let c = WKWebViewConfiguration()
        c.setURLSchemeHandler(self, forURLScheme: "plug")
        c.userContentController.add(self, name: "oops")
        c.userContentController.addUserScript(WKUserScript(source: Plug.script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        // 存数据换成我们自己的文件：备份带得走。试跑时给一份看得见、存不下的
        let had = box.load(thing.root)
        if !trial { c.userContentController.add(self, name: "store") }
        c.userContentController.addUserScript(WKUserScript(source: Plug.store(had ?? [:], keep: !trial, move: had == nil && !trial), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        c.allowsInlineMediaPlayback = true
        if trial { c.websiteDataStore = .nonPersistent() }      // 试跑不碰已经存的东西
        let w = WKWebView(frame: .zero, configuration: c)
        w.navigationDelegate = self
        w.isOpaque = false
        w.backgroundColor = .clear
        w.scrollView.backgroundColor = .clear
        if thing.scene {
            w.scrollView.isScrollEnabled = false
            w.scrollView.contentInsetAdjustmentBehavior = .never
            w.isUserInteractionEnabled = false
        }
        if !trial { w.alpha = 0 }      // 画好了再淡进来
        view = w
        for n in [Notification.Name.NSProcessInfoPowerStateDidChange, UIAccessibility.reduceMotionStatusDidChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(changed), name: n, object: nil)
        }
        w.load(URLRequest(url: url))
        if !trial { watch() }
        return w
    }

    /// 先跑一下：报了什么错，长什么样
    static func trial(_ thing: Thing, _ paint: Paint, _ box: Box) async -> (oops: [String], shot: UIImage?) {
        let plug = Plug(thing, paint, box), w = plug.make(trial: true)
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        w.frame = window?.bounds ?? CGRect(x: 0, y: 0, width: 390, height: 844)
        window?.insertSubview(w, at: 0)      // 垫在最底下跑，看不见
        defer { w.removeFromSuperview() }
        for _ in 0..<300 where !plug.ready { try? await Task.sleep(for: .milliseconds(50)) }      // 第一次开网页的进程慢，手机忙的时候更慢，等足 15 秒
        guard plug.ready else { return (["没跑起来，像是卡死了"], nil) }
        try? await Task.sleep(for: .milliseconds(1200))
        let held = Held()
        w.takeSnapshot(with: nil) { image, _ in
            held.shot = image
            held.done = true
        }
        for _ in 0..<120 where !held.done { try? await Task.sleep(for: .milliseconds(50)) }
        var oops = plug.oops
        if held.shot == nil, oops.isEmpty { oops.append("跑着跑着卡死了") }
        if oops.isEmpty, let shot = held.shot, blank(shot) { oops.append("画面是空的，整屏一个颜色") }
        return (oops, thing.scene ? held.shot : held.shot.map { whole($0, paint) })
    }

    /// 小程序的底是透明的，封面得垫上当时的底色
    private static func whole(_ i: UIImage, _ p: Paint) -> UIImage {
        UIGraphicsImageRenderer(size: i.size).image { c in
            UIColor(p.ground[1].color).setFill()
            c.fill(CGRect(origin: .zero, size: i.size))
            i.draw(at: .zero)
        }
    }

    private final class Held { var shot: UIImage?; var done = false }

    private static func blank(_ image: UIImage) -> Bool {
        let w = 130, h = 280
        var px = [UInt32](repeating: 0, count: w * h)
        guard let cg = image.cgImage else { return false }
        px.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        let mid = px[w * h / 2 + w / 2 - w * 20]
        return (4..<h - 4).allSatisfy { y in px[(y * w + 4)..<(y * w + w - 4)].allSatisfy { $0 == mid } }      // 边上一圈不算
    }

    // MARK: 给它网页

    func webView(_ w: WKWebView, start task: any WKURLSchemeTask) {
        guard task.request.url == url, let html = try? String(contentsOf: box.page(thing.id), encoding: .utf8),
              let answer = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/html; charset=utf-8", "Content-Security-Policy": Plug.law]) else {
            return task.didFailWithError(URLError(.fileDoesNotExist))
        }
        task.didReceive(answer)
        task.didReceive(Data(Plug.wrap(html, paint).utf8))
        task.didFinish()
    }

    func webView(_ w: WKWebView, stop task: any WKURLSchemeTask) {}

    nonisolated private static let law = "default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval' blob:; style-src 'unsafe-inline'; img-src data: blob:; font-src data:; media-src data: blob:; worker-src blob:; base-uri 'none'; form-action 'none'"

    /// 断网、跟着 app 的颜色、按手机的宽度排。放在最前面，它怎么写都绕不开；全写在一行里，报错的行号才对得上。
    nonisolated static func wrap(_ html: String, _ p: Paint) -> String {
        "<!doctype html><meta charset=utf-8><meta http-equiv=Content-Security-Policy content=\"\(law)\"><meta name=viewport content=\"width=device-width,initial-scale=1,maximum-scale=1\">"
            + "<style>:root{\(tint(p))}html,body{margin:0;height:100%}body{font-family:var(--font);color:var(--ink);background:transparent;-webkit-tap-highlight-color:transparent}.still,.still *{animation-play-state:paused!important}</style>"
            + html
    }

    nonisolated static func tint(_ p: Paint) -> String {
        "--ink:\(p.ink.hex);--ground:\(p.ground[1].hex);--soft:\(p.soft.hex);--accent:\(p.accent.hex);color-scheme:\(p.dark ? "dark" : "light");--font:\(p.face),-apple-system,system-ui"
    }

    /// 出错告诉这边；省电的时候能停住
    private static let script = #"""
    (()=>{
      const oops=m=>webkit.messageHandlers.oops.postMessage(String(m).slice(0,300));
      addEventListener('error',e=>oops((e.message||'有东西没加载出来')+(e.lineno?'（第 '+e.lineno+' 行）':'')),true);
      addEventListener('unhandledrejection',e=>oops(e.reason&&e.reason.message||e.reason));
      addEventListener('securitypolicyviolation',e=>oops('这里没有网，拿不到 '+e.blockedURI));
      const say=console.error; console.error=(...a)=>{oops(a.join(' '));say(...a)};
      for(const k of ['RTCPeerConnection','webkitRTCPeerConnection'])try{Object.defineProperty(window,k,{value:undefined})}catch{}
      const raf=requestAnimationFrame.bind(window); let still=false,wait=[];
      window.requestAnimationFrame=f=>still?(wait.push(f),0):raf(f);
      window.__still=on=>{still=on;document.documentElement.classList.toggle('still',on);if(!on)wait.splice(0).forEach(f=>raf(f))};
    })()
    """#

    /// 替掉 localStorage：用法一样，存的东西每次都交给这边写进文件。
    /// move：头一回打开，把以前存在浏览器里的那份搬过来（原来那份不删）
    nonisolated static func store(_ data: [String: String], keep: Bool, move: Bool) -> String {
        let json = (try? JSONEncoder().encode(data)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        return """
        (()=>{
          const data=Object.assign(Object.create(null),\(json)),keep=\(keep),move=\(move);
          if(move)try{const old=window.localStorage;for(let i=0;i<old.length;i++){const k=old.key(i);if(!(k in data))data[k]=old.getItem(k)}}catch(e){}
          const save=()=>{if(keep)try{webkit.messageHandlers.store.postMessage(JSON.stringify(data))}catch(e){}};
          const size=()=>{let n=0;for(const k in data)n+=k.length+data[k].length;return n};
          const api={
            getItem(k){k=String(k);return k in data?data[k]:null},
            setItem(k,v){k=String(k);v=String(v);const was=data[k];data[k]=v;if(size()>5e6){if(was===undefined)delete data[k];else data[k]=was;throw new DOMException('存不下了','QuotaExceededError')}save()},
            removeItem(k){k=String(k);if(k in data){delete data[k];save()}},
            clear(){for(const k in data)delete data[k];save()},
            key(i){const ks=Object.keys(data);return i>=0&&i<ks.length?ks[i]:null},
            get length(){return Object.keys(data).length}
          };
          const store=new Proxy(api,{
            get:(t,k)=>typeof k==='symbol'||k in api?Reflect.get(t,k):api.getItem(k),
            set:(t,k,v)=>{api.setItem(k,v);return true},
            deleteProperty:(t,k)=>{api.removeItem(k);return true},
            has:(t,k)=>k in data||k in api,
            ownKeys:()=>Object.keys(data),
            getOwnPropertyDescriptor:(t,k)=>k in data?{value:data[k],enumerable:true,configurable:true,writable:true}:undefined
          });
          Object.defineProperty(window,'localStorage',{get:()=>store,configurable:false});
          if(move)save();
        })()
        """
    }

    // MARK: 它跑起来以后

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "store" {
            // 只认这个小程序自己的页面发来的，交给它自己的文件
            guard let s = message.body as? String, s.utf8.count < 12_000_000, message.frameInfo.isMainFrame,
                  message.frameInfo.request.url?.host() == url.host() else { return }
            box.save(thing.root, Data(s.utf8))
            return
        }
        if let s = message.body as? String, oops.count < 8, !oops.contains(s) { oops.append(s) }
    }

    func webView(_ w: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        let to = action.request.url?.absoluteString.split(separator: "#").first.map(String.init)
        return to == url.absoluteString ? .allow : .cancel
    }

    /// 系统给网页开的进程有时候起不来，一直空着：等不到就重开
    private func watch() {
        Task { [weak self] in
            for wait in [1.5, 3, 5, 8, 12] {      // 系统起网页进程有时要十来秒，多给几回
                try? await Task.sleep(for: .seconds(wait))
                guard let self, let view, !ready else { return }
                view.stopLoading()
                view.load(URLRequest(url: url))
            }
        }
    }

    func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) {
        ready = true
        UIView.animate(withDuration: thing.scene ? 0.6 : 0.2) { w.alpha = 1 }
        Task {
            try? await Task.sleep(for: .milliseconds(800))      // 先画出来再说停不停
            calm()
        }
    }

    func webViewWebContentProcessDidTerminate(_ w: WKWebView) {
        died += 1
        oops.append("跑着跑着崩了，可能太费内存")
        if died < 3 { w.load(URLRequest(url: url)) }
    }

    @objc nonisolated private func changed() { Task { @MainActor in calm() } }

    private func calm() {
        guard thing.scene else { return }
        view?.evaluateJavaScript("__still(\(ProcessInfo.processInfo.isLowPowerModeEnabled || UIAccessibility.isReduceMotionEnabled))")
    }
}

struct Web: UIViewRepresentable {
    let thing: Thing
    let paint: Paint
    let box: Box

    final class Last { var paint: Paint? }
    func makeCoordinator() -> Last { Last() }

    func makeUIView(context: Context) -> WKWebView {
        context.coordinator.paint = paint
        return Plug(thing, paint, box).make()
    }

    /// 换样子的时候，它的颜色也跟着换
    func updateUIView(_ w: WKWebView, context: Context) {
        guard context.coordinator.paint != paint else { return }
        context.coordinator.paint = paint
        w.evaluateJavaScript("document.documentElement.style.cssText+=';\(Plug.tint(paint))'")
    }
}

/// 试跑时留的那一张，不动
struct Still: View {
    @Environment(Home.self) private var home
    let thing: Thing

    var body: some View {
        Color.clear
            .overlay { if let i = UIImage(contentsOfFile: home.box.shot(thing.id).path(percentEncoded: false)) { Image(uiImage: i).resizable().scaledToFill() } }
            .clipped()
    }
}

/// 铺在聊天后面的
struct Backdrop: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint

    var body: some View {
        if let t = home.thing(home.look.scene) {
            Group {
                if home.off.contains(.motion) { Still(thing: t) } else { Web(thing: t, paint: paint, box: home.box).id(t.id) }
            }
            .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// 小程序的封面，点开全屏用
struct Cover: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    let thing: Thing
    var tall = CGFloat(210)

    var body: some View {
        Button { home.playing = thing } label: {
            VStack(alignment: .leading, spacing: 8) {
                LinearGradient(colors: paint.ground.map(\.color), startPoint: .top, endPoint: .bottom).frame(height: tall)
                    .overlay {
                        if let i = UIImage(contentsOfFile: home.box.shot(thing.id).path(percentEncoded: false)) { Image(uiImage: i).resizable().scaledToFill() }
                    }
                    .clipShape(.rect(cornerRadius: 22))
                    .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(Color(.separator), lineWidth: 0.5) }
                Text(thing.name).font(.subheadline).lineLimit(1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore).accessibilityLabel(thing.name).accessibilityAddTraits(.isButton)
        .contextMenu { Button("删掉", systemImage: "trash", role: .destructive) { withAnimation { home.bin(thing) } } }
    }
}

struct Play: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    let thing: Thing

    var body: some View {
        NavigationStack {
            Web(thing: thing, paint: paint, box: home.box).ignoresSafeArea(.container)
                .background { Ground() }
                .navigationTitle(thing.name).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { home.playing = nil } } }
        }
    }
}

extension Home {
    func made(_ name: String) -> Thing? { things.last { $0.name == name } }
    func thing(_ scene: String?) -> Thing? { scene.flatMap { s in things.first { "#\($0.id)" == s } } }

    /// 小程序，最近动过的在前
    var apps: [Thing] {
        var seen = Set<String>()
        return things.reversed().filter { seen.insert($0.name).inserted && !$0.scene }
    }

    /// 样子里写的是背景的名字，换成它现在这一版
    func fixed(_ l: Look) -> Look {
        var l = l
        if let s = l.scene, s != "none", let t = made(s) { l.scene = "#\(t.id)" }
        return l
    }

    func make(_ d: [String: Any]) async -> String {
        let name = (d["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "没写名字" }
        let old = made(name)
        var html = d["html"] as? String ?? ""
        if html.isEmpty {
            guard let base = drafts[name] ?? old.flatMap({ try? String(contentsOf: box.page($0.id), encoding: .utf8) }) else { return "还没有叫「\(name)」的，先把 html 写全" }
            html = base
            let edits = d["edits"] as? [[String: Any]] ?? []
            if edits.isEmpty { return "没写要改什么" }
            for e in edits {
                guard let a = e["old"] as? String, !a.isEmpty, let b = e["new"] as? String else { return "每处都要写 old 和 new，都没改" }
                let n = html.components(separatedBy: a).count - 1
                if n != 1 { return "这段在原文里有 \(n) 处，要正好一处，都没改：\(a.prefix(80))" }
                html = html.replacingOccurrences(of: a, with: b)
            }
        }
        let id = UserDefaults.standard.integer(forKey: "thing") + 1
        UserDefaults.standard.set(id, forKey: "thing")
        let t = Thing(id: id, root: old?.root ?? id, name: name, scene: (d["kind"] as? String).map { $0 == "background" } ?? old?.scene ?? false, date: .now)
        do {
            try FileManager.default.createDirectory(at: box.home, withIntermediateDirectories: true)
            try html.write(to: box.page(id), atomically: true, encoding: .utf8)
        } catch { return "手机没地方存了" }
        let (oops, shot) = await Plug.trial(t, Paint(look, dark: UITraitCollection.current.userInterfaceStyle == .dark), box)
        if !oops.isEmpty {
            drafts[name] = html
            try? FileManager.default.removeItem(at: box.page(id))
            return "跑起来有错，还没给对方：\n" + oops.joined(separator: "\n") + "\n改好再来，只改几处就写 edits"
        }
        drafts[name] = html
        try? shot?.pngData()?.write(to: box.shot(id))
        guard keepThings({ $0.append(t) }) else { return "手机没地方存了" }
        drafts[name] = nil
        return t.scene ? "做好了，跑起来没报错。要铺上就用 change_look，scene 写「\(name)」" : "做好了，跑起来没报错，聊天里已经摆出来了，对方点开就能用"
    }

    func bin(_ t: Thing) {
        let gone = things.filter { $0.root == t.root }
        guard keepThings({ $0.removeAll { $0.root == t.root } }) else { return }
        for one in gone {
            try? FileManager.default.removeItem(at: box.page(one.id))
            try? FileManager.default.removeItem(at: box.shot(one.id))
        }
        let data = box.data(t.root)
        Box.disk.async { try? FileManager.default.removeItem(at: data) }
    }
}
