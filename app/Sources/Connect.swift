import SwiftUI
import WebKit

struct Choose: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(Provider.all) { p in NavigationLink(p.name, value: p).themedRow() }
                .modifier(Floor())
                .navigationTitle("添加 AI 连接").navigationBarTitleDisplayMode(.inline)
                .navigationDestination(for: Provider.self) { p in Connect(provider: p, done: { dismiss() }) }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
                .safeAreaInset(edge: .bottom) { HelperBar() }
        }
    }
}

struct Connect: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    let provider: Provider
    var done: (() -> Void)?

    @State private var key = ""
    @State private var entry = ""          // 中转站网址或自己服务器的代理，一个空，我们来认
    @State private var trouble: Trouble?
    @State private var said: String?       // 扫码、粘贴时没认出来的话
    @State private var trying = false
    @State private var work: Task<Void, Never>?
    @State private var linked = false
    @State private var site = false        // 开着官网
    @State private var scanning = false
    @State private var guide = false       // 「如何获取」默认收起：要看再点开

    private var ready: Bool { (provider.local ? !entry.trimmingCharacters(in: .whitespaces).isEmpty : !key.isEmpty) && !trying }

    var body: some View {
        Form {
          Group {
            Group { if provider.local { lan } else { api } }.disabled(trying)      // 验证的时候先不让改：改了也还是照点「连接」那会儿的存。订阅还没上线：先不摆出来
          }
          .themedRow()      // 行底跟着「表面」走
        }
        .modifier(Floor())
        .navigationTitle(provider.name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if done == nil { ToolbarItem(placement: .cancellationAction) { Button("取消") { work?.cancel(); dismiss() } } }
            ToolbarItem(placement: .confirmationAction) {
                if trying { ProgressView() } else { Button("连接", action: go).disabled(!ready) }
            }
        }
        .animation(Motion.pick(Motion.layout), value: trouble)
        .sheet(isPresented: Binding { site || home.site?.id == provider.id } set: { if !$0 { site = false; home.site = nil } }) {
            if let u = URL(string: provider.keys) { Site(url: u, proxy: siteProxy, keep: provider.id) }
        }
        .sheet(isPresented: $scanning) { Scan { take($0, keyFirst: false) } }
        .onDisappear { work?.cancel() }      // 验证到一半退出去：不接了，原来的密钥不动
        .safeAreaInset(edge: .bottom) { HelperBar() }
        .onAppear {
            if entry.isEmpty { entry = Keychain.read(provider.id + ".proxy") }
            if entry.isEmpty, let m = home.minds.first(where: { $0.keyID == provider.id }), m.base != provider.base { entry = m.base }      // 走中转、自己电脑上的：换密钥时地址照旧
            if home.minds.isEmpty { guide = true }      // 头一回接：步骤直接摊开，不用自己找
        }
        .onChange(of: home.roads) { entry = Keychain.read(provider.id + ".proxy") }      // 小帮手替人填了：这页跟着换
        .onChange(of: entry, initial: true) { said = nil; trouble = nil; home.pageEntry = entry }
        .onDisappear { home.pageEntry = "" }
        .sensoryFeedback(.success, trigger: linked)
    }

    /// 自己电脑上的模型：同一个 Wi-Fi 下填电脑的地址，密钥没设就空着
    @ViewBuilder private var lan: some View {
        Section {
            TextField("服务器地址", text: $entry, prompt: Text("如 192.168.1.5:11434"))
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().onSubmit(go)
                .accessibilityIdentifier("地址")
        } header: { Text("服务器地址").head() } footer: { Group {
            if let t = trouble, t != .key { Text(Connect.loopback(entry) ? Connect.loopNote : t == .road ? String(localized: "无法连接。请确认手机与电脑在同一 Wi-Fi 下，且模型服务已开启局域网访问。") : t.words).foregroundStyle(.red) }
            else if trying { checking } }.foot() }
        Section {
            SecureField("API 密钥", text: $key, prompt: Text("未设置可留空")).onSubmit(go)
        } header: { Text("API 密钥（可选）").head() } footer: { Group {
            if trouble == .key { Text(Trouble.key.words).foregroundStyle(.red) }
            else if home.minds.contains(where: { $0.keyID == provider.id }) { Text("已连接本地模型，重新连接将替换现有配置。") } }.foot() }
        stepList(String(localized: "如何设置"), [Step(text: String(localized: "在电脑上启动 Ollama 或 LM Studio，并加载模型")),
                  Step(text: String(localized: "开启局域网访问：Ollama 设置 OLLAMA_HOST=0.0.0.0；LM Studio 开启「在局域网中提供服务」")),
                  Step(text: String(localized: "将手机与电脑连接到同一 Wi-Fi，填写电脑的局域网地址（Ollama 默认端口 11434，LM Studio 默认端口 1234），然后轻点右上角的「连接」")),
                  Step(text: String(localized: "外出时使用：需通过电脑端程序转发（开发中）"))])
    }

    @ViewBuilder private var api: some View {
        Section {
            HStack {
                SecureField("API 密钥", text: $key, prompt: Text("粘贴或输入")).onSubmit(go).accessibilityIdentifier("密钥")
                if key.isEmpty {
                    PasteButton(payloadType: String.self) { got in
                        Task { @MainActor in take(got.first ?? "", keyFirst: true) }      // 只填进去：都由「连接」去验证
                    }
                    .buttonBorderShape(.capsule)
                }
            }
        } header: { Text("API 密钥").head() } footer: { Group {
            if let t = trouble, t == .key || t == .money || t == .busy { Text(why(t)).foregroundStyle(.red) }
            else if trying { checking }
            else if home.minds.contains(where: { $0.keyID == provider.id }) { Text("已连接 \(provider.name)，重新连接将替换现有配置。") } }.foot() }
        Section {
            HStack {
                TextField(provider.abroad ? "代理或中转地址" : "中转地址", text: $entry, prompt: Text("https://…"))
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().onSubmit(go)
                    .accessibilityIdentifier("地址")
                Button { scanning = true } label: { Image(systemName: "qrcode.viewfinder") }
                    .buttonStyle(.borderless).accessibilityLabel("扫描二维码")
            }
        } header: { Text(provider.abroad ? "代理或中转地址（可选）" : "中转地址（可选）").head() } footer: { Group {
            if let t = trouble, t != .key, t != .money, t != .busy {
                Text(Connect.loopback(entry) ? Connect.loopNote : t.words + (t == .road && provider.abroad && entry.isEmpty ? String(localized: "。可填写自己服务器的地址后重试") : "")).foregroundStyle(.red)
            } else if let said { Text(said).foregroundStyle(said == String(localized: "已填入扫码结果，请核对后轻点「连接」") ? Color.secondary : Color.red) }
            else if provider.abroad { Text("如需通过自己的服务器访问，请填写其地址。") } }.foot() }
        stepList(String(localized: "如何获取 API 密钥"), steps)
    }

    /// 没接上的原因：密钥不对、又没填地址的，提一句国际站（分两个站的那几家）
    private func why(_ t: Trouble) -> String {
        t == .key && provider.twin && entry.isEmpty ? String(localized: "API 密钥不正确或已失效。如为国际站的密钥，请在下方填写国际站的 API 地址。") : t.words
    }

    /// 正在验证：写在格子下面，不只是右上角转圈
    private var checking: some View {
        HStack(spacing: 6) { if !home.asking { ProgressView().controlSize(.mini); Text("正在验证…") } }      // 还在问同不同意：没开始验证
    }

    /// 填的是 127.0.0.1、localhost：那是手机自己
    static func loopback(_ s: String) -> Bool {
        let host = (URL(string: s.contains("://") ? s : "http://" + s)?.host() ?? "").lowercased()
        return host == "127.0.0.1" || host == "localhost" || host == "::1" || host == "[::1]"
    }
    static let loopNote = String(localized: "无法连接：这是手机本机的地址。请填写运行服务的电脑地址（例如 192.168.1.5）。")

    /// 一步一步怎么接：默认收起
    private func stepList(_ title: String, _ steps: [Step]) -> some View {
            Section {
                DisclosureGroup(title, isExpanded: $guide) {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(i + 1)").font(.ui(.subheadline).monospacedDigit().weight(.semibold)).foregroundStyle(.tint)
                            .frame(width: 22, height: 22).background(.tint.opacity(0.14), in: .circle)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(s.text).font(.ui(.subheadline))
                            if let label = s.label, let act = s.act {
                                Button(label, action: act).font(.ui(.subheadline).weight(.medium)).buttonStyle(.borderless).foregroundStyle(.tint)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                }
            }
    }

    /// 官网走得通的那条路：填的是代理就走代理，不然直连
    private var siteProxy: String { Road.proxy(entry) }

    /// 扫到、粘贴进来的一段：认出地址和密钥，各放各的格
    private func take(_ raw: String, keyFirst: Bool) {
        let one = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // 粘贴的就是一串密钥：一行、没有空格、不像地址
        if keyFirst, !one.isEmpty, !one.contains("://"), !Road.looksLikeHost(one), !one.contains(where: { $0.isWhitespace }) { key = one; return }
        let r = Road.parse(raw)
        if let t = r.trouble {
            // 粘贴的就是一串密钥（没有空格、没有 ://）也认
            said = t
            return
        }
        if let a = r.address { entry = a }
        if let k = r.key { key = k }
        if !keyFirst { said = String(localized: "已填入扫码结果，请核对后轻点「连接」") }
    }

    private struct Step { let text: String; var label: String? = nil; var act: (() -> Void)? = nil }

    /// 这一家怎么接，一步一步
    private var steps: [Step] {
        [Step(text: String(localized: "在官网登录"), label: String(localized: "打开官网"), act: { site = true }),
         Step(text: String(localized: "在打开的页面中创建 API 密钥，并复制")),
         Step(text: provider.pay),
         Step(text: String(localized: "返回此处轻点「粘贴」，再轻点右上角的「连接」"))]
    }

    private func go() {
        guard ready else { return }
        trying = true
        work = Task {
            defer { trying = false }
            do {
                try await home.connect(provider, key: key, entry: provider.local ? Provider.lan(entry) : entry)
                trouble = nil
                linked = true
                if let done { done() } else { dismiss() }
            } catch is CancellationError { trouble = nil }      // 没同意把内容发过去：留在这页
            catch {
                let t = Trouble(error)
                trouble = t
                UIAccessibility.post(notification: .announcement, argument: why(t))      // 原因写在格子下面，旁白自己不会念
            }
        }
    }
}

