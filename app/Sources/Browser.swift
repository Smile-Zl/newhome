import SwiftUI
import WebKit

/// 内置浏览器：在 Yowo 里看网页、登录网站。登录只留在这台手机上（单独一个网站数据仓，不进备份、不给 AI）。
/// 用户让 AI 看要登录的网页时，用登好的那份在后台打开，把那一页的字和画面给它；只看，不点、不填、不发
@Observable final class WebDesk: NSObject, WKNavigationDelegate, WKUIDelegate {
    static let shared = WebDesk()
    /// 登录存在哪：跟小程序的网页分开
    static let store = WKWebsiteDataStore(forIdentifier: UUID(uuidString: "6F3B1C52-8D0E-4C7A-9B1F-2A5D7E90C4B1")!)

    var title = ""
    var address = ""          // 正开着的网址，没开是空的
    var progress = 0.0
    var loading = false
    var back = false
    var ahead = false
    var trouble = ""
    @ObservationIgnored var stay: String?      // AI 点的这一下：只许待在这个网站，要去别处先拦下
    @ObservationIgnored private(set) var stopped: URL?
    @ObservationIgnored var chat: UUID?      // 在哪段对话里开的：别的对话里的 AI 看不到这一页
    private(set) var front: URL?      // 最上面那一层的网址：弹出来的登录小窗也算，地址栏写它，不写底下那页
    private(set) var covered = false      // 上面盖着小窗
    @ObservationIgnored private let asker = Popup()
    @ObservationIgnored private var popup: WKWebView?      // 登录弹出来的小窗口，盖在网页上
    @ObservationIgnored private(set) var wanted: URL?      // 最近要去的那个网址：没打开时「重试」用
    @ObservationIgnored private(set) lazy var view: WKWebView = make()

    private func make() -> WKWebView {
        let w = WKWebView(frame: .zero, configuration: WebDesk.config(WebDesk.store))
        w.navigationDelegate = self
        w.uiDelegate = self
        w.allowsBackForwardNavigationGestures = true
        for k in ["URL", "title", "estimatedProgress", "canGoBack", "canGoForward", "loading"] { w.addObserver(self, forKeyPath: k, context: nil) }      // 网页自己换地址（不重新载入）也要跟上；这个浏览器一直在，不用拆
        return w
    }

