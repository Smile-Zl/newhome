import SwiftUI
import WebKit
import UserNotifications
import os

/// AI 做的一个东西：会动的背景，或者点开就能用的小程序。改一次留一版，改回去才有得回。
nonisolated struct Thing: Codable, Identifiable, Hashable, Sendable {
    var id: Int
    var root: Int          // 头一版的编号，它存的数据归在这儿
    var name: String
    var scene: Bool        // 是背景
    var date: Date
    var carry: String?     // 倒进来的那份「带过来的」数据（Carried.id）
    var icon: String? = nil      // 图标：一个 Emoji，或 pic:照片名；没有就按名字挑
    var tint: String? = nil      // 图标底色 #RRGGBB
    var uid: String? = nil       // 几台设备都认的编号（同步用，见 SyncWorks）；以前做的没有，头一回同步时算一个
    var called: String? = nil    // 别的设备上叫什么：名字跟这台上的重了、这里改叫「X 2」的才有
    var based: String? = nil     // 上回是照收来的哪一条放的（见 SyncWorks 的 landedWorks）
}

nonisolated struct Box: Sendable {
    let home: URL
    var list: URL { home.appending(path: "things.json") }
    func page(_ id: Int) -> URL { home.appending(path: "\(id).html") }
    func shot(_ id: Int) -> URL { home.appending(path: "\(id).png") }
    /// 大一点的小程序、游戏拆开的文件（js、css、json……），页面里用 /f/路径 拿
    func files(_ id: Int) -> URL { home.appending(path: "\(id)") }

    /// 拆开的文件能用的名字：字母数字、- _ . /，不许往上跳
    nonisolated static func okPath(_ p: String) -> Bool {
        let ext = p.split(separator: ".").last.map { String($0).lowercased() } ?? ""
        return !p.isEmpty && p.count <= 120 && !p.hasPrefix("/") && !p.split(separator: "/").contains("..") && !p.contains("//")
            && p.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_./".contains($0)) }
            && Box.kinds[ext] != nil
    }
    nonisolated static let kinds = ["js": "text/javascript", "mjs": "text/javascript", "css": "text/css", "json": "application/json", "svg": "image/svg+xml",
                                    "txt": "text/plain", "glsl": "text/plain", "frag": "text/plain", "vert": "text/plain", "csv": "text/csv", "md": "text/plain"]

    /// 这一版拆开的文件：路径 → 内容
    func read(_ id: Int) -> [String: String] {
        let dir = files(id)
        var out: [String: String] = [:]
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else { return [:] }
        let base = dir.standardizedFileURL.path(percentEncoded: false)
        for case let u as URL in e where !u.hasDirectoryPath {
            let p = String(u.standardizedFileURL.path(percentEncoded: false).dropFirst(base.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if Box.okPath(p), let s = try? String(contentsOf: u, encoding: .utf8) { out[p] = s }
        }
        return out
    }
    /// 拆开的文件，读得全才算：有一个读不出来回 nil
    func whole(_ id: Int) -> [String: String]? {
        guard Backup.exists(files(id)) else { return [:] }
        var bad = false
        let all = FileManager.default.enumerator(at: files(id), includingPropertiesForKeys: nil, options: [], errorHandler: { _, _ in bad = true; return true })?.allObjects as? [URL]
        let got = read(id)
        return !bad && all?.filter({ !$0.hasDirectoryPath && Box.kinds[$0.pathExtension.lowercased()] != nil }).count == got.count ? got : nil
    }
    /// 小程序存的数据：一个小程序（连同它改过的每一版）一个文件，跟着备份走
    func data(_ root: Int) -> URL { home.appending(path: "data/\(root).json") }

    /// 写数据文件的队，一个接一个
    nonisolated static let disk = DispatchQueue(label: "things-data")
}

/// 插座：AI 写的网页插在这上面跑。没有网，碰不到聊天和密钥，各存各的。
final class Plug: NSObject, WKURLSchemeHandler, WKNavigationDelegate, WKScriptMessageHandler {
    let thing: Thing
    private let paint: Paint
    private let box: Box
    private let stash: Stash
    var trialData = false      // 试跑时给不给真数据：只有重拍封面给（画面和报错都不回给 AI）
    var trialCarry = false     // 试跑时给不给带过来的原文
    weak var home: Home?       // 游戏问 AI 下一步、震动，走它
    private var asking: Task<Void, Never>?      // 正在问 AI：同时只问一个，关掉就停
    private var asked: [Date] = []              // 最近问过几次：一分钟最多 20 次
    private var buzzed = Date.distantPast
    private var noted = Date.distantPast
    private var turned = false      // 这一页要过转屏
    private var note = (title: "", value: "", later: [Glance.Note.Later]()), noting: Task<Void, Never>?      // 等着放上小组件的那一条
    private var told = false      // 试跑时它放过
    private(set) weak var view: WKWebView?
    private(set) var oops: [String] = []
    private(set) var ready = false
    private var trial = false
    private var died = 0
    private var tries = 0
    private var committed = false      // 这一回已经开始画了（慢，但在动）
    private var born = Date.now        // 从哪一刻开始等的
    private(set) var closed = false
    var trying: Bool { trial }
    let popup = Popup()      // 网页自己弹的「确定吗」
    var saved: [URL] = []      // 刚导出来、还没给人的文件
    private var url: URL { URL(string: "plug://r\(thing.root)/\(thing.id)")! }

    /// 以后几条：到了哪一刻换成什么。先后排好
    nonisolated static func later(_ raw: Any?) -> [Glance.Note.Later] {
        (raw as? [[String: Any]] ?? []).prefix(400).compactMap { x in
            guard let at = x["at"] as? Double, at.isFinite, let v = x["value"] as? String else { return nil }
            return Glance.Note.Later(at: Date(timeIntervalSince1970: at / 1000), value: String(v.prefix(60)), title: (x["title"] as? String).flatMap { $0.isEmpty ? nil : String($0.prefix(30)) })
        }.sorted { $0.at < $1.at }
    }

    /// 打开时走到哪一步、花了多久，写进系统日志（只有编号和时间）：慢在哪儿、卡在哪儿看得出来
    nonisolated private static let diary = Logger(subsystem: "app.newhome", category: "web")
    private func step(_ what: String) {
        guard !trial else { return }
        let ms = Int(Date.now.timeIntervalSince(born) * 1000), id = thing.id, n = tries
        Plug.diary.notice("\(id) \(what, privacy: .public) \(ms)ms 第\(n)回")
    }

    /// 等着的那一条放上小组件
    private func jot() {
        (noting, noted) = (nil, .now)
        home?.note(thing.root, title: note.title, value: note.value, later: note.later)
    }

    /// 是不是这个应用自己那一页：后面跟着 #、?tab=… 的也是（有的应用靠它切页）
    private func mine(_ u: URL?) -> Bool { u.map { String($0.absoluteString.prefix { $0 != "#" && $0 != "?" }) } == url.absoluteString }

    init(_ thing: Thing, _ paint: Paint, _ stash: Stash) {
        self.thing = thing
        self.paint = Plug.inside(thing, paint)
        self.box = stash.box
        self.stash = stash
    }

    func make(trial: Bool = false) -> WKWebView {
        born = .now
        let c = WKWebViewConfiguration()
        c.setURLSchemeHandler(self, forURLScheme: "plug")
        c.userContentController.add(self, name: "oops")
        if !thing.scene { c.userContentController.add(self, name: "home") }      // 小程序能用的原生本事：问 AI、震动
        c.userContentController.addUserScript(WKUserScript(source: Plug.script.replacing("__LANG__", with: Plug.lang) + Plug.reach, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        // 存的数据交给这边管（见 Stash）；试跑只给一份看得见、存不下的
        self.trial = trial
        if !trial {
            c.userContentController.add(self, name: "store")
            stash.join(thing.root, self)
        }
        c.allowsInlineMediaPlayback = true
        if trial {
            c.websiteDataStore = .nonPersistent()      // 试跑不碰已经存的东西
            c.preferences.inactiveSchedulingPolicy = .none      // 试跑垫在最底下看不见：别让系统当它在后台、把网页进程冻住（冻住就一直「像是卡死了」）
        }
        let w = WKWebView(frame: .zero, configuration: c)
        w.navigationDelegate = self
        w.uiDelegate = self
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
        step("开")
        if !trial { watch() }
        return w
    }

    /// 先跑一下：报了什么错，长什么样
    static func trial(_ thing: Thing, _ paint: Paint, _ stash: Stash, data: Bool = false, carry: Bool = false) async -> (oops: [String], shot: UIImage?, note: (title: String, value: String, later: [Glance.Note.Later])?) {
        let plug = Plug(thing, paint, stash)
        plug.trialData = data
        plug.trialCarry = carry
        let w = plug.make(trial: true)
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        w.frame = window?.bounds ?? CGRect(x: 0, y: 0, width: 390, height: 844)
        window?.insertSubview(w, at: 0)      // 垫在最底下跑，看不见
        defer { w.removeFromSuperview(); w.configuration.userContentController.removeAllScriptMessageHandlers() }      // 试跑完拆干净，不留着它
        // 第一次开网页的进程慢，手机忙的时候更慢：一共等 20 秒。网页进程偶尔起不来、一直不动，所以 6 秒、13 秒还没开出来各重开一次
        for i in 0..<400 where !plug.ready {
            if i == 120 || i == 260 { w.stopLoading(); w.load(URLRequest(url: plug.url)) }
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard plug.ready else { return (["没跑起来，像是卡死了"], nil, nil) }
        try? await Task.sleep(for: .milliseconds(1200))
        if Task.isCancelled { return (["停下了"], nil, nil) }
        let held = Held()
        w.takeSnapshot(with: nil) { image, _ in
            held.shot = image
            held.done = true
        }
        for _ in 0..<300 where !held.done {      // 手机忙的时候截一张要好几秒：等满 15 秒才算卡死
            try? await Task.sleep(for: .milliseconds(50)) }
        var oops = plug.oops
        if held.shot == nil, oops.isEmpty { oops.append("跑着跑着卡死了") }
        if oops.isEmpty, let shot = held.shot, blank(shot) { oops.append("画面是空的，整屏一个颜色") }
        return (oops, thing.scene ? held.shot : held.shot.map { whole($0, Plug.inside(thing, paint)) }, plug.told ? plug.note : nil)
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

    /// 装在 app 里的游戏引擎：plug://rX/lib/phaser.js、three.module.js（它自己会接着要 three.core.js）
    nonisolated static let engines = ["phaser.js": "phaser.min", "three.module.js": "three.module.min", "three.core.js": "three.core.min"]

    func webView(_ w: WKWebView, start task: any WKURLSchemeTask) {
        if let u = task.request.url, u.host() == url.host(), u.path().hasPrefix("/f/") {      // 拆开的文件
            let p = String(u.path().dropFirst(3)).removingPercentEncoding ?? ""
            let ext = p.split(separator: ".").last.map { String($0).lowercased() } ?? ""
            guard Box.okPath(p), let kind = Box.kinds[ext], let body = try? Data(contentsOf: box.files(thing.id).appending(path: p)),
                  let answer = HTTPURLResponse(url: u, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": kind + "; charset=utf-8", "Content-Security-Policy": Plug.law]) else {
                return task.didFailWithError(URLError(.fileDoesNotExist))
            }
            task.didReceive(answer)
            task.didReceive(body)
            return task.didFinish()
        }
        if let u = task.request.url, u.host() == url.host(), u.path().hasPrefix("/lib/") {
            guard let file = Plug.engines[String(u.path().dropFirst(5))],
                  let at = Bundle.main.url(forResource: file, withExtension: "js", subdirectory: "Engines"), let js = try? Data(contentsOf: at),
                  let answer = HTTPURLResponse(url: u, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/javascript; charset=utf-8", "Cache-Control": "max-age=31536000"]) else {
                return task.didFailWithError(URLError(.fileDoesNotExist))
            }
            task.didReceive(answer)
            task.didReceive(js)
            return task.didFinish()
        }
        step("网页来拿内容")
        guard let at = task.request.url, mine(at), let html = try? String(contentsOf: box.page(thing.id), encoding: .utf8),
              let answer = HTTPURLResponse(url: at, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/html; charset=utf-8", "Content-Security-Policy": Plug.law]) else {
            return task.didFailWithError(URLError(.fileDoesNotExist))
        }
        // 每次载入都拿这一刻的数据（重开、重载都不会退回旧的）
        // 试跑的报错会回给 AI：没允许过的数据，试跑时一律给空的
        let data = trial ? (trialData ? stash.peek(thing.root) : [:]) : stash.state(thing.root)
        // 指定了带过来的数据：原文交给它（只读），它自己读进去
        let hold = Hold(home: box.home.deletingLastPathComponent().appending(path: "carried"))
        let carried = (trial && !trialCarry) ? nil : thing.carry.flatMap { id in hold.all().first { $0.id == id && $0.size <= Carried.inPage } }.flatMap { c in hold.read(c).map { (c, $0) } }
        task.didReceive(answer)
        task.didReceive(Data(Plug.wrap(html, paint, data: data, keep: !trial, carried: carried.map { ($0.0.name, $0.0.about, $0.1) }).utf8))
        task.didFinish()
        step("内容给它了")
    }

    func webView(_ w: WKWebView, stop task: any WKURLSchemeTask) {}

    nonisolated private static let law = "default-src 'none'; script-src 'self' 'unsafe-inline' 'unsafe-eval' blob:; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src data:; media-src data: blob:; worker-src 'self' blob:; connect-src 'self'; base-uri 'none'; form-action 'none'"

    /// 断网、跟着 app 的颜色、按手机的宽度排。放在最前面，它怎么写都绕不开；全写在一行里，报错的行号才对得上。
    nonisolated static func wrap(_ html: String, _ p: Paint, data: [String: String] = [:], keep: Bool = false, carried: (name: String, about: String, text: String)? = nil) -> String {
        "<!doctype html><meta charset=utf-8><meta http-equiv=Content-Security-Policy content=\"\(law)\"><meta name=viewport content=\"width=device-width,initial-scale=1,maximum-scale=1\">"
            + "<style>:root{\(tint(p))}html,body{margin:0;height:100%}body{font-family:var(--font);color:var(--ink);background:transparent;-webkit-tap-highlight-color:transparent}.still,.still *{animation-play-state:paused!important}</style>"
            + "<script>" + shim(data, keep: keep)
            + (carried.map { ";Object.defineProperty(window,'carried',{value:Object.freeze({name:\(literal($0.name)),about:\(literal($0.about)),text:\(literal($0.text))})})" } ?? "")
            + "</script>"
            + html
    }

    /// 一段文字写成 JS 里的字符串，放进网页也断不了（不会被当成 </script>）
    nonisolated static func literal(_ s: String) -> String {
        let d = (try? JSONEncoder().encode(s)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
        return d.replacing("<", with: "\\u003c").replacing("\u{2028}", with: "\\u2028").replacing("\u{2029}", with: "\\u2029")
    }

    /// 替掉 localStorage：用法跟浏览器的一样，改了哪一项报给这边；这边告诉别的页面改了什么，就照着改、发 storage 事件
    nonisolated static func shim(_ data: [String: String], keep: Bool) -> String {
        let json = (try? JSONEncoder().encode(data)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        // 拼成一行：前面垫的东西不能占行，小程序报错的行号才跟它自己写的对得上
        return """
        (()=>{
        const data=Object.create(null),keep=\(keep),LIMIT=\(Stash.limit);let used=0,queue=[];
        const init=JSON.parse(\(literal(json)));for(const k of Object.keys(init)){data[k]=String(init[k]);used+=k.length+data[k].length}
        const send=op=>{if(!keep)return;if(!queue.length)queueMicrotask(()=>{const q=queue;queue=[];for(let i=0;i<q.length;i+=1000)try{webkit.messageHandlers.store.postMessage(q.slice(i,i+1000))}catch(e){}});queue.push(op)};
        const api={
        getItem(k){k=String(k);return k in data?data[k]:null},
        setItem(k,v){k=String(k);v=String(v);const was=k in data?data[k]:null;if(was===v)return;const next=used-(was===null?0:k.length+was.length)+k.length+v.length;if(next>LIMIT)throw new DOMException('存不下了','QuotaExceededError');data[k]=v;used=next;send({op:'set',k,v})},
        removeItem(k){k=String(k);if(!(k in data))return;used-=k.length+data[k].length;delete data[k];send({op:'remove',k})},
        clear(){if(!Object.keys(data).length)return;for(const k of Object.keys(data))delete data[k];used=0;send({op:'clear'})},
        key(i){const ks=Object.keys(data);return i>=0&&i<ks.length?ks[i]:null},
        get length(){return Object.keys(data).length}
        };
        const store=new Proxy(api,{
        get:(t,k)=>typeof k==='symbol'||k in api?Reflect.get(t,k):(k in data?data[k]:undefined),
        set:(t,k,v)=>{if(typeof k==='symbol')return false;api.setItem(k,v);return true},
        deleteProperty:(t,k)=>{if(typeof k!=='symbol')api.removeItem(k);return true},
        has:(t,k)=>k in data||k in api,
        ownKeys:()=>Object.keys(data),
        getOwnPropertyDescriptor:(t,k)=>typeof k==='string'&&k in data?{value:data[k],enumerable:true,configurable:true,writable:true}:undefined
        });
        Object.defineProperty(window,'localStorage',{get:()=>store,configurable:false});
        const tell=(key,oldValue,newValue)=>{try{const e=new StorageEvent('storage',{key,oldValue,newValue,url:location.href});Object.defineProperty(e,'storageArea',{value:store});dispatchEvent(e)}catch(e){}};
        Object.defineProperty(window,'__stash',{value:text=>{for(const o of JSON.parse(text)){
        if(o.op==='set'){const was=o.k in data?data[o.k]:null;if(was===o.v)continue;used+=o.k.length+o.v.length-(was===null?0:o.k.length+was.length);data[o.k]=o.v;tell(o.k,was,o.v)}
        else if(o.op==='remove'&&o.k in data){const was=data[o.k];used-=o.k.length+was.length;delete data[o.k];tell(o.k,was,null)}
        else if(o.op==='all'){const all=JSON.parse(o.v);let changed=false;for(const k of Object.keys(data))if(!(k in all)){delete data[k];changed=true}
        for(const k of Object.keys(all)){if(data[k]!==all[k]){data[k]=String(all[k]);changed=true}}
        used=0;for(const k of Object.keys(data))used+=k.length+data[k].length;if(changed)tell(null,null,null)}}}});
        })()
        """.split(separator: "\n").joined()
    }

    /// 在页面里跑一段（别的页面改了数据，告诉这一个）
    func run(_ js: String) { view?.evaluateJavaScript(js) }

    /// 页面里用哪套颜色：小应用里面是它自己的样子，不跟主题、材质、字体变，只跟深浅色（主题管的是外壳：图标、首页那块、标题栏）。
    /// 动态背景铺在聊天后面，是主题的一部分，照旧跟着主题
    nonisolated static func inside(_ thing: Thing, _ p: Paint) -> Paint { thing.scene ? p : Paint(Look(), dark: p.dark) }

    nonisolated static func tint(_ p: Paint) -> String {
        "--ink:\(p.ink.hex);--ground:\(p.ground[1].hex);--soft:\(p.soft.hex);--accent:\(p.accent.hex);--on-accent:\(p.accent.contrast(.white) >= p.accent.contrast(.black) ? "#fff" : "#111");color-scheme:\(p.dark ? "dark" : "light");--font:\(p.face),-apple-system,system-ui;" + card(p)
    }

    /// 卡片的底和影子：--card、--card-shadow、--card-blur（动态背景跟着材质；小应用里拿到的是平常的样子，前两天照这个写的应用也还画得出来）
    nonisolated static func card(_ p: Paint) -> String {
        func rgba(_ c: RGB, _ a: Double) -> String { "rgba(\(Int(c.r * 255)),\(Int(c.g * 255)),\(Int(c.b * 255)),\(a))" }
        let k = p.surfaceAlpha, c0 = p.neonColors.first ?? p.accent
        let (bg, shadow, blur): (String, String, String) = switch p.surface {
        case "neon": (p.dark ? "rgba(0,0,0,.45)" : "rgba(255,255,255,.72)", "0 0 0 1.3px \(rgba(c0, 0.5 + 0.5 * k)),0 0 \(Int(4 + 10 * k))px \(rgba(c0, (p.dark ? 0.9 : 0.5) * k))", "none")
        case "raised": (p.ground[1].hex, p.dark ? "-5px -5px 10px rgba(255,255,255,.06),5px 5px 10px rgba(0,0,0,.55)" : "-5px -5px 10px rgba(255,255,255,.85),5px 5px 10px rgba(0,0,0,.17)", "none")
        case "paper": (p.dark ? p.soft.hex : "rgba(255,255,255,.94)", "0 1px 3px rgba(0,0,0,\(p.dark ? 0.4 : 0.12))", "none")
        case "liquid": (rgba(p.soft, 0.55), "none", "blur(20px) saturate(1.4)")
        default: (p.soft.hex, "none", "none")
        }
        return "--card:\(bg);--card-shadow:\(shadow);--card-blur:\(blur)"
    }

    /// 应用里不许双击、双指放大（测试看这个）
    static var calms: Bool { script.contains("touchAction='pan-x pan-y'") }

    /// 界面是哪种语言：zh 或 en。应用里用 newhome.lang 跟着换字
    static var lang: String { Bundle.main.preferredLocalizations.first?.hasPrefix("zh") == false ? "en" : "zh" }

    /// 出错告诉这边；省电的时候能停住
    private static let script = #"""
    (()=>{
      const oops=m=>webkit.messageHandlers.oops.postMessage(String(m).slice(0,300));
      addEventListener('error',e=>oops((e.message||'有东西没加载出来')+(e.lineno?'（第 '+e.lineno+' 行）':'')),true);
      addEventListener('unhandledrejection',e=>oops(e.reason&&e.reason.message||e.reason));
      addEventListener('securitypolicyviolation',e=>oops(e.effectiveDirective==='form-action'?'表单的默认提交在这里没用：监听 submit，preventDefault 以后自己处理':'这里没有网，拿不到 '+e.blockedURI));
      const say=console.error; console.error=(...a)=>{oops(a.join(' '));say(...a)};
      for(const k of ['RTCPeerConnection','webkitRTCPeerConnection'])try{Object.defineProperty(window,k,{value:undefined})}catch{}
      const raf=requestAnimationFrame.bind(window); let still=false,wait=[];
      window.requestAnimationFrame=f=>still?(wait.push(f),0):raf(f);
      window.__still=on=>{still=on;document.documentElement.classList.toggle('still',on);if(!on)wait.splice(0).forEach(f=>raf(f))};
      const pend=new Map(),doc=Math.random().toString(36).slice(2,12);let nid=0;const post=o=>{try{webkit.messageHandlers.home.postMessage(o);return true}catch(e){return false}};
      Object.defineProperty(window,'__home',{value:(d,id,r)=>{if(d!==doc)return;const p=pend.get(id);if(!p)return;pend.delete(id);r&&r.error?p.reject(new Error(r.error)):p.resolve(r)}});
      const turn=o=>new Promise((res,rej)=>{o=o||{};const id=++nid;pend.set(id,{resolve:res,reject:rej});if(!post({op:'turn',id,doc,state:typeof o.state==='string'?o.state:JSON.stringify(o.state??''),actions:JSON.stringify(o.actions||[]),note:String(o.note||'')})){pend.delete(id);rej(new Error('这里用不了'))}});
      const board=(act,o)=>new Promise((res,rej)=>{const id=++nid;pend.set(id,{resolve:res,reject:rej});if(!post({op:'board',id,doc,act:String(act||''),args:JSON.stringify(o||{})})){pend.delete(id);rej(new Error('这里用不了'))}});
      const widget=(t,v,next)=>{post({op:'note',title:String(t??''),value:String(v??''),later:(Array.isArray(next)?next:[]).slice(0,400).filter(x=>Array.isArray(x)&&isFinite(+x[0])).map(x=>({at:+x[0],value:String(x[1]??''),title:String(x[2]??'')}))})};
      const remind=(at,text,key)=>{post({op:'remind',at:Number(at),text:String(text??''),key:String(key??'main')})};
      const unremind=key=>{post({op:'unremind',key:String(key??'main')})};
      const screen=o=>{o=typeof o==='string'?{orient:o}:(o||{});post({op:'screen',orient:String(o.orient||''),full:'full' in o?!!o.full:null})};
      Object.defineProperty(window,'newhome',{value:Object.freeze({lang:'__LANG__',haptic:k=>{post({op:'haptic',kind:String(k||'light')})},screen,widget,remind,unremind,board,ai:Object.freeze({turn})})});
      const calm=()=>{try{const h=document.documentElement;if(!h)return;h.style.touchAction='pan-x pan-y';const m=document.querySelector('meta[name=viewport]');if(m&&!/user-scalable=no/.test(m.content))m.content=m.content.replace(/,?\s*(user-scalable|maximum-scale)\s*=\s*[^,]*/g,'')+',maximum-scale=1,user-scalable=no'}catch(e){}};
      calm();addEventListener('DOMContentLoaded',calm);
      const rgba=c=>{c=c||'';if(!/^(rgba?|color)\(/.test(c))return null;let k=1;if(/^color\(/.test(c)){c=c.replace(/^color\(\s*[\w-]+/,'');k=255}const m=c.match(/[\d.]+/g);if(!m||m.length<3)return null;return[+m[0]*k,+m[1]*k,+m[2]*k,m.length>3?+m[3]:1]};
      const L=c=>{const f=x=>{x/=255;return x<=.03928?x/12.92:Math.pow((x+.055)/1.055,2.4)};return .2126*f(c[0])+.7152*f(c[1])+.0722*f(c[2])};
      const ratio=(a,b)=>(Math.max(a,b)+.05)/(Math.min(a,b)+.05);let sheet=null;
      const ink=()=>{const b=document.body;if(!b)return;if(!sheet){sheet=document.createElement('style');sheet.textContent='[data-nh-ink=w]{color:#fff!important}[data-nh-ink=b]{color:#111!important}';(document.head||document.documentElement).appendChild(sheet)}
        for(const e of b.querySelectorAll('[data-nh-ink]'))delete e.dataset.nhInk;
        const t=document.createElement('i');t.style.color=getComputedStyle(document.documentElement).getPropertyValue('--ground').trim()||'#fff';sheet.parentNode.appendChild(t);const g=rgba(getComputedStyle(t).color);t.remove();if(!g)return;const seen=new Map();
        const under=e=>{if(seen.has(e))return seen.get(e);const layers=[];let base=g;for(let p=e;p;p=p.parentElement){const s=getComputedStyle(p),c=rgba(s.backgroundColor);if(s.backgroundImage!=='none'||!c){seen.set(e,null);return null}if(c[3]>0){if(c[3]>=.99){base=c;break}layers.push(c)}}
          let r=base.slice(0,3);for(let i=layers.length-1;i>=0;i--){const c=layers[i];r=r.map((v,j)=>v*(1-c[3])+c[j]*c[3])}const l=L(r);seen.set(e,l);return l};
        let n=0;const marks=[];for(const e of b.querySelectorAll('*')){if(++n>1500)break;if(!(/^(INPUT|TEXTAREA|BUTTON|SELECT)$/.test(e.tagName)||[...e.childNodes].some(x=>x.nodeType===3&&x.textContent.trim())))continue;const c=rgba(getComputedStyle(e).color);const l=under(e);if(!c||l==null)continue;const now=ratio(L(c),l);if(now>=2)continue;const w=ratio(1,l),k=ratio(L([17,17,17]),l);if(Math.max(w,k)>now)marks.push([e,w>=k?'w':'b'])}
        for(const[e,m]of marks)e.dataset.nhInk=m};
      const dress=()=>{try{ink()}catch(x){}};window.__nhDress=dress;
      let dt=0,last=0,runs=0;const soon=()=>{if(dt||runs>30)return;dt=setTimeout(()=>{dt=0;last=Date.now();runs++;dress()},Math.max(0,1000-(Date.now()-last)))};addEventListener('DOMContentLoaded',()=>{dress();new MutationObserver(soon).observe(document.body,{childList:true,subtree:true})});addEventListener('load',dress);
    })()
    """#

    // MARK: 它跑起来以后

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "store" {
            // 只认这个页面、主框架、这个小程序自己的地址发来的
            guard let view, message.webView === view, message.frameInfo.isMainFrame, mine(message.frameInfo.request.url) else { return }
            stash.apply(thing.root, message.body, from: self)
            return
        }
        if message.name == "home" {
            guard let view, message.webView === view, message.frameInfo.isMainFrame, mine(message.frameInfo.request.url), let d = message.body as? [String: Any] else { return }
            hear(d)
            return
        }
        if let s = message.body as? String { stumble(s) }
    }

    /// 报了错：试跑时回给 AI 让它改；人在用的时候也记着，说「点了没反应」时 AI 看得到为什么
    private func stumble(_ s: String) {
        guard oops.count < 8, !oops.contains(s) else { return }
        oops.append(s)
        if !trial { home?.stumbles[thing.id] = oops }
    }

    /// 小程序要的原生本事
    private func hear(_ d: [String: Any]) {
        switch d["op"] as? String {
        case "haptic":
            guard Date.now.timeIntervalSince(buzzed) > 0.05 else { return }      // 一秒最多震二十下
            buzzed = .now
            if !trial, home?.look.haptics != false { Home.buzz(d["kind"] as? String ?? "light") }
        case "note":      // 往桌面小组件上放一条（一秒最多一次）
            guard !trial || trialData, !thing.scene else { return }
            note = (d["title"] as? String ?? "", d["value"] as? String ?? "", Plug.later(d["later"]))
            if trial { told = true; return }      // 重拍封面时跑的：先记着，跑完了、数据没再变才放上去
            guard noting == nil else { return }
            noting = Task {      // 来得密的攒一下，最后那一条一定送到（以前直接丢掉，会停在上一个数上）
                try? await Task.sleep(for: .seconds(max(0, 1 - Date.now.timeIntervalSince(noted))))
                if !Task.isCancelled { jot() }
            }
        case "remind":      // 到点发一条通知（锁屏也响）：同一个 key 再定就换掉；一个小程序最多 8 条，一天以内
            guard !trial, !thing.scene, let at = d["at"] as? Double, let key = d["key"] as? String, key.count <= 40 else { return }
            let when = Date(timeIntervalSince1970: at / 1000), text = String((d["text"] as? String ?? "").prefix(120))
            guard when > .now, when < .now.addingTimeInterval(86_400), !text.isEmpty else { return }
            let root = thing.root, name = thing.name
            Task { [weak home = self.home] in
                let rung = await Notify.app(root: root, name: name, key: key, text: text, at: when)
                guard rung != .set, let home, home.playing?.root == root else { return }
                if rung == .muted {
                    if !home.mutedTold { (home.mutedApp, home.mutedTold) = (true, true) }
                } else if home.unrung.insert(root).inserted { home.unrungWhy = rung == .full ? String(localized: "每个应用最多可同时设置 8 个提醒。") : rung == .crammed ? Crammed().localizedDescription : String(localized: "请稍后重试。") }
            }
        case "unremind":
            guard !trial, let key = d["key"] as? String else { return }
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Notify.appID(thing.root, key)])
        case "copy":
            guard !trial, !thing.scene, let t = d["text"] as? String, t.utf8.count <= 2_000_000 else { return }
            UIPasteboard.general.string = t
        case "save": save(d)
        case "print": printOut()
        case "screen":      // 只有正在全屏玩的那个能转屏、藏标题栏；预览、试跑、背景都不行
            guard !trial, !thing.scene, let home, home.playing?.root == thing.root else { return }
            if let m = Spin.mask(d["orient"] as? String ?? "") { Spin.set(m); turned = true }
            if let full = d["full"] as? Bool { home.playFull = full }
        case "board":      // 自带的「反馈」连反馈区（见 Forum）：只认原样没改过的那个
            guard let id = d["id"] as? Int, let doc = d["doc"] as? String, doc.count <= 20, doc.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return }
            let reply = answer(doc, id)
            let act = d["act"] as? String ?? "", args = d["args"] as? String ?? "{}"
            guard args.utf8.count <= 20_000, let o = (try? JSONSerialization.jsonObject(with: Data(args.utf8))) as? [String: Any] else { return reply(["error": String(localized: "操作失败，请稍后重试")]) }
            if trial { return reply(Forum.idle(act)) }      // 试跑不连网
            guard !thing.scene, Forum.genuine(box.page(thing.id)) else { return reply(["error": String(localized: "此应用已被修改，无法连接反馈区。请删除此应用，再从「设置」中的「反馈」打开。")]) }
            Task {
                let r = await Forum.shared.handle(act, o)
                // 帖子发出去了，页面却已经关了：它收不到结果，草稿替它清掉，免得再发一遍
                if act == "post", r["error"] == nil, closed, let text = o["text"] as? String,
                   stash.state(thing.root)["draft"]?.trimmingCharacters(in: .whitespacesAndNewlines) == text.trimmingCharacters(in: .whitespacesAndNewlines) {
                    stash.apply(thing.root, [["op": "remove", "k": "draft"], ["op": "remove", "k": "draftOnly"]], from: nil)
                }
                reply(r)
            }
        case "turn":
            guard let id = d["id"] as? Int, let doc = d["doc"] as? String, doc.count <= 20, doc.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return }
            let reply = answer(doc, id)
            let state = d["state"] as? String ?? "", actions = d["actions"] as? String ?? "[]", note = d["note"] as? String ?? ""
            guard state.utf8.count <= 20_000, actions.utf8.count <= 50_000, note.utf8.count <= 4_000 else { return reply(["error": "局面或动作太长了"]) }
            // 试跑不真去问（不花钱）：回第一个动作
            if trial {
                let first = ((try? JSONSerialization.jsonObject(with: Data(actions.utf8))) as? [Any])?.first
                return reply(first.map { ["action": $0, "say": ""] } ?? ["error": "actions 是空的"])
            }
            guard asking == nil else { return reply(["error": "上一步还在想"]) }
            asked.removeAll { Date.now.timeIntervalSince($0) > 60 }
            guard asked.count < 20 else { return reply(["error": "问得太快了，歇一会儿再问"]) }      // 防着一个页面偷偷一直问、一直花钱
            guard let home else { return reply(["error": "这里用不了"]) }
            asked.append(.now)
            let root = thing.root, name = thing.name
            asking = Task {
                let r = await home.gameTurn(root: root, game: name, state: state, actions: actions, note: note)
                asking = nil
                if !Task.isCancelled { reply(r) }
            }
        default: break
        }
    }

    /// 回给发问的那一页（重开过的页面编号对不上就不认）
    private func answer(_ doc: String, _ id: Int) -> ([String: Any]) -> Void {
        { [weak self] r in
            guard let self, !closed, let data = try? JSONSerialization.data(withJSONObject: r, options: [.fragmentsAllowed]) else { return }
            view?.evaluateJavaScript("__home('\(doc)',\(id),JSON.parse(\(Plug.literal(String(decoding: data, as: UTF8.self)))))")
        }
    }

    func webView(_ w: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        if mine(action.request.url) { return .allow }
        if let u = action.request.url, action.navigationType == .linkActivated || action.targetFrame == nil { leave(u) }
        return .cancel
    }

    /// 系统给网页开的进程有时候起不来，一直空着：这一回等不到、或者明说失败了，就重开；开了几回都不行，说一声
    private func watch() {
        let n = tries
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(n == 0 ? 3 : 5))
            guard let self, let view, !closed, !ready, tries == n else { return }
            if committed {      // 已经在画，只是慢：再给一回，还不行才重开
                try? await Task.sleep(for: .seconds(5))
                guard !closed, !ready, tries == n else { return }
            }
            retry(view)
        }
    }

    /// 同一个网页重开两回都不行：多半是它的进程卡死了，再开还是那个。叫外面整个换一个新的（换过两个还不行就算了）
    var fresh: (() -> Void)?
    var seen: ((Bool) -> Void)?      // 画出来了说 true；跑着跑着崩了、重新载入说 false

    private func retry(_ w: WKWebView) {
        guard !trial, !closed else { return }
        step(committed ? "画了没好" : "没动静")
        tries += 1
        committed = false
        if tries >= 2, let again = fresh { fresh = nil; again(); return }
        guard tries <= 4 else {
            seen?(true)
            w.alpha = 1
            w.loadHTMLString("<p style='font:17px -apple-system;padding:24px;color:#888'>" + String(localized: "未能打开。请关闭后重新打开。") + "</p>", baseURL: url)
            return
        }
        w.stopLoading()
        w.load(URLRequest(url: url))
        watch()
    }

    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { if !ready, (e as NSError).code != NSURLErrorCancelled { retry(w) } }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { if !ready, (e as NSError).code != NSURLErrorCancelled { retry(w) } }

    func webView(_ w: WKWebView, didCommit navigation: WKNavigation!) {
        committed = true
        step("开始画")
        if !trial, let home, home.playing?.root == thing.root {      // 换了一页：全屏、横屏是上一页要的
            if home.playFull { home.playFull = false }
            if turned { turned = false; Spin.set(.portrait) }
        }
    }

    func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) {
        guard !closed else { return }
        // 加载完了却什么都没画出来（网页进程半死）：不算打开，重开一次
        Task { [weak self] in
            let drawn = (try? await w.evaluateJavaScript("!!document.body && (document.body.innerText.trim().length > 0 || [...document.body.querySelectorAll('*')].some(e => { const r = e.getBoundingClientRect(); if (r.width <= 0 || r.height <= 0) return false; if (e.checkVisibility && !e.checkVisibility({ opacityProperty: true, visibilityProperty: true })) return false; if (/^(canvas|svg|img|video|button|input)$/i.test(e.tagName)) return true; const s = getComputedStyle(e); return s.backgroundColor !== 'rgba(0, 0, 0, 0)' || s.backgroundImage !== 'none' || s.borderStyle !== 'none' }) || [document.documentElement, document.body].some(e => ['::before', '::after'].some(p => { const s = getComputedStyle(e, p); return !['none', 'normal'].includes(s.content) && s.display !== 'none' && s.visibility !== 'hidden' && +s.opacity > 0 && parseFloat(s.width) !== 0 && parseFloat(s.height) !== 0 && (s.content !== '\"\"' || s.backgroundColor !== 'rgba(0, 0, 0, 0)' || s.backgroundImage !== 'none') })))")) as? Bool ?? false
            guard let self, !closed else { return }
            step(drawn ? "画好了" : "载完是空的")
            if drawn || trial { opened(w) } else { retry(w) }
        }
    }

    private func opened(_ w: WKWebView) {
        ready = true
        seen?(true)
        if !trial { stash.resync(thing.root, self) }
        UIView.animate(withDuration: thing.scene ? 0.6 : 0.2) { w.alpha = 1 }
        Task {
            try? await Task.sleep(for: .milliseconds(800))      // 先画出来再说停不停
            calm()
        }
    }

    func webViewWebContentProcessDidTerminate(_ w: WKWebView) {
        guard !closed else { return }      // 已经关了：不再重开（不然关掉以后还在后台加载）
        died += 1
        step("网页进程没了")
        stumble("跑着跑着崩了，可能太费内存")
        ready = false
        committed = false
        if died < 3 { seen?(false); w.load(URLRequest(url: url)); if !trial { watch() } }
        else if !trial { seen?(true); w.alpha = 1; w.loadHTMLString("<p style='font:17px -apple-system;padding:24px;color:#888'>" + String(localized: "此应用占用内存过多，无法运行。请关闭后重新打开。") + "</p>", baseURL: url) }
    }

    /// 页面收起来了：不再收它报来的，也不再告诉它
    func close() {
        closed = true
        if let w = noting { w.cancel(); jot() }      // 还等着的那一条马上放，不晚于重开的那一页
        popup.drop()
        view?.uiDelegate = nil
        view?.navigationDelegate = nil      // 关了：之后的加载回调都不再理
        stash.leave(thing.root, self)
        // 关掉了：在问的不再等；正在问她要不要一起玩的那句也收回
        let head = Home.playAsk(thing.name, "\u{1}").components(separatedBy: "\u{1}").first ?? ""      // 那句问话 AI 名字前面的部分（中英文都认得）
        if asking != nil, let h = home, !head.isEmpty, h.sureAsk?.hasPrefix(head) == true { h.answerSure(false) }
        asking?.cancel()
        asking = nil
        view?.configuration.userContentController.removeScriptMessageHandler(forName: "store")
        view?.configuration.userContentController.removeScriptMessageHandler(forName: "oops")
        if !thing.scene { view?.configuration.userContentController.removeScriptMessageHandler(forName: "home") }
    }

    @objc nonisolated private func changed() { Task { @MainActor in calm() } }

    private func calm() {
        guard thing.scene else { return }
        view?.evaluateJavaScript("__still(\(ProcessInfo.processInfo.isLowPowerModeEnabled || UIAccessibility.isReduceMotionEnabled))")
    }
}

/// 小程序或背景：早先做的先把数据从浏览器里搬过来，再打开
struct Web: View {
    @Environment(Home.self) private var home
    let thing: Thing
    let paint: Paint
    @State private var ready = false
    @State private var round = 0      // 换过几个网页（卡死了整个换新的）
    @State private var seen = false   // 页面画出来了
    @State private var stuck = false  // 以前的数据没读出来
    @State private var round2 = 0     // 点过几次重试

    var body: some View {
        Group {
            if stuck {
                ContentUnavailableView {
                    Label("未能读取数据", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("为避免覆盖以前的记录，暂未打开此应用。")
                } actions: {
                    Button("重试") { stuck = false; round2 += 1 }.buttonStyle(.borderedProminent)
                }
            } else if ready { Frame(thing: thing, paint: paint, stash: home.stash, home: home, fresh: round < 2 ? { seen = false; round += 1 } : nil, seen: { seen = $0 }).id(round) }
            else if thing.scene { Color.clear }
            else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }      // 搬数据的这一会儿：看得出在打开
        }
            .overlay { if ready, !seen, !thing.scene { Waiting() } }      // 网页还没画出来：不能一片空白，看着像坏了
            .task(id: [thing.root, round2]) {
                let ok = await home.stash.prepare(thing.root, first: home.first(thing.root))
                guard !Task.isCancelled else { return }
                // 早先存在浏览器里的没搬成、这边又还是空的：先不开。空着打开、记上一笔，以前那整份就再也搬不进来了
                if !ok, !thing.scene, home.stash.state(thing.root).isEmpty { stuck = true; return }
                ready = true
            }
    }

    /// 等了半秒还没好才转圈：平常一下就开，不闪
    private struct Waiting: View {
        @State private var late = false
        var body: some View {
            ProgressView().opacity(late ? 1 : 0).allowsHitTesting(false)
                .task { try? await Task.sleep(for: .milliseconds(500)); withAnimation(Motion.pick(Motion.fade)) { late = true } }
        }
    }

    private struct Frame: UIViewRepresentable {
        let thing: Thing
        let paint: Paint
        let stash: Stash
        let home: Home
        let fresh: (() -> Void)?
        let seen: (Bool) -> Void

        final class Last { var paint: Paint?; var plug: Plug? }
        func makeCoordinator() -> Last { Last() }

        func makeUIView(context: Context) -> WKWebView {
            context.coordinator.paint = Plug.inside(thing, paint)
            let plug = Plug(thing, paint, stash)
            plug.home = home
            plug.fresh = fresh
            plug.seen = seen
            context.coordinator.plug = plug
            return plug.make()
        }

        /// 换样子的时候，它的颜色也跟着换
        func updateUIView(_ w: WKWebView, context: Context) {
            let p = Plug.inside(thing, paint)      // 小应用：只有深浅色换了才变
            guard context.coordinator.paint != p else { return }
            context.coordinator.paint = p
            w.evaluateJavaScript("document.documentElement.style.cssText+=';\(Plug.tint(p))';window.__nhDress&&__nhDress()")
        }

        static func dismantleUIView(_ w: WKWebView, coordinator: Last) {
            coordinator.plug?.close()
            w.stopLoading()
        }
    }
}

/// 试跑时留的那一张，不动
struct Still: View {
    @Environment(Home.self) private var home
    let thing: Thing

    var body: some View {
        let _ = home.covers      // 刚同步过来的：拍好了跟着换
        Color.clear
            .overlay { if let i = UIImage(contentsOfFile: home.box.shot(thing.id).path(percentEncoded: false)) { Filled(image: i) } }
            .clipped()
    }
}

/// 一张图铺满、多的裁掉。自己就这么大，不往外溢：
/// 拿 scaledToFill 铺的图，画面是裁了，占的地方还是整张那么大，会盖住旁边的东西（点不到、顶栏的模糊也跟着铺出去）
struct Filled: View {
    let image: UIImage

    var body: some View {
        Canvas { ctx, size in
            let w = image.size.width, h = image.size.height
            guard w > 0, h > 0 else { return }
            let k = max(size.width / w, size.height / h)
            ctx.draw(Image(uiImage: image), in: CGRect(x: (size.width - w * k) / 2, y: (size.height - h * k) / 2, width: w * k, height: h * k))
        }
    }
}

/// 应用卡片的封面：从有东西的地方开始摆，不把字切成两半。底是一整片颜色、东西又不多的，整块缩进来摆在中间；东西满满一屏的，从最上面开始
struct Face: View {
    let image: UIImage
    @State private var found: Found?

    nonisolated struct Found: Equatable, Sendable { var top, bottom: Double; var r, g, b: Double }      // 东西从哪儿到哪儿（0 到 1）、底色

    var body: some View {
        Canvas { ctx, size in
            let w = image.size.width, h = image.size.height
            guard w > 0, h > 0, let f = found else { return }
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: f.r, green: f.g, blue: f.b)))
            let pad = 14.0, high = (f.bottom - f.top) * h, full = size.width / w
            let k = high * full + pad * 2 <= size.width * 1.1 ? min(full, (size.height - pad * 2) / max(high, 1)) : full      // 不太高的：整块放得下
            let y = k * high + pad * 2 <= size.height ? (size.height - k * high) / 2 - f.top * h * k : pad - f.top * h * k
            ctx.draw(Image(uiImage: image), in: CGRect(x: (size.width - w * k) / 2, y: min(y, f.top * h * k < pad ? 0 : y), width: w * k, height: h * k))
        }
        .task(id: ObjectIdentifier(image)) {
            let i = image
            found = await Task.detached { Face.look(i) }.value
        }
    }

    /// 缩小了看一遍：四角差不多一个颜色，就当那是底；从上往下、从下往上找第一行跟底不一样的
    nonisolated static func look(_ image: UIImage) -> Found {
        let w = 60, h = 130, all = Found(top: 0, bottom: 1, r: 0.5, g: 0.5, b: 0.5)
        guard let cg = image.cgImage, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return all }
        c.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let raw = c.data else { return all }
        let px = Array(UnsafeRawBufferPointer(start: raw, count: w * h * 4))
        func at(_ x: Int, _ y: Int) -> [Int] { (0..<3).map { Int(px[(y * w + x) * 4 + $0]) } }
        func far(_ a: [Int], _ b: [Int]) -> Int { zip(a, b).map { abs($0 - $1) }.reduce(0, +) }
        let base = at(1, 1), corners = [at(w - 2, 1), at(1, h - 2), at(w - 2, h - 2)]
        let tone = Found(top: 0, bottom: 1, r: Double(base[0]) / 255, g: Double(base[1]) / 255, b: Double(base[2]) / 255)
        guard corners.allSatisfy({ far($0, base) < 30 }) else { return tone }
        let rows = (0..<h).filter { y in (1..<w - 1).contains { far(at($0, y), base) > 40 } }
        guard let a = rows.first, let b = rows.last else { return tone }
        return Found(top: Double(max(a - 1, 0)) / Double(h), bottom: Double(min(b + 2, h)) / Double(h), r: tone.r, g: tone.g, b: tone.b)
    }
}

/// 铺在聊天后面的
struct Backdrop: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    @Environment(\.accessibilityReduceMotion) private var still      // 手机开了「减弱动态效果」就停

    var body: some View {
        if let t = home.thing(home.look.scene) {
            Group {
                if home.off.contains(.motion) || still { Still(thing: t) } else { Web(thing: t, paint: paint).id(t.id) }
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
    @State private var binning: Thing?      // 要删：先问一声
    @State private var spot = UUID()      // 同一个应用在聊天里有好几张卡：各自放大、各自缩回

    var body: some View {
        Button { Talk.hideKeyboard(); home.play(thing, from: "card.\(thing.id).\(spot)") } label: {      // 先收起键盘：关了应用回来不会又弹出来、把卡片挤到输入框底下
            VStack(alignment: .leading, spacing: 8) {
                LinearGradient(colors: paint.ground.map(\.color), startPoint: .top, endPoint: .bottom).frame(height: tall)
                    .overlay {
                        let _ = home.covers      // 重拍过：跟着换
                        if let i = UIImage(contentsOfFile: home.box.shot(thing.id).path(percentEncoded: false)) { Face(image: i) }
                    }
                    .clipShape(.rect(cornerRadius: 22))
                    .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(Color(.separator), lineWidth: 0.5) }
                    .zoomSource("card.\(thing.id).\(spot)")
                Text(thing.name).font(.ui(.subheadline)).lineLimit(1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(Press(depth: 0.97))
        .accessibilityElement(children: .ignore).accessibilityLabel(thing.name).accessibilityAddTraits(.isButton)
        .contextMenu { Button("删除", systemImage: "trash", role: .destructive) { binning = thing } }
        .askDelete($binning, title: { String(localized: "删除「\($0.name)」？") }, message: { home.deleteNote($0) }) { home.bin($0) }
    }
}

struct Play: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    let thing: Thing
    @State private var spot: String?      // 从哪个图标、卡片放大出来的：打开那一刻定下，中途换了的话整页会重画
    @State private var was: Int?      // 打开时它的数据改过几回

    init(thing: Thing, zoom: String?) {
        self.thing = thing
        _spot = State(initialValue: zoom)
    }

    var body: some View {
        NavigationStack {
            Web(thing: thing, paint: paint).ignoresSafeArea(home.playFull ? .all : .container)
                .modifier(Asks())      // 游戏全屏盖在聊天上面：要她确认的就在这里问
                .background { Plug.inside(thing, paint).ground[1].color.ignoresSafeArea() }      // 小应用里面是它自己的样子：白底（深色是黑底），不铺主题的壁纸和颜色
                .navigationTitle(thing.name).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { home.playing = nil } } }
                .toolbar(home.playFull ? .hidden : .visible, for: .navigationBar)
                .overlay(alignment: .topTrailing) { if home.playFull { closer } }
        }
        .alert("未能保存数据", isPresented: Binding { home.unsavedApp != nil } set: { if !$0 { home.unsavedApp = nil } }) { Button("好") {} } message: {
            Text("「\(home.unsavedApp ?? "")」的更改未能写入本机，请检查存储空间。有可用空间后会自动保存，在此之前退出 App 会丢失这些更改。")
        }
        .alert("通知未开启", isPresented: Binding { home.mutedApp } set: { home.mutedApp = $0 }) {
            Button("前往设置") { if let u = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(u) } }
            Button("好", role: .cancel) {}
        } message: { Text("到时间后不会收到提醒。") }
        .alert("未能设置提醒", isPresented: Binding { home.unrungWhy != nil } set: { if !$0 { home.unrungWhy = nil } }) { Button("好") {} } message: { Text(home.unrungWhy ?? "") }
        .statusBarHidden(home.playFull)
        .persistentSystemOverlays(home.playFull ? .hidden : .automatic)
        .zoomTarget(spot)      // 从点的那个图标放大出来
        .interactiveDismissDisabled()      // 放大转场自带「往下一拉就收起」：应用里到处要滑，一滑就退出不行，只认关闭按钮
        .onAppear { home.playUp = true; if was == nil { was = home.stash.edits[thing.root, default: 0] } }
        .onDisappear { if let was, home.stash.edits[thing.root, default: 0] != was { home.reshoot(thing.root) } }
        .onDisappear { home.playFull = false; Spin.set(.portrait) }      // 关掉游戏：回竖屏、回到有标题栏
    }

    /// 全屏时留的关闭按钮
    private var closer: some View {
        Button { home.playing = nil } label: {
            Image(systemName: "xmark").font(.ui(.footnote).weight(.semibold)).frame(width: 32, height: 32).glassEffect(in: .circle)
        }
        .buttonStyle(.plain)
        .frame(width: 44, height: 44)
        .padding(8)
        .accessibilityLabel("关闭")
    }
}

/// 转屏：平常只竖着；正在玩的游戏要横屏时才放开（iPad 一直随意）
final class Spin: NSObject, UIApplicationDelegate {
    static var now: UIInterfaceOrientationMask = .portrait

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        UIDevice.current.userInterfaceIdiom == .pad ? .all : Spin.now
    }

    /// 系统说哪个窗口被划掉了（睡着时划掉的，下次打开才说）。iPad 上关掉多开的一个窗口也走这里，不算
    func application(_ application: UIApplication, didDiscardSceneSessions sceneSessions: Set<UISceneSession>) {
        if UIDevice.current.userInterfaceIdiom == .phone { Comeback.discarded = true }      // 只管这一次打开：说晚了的不能留到下回，不然下回系统关的也当成划掉的
    }

    static func mask(_ s: String) -> UIInterfaceOrientationMask? {
        switch s {
        case "landscape": .landscape
        case "portrait": .portrait
        case "auto": .allButUpsideDown
        default: nil
        }
    }

    static func set(_ m: UIInterfaceOrientationMask) {
        guard m != now else { return }
        now = m
        guard UIDevice.current.userInterfaceIdiom != .pad else { return }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for w in scene.windows {
                var vc = w.rootViewController
                while let v = vc { v.setNeedsUpdateOfSupportedInterfaceOrientations(); vc = v.presentedViewController }
            }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: m == .allButUpsideDown ? .portrait : m)) { _ in }
        }
    }
}

extension Home {
    /// 叫这个名字的。现成应用中英文两个名字是同一个：说「记账」也找得到装成 Budget 的
    func made(_ name: String) -> Thing? { things.last { $0.name == name } ?? Preset.other(name).flatMap { o in things.last { $0.name == o }.flatMap { stock($0) ? $0 : nil } } }
    /// 这个小程序头一版是什么时候做的
    func first(_ root: Int) -> Date { things.filter { $0.root == root }.map(\.date).min() ?? .now }
    func thing(_ scene: String?) -> Thing? { scene.flatMap { s in things.first { "#\($0.id)" == s } } }

    /// 每件最新的那一版，最近动过的在前
    var newest: [Thing] {
        var seen = Set<Int>()
        return things.reversed().filter { seen.insert($0.root).inserted }
    }
    /// 小程序，最近动过的在前
    var apps: [Thing] { newest.filter { !$0.scene } }

    /// 样子里写的是背景的名字，换成它现在这一版。copy：用到聊天里的图就拷一份（删了那句，背景也还在）；只是预览的不拷
    /// at：是哪句里摆出来的，「最近那张」照那时候算
    func fixed(_ l: Look, copy: Bool = true, at: Bubble? = nil) -> Look {
        var l = l
        if let s = l.scene, s != "none", let t = made(s) { l.scene = "#\(t.id)" }
        if l.photo == "last" { l.photo = copy ? lastPicture(before: at) : lastPhoto(before: at) }      // 对方最近发的那张图；没有就不动照片
        if l.photo == "drawn" { l.photo = copy ? lastDrawn(before: at).flatMap(picture).flatMap { keepPicture($0) } : lastDrawn(before: at) }
        if l.photo == "none", look.photo == nil { l.photo = nil }
        return l
    }

    /// parts：配套的文件照这一份，不看写到一半的草稿（对方自己改代码时）
    /// carry：换回以前的一版时，连那一版用的资料一起换回去
    func make(_ d: [String: Any], parts: [String: String]? = nil, carry past: String?? = .none) async -> String {
        let name = (d["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "没写名字" }
        let old = things.last { $0.name == name }      // 只认一模一样的名字：自己做一个 Budget，不能盖掉现成的「记账」
        // 退回以前的版本：整套换回去，不用凭记忆重写
        if let raw = d["back"] {
            guard let n = (raw as? Int) ?? (raw as? String).flatMap({ Int($0) }), n > 0 else { return "back 要写正整数：1 是上一版" }
            guard let old else { return "还没有叫「\(name)」的" }
            let older = things.filter { $0.root == old.root && $0.id != old.id }.sorted { $0.date > $1.date }
            guard n <= older.count else { return older.isEmpty ? "「\(name)」只有这一版，没有更早的" : "「\(name)」往前只有 \(older.count) 版" }
            let v = older[n - 1]
            let r = await restore(v, as: old)
            guard r.hasPrefix("做好了") else { return r }
            return "做好了，退回到 " + v.date.formatted(.ai.month().day().hour().minute()) + " 那一版。刚才那版还留着，back 写 1 能换回来"
        }
        // 拆开的文件：上一版的接着用，这次写了的换掉或者加上
        var files = parts ?? draftFiles[name] ?? old.map { box.read($0.id) } ?? [:]
        let given = d["files"] as? [[String: Any]] ?? []
        for f in given {
            guard let p = f["path"] as? String, let c = f["content"] as? String else { return "files 每个都要写 path 和 content" }
            guard Box.okPath(p) else { return "文件名「\(p)」不行：只能用字母数字和 - _ . /，后缀是 " + Box.kinds.keys.sorted().joined(separator: "、") }
            files[p] = c
        }
        for p in d["remove_files"] as? [String] ?? [] { files[p] = nil }
        guard files.count <= 40, files.values.reduce(0, { $0 + $1.utf8.count }) <= 8_000_000 else { return "拆开的文件最多 40 个、一共 8MB" }
        var html = d["html"] as? String ?? ""
        let edits = d["edits"] as? [[String: Any]] ?? []
        let icon: String? = (d["icon"] as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { i in
            AppGlyph.isSymbol(i) ? i : AppGlyph.isEmoji(i) ? String(i.prefix(2)) : nil      // 线条图标名（最好），或者一个 Emoji
        }
        let tint = (d["color"] as? String).flatMap { RGB($0) == nil ? nil : $0 }
        // 只换图标：不出新版本
        if html.isEmpty, edits.isEmpty, given.isEmpty, d["remove_files"] == nil, let old, icon != nil || tint != nil {
            setIcon(old.root, icon: icon ?? old.icon, tint: tint ?? old.tint)
            return "换好了「\(name)」的图标"
        }
        if html.isEmpty {
            guard let base = drafts[name] ?? old.flatMap({ try? String(contentsOf: box.page($0.id), encoding: .utf8) }) else { return "还没有叫「\(name)」的，先把 html 写全" }
            html = base
            if edits.isEmpty && given.isEmpty && d["remove_files"] == nil { return "没写要改什么" }
        }
        for e in edits {
            guard let a = e["old"] as? String, !a.isEmpty, let b = e["new"] as? String else { return "每处都要写 old 和 new，都没改" }
            let file = (e["file"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            var text = file.map { files[$0] ?? "" } ?? html
            if let file, files[file] == nil { return "没有「\(file)」这个文件，都没改" }
            let n = text.components(separatedBy: a).count - 1
            if n != 1 { return "这段在\(file.map { "「\($0)」" } ?? "原文")里有 \(n) 处，要正好一处，都没改：\(a.prefix(80))" }
            text = text.replacingOccurrences(of: a, with: b)
            if let file { files[file] = text } else { html = text }
        }
        let id = UserDefaults.standard.integer(forKey: "thing") + 1
        UserDefaults.standard.set(id, forKey: "thing")
        var carry: String? = past ?? old?.carry
        if let c = (d["carry"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !c.isEmpty {
            guard !gripsOff.contains(.readCarried) else { return "「读带过来的数据」关着，倒不进去。对方想要就先用 set_switch 打开" }
            guard let found = hold.near(c) else { return "没有叫「\(c)」的带过来的数据。" + carriedBrief }
            guard found.text else { return "「\(found.name)」不是文字，现在读不了" }
            guard granted("carried", found.id) else { return asking(found.about, kind: "carried", id: found.id) }
            guard found.size <= Carried.inPage else { return "「\(found.name)」太大（超过 2MB），应用一次装不下，现在还倒不进去" }
            carry = found.id
        }
        let t = Thing(id: id, root: old?.root ?? id, name: name, scene: (d["kind"] as? String).map { $0 == "background" } ?? old?.scene ?? false, date: .now, carry: carry, icon: icon ?? old?.icon, tint: tint ?? old?.tint, uid: old == nil ? UUID().uuidString : old?.uid, called: old?.called, based: old?.based)
        if let old, !old.scene, t.scene, await contents(old) == nil { return Stash.notMoved }      // 应用改成背景：早先存在浏览器里的先搬过来，待会儿要冻住一份
        do {
            try FileManager.default.createDirectory(at: box.home, withIntermediateDirectories: true)
            try html.write(to: box.page(id), atomically: true, encoding: .utf8)
            for (p, c) in files {
                let u = box.files(id).appending(path: p)
                try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                try c.write(to: u, atomically: true, encoding: .utf8)
            }
        } catch { return "手机没地方存了" }
        let (oops, shot, _) = await Plug.trial(t, Paint(look, dark: Home.darkNow), stash,
                                            data: false, carry: false)      // 试跑一律用空的：报错原样回给 AI，不能夹带真数据
        if Task.isCancelled {      // 试跑的时候对方点了停：这次改的不留，免得混进下一次；头一回做的留着草稿，说接着做还接得上
            if old == nil { drafts[name] = html; draftFiles[name] = files }
            try? FileManager.default.removeItem(at: box.page(id))
            try? FileManager.default.removeItem(at: box.files(id))
            return "对方叫停了，这次没存"
        }
        if things.last(where: { one in old.map { one.root == $0.root } ?? (one.name == name) })?.id != old?.id {      // 试跑的时候又交了一版（对方在代码页存了、从推荐里装了，或者反过来）：不拿照旧底稿改的盖过去
            try? FileManager.default.removeItem(at: box.page(id))
            try? FileManager.default.removeItem(at: box.files(id))
            return "试跑的时候它又有了新的一版，这次没存。看看现在的再改"
        }
        if !oops.isEmpty {
            if parts == nil { (drafts[name], draftFiles[name]) = (html, files) }      // 对方自己改的没跑通：AI 写到一半的草稿不动
            try? FileManager.default.removeItem(at: box.page(id))
            try? FileManager.default.removeItem(at: box.files(id))
            return "跑起来有错，还没给对方：\n" + oops.joined(separator: "\n") + "\n改好再来，只改几处就写 edits"
        }
        if parts == nil { drafts[name] = html }
        try? shot?.pngData()?.write(to: box.shot(id))
        if let old, !old.scene, t.scene, !stash.freeze(t.root, stash.state(t.root)) { return "手机没地方存了" }      // 应用改成背景：这一刻记着的冻住一份
        guard keepThings({ $0.append(t) }) else { return "手机没地方存了" }
        drafts[name] = nil
        draftFiles[name] = nil
        if !stash.peek(t.root).isEmpty { reshoot(t.root) }      // 里面已经有东西的：试跑是空着拍的，照真的再拍一张
        if old != nil { quiet(t.root, html: html, files: files) }
        if let c = carry.flatMap({ id in hold.all().first { $0.id == id } }) { hold.mark(c, used: name) }
        return t.scene ? "做好了，跑起来没报错。要铺上就用 change_look，scene 写「\(name)」" : "做好了，跑起来没报错，聊天里已经摆出来了，对方点开就能用" + (old == nil ? "" : "。改之前那版留着：对方觉得不如原来，你用 back 退回，或者对方在作品详情的「历史版本」里选")
    }

    /// 这一版不往小组件上放了：上一版那条摘掉
    func quiet(_ root: Int, html: String, files: [String: String]) {
        if !html.contains("widget"), !files.values.contains(where: { $0.contains("widget") }) { note(root, title: "", value: "") }
    }

    /// 屏幕上这会儿是不是深色（外观里定死了深浅的，不看系统的）
    static var darkNow: Bool {
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        return (window?.rootViewController?.traitCollection ?? .current).userInterfaceStyle == .dark
    }

    /// 里面的数据变了：照现在的样子在底下跑一下，聊天里那张卡片重拍，小组件上那一条也跟着换（AI 替人记了一笔，应用没开着，不跑就不会换）。
    /// 只给人看，报错和画面都不回给 AI；连着改几次只跑最后一次
    func reshoot(_ root: Int, after wait: Duration = .milliseconds(500)) {
        shooting[root]?.cancel()
        let before = shotLine
        let job = Task {
            try? await Task.sleep(for: wait)
            await before?.value      // 头一回同步会一下来几十个：一张一张拍，不一起开几十个网页
            guard !Task.isCancelled, let t = things.last(where: { $0.root == root }) else { return }
            let page = box.page(t.id), bare = !Backup.exists(box.shot(t.id))      // 刚从别的设备过来的：还没有封面
            guard bare || !t.scene else { return }
            guard await Task.detached(operation: { (try? String(contentsOf: page, encoding: .utf8)).map { bare || !$0.contains("/lib/") } == true }).value, !Task.isCancelled else { return }      // 用引擎的游戏：封面就是开头那一屏，有了就不为它再跑一遍
            let was = stash.peek(root), had = Board.glance.notes[String(root)]
            let (oops, shot, said) = await Plug.trial(t, Paint(look, dark: Home.darkNow), stash, data: true)
            guard !Task.isCancelled, things.last(where: { $0.root == root })?.id == t.id, t.scene || stash.peek(root) == was else { return }      // 跑着的时候又变了：这份作废，改的那头会再叫一次
            if let said, Board.glance.notes[String(root)] == had { note(root, title: said.title, value: said.value, later: said.later) }
            guard oops.isEmpty, let d = shot?.pngData() else { return }
            try? d.write(to: box.shot(t.id), options: .atomic)
            covers += 1
        }
        (shooting[root], shotLine) = (job, job)
    }

    /// 对方自己改了代码：配套的文件照正用着的这版，不拿 AI 没跑通的草稿
    func rewrite(_ t: Thing, html: String) async -> String {
        await make(["name": t.name, "kind": t.scene ? "background" : "page", "html": html], parts: things.last { $0.root == t.root }.map { box.read($0.id) } ?? [:])
    }

    /// 换回以前的一版：页面和拆开的文件整套换回去
    @discardableResult func restore(_ v: Thing, as now: Thing) async -> String {
        guard let html = try? String(contentsOf: box.page(v.id), encoding: .utf8) else { return "那一版找不到了" }
        let then = box.read(v.id), current = made(now.name).map { box.read($0.id) } ?? [:]
        let draft = drafts[now.name], draftParts = draftFiles[now.name]
        draftFiles[now.name] = nil
        let r = await make(["name": now.name, "kind": v.scene ? "background" : "page", "html": html,      // 那一版当时是背景还是应用，照那一版的
                            "files": then.map { ["path": $0.key, "content": $0.value] as [String: Any] },
                            "remove_files": current.keys.filter { then[$0] == nil }], carry: .some(v.carry))
        if !r.hasPrefix("做好了"), things.contains(where: { $0.root == now.root }) { drafts[now.name] = draft; draftFiles[now.name] = draftParts }      // 没换成：写到一半的草稿原样留着
        return r
    }

    /// told：别的设备上删的
    func bin(_ t: Thing, told: Bool = false) {
        let gone = things.filter { $0.root == t.root }, stock = preset(t)?.name
        let shun = stock.map { Sync.apps.contains($0) } == true, was = Sync.shunned
        if shun, let stock { Sync.shunned.append(stock) }      // 别的设备上还有数据：这台不自己装回来。先记下再删
        if !told, syncs(t), let u = t.uid.flatMap(UUID.init(uuidString:)) { Sync.toss(.work, [u]) }      // 自己做的：几台都删
        guard keepThings({ $0.removeAll { $0.root == t.root } }) else {
            if shun { Sync.shunned = was }
            if let u = t.uid { Sync.tossed.removeAll { $0 == Sync.Kind.work.rawValue + u } }
            return
        }
        for one in gone {
            try? FileManager.default.removeItem(at: box.page(one.id))
            try? FileManager.default.removeItem(at: box.shot(one.id))
            try? FileManager.default.removeItem(at: box.files(one.id))
        }
        shooting[t.root]?.cancel()
        for n in Set(gone.map(\.name)) { (drafts[n], draftFiles[n]) = (nil, nil) }      // 没跑通的草稿也不留，AI 读不到了
        let trash = box.home.deletingLastPathComponent().appending(path: "trash")
        for u in (try? FileManager.default.contentsOfDirectory(at: trash, includingPropertiesForKeys: nil)) ?? [] where u.lastPathComponent.hasPrefix("data-\(t.root)-") { try? FileManager.default.removeItem(at: u) }      // AI 改它数据时留的那几份
        stash.drop(t.root)
        boardDrop(app: t.root)
        Task { await Notify.drop(app: t.root) }      // 番茄钟还在倒数就删了：到点不再响
    }
}

