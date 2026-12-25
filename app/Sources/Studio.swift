import SwiftUI

/// 直接画图的服务：聊天的 AI 自己不会画也行，填一把密钥（或者自己电脑的地址），谁在聊天都能叫它画。
/// 写法 12-19 照官方文档对的：火山方舟 docs/82379/1541523；fal 各模型的 llms.txt；电脑上的照 Stable Diffusion WebUI（Forge、reForge 一样）的 /sdapi/v1
nonisolated enum Studio: String, CaseIterable, Identifiable, Sendable {
    case ark, fal, mine
    var id: Self { self }

    var name: String {
        switch self { case .ark: String(localized: "火山方舟"); case .fal: "fal"; case .mine: String(localized: "我的电脑") }
    }

    /// 在画图那边当一家服务用时的编号：密钥也存在这个名下
    var spot: String { "studio." + rawValue }

    /// 在哪儿拿密钥
    var keys: String? {
        switch self {
        case .ark: "https://console.volcengine.com/ark/region:ark+cn-beijing/apiKey"
        case .fal: "https://fal.ai/dashboard/keys"
        case .mine: nil
        }
    }

    /// 能用的型号，头一个是平常用的
    var models: [String] {
        switch self {
        case .ark: ["doubao-seedream-5-5-261028"]
        case .fal: ["blackforestlabs/flux-3.1/text-to-image", "fal-ai/flux-2", "fal-ai/flux-1/schnell", "fal-ai/nano-banana-2/edit"]
        case .mine: ["Stable Diffusion"]
        }
    }

    /// 自己电脑的地址：填 192.168.1.5:7860 就行
    static var address: String {
        get { UserDefaults.standard.string(forKey: "studio.mine") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "studio.mine") }
    }

    static func tidy(_ s: String) -> String? {
        guard var c = URLComponents(string: Provider.lan(s)) else { return nil }      // 从浏览器里抄来的：问号、井号后面的、写在地址里的账号都不要
        (c.query, c.fragment, c.user, c.password) = (nil, nil, nil, nil)
        guard var t = c.string else { return nil }
        while t.hasSuffix("/") { t.removeLast() }
        for tail in ["/sdapi/v1", "/sdapi", "/docs"] where t.hasSuffix(tail) { t.removeLast(tail.count) }
        guard let u = URL(string: t), u.host() != nil, u.scheme == "https" || Provider.inside(t) else { return nil }      // 没加密的只许是家里的电脑
        return t + "/sdapi/v1"
    }

    var ready: Bool { self == .mine ? !Studio.address.isEmpty : !Keychain.read(spot).isEmpty }

    /// 画图那边认的样子
    var mind: Mind {
        let base = switch self { case .ark: "https://ark.cn-beijing.volces.com/api/v3"; case .fal: "https://fal.run"; case .mine: Studio.address }
        return Mind(id: spot, name: name, base: base, style: .openai, models: models, model: models[0])
    }

    static func of(_ m: Mind) -> Studio? { allCases.first { $0.spot == m.id } }
    static var all: [Mind] { allCases.filter(\.ready).map(\.mind) }

    func forget() {
        if self == .mine { Studio.address = "" }
        _ = Keychain.write(spot, "")
        if Ability.draw == spot { UserDefaults.standard.set("", forKey: "ability.draw") }
    }

    enum Check: Equatable { case ok, key, closed, away, shut, odd(String) }

    /// 试一下密钥对不对，不花钱：故意不写要画什么，密钥错的回 401，对的会嫌没写画面
    func check(key: String, address: String) async -> Check {
        var m = mind
        if self == .mine { m.base = address }
        var r: URLRequest
        switch self {
        case .ark:
            r = URLRequest(url: URL(string: m.base + "/images/generations")!, timeoutInterval: 20)
            r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
            r.httpBody = Data(JSON.write(["model": models[0], "prompt": ""]).utf8)
        case .fal:
            r = URLRequest(url: URL(string: m.base + "/" + models[0])!, timeoutInterval: 20)
            r.setValue("Key " + key, forHTTPHeaderField: "Authorization")
            r.httpBody = Data("{}".utf8)
        case .mine:
            guard let u = URL(string: address + "/sd-models") else { return .away }
            r = URLRequest(url: u, timeoutInterval: 10)
            if let pass = Studio.basic(key) { r.setValue(pass, forHTTPHeaderField: "Authorization") }
        }
        if self != .mine { r.httpMethod = "POST"; r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let s = URLSession(configuration: .ephemeral, delegate: Seek.Stay(), delegateQueue: nil)      // 不跟跳转：密钥不外带
        defer { s.finishTasksAndInvalidate() }
        let d: Data, resp: URLResponse
        do { (d, resp) = try await s.data(for: r) } catch { return Lan.shut(error) ? .shut : .away }
        return Studio.read(self, (resp as? HTTPURLResponse)?.statusCode ?? 0, String(decoding: d.prefix(2000), as: UTF8.self))
    }

    static func read(_ s: Studio, _ status: Int, _ body: String) -> Check {
        if status == 401 || status == 403 && s != .ark { return .key }
        if body.contains("ModelNotOpen") { return .closed }
        if s == .mine { return status != 200 ? .odd("\(status)") : body.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("[") ? .ok : .away }      // 回的得是一串模型：随便一个网页也会回 200
        return [200, 400, 422].contains(status) ? .ok : .odd("\(status)")
    }

    /// 电脑上开了 --api-auth 的：填「用户名:密码」
    static func basic(_ key: String) -> String? { key.contains(":") ? "Basic " + Data(key.utf8).base64EncodedString() : nil }
}