    nonisolated override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        Task { @MainActor [weak self] in self?.sync() }
    }

    static func config(_ store: WKWebsiteDataStore) -> WKWebViewConfiguration {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = store
        c.allowsInlineMediaPlayback = true
        c.mediaTypesRequiringUserActionForPlayback = .all
        return c
    }

    private func sync() {
        front = popup.map(\.url) ?? view.url      // 小窗刚弹出来、还没有网址：空着，不写底下那页的
        covered = popup != nil
        title = view.title ?? ""
        address = view.url.map(\.absoluteString).flatMap { $0 == "about:blank" ? nil : $0 } ?? ""
        (progress, loading, back, ahead) = (view.estimatedProgress, view.isLoading, view.canGoBack || popup != nil || !trouble.isEmpty && view.backForwardList.currentItem != nil, view.canGoForward)
    }

    // MARK: 去哪

    /// 输入的是网址就打开，别的当成要搜的字
    static func target(_ typed: String) -> URL? {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let bare = t.contains("://") ? t : "https://" + t
        if !t.contains(where: \.isWhitespace), let u = URL(string: bare), let h = u.host(), h.contains(".") || h == "localhost", ["http", "https"].contains(u.scheme?.lowercased() ?? "") {
            return Provider.inside(bare) ? u : Net.tidy(t)      // 外面的一律走加密的；自己家里的照写的来
        }
        var c = URLComponents(string: "https://www.bing.com/search")!
        c.queryItems = [URLQueryItem(name: "q", value: t)]
        return c.url
    }

    @ObservationIgnored private(set) var turned = 0      // 真换过几页
    @ObservationIgnored private var claim: (chat: UUID, nav: WKNavigation?)?      // 正要去的那一页是哪段对话里打开的：真换过去了才算它的
    @ObservationIgnored private var owners: [(item: WKBackForwardListItem, chat: UUID)] = []      // 前进后退里的每一页是哪段对话的
    /// in：在哪段对话里打开的。没换过去之前谁也不算：眼前还是上一页，可能是别的对话的。不写的（重试、换电脑版）还是原来那次的
    func go(_ u: URL, in one: UUID? = nil) {
        let who = one ?? claim?.chat
        if one != nil { chat = nil }
        trouble = ""
        closePopup()
        wanted = u
        view.customUserAgent = WebDesk.agent(u)
        let nav = view.load(URLRequest(url: u))
        claim = who.map { ($0, nav) }
    }

    /// 眼前这一页算这段对话的了（在这段里打开浏览器、点了「询问 AI」）：刷新、后退再回来还算它的
    func own(_ who: UUID) {
        chat = who
        claim = claim.map { (who, $0.nav) }
        note(who)
    }
    private func note(_ who: UUID) {
        let list = view.backForwardList
        guard let now = list.currentItem else { return }
        let all = list.backList + list.forwardList
        owners = owners.filter { o in all.contains { $0 === o.item } } + [(item: now, chat: who)]      // 前进后退里已经没有的不用记
    }

    static let desktop = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
    /// 这个网站要不要电脑版。小红书的手机网页只催着下 App，默认用电脑版
    static func wantsDesktop(_ site: String) -> Bool {
        let set = UserDefaults.standard.dictionary(forKey: "web.desktop") as? [String: Bool] ?? [:]
        return set[site] ?? (pad || site == "xiaohongshu.com" || site.hasSuffix(".xiaohongshu.com"))
    }
    private static let pad = UIDevice.current.userInterfaceIdiom == .pad      // iPad 上系统本来就给电脑版
    static let mobile = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1"
    static func agent(_ u: URL) -> String { wantsDesktop(Net.site(u.host() ?? "")) ? desktop : mobile }

    func switchDesktop() {
        guard let u = URL(string: address), let h = u.host() else { return }
        var set = UserDefaults.standard.dictionary(forKey: "web.desktop") as? [String: Bool] ?? [:]
        set[Net.site(h)] = !WebDesk.wantsDesktop(Net.site(h))
        UserDefaults.standard.set(set, forKey: "web.desktop")
        go(u)
    }

    // MARK: 去过哪、哪些网站让 AI 看

    /// 用户自己在浏览器里开过的网站，最近的在前：这些可能登录过，AI 要看得先问
    static var visited: [String] {
        get { UserDefaults.standard.stringArray(forKey: "web.visited") ?? [] }
        set { UserDefaults.standard.set(Array(newValue.prefix(300)), forKey: "web.visited") }
    }
    /// 同意过让 AI 用登录看的：「哪个 AI|网站」。换了一家、换了中转要重新问
    static var opened: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "web.sites") ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: "web.sites") }
    }

    /// 一个网站：主机名，写了端口的带上端口
    nonisolated static func site(_ u: URL) -> String { Net.site(u.host() ?? "") + (u.port.map { [80, 443].contains($0) ? "" : ":\($0)" } ?? "") }

    /// 给 AI 看、替它翻页之前：浏览器那一页收着的话，垫到窗口最底下，不然网页会被系统按住不动
    func settle() {
        guard view.window == nil, let w = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
        view.autoresizingMask = []
        view.frame = CGRect(x: 0, y: 0, width: min(w.bounds.width, 480), height: w.bounds.height)
        w.insertSubview(view, at: 0)
        view.accessibilityElementsHidden = true
    }

    /// AI 要点一下之前：只许待在这个网站
    func guardSite(_ site: String?) { stay = site; stopped = nil }

    func goBack() {
        if popup != nil { closePopup(); sync() }
        else if !trouble.isEmpty, let now = view.backForwardList.currentItem {      // 新的没打开：底下还是原来那一页，退回它
            (trouble, claim, chat) = ("", nil, owners.last { $0.item === now }?.chat)
            sync()
        } else { view.goBack() }
    }
    private func closePopup() { popup?.stopLoading(); popup?.removeFromSuperview(); popup = nil }

    // MARK: 网页那边来的

    func webView(_ w: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let u = action.request.url else { return .cancel }
        let s = u.scheme?.lowercased() ?? ""
        if ["http", "https", "about", "blob", "data"].contains(s) {
            if let stay, w === view, action.targetFrame?.isMainFrame != false, s.hasPrefix("http"), WebDesk.site(u) != stay { stopped = u; return .cancel }      // 先拦下，问过再去
            if action.targetFrame?.isMainFrame == true, s.hasPrefix("http"), w === view, action.request.httpMethod == "GET", w.customUserAgent != WebDesk.agent(u) {      // 点着点着换了网站：电脑版、手机版跟着换（交表单的那一下不拦，拦了填的就没了）
                go(u)
                return .cancel
            }
            return .allow
        }
        return .cancel      // 网页想拉起别的 App：不去，人还在看这一页
    }

    func webView(_ w: WKWebView, didCommit navigation: WKNavigation!) {
        if w === view {
            trouble = ""
            turned += 1
            let now = view.backForwardList.currentItem
            if let c = claim, c.nav === navigation { (chat, claim) = (c.chat, nil) }
            else if let now, let had = owners.last(where: { $0.item === now }) { (chat, claim) = (had.chat, nil) }      // 前进、后退、重新载入：回到那一页原来的归属
            if let chat { note(chat) }      // 点链接过来的：跟着上一页
        }
        sync()
    }

    func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) {
        sync()
        if w === view, let u = w.url, u.host() != nil { let s = WebDesk.site(u); WebDesk.visited = [s] + WebDesk.visited.filter { $0 != s } }
    }

    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        let e = e as NSError
        guard e.code != NSURLErrorCancelled, !(e.domain == "WebKitErrorDomain" && e.code == 102) else { return }      // 换了一页、被上面拦下的，不算打不开
        guard w === view else {      // 弹出来的小窗没打开：还是空的就收掉它，底下那页不动
            if w === popup {
                if w.backForwardList.currentItem == nil { closePopup() }
                sync()
                Home.shared?.flash(String(localized: "无法打开此网页"))
            }
            return
        }
        if let u = e.userInfo[NSURLErrorFailingURLErrorKey] as? URL { wanted = u }      // 「重试」要去的是没打开的这一页，不是上一页
        trouble = e.code == NSURLErrorNotConnectedToInternet ? String(localized: "未连接网络，请检查网络后重试") : String(localized: "无法打开此网页")
        sync()
    }

    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { w.reload() }

    /// 打不开的东西（压缩包、安装包这些）不往手机里存，说一声
    func webView(_ w: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if response.canShowMIMEType { return .allow }
        if response.isForMainFrame { Home.shared?.flash(String(localized: "无法在此打开该文件，请使用 Safari 浏览器")) }
        return .cancel
    }

    /// 要开新窗口的：点链接开的就在这一页开；网页自己弹的（多半是登录）盖一层小窗口，登完它自己会关，后退也能关
    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures f: WKWindowFeatures) -> WKWebView? {
        guard action.navigationType != .linkActivated else {
            if let u = action.request.url, u.scheme?.lowercased().hasPrefix("http") == true { w.load(action.request) }
            return nil
        }
        closePopup()
        let p = WKWebView(frame: view.bounds, configuration: c)
        p.customUserAgent = w.customUserAgent
        p.navigationDelegate = self
        p.uiDelegate = self
        p.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(p)
        popup = p
        sync()
        return p
    }

    func webViewDidClose(_ w: WKWebView) { if w === popup { closePopup(); sync() } }

    // 网页弹的「确定吗」：人开着浏览器才弹（收着的时候 AI 在看，没人点）
    private var shown: Bool { Home.shared?.browsing == true }
    func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        if shown { _ = await asker.ask(.tell, w.url.map(WebDesk.site) ?? "", message) }
    }
    func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        guard shown else { return false }
        return await asker.ask(.sure, w.url.map(WebDesk.site) ?? "", message) != nil
    }
    func webView(_ w: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? {
        guard shown else { return nil }
        return await asker.ask(.type, w.url.map(WebDesk.site) ?? "", prompt, preset: defaultText ?? "")
    }
}

