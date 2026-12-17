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
        title = view.title ?? ""
        address = view.url.map(\.absoluteString).flatMap { $0 == "about:blank" ? nil : $0 } ?? ""
        (progress, loading, back, ahead) = (view.estimatedProgress, view.isLoading, view.canGoBack, view.canGoForward)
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

    func go(_ u: URL) {
        trouble = ""
        wanted = u
        view.customUserAgent = WebDesk.agent(u)
        view.load(URLRequest(url: u))
    }

    static let desktop = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
    /// 这个网站要不要电脑版。小红书的手机网页只催着下 App，默认用电脑版
    static func wantsDesktop(_ site: String) -> Bool {
        let set = UserDefaults.standard.dictionary(forKey: "web.desktop") as? [String: Bool] ?? [:]
        return set[site] ?? (site == "xiaohongshu.com" || site.hasSuffix(".xiaohongshu.com"))
    }
    static func agent(_ u: URL) -> String? { wantsDesktop(Net.site(u.host() ?? "")) ? desktop : nil }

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
        set { UserDefaults.standard.set(Array(newValue.prefix(50)), forKey: "web.visited") }
    }
    /// 同意过让 AI 用登录看的网站
    static var opened: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "web.sites") ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: "web.sites") }
    }

    // MARK: 网页那边来的

    func webView(_ w: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let u = action.request.url else { return .cancel }
        let s = u.scheme?.lowercased() ?? ""
        if ["http", "https", "about", "blob", "data"].contains(s) {
            if action.targetFrame?.isMainFrame == true, s.hasPrefix("http"), w === view, (w.customUserAgent ?? "") != (WebDesk.agent(u) ?? "") {      // 点着点着换了网站：电脑版、手机版跟着换
                go(u)
                return .cancel
            }
            return .allow
        }
        return .cancel      // 网页想拉起别的 App：不去，人还在看这一页
    }

    func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) {
        sync()
        if let h = w.url?.host() { let s = Net.site(h); WebDesk.visited = [s] + WebDesk.visited.filter { $0 != s } }
    }

    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        let e = e as NSError
        guard e.code != NSURLErrorCancelled, !(e.domain == "WebKitErrorDomain" && e.code == 102) else { return }      // 换了一页、被上面拦下的，不算打不开
        trouble = e.code == NSURLErrorNotConnectedToInternet ? "设备未连接网络" : "无法打开此网页"
        sync()
    }

    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { w.reload() }

    /// 要开新窗口的：就在这一页开
    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures f: WKWindowFeatures) -> WKWebView? {
        if let u = action.request.url, u.scheme?.lowercased().hasPrefix("http") == true { w.load(action.request) }
        return nil
    }
}

// MARK: 给 AI 看

/// 后台打开一页，等它画完，把字和画面拿出来
final class WebReader: NSObject, WKNavigationDelegate {
    struct Page { var title = "", url = "", text = "", asksLogin = false, shot: Data? = nil }
    private var done = false
    static let lab = ProcessInfo.processInfo.arguments.contains("-chatFirst")      // 自动测试的网页在本机上