/// app 自己的小浏览器：去官网注册、拿密钥。走的是这个 app 的代理，登录过的下次还在
struct Site: View {
    @Environment(\.dismiss) private var dismiss
    let url: URL
    let proxy: String
    let keep: String

    var body: some View {
        NavigationStack {
            Sheet(url: url, proxy: proxy, keep: keep).ignoresSafeArea(edges: .bottom)
                .navigationTitle(url.host() ?? "").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } }
                }
        }
    }

    private struct Sheet: UIViewRepresentable {
        let url: URL
        let proxy: String
        let keep: String

        func makeCoordinator() -> Watch { Watch() }

        func makeUIView(context: Context) -> WKWebView {
            let c = WKWebViewConfiguration()
            Site.used.insert(keep)
            let store = WKWebsiteDataStore(forIdentifier: Site.id(keep))
            let road = Client.road(proxy)
            store.proxyConfigurations = road.map { [$0] } ?? []      // 同一家的存放处会被重用：没代理也要明说
            c.websiteDataStore = store
            let w = WKWebView(frame: .zero, configuration: c)
            w.allowsBackForwardNavigationGestures = true
            w.navigationDelegate = context.coordinator
            context.coordinator.url = url
            context.coordinator.proxied = road != nil
            // 填了代理但写错了：不打开，免得绕过代理直连
            if proxy.trimmingCharacters(in: .whitespaces).isEmpty || road != nil { w.load(URLRequest(url: url)) }
            else { w.loadHTMLString("<p style='font:17px -apple-system;padding:24px'>" + String(localized: "代理地址格式不正确，未能打开。请返回修改后重试。") + "</p>", baseURL: nil) }
            return w
        }

        func updateUIView(_ w: WKWebView, context: Context) {}

        /// 打不开时说清楚，给个再试一次
        final class Watch: NSObject, WKNavigationDelegate {
            var url: URL?
            var proxied = false

            func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { show(w, e) }
            func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { show(w, e) }

            private func show(_ w: WKWebView, _ e: Error) {
                let ns = e as NSError
                if ns.domain == NSURLErrorDomain, ns.code == NSURLErrorCancelled { return }      // 自己跳走的，不算
                if ns.domain == "WebKitErrorDomain", ns.code == 102 { return }                    // 下载之类的，不算
                let why = proxied ? String(localized: "无法连接到服务器，或当前线路无法访问该服务器。请返回检查第二栏是否填写正确。") : String(localized: "无法连接。在中国大陆访问海外官网时，需要在第二栏填写自己服务器的代理地址。")
                let again = url.map { "<p><a href='\($0.absoluteString)' style='font-size:17px'>" + String(localized: "再试一次") + "</a></p>" } ?? ""
                w.loadHTMLString("<meta name='viewport' content='width=device-width'><div style='font:17px -apple-system;padding:24px;color:#444'><p>" + String(localized: "无法打开。") + "</p><p>\(why)</p>\(again)</div>", baseURL: nil)
            }
        }
    }

    /// 开过哪几家的官网：清网站数据时一起清
    static var used: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "sites.used") ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: "sites.used") }
    }

    /// 每一家一个固定的存放处
    static func id(_ s: String) -> UUID {
        var b = Array("newhome-site-".utf8) + Array(s.utf8)
        b += Array(repeating: 0, count: max(0, 16 - b.count))
        var h = [UInt8](repeating: 0, count: 16)
        for (i, x) in b.enumerated() { h[i % 16] = h[i % 16] &* 31 &+ x }
        return UUID(uuid: (h[0], h[1], h[2], h[3], h[4], h[5], h[6], h[7], h[8], h[9], h[10], h[11], h[12], h[13], h[14], h[15]))
    }
}