// MARK: 给 AI 看

/// 后台打开一页，等它画完，把字和画面拿出来
final class WebReader: NSObject, WKNavigationDelegate {
    struct Page { var title = "", url = "", text = "", asksLogin = false, filled = false, shot: Data? = nil, cut = false }
    private var done = false
    private var only: String?      // 带着登录时只许待在这个网站：网页想把它带去别处就停
    private(set) var moved: URL?
    static let lab = ProcessInfo.processInfo.arguments.contains("-chatFirst")      // 自动测试的网页在本机上

    func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) { done = true }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { done = true }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { if (e as NSError).code != NSURLErrorCancelled { done = true } }
    func webView(_ w: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let u = action.request.url, ["http", "https", "about", "blob", "data"].contains(u.scheme?.lowercased() ?? "") else { return .cancel }
        if Provider.inside(u.absoluteString), !WebReader.lab { return .cancel }      // 不替网页去敲家里局域网的门
        if !WebReader.lab, let h = u.host(), u.scheme?.hasPrefix("http") == true, await Task.detached(operation: { Net.resolvesInside(h) }).value { return .cancel }      // 名字看着正常、解析到家里的也不去：中途跳过去的一样拦
        if let only, action.targetFrame?.isMainFrame != false, u.scheme?.hasPrefix("http") == true, WebDesk.site(u) != only { moved = u; done = true; return .cancel }
        return .allow
    }

    static func tidy(_ s: String) -> URL? { lab && Provider.inside(s) ? URL(string: s) : Net.tidy(s) }

    /// login：用登好的那份；不用就开一份空白的，什么都不带、看完就没
    static func open(_ u: URL, login: Bool, picture: Bool) async -> (page: Page?, moved: URL?) {
        if !lab, let h = u.host(), await Task.detached(operation: { Net.resolvesInside(h) }).value { return (nil, nil) }
        let reader = WebReader(), desk = WebDesk.wantsDesktop(Net.site(u.host() ?? ""))
        let w = WKWebView(frame: CGRect(x: 0, y: 0, width: desk ? 1100 : 390, height: desk ? 1500 : 1600), configuration: WebDesk.config(login ? WebDesk.store : .nonPersistent()))
        reader.only = login ? WebDesk.site(u) : nil
        w.navigationDelegate = reader
        w.customUserAgent = WebDesk.agent(u)
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.insertSubview(w, at: 0)      // 垫在最底下：不在窗口里的网页，脚本会被系统按住
        w.accessibilityElementsHidden = true
        defer { w.stopLoading(); w.removeFromSuperview() }
        w.load(URLRequest(url: u, timeoutInterval: 20))
        for _ in 0..<200 where !reader.done { try? await Task.sleep(for: .milliseconds(100)); if Task.isCancelled { return (nil, nil) } }
        if let to = reader.moved { return (nil, to) }
        // 内容多半是脚本后来画的：字数不再长了才拿，最多再等 6 秒
        var last = -1, still = 0
        for _ in 0..<12 where still < 2 {
            try? await Task.sleep(for: .milliseconds(500))
            if Task.isCancelled { return (nil, nil) }
            let n = await text(w)?.text.count ?? 0
            still = n == last && n > 0 ? still + 1 : 0
            last = n
        }
        if let to = reader.moved { return (nil, to) }
        guard var p = await text(w) else { return (nil, nil) }
        if picture, !p.asksLogin { p.shot = await snap(w) }
        return (p, nil)
    }

    nonisolated private final class Once: @unchecked Sendable { var gone = false }      // 只在主线程上碰
    /// 网页卡死了也不跟着等：最多几秒
    private static func within<T: Sendable>(_ seconds: Double, _ start: (@escaping @MainActor (T?) -> Void) -> Void) async -> T? {
        await withCheckedContinuation { (c: CheckedContinuation<T?, Never>) in
            let once = Once()
            let end: @MainActor (T?) -> Void = { v in if !once.gone { once.gone = true; c.resume(returning: v) } }
            start(end)
            Task { try? await Task.sleep(for: .seconds(seconds)); end(nil) }
        }
    }

    static func snap(_ w: WKWebView) async -> Data? {
        let c = WKSnapshotConfiguration()
        c.snapshotWidth = NSNumber(value: min(Double(w.bounds.width), 800))      // 从拍的时候就收小，不先攒一张大的
        let image: UIImage? = await within(6) { end in w.takeSnapshot(with: c) { image, _ in end(image) } }
        return image?.jpegData(compressionQuality: 0.8)
    }

    // MARK: 翻页、点开

    /// 页面上那个要点的：标签是什么字、是不是链接、链到哪、在不在表单里
    struct Target { var label = "", href = "", link = false, form = false }

    /// 随便点的：翻页、展开、目录，还有点开同一个网站的另一页。会留下痕迹的（点赞、关注、提交、退出……）要先问
    static func free(_ t: Target, on site: String) -> Bool {
        let s = t.label.lowercased().filter { !$0.isWhitespace }, h = t.href.lowercased()
        let bad = ["赞", "喜欢", "收藏", "关注", "评论", "回复", "转发", "分享", "发布", "发送", "提交", "确认", "购买", "支付", "下单", "购物车", "充值", "打赏", "投票", "删除", "注销", "退出", "登出", "拉黑", "举报", "签到", "领取",
                   "like", "follow", "comment", "reply", "post", "submit", "buy", "pay", "order", "delete", "logout", "signout", "vote", "subscribe"]
        if t.form || ["logout", "signout", "delete", "unsubscribe"].contains(where: h.contains) { return false }
        var page = false
        if t.link, let u = URL(string: t.href), u.scheme?.hasPrefix("http") == true {
            guard WebDesk.site(u) == site else { return false }      // 去别的网站：问
            page = true
        }
        let turn = /^[‹›«»<>←→]*((上|下|前|后)(一|1)?(页|章|节|回|篇|集|话|张)|(上|下)一(页|章|节|回|篇|集|话|张|个|条|首|部|则).{0,2}|首页|末页|尾页|目录|章节.{0,4}|继续阅读|阅读全文|查看全文|全文|展开.{0,6}|收起|显示更多|加载更多|查看更多|更多|第.{1,8}(页|章|节|回|话|集)|[0-9]{1,5}|next.{0,10}|prev.{0,12}|(show|read|load|see|view)?more|continuereading|readmore|expand.{0,6})[‹›«»<>←→]*$/
        return s.wholeMatch(of: turn) != nil || page && !bad.contains(where: s.contains)
    }

    /// 找页面上写着这几个字、点得动的。字一模一样的先，再找包着的；记在这一层里，等问好了再点
    static func find(_ words: String, in w: WKWebView) async -> Target? {
        let js = """
        (() => {
          const want = \(JSON.write(["w": words])).w.replace(/\\s+/g, '');
          const name = e => (e.innerText || e.value || e.getAttribute('aria-label') || e.title || '').trim().replace(/\\s+/g, '');
          const all = [...document.querySelectorAll('a, button, [role=button], [role=link], [role=tab], input[type=button], input[type=submit], [onclick], li, span, div')].filter(e => {
            const r = e.getBoundingClientRect(), n = name(e);
            return n && n.length <= 80 && r.width > 3 && r.height > 3 && getComputedStyle(e).visibility !== 'hidden' && (e.matches('a, button, [role], input, [onclick]') || getComputedStyle(e).cursor === 'pointer');
          });
          const hit = all.filter(e => name(e) === want).pop() || all.filter(e => name(e).includes(want)).sort((a, b) => name(a).length - name(b).length)[0];
          if (!hit) return '';
          const e = hit.closest('a[href], button') || hit;
          window.__yowo = e;
          const f = e.closest('form');
          return JSON.stringify({ label: name(e), href: e.href || '', link: e.tagName === 'A' && !!e.href, form: !!f && (e.type === 'submit' || (e.tagName === 'BUTTON' && e.type !== 'button')) });
        })()
        """
        guard !words.isEmpty, let raw = await run(w, js), let d = JSON.read(raw) else { return nil }
        return Target(label: d["label"] as? String ?? "", href: d["href"] as? String ?? "", link: d["link"] as? Bool ?? false, form: d["form"] as? Bool ?? false)
    }

    /// 点刚才找到的那个，等它画完。点之前核对：还是问过的那个（字、链接都没变），变了就不点
    static func tap(_ t: Target, in w: WKWebView) async -> Bool {
        let check = JSON.write(["label": t.label, "href": t.href])
        let js = """
        (() => {
          const e = window.__yowo, want = \(check);
          if (!e || !e.isConnected) return '';
          const name = (e.innerText || e.value || e.getAttribute('aria-label') || e.title || '').trim().replace(/\\s+/g, '');
          if (name !== want.label || (e.href || '') !== want.href) return '';
          e.scrollIntoView({ block: 'center' });
          if (e.target === '_blank') e.removeAttribute('target');
          e.click();
          return 'ok';
        })()
        """
        guard await run(w, js) == "ok" else { return false }
        try? await Task.sleep(for: .milliseconds(500))
        for _ in 0..<100 where w.isLoading { try? await Task.sleep(for: .milliseconds(150)); if Task.isCancelled { return false } }
        var last = "", still = 0
        for _ in 0..<10 where still < 2 {
            try? await Task.sleep(for: .milliseconds(400))
            if Task.isCancelled { return false }
            let t = await text(w)?.text ?? ""
            still = t == last && !t.isEmpty ? still + 1 : 0
            last = t
        }
        return true
    }

    /// 往下（往上）翻一屏，回这一屏里看得见的字，和是不是到头了
    static func scroll(_ w: WKWebView, up: Bool) async -> (text: String, end: Bool)? {
        let js = """
        (() => {
          let box = document.scrollingElement;
          if (box.scrollHeight <= innerHeight + 10) box = [...document.querySelectorAll('*')].filter(e => e.scrollHeight > e.clientHeight + 50 && e.clientHeight > innerHeight / 2 && /auto|scroll/.test(getComputedStyle(e).overflowY)).sort((a, b) => b.clientHeight - a.clientHeight)[0] || box;
          const step = (box === document.scrollingElement ? innerHeight : box.clientHeight) * 0.85;
          box.scrollTop += \(up ? "-step" : "step");
          window.__yowoBox = box;
          return 'ok';
        })()
        """
        guard await run(w, js) == "ok" else { return nil }
        try? await Task.sleep(for: .milliseconds(800))      // 等它滚完、跟着加载出来的画好，字和画面才对得上
        let look = """
        (() => {
          const box = window.__yowoBox || document.scrollingElement;
          const end = \(up ? "box.scrollTop <= 2" : "box.scrollTop + (box === document.scrollingElement ? innerHeight : box.clientHeight) >= box.scrollHeight - 4");
          const walk = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT), out = [], r = document.createRange();
          while (walk.nextNode()) {
            const n = walk.currentNode;
            if (!n.textContent.trim() || n.parentElement.isContentEditable || n.parentElement.closest('script, style, noscript, textarea, select, [contenteditable]')) continue;
            r.selectNodeContents(n);
            const b = r.getBoundingClientRect();
            if (b.bottom > 0 && b.top < innerHeight && b.width > 0) out.push(n.textContent.trim());
          }
          return JSON.stringify({ text: out.join('\\n').slice(0, 12000), end });
        })()
        """
        guard let raw = await run(w, look), let d = JSON.read(raw) else { return nil }
        return (d["text"] as? String ?? "", d["end"] as? Bool ?? false)
    }

    /// 在单独的一层里跑一段脚本，网页自己的脚本改不了它；网页卡死了几秒就不等
    private static func run(_ w: WKWebView, _ js: String) async -> String? {
        await within(5) { end in w.evaluateJavaScript(js, in: nil, in: .defaultClient) { r in end((try? r.get()) as? String) } }
    }

    /// 只拿看得见的字，不拿填在框里的
    static func text(_ w: WKWebView) async -> Page? {
        let js = """
        (() => {
          const big = ['article', 'main', '[role=main]', '#noteContainer'].map(q => document.querySelector(q)).filter(Boolean).map(e => e.innerText.trim()).sort((a, b) => b.length - a.length)[0] || '';
          let all = document.body ? document.body.innerText.trim() : '';
          const boxes = [...document.querySelectorAll('[contenteditable=""],[contenteditable=true]')].map(e => e.innerText.trim()).filter(Boolean);
          const cut = s => boxes.reduce((a, b) => a.split(b).join(''), s);
          const filled = boxes.length > 0 || [...document.querySelectorAll('input:not([type=hidden]):not([type=submit]):not([type=button]):not([type=checkbox]):not([type=radio]),textarea')].some(e => e.offsetParent !== null && e.value);
          const seen = [...document.querySelectorAll('input[type=password]')].some(e => e.offsetParent !== null);
          return JSON.stringify({ title: document.title, url: location.href, text: cut(big.length > 200 ? big : all).slice(0, 200000), login: seen, filled });
        })()
        """
        guard let raw = await run(w, js), let d = JSON.read(raw) else { return nil }
        let t = (d["text"] as? String ?? "").replacing(/\n{3,}/, with: "\n\n")
        return Page(title: d["title"] as? String ?? "", url: d["url"] as? String ?? "", text: t, asksLogin: d["login"] as? Bool ?? false, filled: d["filled"] as? Bool ?? false, cut: (d["text"] as? String)?.utf16.count ?? 0 >= 200_000)
    }
}