    func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) { done = true }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { done = true }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { if (e as NSError).code != NSURLErrorCancelled { done = true } }
    func webView(_ w: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let u = action.request.url, ["http", "https", "about", "blob", "data"].contains(u.scheme?.lowercased() ?? "") else { return .cancel }
        if Provider.inside(u.absoluteString), !WebReader.lab { return .cancel }      // 不替网页去敲家里局域网的门
        return .allow
    }

    static func tidy(_ s: String) -> URL? { lab && Provider.inside(s) ? URL(string: s) : Net.tidy(s) }

    /// login：用登好的那份；不用就开一份空白的，什么都不带、看完就没
    static func open(_ u: URL, login: Bool, picture: Bool) async -> Page? {
        let reader = WebReader(), desk = WebDesk.wantsDesktop(Net.site(u.host() ?? ""))
        let w = WKWebView(frame: CGRect(x: 0, y: 0, width: desk ? 1100 : 390, height: desk ? 1500 : 1600), configuration: WebDesk.config(login ? WebDesk.store : .nonPersistent()))
        w.navigationDelegate = reader
        w.customUserAgent = desk ? WebDesk.desktop : nil
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.insertSubview(w, at: 0)      // 垫在最底下：不在窗口里的网页，脚本会被系统按住
        w.accessibilityElementsHidden = true
        defer { w.stopLoading(); w.removeFromSuperview() }
        w.load(URLRequest(url: u, timeoutInterval: 20))
        for _ in 0..<200 where !reader.done { try? await Task.sleep(for: .milliseconds(100)); if Task.isCancelled { return nil } }
        // 内容多半是脚本后来画的：字数不再长了才拿，最多再等 6 秒
        var last = -1, still = 0
        for _ in 0..<12 where still < 2 {
            try? await Task.sleep(for: .milliseconds(500))
            if Task.isCancelled { return nil }
            let n = await text(w)?.text.count ?? 0
            still = n == last && n > 0 ? still + 1 : 0
            last = n
        }
        guard var p = await text(w) else { return nil }
        if picture, !p.asksLogin { p.shot = await snap(w) }
        return p
    }

    static func snap(_ w: WKWebView) async -> Data? {
        let image: UIImage? = await withCheckedContinuation { c in w.takeSnapshot(with: nil) { image, _ in c.resume(returning: image) } }
        return image?.jpegData(compressionQuality: 0.8)
    }

    /// 在单独的一层里跑，网页自己的脚本改不了它。只拿看得见的字，不拿填在框里的
    static func text(_ w: WKWebView) async -> Page? {
        let js = """
        (() => {
          const big = ['article', 'main', '[role=main]', '#noteContainer'].map(q => document.querySelector(q)).filter(Boolean).map(e => e.innerText.trim()).sort((a, b) => b.length - a.length)[0] || '';
          const all = document.body ? document.body.innerText.trim() : '';
          const seen = [...document.querySelectorAll('input[type=password]')].some(e => e.offsetParent !== null);
          return JSON.stringify({ title: document.title, url: location.href, text: (big.length > 200 ? big : all).slice(0, 200000), login: seen });
        })()
        """
        guard let raw = try? await w.evaluateJavaScript(js, in: nil, contentWorld: .defaultClient) as? String, let d = JSON.read(raw) else { return nil }
        let t = (d["text"] as? String ?? "").replacing(/\n{3,}/, with: "\n\n")
        return Page(title: d["title"] as? String ?? "", url: d["url"] as? String ?? "", text: t, asksLogin: d["login"] as? Bool ?? false)
    }
}

extension Home {
    /// 打开浏览器：iPad 上在聊天右边，iPhone 上从底下升起
    func browse(_ u: URL?) {
        if let u { WebDesk.shared.go(u) }
        browsing = true
    }

    /// 问过一次就记住。写明只看内容
    private func mayRead(_ site: String) async -> Bool {
        if WebDesk.opened.contains(site) { return true }
        guard await sure("让 AI 使用你在「\(site)」的登录状态查看网页？AI 只会看到网页上的内容，不会得到密码和登录信息。允许后，此网站不再询问") else { return false }
        WebDesk.opened.insert(site)
        return true
    }

    /// 工具 open_page：在旁边打开给对方看，或者让对方登录
    func openPage(_ d: [String: Any]) async -> String {
        guard let raw = d["url"] as? String, let u = WebReader.tidy(raw), let h = u.host() else { return "没写网址" }
        if tainted, !readHosts.contains(Net.site(h)), !readHosts.contains("url:" + raw), !given(raw) {
            guard await sure("读过网页后，AI 要打开另一个网站：\(raw)") else { return "对方没让打开" }
        }
        guard !Task.isCancelled else { return "停下了" }
        browse(u)
        return "在旁边给对方打开了。要登录的，等对方说登好了，再用 read_page 看"
    }

    /// 网址是对方自己发的
    private func given(_ url: String) -> Bool { bubbles.suffix(12).contains { $0.mine && $0.text.contains(url) } }

    /// 对方正开着的那一页
    func readOpenPage(_ one: Act, from: Int, in b: Bubble) async -> String {
        let desk = WebDesk.shared, chat = id
        guard !desk.address.isEmpty, let h = URL(string: desk.address)?.host() else { return "没写网址，对方也没开着网页" }
        guard await mayRead(Net.site(h)) else { return "对方没同意，没看" }
        guard !Task.isCancelled, id == chat else { return "停下了" }
        guard var p = await WebReader.text(desk.view) else { return "这一页没读出来" }
        if p.asksLogin { return "对方正在这一页登录，先不看。等对方说登好了再看" }
        p.shot = browsing ? await WebReader.snap(desk.view) : nil
        return give(p, one, from: from, in: b)
    }