/// 服务配置 → 图片生成 → 图片服务
struct StudiosPage: View {
    @State private var turn = 0
    var body: some View {
        List {
            Section {
                ForEach(Studio.allCases) { s in
                    NavigationLink { StudioPage(studio: s) { turn += 1 } } label: {
                        LabeledContent(s.name, value: s.ready ? String(localized: "已连接") : String(localized: "未配置"))
                    }
                    .accessibilityIdentifier("图片服务." + s.rawValue)
                }
                .id(turn)
            }
            .themedRow()
        }
        .modifier(Floor())
        .navigationTitle("图片服务").navigationBarTitleDisplayMode(.inline)
    }
}

private struct StudioPage: View {
    let studio: Studio
    let done: () -> Void
    @State private var key = ""
    @State private var address = Studio.address.replacingOccurrences(of: "/sdapi/v1", with: "")
    @State private var busy = false
    @State private var said: String?
    @State private var good = false
    @State private var ready = false
    @State private var trial = 0      // 正在测的是第几回：测到一半点了移除，那一回就不算了

    var body: some View {
        Form {
            Group {
                Group { if studio == .mine {
                    Section {
                        TextField("服务器地址", text: $address, prompt: Text("如 192.168.1.5:7860"))
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("用户名:密码（可选）", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                    } footer: { Text("适用于 Stable Diffusion WebUI、Forge 等。启动时需加上 --api --listen，手机与电脑需连接同一 Wi-Fi。").foot() }
                } else {
                    Section {
                        SecureField(ready ? "已保存，留空则不更改" : "API 密钥", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                        if let k = studio.keys, let u = URL(string: k) { Link("获取 API 密钥", destination: u) }
                    } footer: { Text(studio == .ark ? "可生成图片和视频。需先在火山方舟控制台的「开通管理」中开通 Seedream（图片）和 Seedance（视频）。密钥仅保存在本机钥匙串中。" : "可生成图片和视频。密钥仅保存在本机钥匙串中。").foot() }
                }
                }.disabled(busy)
                Section {
                    Button(busy ? "正在测试…" : "测试并保存") { Task { await test() } }.disabled(busy || (studio == .mine ? address : key).trimmingCharacters(in: .whitespaces).isEmpty)
                    if ready { Button("移除", role: .destructive) { trial += 1; studio.forget(); (key, address, said, ready) = ("", "", nil, false); done() } }
                } footer: { Group { if let said { Text(said).foregroundStyle(good ? Color.secondary : Color.red) } }.foot() }
            }
            .themedRow()
        }
        .modifier(Floor())
        .navigationTitle(studio.name).navigationBarTitleDisplayMode(.inline)
        .onAppear { ready = studio.ready }
    }

    private func test() async {
        busy = true
        defer { busy = false }
        let secret = key.trimmingCharacters(in: .whitespacesAndNewlines)
        var at = ""
        if studio == .mine {
            guard let t = Studio.tidy(address) else { (good, said) = (false, String(localized: "地址格式不正确")); return }
            at = t
        }
        trial += 1
        let turn = trial, got = await studio.check(key: secret, address: at)
        guard turn == trial else { return }
        switch got {
        case .ok, .closed where studio != .ark:
            guard Keychain.write(studio.spot, secret) else { (good, said) = (false, String(localized: "密钥未能保存")); return }
            if studio == .mine { Studio.address = at }
            (key, ready, good, said) = ("", true, true, String(localized: "连接成功，已启用。"))
            done()
        case .closed:      // 密钥是对的，只是型号没开通：先存上，开通了就能用
            _ = Keychain.write(studio.spot, secret)
            (key, ready, good, said) = ("", true, false, String(localized: "密钥有效，但尚未开通 Seedream。请在火山方舟控制台开通后使用。"))
            done()
        case .key: (good, said) = (false, studio == .mine ? String(localized: "用户名或密码不正确") : String(localized: "API 密钥无效"))
        case .shut: (good, said) = (false, Lan.words)
        case .away: (good, said) = (false, studio == .mine ? String(localized: "无法连接。请确认电脑端已加上 --api --listen 启动，且与手机在同一 Wi-Fi 下。") : String(localized: "无法连接，请检查网络"))
        case .odd(let n): (good, said) = (false, String(localized: "服务返回错误（\(n)），请稍后重试"))
        }
    }
}