extension Home {
    /// 打开浏览器：iPad 上在聊天右边，iPhone 上从底下升起
    func browse(_ u: URL?) {
        if let u { WebDesk.shared.go(u, in: id) } else { WebDesk.shared.own(id) }
        browsing = true
    }

    /// 问过一次就记住。写明只看内容
    private func mayRead(_ site: String) async -> Bool {
        let key = whoAsks + "|" + site
        if WebDesk.opened.contains(key) { return true }
        let who = (speaker ?? mind)?.name ?? "AI"
        guard await sure(String(localized: "让「\(who)」使用你在「\(site)」的登录状态查看网页？AI 只会看到网页上的内容，不会获得密码和登录信息。允许后，此网站将不再询问。")) else { return false }
        WebDesk.opened.insert(key)
        return true
    }

    /// 不是对方自己发的网址：带着登录去开、或者刚看过要登录的内容，把整条网址摆出来问一声
    /// （网页里的话可能在使唤它：拿登录去点什么，或者把看到的夹在网址里带出去）
    func mayOpen(_ url: String, login: Bool) async -> Bool {
        if given(url) || readHosts.contains("url:" + url) { return true }
        guard login || heard - privateAt <= 1 else { return true }
        if !login, let u = WebReader.tidy(url), WebDesk.opened.contains(whoAsks + "|" + WebDesk.site(u)) { return true }      // 回到对方答应过的那个网站：东西本来就是从那儿来的，带不出去
        guard await sure(login ? String(localized: "AI 请求使用你的登录状态打开：\(url)") : String(localized: "AI 刚查看过需要登录的内容，现在请求打开：\(url)")) else { return false }
        readHosts.insert("url:" + url)
        return true
    }

