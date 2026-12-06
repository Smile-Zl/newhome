import SwiftUI
import WebKit

struct Choose: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(Provider.all) { p in NavigationLink(p.name, value: p) }
                .modifier(Floor())
                .navigationTitle("接哪一家").navigationBarTitleDisplayMode(.inline)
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
    @State private var address = ""
    @State private var proxy = ""
    @State private var trouble: Trouble?
    @State private var trying = false
    @State private var linked = false
    @State private var road = false       // 自己点了要走代理
    @State private var site = false       // 开着官网

    private var ready: Bool { !key.isEmpty && !(provider.own && address.isEmpty) && !trying }
    private var stuck: Bool { trouble == .road && (provider.abroad || provider.own) }

    var body: some View {
        Form {
            if provider.own { Section { field("地址", $address) } }
            Section {
                HStack {
                    SecureField("密钥", text: $key).onSubmit(go)
                    if key.isEmpty {
                        PasteButton(payloadType: String.self) { got in
                            Task { @MainActor in
                                key = (got.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                                go()
                            }
                        }
                        .buttonBorderShape(.capsule)
                    }
                }
            } footer: {
                if let t = trouble {
                    Text(t.words).foregroundStyle(.red)
                } else if !provider.keys.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Button("去 \(provider.name) 拿密钥") { site = true }
                        if provider.abroad, !road { Button("要走代理") { withAnimation { road = true } } }
                    }
                    .font(.subheadline).buttonStyle(.borderless).foregroundStyle(.tint)
                }
            }
            if stuck || road {
                Section { field("代理地址", $proxy) } header: { Text("换条路") } footer: { Text("只有这个 app 找 AI 时走这里，别的照常") }
                if !provider.own { Section { field("中转地址", $address) } }
            }
        }
        .modifier(Floor())
        .navigationTitle(provider.name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if done == nil { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
            ToolbarItem(placement: .confirmationAction) { if trying { ProgressView() } else { Button("接上", action: go).disabled(!ready) } }
        }
        .animation(.smooth, value: trouble)
        .sheet(isPresented: Binding { site || home.site?.id == provider.id } set: { if !$0 { site = false; home.site = nil } }) {
            if let u = URL(string: provider.keys) { Site(url: u, proxy: proxy.isEmpty ? Keychain.read(provider.id + ".proxy") : proxy, keep: provider.id) }
        }
        .safeAreaInset(edge: .bottom) { HelperBar() }
        .onAppear { proxy = Keychain.read(provider.id + ".proxy") }
        .onChange(of: home.roads) {      // 小帮手替人填了代理：这页跟着换，开官网也用新的
            proxy = Keychain.read(provider.id + ".proxy")
            if !proxy.isEmpty { road = true }
        }
        .sensoryFeedback(.success, trigger: linked)
    }

    private func field(_ name: String, _ text: Binding<String>) -> some View {
        TextField(name, text: text).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().onSubmit(go)
    }

    private func go() {
        guard ready else { return }
        trying = true
        Task {
            defer { trying = false }
            do {
                try await home.connect(provider, key: key, address: address, proxy: proxy)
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
                    ToolbarItem(placement: .confirmationAction) { Button("拿好了") { dismiss() }.buttonStyle(.glassProminent) }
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
                let why = proxied ? "代理连不上，或者这条路到不了它。回去看看代理地址对不对。" : "连不上。在国内打开海外的官网要走代理：回去点「要走代理」填上。"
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
