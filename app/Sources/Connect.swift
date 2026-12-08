import SwiftUI
import WebKit

struct Choose: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(Provider.all) { p in NavigationLink(p.name, value: p) }
                .modifier(Floor())
                .navigationTitle("添加 AI").navigationBarTitleDisplayMode(.inline)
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
    @State private var linked = false
    @State private var site = false        // 开着官网
    @State private var scanning = false
    @State private var way = Way.api
    @State private var guide = false       // 「如何连接」展开着没有：没接过这家时展开
    enum Way: Hashable { case plan, api }

    private var ready: Bool { (provider.local ? !entry.trimmingCharacters(in: .whitespaces).isEmpty : !key.isEmpty) && !trying }

    var body: some View {
        Form {
            if provider.plan {
                Picker("怎么用", selection: $way) { Text("订阅").tag(Way.plan); Text("API").tag(Way.api) }
                    .pickerStyle(.segmented).listRowBackground(Color.clear).listRowInsets(.init())
            }
            if provider.local { lan } else if way == .plan && provider.plan { plan } else { api }
        }
        .modifier(Floor())
        .navigationTitle(provider.name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if done == nil { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
            if way == .api || !provider.plan {
                ToolbarItem(placement: .confirmationAction) {
                    if trying { ProgressView() } else { Button("连接", action: go).disabled(!ready) }
                }
            }
        }
        .animation(Motion.pick(Motion.layout), value: trouble)
        .animation(Motion.pick(Motion.layout), value: way)
        .sheet(isPresented: Binding { site || home.site?.id == provider.id } set: { if !$0 { site = false; home.site = nil } }) {
            if let u = URL(string: provider.keys) { Site(url: u, proxy: siteProxy, keep: provider.id) }
        }
        .sheet(isPresented: $scanning) { Scan { take($0, keyFirst: false) } }
        .safeAreaInset(edge: .bottom) { HelperBar() }
        .onAppear {
            if entry.isEmpty { entry = Keychain.read(provider.id + ".proxy") }
            guide = !home.minds.contains(where: { $0.keyID == provider.id })
        }
        .onChange(of: home.roads) { entry = Keychain.read(provider.id + ".proxy") }      // 小帮手替人填了：这页跟着换
        .onChange(of: entry, initial: true) { said = nil; trouble = nil; home.pageEntry = entry }
        .onDisappear { home.pageEntry = "" }
        .sensoryFeedback(.success, trigger: linked)
    }

    /// 用订阅：经电脑或 VPS 上的原版程序，用户自己在那边登录
    @ViewBuilder private var plan: some View {
        stepList([Step(text: "电脑上装新家小程序"),
                  Step(text: "在里面登录你的 \(provider.name)"),
                  Step(text: "扫它给的二维码")])
        Section { Text("电脑端即将推出，届时可扫码连接。").foregroundStyle(.secondary) }
    }

    /// 自己电脑上的模型：同一个 Wi-Fi 下填电脑的地址，密钥没设就空着
    @ViewBuilder private var lan: some View {
        Section {
            TextField("服务器地址（如 192.168.1.5:11434）", text: $entry)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().onSubmit(go)
                .accessibilityIdentifier("地址")
            SecureField("API 密钥（可选）", text: $key).onSubmit(go)
        } footer: {
            if let t = trouble { Text(t == .road ? "无法连接。请确认手机与电脑在同一 Wi-Fi 下，且模型服务已开启局域网访问。" : t.words).foregroundStyle(.red) }
            else if home.minds.contains(where: { $0.keyID == provider.id }) { Text("已连接过本地模型，重新连接将替换原有配置。") }
        }
        stepList([Step(text: "在电脑上启动 Ollama 或 LM Studio，并加载模型"),
                  Step(text: "开启局域网访问：Ollama 设置 OLLAMA_HOST=0.0.0.0；LM Studio 开启「在局域网中提供服务」"),
                  Step(text: "将手机与电脑连接到同一 Wi-Fi，填写电脑的局域网地址（Ollama 默认端口 11434，LM Studio 默认端口 1234），然后点右上角「连接」"),
                  Step(text: "外出时使用：需通过电脑端程序转发（开发中）")])
    }

    @ViewBuilder private var api: some View {
            Section {
                HStack {
                    SecureField("API 密钥", text: $key).onSubmit(go).accessibilityIdentifier("密钥")
                    if key.isEmpty {
                        PasteButton(payloadType: String.self) { got in
                            Task { @MainActor in
                                let had = entry.isEmpty
                                take(got.first ?? "", keyFirst: true)
                                if had && entry.isEmpty { go() }      // 只贴了密钥、没有别的地址：直接接；有地址就等对方看一眼再点「连接」
                            }
                        }
                        .buttonBorderShape(.capsule)
                    }
                }
                HStack {
                    TextField(provider.abroad ? "代理或中转地址（可选）" : "中转地址（可选）", text: $entry)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().onSubmit(go)
                        .accessibilityIdentifier("地址")
                    Button { scanning = true } label: { Image(systemName: "qrcode.viewfinder") }
                        .buttonStyle(.borderless).accessibilityLabel("扫码")
                }
            } footer: {
                if let t = trouble {
                    Text(t.words + (t == .road && provider.abroad && entry.isEmpty ? "，第二格填上代理地址，或者开着 VPN 再试" : "")).foregroundStyle(.red)
                } else if let said { Text(said).foregroundStyle(said.hasPrefix("已填入") ? Color.secondary : Color.red) }
                else if home.minds.contains(where: { $0.keyID == provider.id }) { Text("已连接 \(provider.name)，重新连接将替换现有配置。") }
            }
            stepList(steps)
    }

    /// 一步一步怎么接
    private func stepList(_ steps: [Step]) -> some View {
            Section {
                DisclosureGroup("如何连接", isExpanded: $guide) {      // 教程默认收起；还没接过这家时展开
                ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(i + 1)").font(.subheadline.monospacedDigit().weight(.semibold)).foregroundStyle(.tint)
                            .frame(width: 22, height: 22).background(.tint.opacity(0.14), in: .circle)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(s.text).font(.subheadline)
                            if let label = s.label, let act = s.act {
                                Button(label, action: act).font(.subheadline.weight(.medium)).buttonStyle(.borderless).foregroundStyle(.tint)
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
        if !keyFirst { said = "已填入扫码结果，请核对后轻点「连接」" }
    }

    private struct Step { let text: String; var label: String? = nil; var act: (() -> Void)? = nil }

    /// 这一家怎么接，一步一步
    private var steps: [Step] {
        (provider.abroad ? [Step(text: "推荐在第二格填上代理地址，以后不用开 VPN。不填的话，手机要一直开着 VPN 才能用")] : [])
        + [Step(text: "在官网登录", label: "打开官网", act: { site = true }),
         Step(text: "创建并复制 API 密钥"),
         Step(text: provider.pay),
         Step(text: "回到这里点「粘贴」；填了代理或中转地址的，再点右上角「连接」")]
    }

    private func go() {
        guard ready else { return }
        trying = true
        Task {
            defer { trying = false }
            do {
                try await home.connect(provider, key: key, entry: provider.local ? Provider.lan(entry) : entry)
                trouble = nil
                linked = true
                if let done { done() } else { dismiss() }
            } catch { trouble = Trouble(error) }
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
                    ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() }.buttonStyle(.glassProminent) }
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
            else { w.loadHTMLString("<p style='font:17px -apple-system;padding:24px'>代理地址写得不对，没打开。回去改一下再来。</p>", baseURL: nil) }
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
                let why = proxied ? "服务器连不上，或者这条路到不了它。回去看看第二格填得对不对。" : "连不上。在国内打开海外的官网，要在第二格填上自己服务器的代理。"
                let again = url.map { "<p><a href='\($0.absoluteString)' style='font-size:17px'>再试一次</a></p>" } ?? ""
                w.loadHTMLString("<meta name='viewport' content='width=device-width'><div style='font:17px -apple-system;padding:24px;color:#444'><p>打不开。</p><p>\(why)</p>\(again)</div>", baseURL: nil)
            }
        }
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