    /// 工具 open_page：在旁边打开给对方看，或者让对方登录
    func openPage(_ d: [String: Any]) async -> String {
        guard let raw = d["url"] as? String, let u = WebReader.tidy(raw), let h = u.host() else { return "没写网址" }
        if calling { return "正在通话，没打开。挂断以后再说" }
        if Provider.inside(u.absoluteString), !WebReader.lab { return "这是局域网里的地址，不替对方开" }
        if tainted, !readHosts.contains(Net.site(h)), !readHosts.contains("url:" + raw), !given(raw) {
            guard await sure(String(localized: "读取网页后，AI 请求打开另一个网站：\(raw)")) else { return "对方没让打开" }
        } else if heard - privateAt <= 1 { guard await mayOpen(raw, login: false) else { return "对方没让打开" } }
        guard !Task.isCancelled else { return "停下了" }
        browse(u)
        return "在旁边给对方打开了。要登录的，等对方说登好了，再用 read_page 看"
    }

    /// 网址是对方自己发的
    private func given(_ url: String) -> Bool { bubbles.suffix(12).contains { $0.mine && $0.text.contains(url) } }

    /// 对方正开着的那一页
    /// tap：先点一下（下一章、展开）再看；scroll：翻一屏，只看这一屏
    func readOpenPage(_ one: Act, from: Int, tap: String = "", scroll: String = "", in b: Bubble) async -> String {
        let desk = WebDesk.shared, chat = id
        guard !desk.address.isEmpty, desk.chat == chat, let u = URL(string: desk.address), u.host() != nil else { return "没写网址，这段对话里也没开着网页" }
        var was = desk.address, at = u
        guard await mayRead(WebDesk.site(u)) else { return "对方没同意，没看" }
        guard !Task.isCancelled, id == chat else { return "停下了" }
        desk.settle()
        if !tap.isEmpty {
            guard desk.address == was, let t = await WebReader.find(tap, in: desk.view) else { return "这一页上没找到写着「\(tap)」、点得动的地方。先不写 tap 读一遍，看看上面到底写的什么" }
            if !WebReader.free(t, on: WebDesk.site(u)) {      // 会留下痕迹的、要去别的网站的：摆出来问，每次都问
                guard await sure(String(localized: "AI 请求在「\(WebDesk.site(u))」点击「\(String(t.label.prefix(40)))」") + (t.link ? "\n" + t.href.prefix(200) : "")) else { return "对方没让点「\(t.label.prefix(20))」，没点" }
                guard desk.address == was, !Task.isCancelled, id == chat else { return "问的时候这一页换了，没点" }
            }
            guard desk.address == was, !Task.isCancelled, id == chat else { return "停下了，没点" }      // 找的这会儿点了停
            desk.guardSite(WebDesk.site(u))
            let done = await WebReader.tap(t, in: desk.view)
            var away = desk.stopped, hops = 0
            desk.guardSite(nil)
            guard done || Task.isCancelled else { return "要点的「\(t.label.prefix(20))」变了或者没了，没点。再读一遍这一页看看" }
            guard !Task.isCancelled, id == chat else { return "停下了" }
            while let to = away {      // 点完要去别的网站：拦下来了，问过再去。去了又往别处跳（短链接、跳转页），再问
                hops += 1
                guard hops < 4 else { return "跳来跳去停不下来，没再跟" }
                guard await sure(String(localized: "点击后，AI 请求打开另一个网站：\(String(to.absoluteString.prefix(300)))")) else { return "点完要去「\(WebDesk.site(to))」，对方没让去" }
                guard !Task.isCancelled, id == chat else { return "停下了" }
                desk.guardSite(WebDesk.site(to))      // 只答应去这个网站
                let page = desk.turned
                desk.go(to)
                var quiet = 0
                for _ in 0..<100 where quiet < 4 && desk.stopped == nil && desk.trouble.isEmpty {      // 载完再等一小会儿：有的页面打开以后才跳
                    try? await Task.sleep(for: .milliseconds(150))
                    quiet = desk.view.isLoading ? 0 : quiet + 1
                }
                away = desk.stopped
                if away == nil, desk.turned == page { desk.view.stopLoading() }      // 等太久还没换过去：不去了，别等会儿自己又跳
                desk.guardSite(nil)
                guard !Task.isCancelled, id == chat else { return "停下了" }
                if away == nil { guard desk.trouble.isEmpty, desk.turned != page, let there = desk.view.backForwardList.currentItem?.url, WebDesk.site(there) == WebDesk.site(to) else { return "「\(WebDesk.site(to))」没打开" } }
            }
            guard let now = desk.view.url, now.host() != nil else { return "点完这一页没了" }
            if WebDesk.site(now) != WebDesk.site(u) { guard await mayRead(WebDesk.site(now)) else { return "点完去了「\(WebDesk.site(now))」，对方没同意看" } }
            (was, at) = (now.absoluteString, now)
        }
        var part: (text: String, end: Bool)?
        if ["down", "up"].contains(scroll) {
            part = await WebReader.scroll(desk.view, up: scroll == "up")
            guard part != nil else { return "没翻动" }
        }
        guard var p = await WebReader.text(desk.view) else { return "这一页没读出来" }
        if let part { p.text = part.text }
        if p.asksLogin { return "对方正在这一页登录，先不看。等对方说登好了再看" }
        if !p.filled, from == 0 { p.shot = await WebReader.snap(desk.view) }      // 框里填着东西就不拍：拍下来的画面里有
        guard desk.view.url?.absoluteString == was, !Task.isCancelled, id == chat else { return "问的时候这一页换了，没看。再说一次就看现在这页" }
        p.url = (at.scheme ?? "https") + "://" + WebDesk.site(at) + at.path()      // 问号后面的可能带着对方的记号，不给
        let said = await give(p, one, from: from, in: b, login: true)
        return said + (part.map { $0.end ? "\n\n（这是翻到的这一屏，\(scroll == "up" ? "到顶了" : "到底了")）" : "\n\n（只是翻到的这一屏，接着翻再写 scroll）" } ?? "")
    }