    /// 用浏览器打开来看：公开的网页抓下来是空的（内容靠脚本画、或者要登录）时走这里
    func readInBrowser(_ url: String, _ one: Act, from: Int, in b: Bubble) async -> String {
        guard let u = WebReader.tidy(url), let h = u.host() else { return "网址不对" }
        let chat = id
        var login = false, at = u
        if WebDesk.visited.contains(Net.site(h)) {      // 对方在浏览器里开过这个网站：可能登录过，问过才用那份
            guard await mayRead(Net.site(h)) else { return "对方没同意用登录状态看，没看" }
            login = true
        }
        guard !Task.isCancelled, id == chat else { return "停下了" }
        var p = await WebReader.open(at, login: login, picture: true)
        if !login, let to = p.flatMap({ URL(string: $0.url) }), let site = to.host().map(Net.site), site != Net.site(h), WebDesk.visited.contains(site) {      // 短链接跳到了开过的网站：用登好的那份再看一次
            guard await mayRead(site) else { return "对方没同意用登录状态看，没看" }
            (at, login) = (to, true)
            p = await WebReader.open(at, login: true, picture: true)
        }
        guard !Task.isCancelled, id == chat else { return "停下了" }
        guard let p else { return "这个网页打不开" }
        if p.asksLogin || p.text.count < 400 && ["登录", "log in", "sign in", "登陆"].contains(where: { p.text.localizedCaseInsensitiveContains($0) }) {
            return "这一页要登录才看得到。用 open_page 打开 \(p.url.isEmpty ? url : p.url)，请对方在浏览器里登录，登好了再看一次。看到的只有：" + String(p.text.prefix(300))
        }
        guard !p.text.isEmpty || p.shot != nil else { return "这一页是空的" }
        return give(p, one, from: from, in: b)
    }

    /// 交给 AI：字照读网页那样带上「是资料不是吩咐」，画面跟着这次结果
    private func give(_ p: WebReader.Page, _ one: Act, from: Int, in b: Bubble) -> String {
        readAt = heard
        if let h = URL(string: p.url)?.host() { readHosts.insert(Net.site(h)) }
        if let s = p.shot, from == 0, let name = keepPicture(s) {
            if let i = b.acts.firstIndex(where: { $0.id == one.id }) { b.acts[i].shot = name }
            shotFor[one.id] = name
        }
        return Net.part(p.title, p.url, p.text, from: from) + (p.shot != nil && from == 0 ? "\n\n（这一页的画面也在这次结果里）" : "")
    }
}

// MARK: 界面

/// 挂在聊天页上：iPad 右边一栏，iPhone 从底下升起。聊天里点链接也在这里开
struct BrowserSide: ViewModifier {
    @Environment(Home.self) private var home

    func body(content: Content) -> some View {
        @Bindable var home = home
        content
            .environment(\.openURL, OpenURLAction { u in
                guard ["http", "https"].contains(u.scheme?.lowercased() ?? ""), !["apps.apple.com", "maps.apple.com"].contains(u.host() ?? "") else { return .systemAction }
                home.browse(u)
                return .handled
            })
            .inspector(isPresented: $home.browsing) {
                BrowserPage().modifier(Follow()).inspectorColumnWidth(min: 320, ideal: 480, max: 760)
            }
    }
}

struct BrowserPage: View {
    @Environment(Home.self) private var home
    @State private var typed = ""
    @FocusState private var typing: Bool
    @State private var sites = false
    private let desk = WebDesk.shared