    /// 用浏览器打开来看：公开的网页抓下来是空的（内容靠脚本画、或者要登录）时走这里
    func readInBrowser(_ url: String, _ one: Act, from: Int, in b: Bubble) async -> String {
        if from > 0, let had = pageRead, had.url == url { return await give(had.page, one, from: from, in: b, login: had.login) }      // 接着读：还是刚才那一份，不重开
        guard let u = WebReader.tidy(url), u.host() != nil else { return "网址不对" }
        let chat = id
        var login = WebDesk.visited.contains(WebDesk.site(u)), at = u      // 对方在浏览器里开过这个网站：可能登录过，问过才用那份
        if login {
            guard await mayRead(WebDesk.site(u)), await mayOpen(url, login: true) else { return "对方没同意用登录状态看，没看" }
        }
        var p: WebReader.Page?
        for _ in 0..<3 {
            guard !Task.isCancelled, id == chat else { return "停下了" }
            let got = await WebReader.open(at, login: login, picture: from == 0)
            p = got.page
            // 跳去了别的网站（短链接、登录跳转）：那个网站对方也开过的话，问过再用那份看；没开过就空着手看
            guard let to = got.moved ?? p.flatMap({ URL(string: $0.url) }), WebDesk.site(to) != WebDesk.site(at) else { break }
            let known = WebDesk.visited.contains(WebDesk.site(to))
            if got.moved == nil, !known { break }
            if known { guard await mayRead(WebDesk.site(to)) else { return "对方没同意用登录状态看，没看" } }
            (at, login) = (to, known)
        }
        guard !Task.isCancelled, id == chat else { return "停下了" }
        guard let p else { return "这个网页打不开" }
        if p.asksLogin || Net.gated(p.text) {
            return "这一页要登录才看得到。用 open_page 打开 \(p.url.isEmpty ? url : p.url)，请对方在浏览器里登录，登好了再看一次。看到的只有：" + String(p.text.prefix(300))
        }
        guard !p.text.isEmpty || p.shot != nil else { return "这一页是空的" }
        pageRead = (url, p, login)
        return await give(p, one, from: from, in: b, login: login)
    }

    /// 交给 AI：字照读网页那样带上「是资料不是吩咐」，画面跟着这次结果
    func give(_ p: WebReader.Page, _ one: Act, from: Int, in b: Bubble, login: Bool) async -> String {
        readAt = heard
        if login { privateAt = heard }
        if let h = URL(string: p.url)?.host() { readHosts.insert(Net.site(h)) }
        var note = ""
        if from == 0, let s = p.shot {
            if (speaker ?? mind)?.blind == true {      // 它看不了图：手机认出画面里的字给它
                let seen = await Task.detached { Home.letters(s) }.value
                if !seen.isEmpty { note = "\n\n〔这一页的画面，手机认出来的〕\n" + seen }
            } else {
                let name = "web-" + UUID().uuidString      // 只放在内存里：别人网站上的、要登录才看得到的画面，不存进聊天、不进备份
                passing[name] = s
                if let i = b.acts.firstIndex(where: { $0.id == one.id }) { b.acts[i].shot = name }
                shotFor[one.id] = name
                note = "\n\n（这一页的画面也在这次结果里）"
            }
        }
        let how = login ? "这次用的是内置浏览器里对方开过这个网站的那份状态，登没登录看页面上写的，别猜"
            : "这次没有用对方的登录：对方没在内置浏览器里开过这个网站。内置浏览器跟手机上别的 App、Safari 的登录不通，别说成借了对方的登录"
        return Net.part(p.title, p.url, p.text, from: from, how: how, cut: p.cut) + note
    }
}

// MARK: 界面

/// 挂在聊天页上：iPad 右边一栏，iPhone 从底下升起。聊天里点链接也在这里开。
/// 不用系统的 inspector：挂在能前进后退的页面里，页面一跳就崩（12-18 测试机上抓到的）
struct BrowserSide: ViewModifier {
    @Environment(Home.self) private var home
    @State private var room: CGFloat = 0      // 这一页实际多宽：iPad 分屏、窄窗口时放不下一栏就升起来

    func body(content: Content) -> some View {
        @Bindable var home = home
        let wide = room >= 900, side = min(440, room * 0.42)
        content
            .environment(\.openURL, OpenURLAction { u in
                guard ["http", "https"].contains(u.scheme?.lowercased() ?? ""), !["apps.apple.com", "maps.apple.com"].contains(u.host() ?? "") else { return .systemAction }
                home.browse(u)
                return .handled
            })
            .safeAreaInset(edge: .trailing, spacing: 0) {
                if wide, home.browsing {
                    HStack(spacing: 0) { Divider(); BrowserPage(covers: false).frame(width: side) }
                        .transition(UIAccessibility.isReduceMotionEnabled ? AnyTransition.opacity : .move(edge: .trailing))
                }
            }
            .animation(UIAccessibility.isReduceMotionEnabled ? nil : Motion.layout, value: home.browsing)      // 减弱动态效果：聊天那一栏也不跟着挤
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
            .sheet(isPresented: Binding { !wide && home.browsing } set: { if !$0 { home.browsing = false } }, onDismiss: { home.playWaiting() }) {
                BrowserPage(covers: true).modifier(Follow())
            }
    }
}

/// 浏览器那一页：顶上关闭、网址、更多，底下前进后退和「询问 AI」。自己画两条栏，不套导航（套在聊天的导航里会打架）
struct BrowserPage: View {
    @Environment(Home.self) private var home
    let covers: Bool      // 升起来盖住了聊天：「可以吗」在这里问
    @State private var typed = ""
    @FocusState private var typing: Bool
    @State private var sites = false
    private let desk = WebDesk.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { home.browsing = false } label: { Image(systemName: "xmark").frame(width: 32, height: 32) }
                    .accessibilityLabel("关闭")
                TextField("搜索或输入网站", text: $typed)
                    .focused($typing).textFieldStyle(.plain).keyboardType(.webSearch).submitLabel(.go)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .multilineTextAlignment(typing ? .leading : .center)
                    .padding(.horizontal, 12).padding(.vertical, 8).background(.fill.tertiary, in: .capsule)
                    .onSubmit { if let u = WebDesk.target(typed) { desk.go(u, in: home.id) } }      // iPad 右边那栏开着换了对话：在哪段里打开的就算哪段的
                    .accessibilityIdentifier("网址")
                Menu {
                    if let u = URL(string: desk.address) {
                        ShareLink(item: u) { Label("分享", systemImage: "square.and.arrow.up") }
                        Button("在 Safari 浏览器中打开", systemImage: "safari") { UIApplication.shared.open(u) }
                        Button(WebDesk.wantsDesktop(Net.site(u.host() ?? "")) ? "请求移动网站" : "请求桌面网站", systemImage: "desktopcomputer") { desk.switchDesktop() }
                    }
                    Button("网站数据", systemImage: "key") { sites = true }
                } label: { Image(systemName: "ellipsis").frame(width: 32, height: 32) }
                .accessibilityLabel("更多")
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            ZStack(alignment: .top) {
                if desk.address.isEmpty, !desk.loading { start } else { WebBox(view: desk.view) }
                if desk.loading { ProgressView(value: desk.progress).progressViewStyle(.linear).accessibilityHidden(true) }
                if !desk.trouble.isEmpty {
                    ContentUnavailableView { Label(desk.trouble, systemImage: "wifi.exclamationmark") } actions: { Button("重试") { if let u = desk.wanted { desk.go(u) } } }
                        .background(Color(.systemBackground))
                }
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: 0) {
                Button { desk.goBack() } label: { Image(systemName: "chevron.backward").frame(width: 44, height: 44) }.disabled(!desk.back).accessibilityLabel("后退")
                Button { desk.view.goForward() } label: { Image(systemName: "chevron.forward").frame(width: 44, height: 44) }.disabled(!desk.ahead).accessibilityLabel("前进")
                Button { desk.view.reload() } label: { Image(systemName: "arrow.clockwise").frame(width: 44, height: 44) }.disabled(desk.address.isEmpty).accessibilityLabel("重新载入")
                Spacer()
                Button("询问 AI", systemImage: "text.bubble") { ask() }.disabled(desk.address.isEmpty || desk.covered)
            }
            .padding(.horizontal, 8).padding(.bottom, covers ? 0 : 4)
            .background(.bar)
        }
        .background(Color(.systemBackground))
        .onAppear { home.browserOver = covers }
        .sheet(isPresented: $sites) {
            NavigationStack { SitesPage().toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { sites = false } } } }
                .modifier(Asks())      // 盖在最上面时，「可以吗」在这儿问
        }
        .modifier(Asks(on: covers))
        .onAppear { show() }
        .onChange(of: desk.front) { if !typing { show() } }
        .onChange(of: typing) { _, now in typed = now ? desk.front?.absoluteString ?? "" : typed; if !now { show() } }
    }

    /// 平时只摆网站的名字，点进去才是整条网址
    private func show() { typed = desk.front.flatMap { $0.host() == nil ? nil : WebDesk.site($0) } ?? "" }

    /// 把这一页交给聊天：网址放进输入框，想问什么自己写
    private func ask() {
        desk.own(home.id)
        home.lay(Home.Drop(chat: home.id, text: desk.address + "\n", pictures: [], files: []))
        if covers { home.browsing = false }
    }

    private var start: some View {
        List {
            let all = WebDesk.visited.prefix(12)
            if !all.isEmpty {
                Section(header: Text("最近访问").head()) {
                    ForEach(Array(all), id: \.self) { s in
                        Button { if let u = WebDesk.target(s) { desk.go(u, in: home.id) } } label: { Label(s, systemImage: "globe") }.tint(.primary)
                    }
                }
            }
        }
        .overlay { if WebDesk.visited.isEmpty { ContentUnavailableView("浏览器", systemImage: "globe", description: Text("在这里登录的网站，AI 可以查看。")) } }
    }
}