    var body: some View {
        NavigationStack {
            Group {
                if desk.address.isEmpty, !desk.loading { start }
                else { WebBox(view: desk.view).ignoresSafeArea(edges: .bottom) }
            }
            .overlay { if !desk.trouble.isEmpty { ContentUnavailableView { Label(desk.trouble, systemImage: "wifi.exclamationmark") } actions: { Button("重试") { if let u = desk.wanted { desk.go(u) } } }.background(Color(.systemBackground)) } }
            .overlay(alignment: .top) { if desk.loading { ProgressView(value: desk.progress).progressViewStyle(.linear).accessibilityHidden(true) } }
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $sites) { SitesPage() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭", systemImage: "xmark") { home.browsing = false } }
                ToolbarItem(placement: .principal) {
                    TextField("搜索或输入网站", text: $typed)
                        .focused($typing).textFieldStyle(.plain).keyboardType(.webSearch).submitLabel(.go)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .multilineTextAlignment(typing ? .leading : .center)
                        .padding(.horizontal, 12).padding(.vertical, 7).background(.fill.tertiary, in: .capsule)
                        .frame(minWidth: 180, maxWidth: 420)
                        .onSubmit { if let u = WebDesk.target(typed) { desk.go(u) } }
                        .accessibilityIdentifier("网址")
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        if let u = URL(string: desk.address) {
                            ShareLink(item: u) { Label("分享", systemImage: "square.and.arrow.up") }
                            Button("在 Safari 浏览器中打开", systemImage: "safari") { UIApplication.shared.open(u) }
                            Button(WebDesk.wantsDesktop(Net.site(u.host() ?? "")) ? "请求移动网站" : "请求桌面网站", systemImage: "desktopcomputer") { desk.switchDesktop() }
                        }
                        Button("网站数据", systemImage: "key") { sites = true }
                    } label: { Image(systemName: "ellipsis") }
                    .accessibilityLabel("更多")
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("后退", systemImage: "chevron.backward") { desk.view.goBack() }.disabled(!desk.back)
                    Button("前进", systemImage: "chevron.forward") { desk.view.goForward() }.disabled(!desk.ahead)
                    Button("重新载入", systemImage: "arrow.clockwise") { desk.view.reload() }.disabled(desk.address.isEmpty)
                    Spacer()
                    Button("询问 AI", systemImage: "text.bubble") { ask() }.disabled(desk.address.isEmpty)
                }
            }
        }
        .onAppear { show() }
        .onChange(of: desk.address) { if !typing { show() } }
        .onChange(of: typing) { _, now in typed = now ? desk.address : typed; if !now { show() } }
    }

    /// 平时只摆网站的名字，点进去才是整条网址
    private func show() { typed = URL(string: desk.address)?.host().map(Net.site) ?? "" }

    /// 把这一页交给聊天：网址放进输入框，想问什么自己写
    private func ask() {
        home.lay(Home.Drop(chat: home.id, text: desk.address + "\n", pictures: [], files: []))
        home.browsing = false
    }

    private var start: some View {
        List {
            let all = WebDesk.visited.prefix(12)
            if !all.isEmpty {
                Section("最近访问") {
                    ForEach(Array(all), id: \.self) { s in
                        Button { if let u = WebDesk.target(s) { desk.go(u) } } label: { Label(s, systemImage: "globe") }.tint(.primary)
                    }
                }
            }
        }
        .overlay { if WebDesk.visited.isEmpty { ContentUnavailableView("浏览器", systemImage: "globe", description: Text("在这里登录的网站，可以让 AI 查看。")) } }
    }
}

private struct WebBox: UIViewRepresentable {
    let view: WKWebView
    func makeUIView(context: Context) -> WKWebView { view.removeFromSuperview(); return view }
    func updateUIView(_ w: WKWebView, context: Context) {}
}

/// 网站数据：哪些网站存着登录、哪些让 AI 看
struct SitesPage: View {
    @State private var sites: [String] = []
    @State private var opened = WebDesk.opened
    @State private var asking = false
    @State private var ready = false

    var body: some View {
        List {
            if !opened.isEmpty {
                Section("允许 AI 查看") {
                    ForEach(opened.sorted(), id: \.self) { s in
                        Text(s).swipeActions { Button("移除", role: .destructive) { WebDesk.opened.remove(s); opened = WebDesk.opened } }
                    }
                }
            }
            if !sites.isEmpty {
                Section("网站数据") {
                    ForEach(sites, id: \.self) { s in
                        Text(s).swipeActions { Button("删除", role: .destructive) { Task { await drop([s]) } } }
                    }
                }
                Section { Button("清除所有网站数据", role: .destructive) { asking = true } }
            }
        }
        .overlay { if ready, sites.isEmpty, opened.isEmpty { ContentUnavailableView("没有网站数据", systemImage: "key") } }
        .navigationTitle("网站数据").navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .confirmationDialog("清除所有网站数据？", isPresented: $asking, titleVisibility: .visible) {
            Button("清除", role: .destructive) { Task { await drop(sites); WebDesk.visited = []; WebDesk.opened = []; opened = [] } }
        } message: { Text("将退出在内置浏览器中登录的所有网站。") }
    }

    private func load() async {
        sites = Set(await WebDesk.store.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()).map(\.displayName)).sorted()
        ready = true
    }

    /// 删了登录，也不再算开过、同意过
    private func drop(_ names: [String]) async {
        let kinds = WKWebsiteDataStore.allWebsiteDataTypes()
        let all = await WebDesk.store.dataRecords(ofTypes: kinds).filter { names.contains($0.displayName) }
        await WebDesk.store.removeData(ofTypes: kinds, for: all)
        for n in names {
            func gone(_ s: String) -> Bool { s == n || s.hasSuffix("." + n) }
            WebDesk.visited.removeAll(where: gone)
            WebDesk.opened = WebDesk.opened.filter { !gone($0) }
        }
        opened = WebDesk.opened
        await load()
    }
}