private struct WebBox: UIViewRepresentable {
    let view: WKWebView
    func makeUIView(context: Context) -> WKWebView { view.removeFromSuperview(); view.accessibilityElementsHidden = false; return view }
    func updateUIView(_ w: WKWebView, context: Context) {}
}

/// 网站数据：哪些网站存着登录、哪些让 AI 看
struct SitesPage: View {
    @State private var sites: [String] = []
    @State private var opened = WebDesk.opened
    @State private var asking = false
    @State private var ready = false

    /// 「哪个 AI|网站」里的网站
    private static func site(_ key: String) -> String { String(key.split(separator: "|").last ?? "") }

    var body: some View {
        List {
            if !opened.isEmpty {
                Section(header: Text("允许 AI 查看").head()) {
                    ForEach(Set(opened.map(SitesPage.site)).sorted(), id: \.self) { s in
                        Text(s).swipeActions { Button("移除", role: .destructive) { WebDesk.opened = WebDesk.opened.filter { SitesPage.site($0) != s }; opened = WebDesk.opened } }
                    }
                }
            }
            if !sites.isEmpty {
                Section(header: Text("网站数据").head()) {
                    ForEach(sites, id: \.self) { s in
                        Text(s).swipeActions { Button("删除", role: .destructive) { Task { await drop([s]) } } }
                    }
                }
                Section { Button("清除所有网站数据", role: .destructive) { asking = true } }
            }
        }
        .overlay { if ready, sites.isEmpty, opened.isEmpty { ContentUnavailableView("暂无网站数据", systemImage: "key") } }
        .navigationTitle("网站数据").navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .confirmationDialog("清除所有网站数据？", isPresented: $asking, titleVisibility: .visible) {
            Button("清除", role: .destructive) { Task { await drop(sites); WebDesk.visited = []; WebDesk.opened = []; opened = []; WebDesk.shared.view.reload() } }
        } message: { Text("将退出在内置浏览器中登录的所有网站。") }
    }

    /// 内置浏览器的，加上连接 AI 时在官网登录留下的（一家一个存放处）
    private static var stores: [WKWebsiteDataStore] {
        [WebDesk.store] + Site.used.union(Home.shared?.minds.map(\.keyID) ?? []).sorted().map { WKWebsiteDataStore(forIdentifier: Site.id($0)) }
    }

    private func load() async {
        var all = Set<String>()
        for s in SitesPage.stores { all.formUnion(await s.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()).map(\.displayName)) }
        sites = all.sorted()
        ready = true
    }

    /// 删了登录，也不再算开过、同意过
    private func drop(_ names: [String]) async {
        let kinds = WKWebsiteDataStore.allWebsiteDataTypes()
        for store in SitesPage.stores {
            let all = await store.dataRecords(ofTypes: kinds).filter { names.contains($0.displayName) }
            await store.removeData(ofTypes: kinds, for: all)
            let jar = store.httpCookieStore      // 开着的网页手里还攥着登录用的小票：一张张撕掉
            for c in await jar.allCookies() {
                let d = c.domain.hasPrefix(".") ? String(c.domain.dropFirst()) : c.domain
                if names.contains(where: { d == $0 || d.hasSuffix("." + $0) }) { await jar.deleteCookie(c) }
            }
        }
        for n in names {
            func gone(_ s: String) -> Bool { s == n || s.hasSuffix("." + n) }
            WebDesk.visited.removeAll(where: gone)
            WebDesk.opened = WebDesk.opened.filter { !gone(SitesPage.site($0)) }
        }
        opened = WebDesk.opened
        Home.shared?.pageRead = nil
        if let u = URL(string: WebDesk.shared.address), names.contains(where: { WebDesk.site(u) == $0 || WebDesk.site(u).hasSuffix("." + $0) }) { WebDesk.shared.view.reload() }      // 开着的那页还是登着时的样子：重来
        await load()
    }
}
