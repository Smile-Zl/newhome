import SwiftUI

/// 接 Home Assistant：家里的灯、空调、插座、传感器……AI 能看能控制。
/// 地址存在这台手机上，长期访问令牌在钥匙串里，只发给填的那个地址
enum Hass {
    static var url: String {
        get { UserDefaults.standard.string(forKey: "hass.url") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "hass.url") }
    }
    static var token: String { Keychain.read("hass.token") }
    static var linked: Bool { !url.isEmpty && !token.isEmpty }

    nonisolated enum Trouble: Error, Equatable {
        case address, token, road, late, odd, status(Int)
        var words: String {
            switch self {
            case .address: "地址不对"
            case .late: "发过去了，但没等到回音，不知道动没动。先用 home_devices 看看现在的状态，别直接再发一次"
            case .odd: "那边回的不像 Home Assistant，看看地址对不对"
            case .token: "令牌不对，或者被删了"
            case .road: "连不上：在家用看看是不是同一个 Wi-Fi，在外面用要填外网地址"
            case .status(let n): "Home Assistant 回了 \(n)"
            }
        }
    }

    /// 填的地址：没写开头的当 http（家里一般没有证书），去掉末尾的 / 和 /api
    nonisolated static func tidy(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty, !t.contains("://") { t = "http://" + t }
        while t.hasSuffix("/") { t.removeLast() }
        if t.hasSuffix("/api") { t.removeLast(4) }
        while t.hasSuffix("/") { t.removeLast() }
        return t
    }

    /// 调一次它的接口。重定向不跟（令牌不能被带到别的地方去）
    static func call(_ path: String, method: String = "GET", body: Any? = nil, base: String? = nil, token: String? = nil) async throws -> Any {
        let b = base ?? url, t = token ?? self.token
        guard let u = URL(string: b + path), u.host() != nil else { throw Trouble.address }
        var r = URLRequest(url: u, timeoutInterval: 12)
        r.httpMethod = method
        r.setValue("Bearer " + t, forHTTPHeaderField: "Authorization")
        if let body {
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let data: Data, resp: URLResponse
        do { (data, resp) = try await URLSession.shared.data(for: r, delegate: NoRedirect()) }
        catch {
            // 改东西的请求超时：那边可能已经动了，不能当没动
            if method != "GET", (error as? URLError)?.code == .timedOut { throw Trouble.late }
            throw Trouble.road
        }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 || code == 403 { throw Trouble.token }
        guard (200..<300).contains(code) else { throw Trouble.status(code) }
        return (try? JSONSerialization.jsonObject(with: data)) ?? [:]
    }

    nonisolated final class NoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    /// 试着连一下（不存）：回家里有多少个设备。没填新令牌只能是原来那个地址，旧令牌不发给新地方
    static func check(_ address: String, _ key: String) async throws -> (base: String, key: String, count: Int) {
        let base = tidy(address)
        var k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if k.isEmpty, base == url { k = token }
        guard !base.isEmpty, !k.isEmpty else { throw Trouble.token }
        guard let all = try await call("/api/states", base: base, token: k) as? [[String: Any]],
              all.allSatisfy({ $0["entity_id"] is String }) else { throw Trouble.odd }
        return (base, k, all.count)
    }

    static func save(_ base: String, _ key: String) -> Bool {
        guard Keychain.write("hass.token", key) else { return false }
        url = base
        return true
    }

    static func unlink() { Keychain.write("hass.token", ""); url = "" }

    /// 一个设备一行：编号「名字」：状态（单位、几个要紧的属性）
    nonisolated static func line(_ s: [String: Any]) -> String {
        let id = s["entity_id"] as? String ?? "", state = s["state"] as? String ?? ""
        let a = s["attributes"] as? [String: Any] ?? [:]
        var out = id + (a["friendly_name"].map { "「\($0)」" } ?? "") + "：" + state + ((a["unit_of_measurement"] as? String).map { " " + $0 } ?? "")
        let keys = ["brightness", "color_temp_kelvin", "temperature", "current_temperature", "hvac_modes", "preset_mode", "percentage", "current_position", "volume_level", "media_title", "device_class"]
        let extra = keys.compactMap { k in a[k].map { "\(k)=\(JSON.text($0))" } }
        if !extra.isEmpty { out += "（" + extra.joined(separator: "，") + "）" }
        return out
    }

    /// 放心直接动的几类；别的（门锁、安防、脚本、自动化、场景、按钮……）都先问
    nonisolated static let easy: Set<String> = ["light", "fan", "climate", "media_player", "vacuum", "humidifier", "water_heater", "remote", "switch", "cover"]

    /// 要先问对方的：不在放心的几类里、按区域或设备一锅端的、没写设备的、开关和窗帘里其实是门和锁的
    nonisolated static func risky(_ domain: String, _ ids: [String], _ body: [String: Any], states: [[String: Any]]) -> Bool {
        guard easy.contains(domain), !ids.isEmpty else { return true }
        if ["area_id", "device_id", "floor_id", "label_id"].contains(where: { body[$0] != nil }) { return true }
        let doorish = ["garage", "gate", "door", "lock", "车库", "大门", "门锁", "锁", "门"]
        for id in ids {
            guard id.hasPrefix(domain + ".") else { return true }      // 写的设备跟这一类对不上
            guard domain == "switch" || domain == "cover" else { continue }
            let a = states.first { $0["entity_id"] as? String == id }?["attributes"] as? [String: Any] ?? [:]
            if ["garage", "gate", "door", "lock"].contains(a["device_class"] as? String ?? "") { return true }
            let name = (id + " " + (a["friendly_name"] as? String ?? "")).lowercased()
            if doorish.contains(where: name.contains) { return true }
        }
        return false
    }
}

extension Home {
    /// 写进开头的一句：接着 Home Assistant 就告诉它能用
    var hassBrief: String { Hass.linked ? "\n\n对方家里的智能设备接在 Home Assistant 上：home_devices 看有什么、现在什么状态，home_control 开关、调节。" : "" }

    func homeDevices(_ d: [String: Any]) async -> String {
        let words = (d["words"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let domain = (d["domain"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        do {
            let all = try await Hass.call("/api/states") as? [[String: Any]] ?? []
            let quiet: Set<String> = ["update", "zone", "sun", "event", "conversation", "tts", "stt", "wake_word", "assist_satellite", "image", "tag"]
            let hit = all.filter { s in
                let id = (s["entity_id"] as? String ?? "").lowercased()
                let name = ((s["attributes"] as? [String: Any])?["friendly_name"] as? String ?? "").lowercased()
                let dom = String(id.split(separator: ".").first ?? "")
                if !domain.isEmpty { return dom == domain && (words.isEmpty || id.contains(words) || name.contains(words)) }
                if !words.isEmpty { return id.contains(words) || name.contains(words) }
                return !quiet.contains(dom)
            }
            if hit.isEmpty { return words.isEmpty && domain.isEmpty ? "家里还没有设备" : "没找到对得上的，一共 \(all.count) 个，换个词或者不写再看" }
            var out = "", n = 0
            for s in hit.sorted(by: { ($0["entity_id"] as? String ?? "") < ($1["entity_id"] as? String ?? "") }) {
                let l = Hass.line(s)
                if out.count + l.count > 6000 { break }
                out += l + "\n"; n += 1
            }
            return out + (n < hit.count ? "（还有 \(hit.count - n) 个没列，写 words 或 domain 缩小）" : "")
        } catch { return "没看成：" + ((error as? Hass.Trouble)?.words ?? "\(error)") }
    }

    func homeControl(_ d: [String: Any]) async -> String {
        let domain = (d["domain"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let service = (d["service"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789_")
        guard !domain.isEmpty, !service.isEmpty, domain.unicodeScalars.allSatisfy(plain.contains), service.unicodeScalars.allSatisfy(plain.contains) else { return "没写清楚 domain 和 service（比如 light、turn_on）" }
        let ids: [String] = switch d["entity_id"] {
        case let one as String: one.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        case let many as [String]: many
        default: []
        }
        var body = d["data"] as? [String: Any] ?? [:]
        let given: [String] = switch body["entity_id"] {      // data 里也可能写了设备：一起算
        case let one as String: [one]
        case let many as [String]: many
        default: []
        }
        let targets = Array(Set(ids + given)).sorted()
        if !targets.isEmpty { body["entity_id"] = targets }
        do {
            let states = ["switch", "cover"].contains(domain) ? (try await Hass.call("/api/states") as? [[String: Any]] ?? []) : []
            if Hass.risky(domain, targets, body, states: states) {
                let what = "\(domain).\(service)" + (targets.isEmpty ? "（没写具体设备）" : "：" + targets.joined(separator: "、"))
                let extra = ["area_id", "device_id", "floor_id", "label_id"].compactMap { k in body[k].map { "\(k)=\(JSON.text($0))" } }
                guard await sure(what + (extra.isEmpty ? "" : "，" + extra.joined(separator: "，")) + "\n门锁、安防、车库门、脚本这类，每次都先问你。") else { return "对方没让动「\(what)」" }
            }
            let changed = try await Hass.call("/api/services/\(domain)/\(service)", method: "POST", body: body) as? [[String: Any]] ?? []
            if changed.isEmpty { return "发过去了（\(domain).\(service)），状态没变或者它没回" }
            return "好了，现在：\n" + changed.prefix(20).map(Hass.line).joined(separator: "\n")
        } catch { return "没动成：" + ((error as? Hass.Trouble)?.words ?? "\(error)") }
    }

    /// 问对方一句「可以吗」，点了可以才算。停了、正问着别的，都算不行
    func sure(_ what: String) async -> Bool {
        guard sureAnswer == nil, !Task.isCancelled else { return false }
        let yes = await withCheckedContinuation { c in sureAnswer = c; sureAsk = what }
        return yes && !Task.isCancelled
    }

    func answerSure(_ yes: Bool) {
        sureAsk = nil
        sureAnswer?.resume(returning: yes)
        sureAnswer = nil
    }
}

/// 设置 → 工具 → Home Assistant：填地址和长期访问令牌
struct HassPage: View {
    @AppStorage("hass.url") private var saved = ""
    @State private var address = ""
    @State private var key = ""
    @State private var trying = false
    @State private var said: String?
    @State private var bad = false
    @State private var attempt = 0      // 点了断开、又点了连接：晚回来的旧结果不算

    private var moved: Bool { Hass.tidy(address) != saved }

    var body: some View {
        Form {
            Section {
                TextField("地址，比如 homeassistant.local:8123", text: $address)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField(saved.isEmpty || moved ? "长期访问令牌" : "长期访问令牌（不换就空着）", text: $key)
            } footer: {
                if let said { Text(said).foregroundStyle(bad ? Color.red : Color.secondary) }
                else if !saved.isEmpty { Text("已连接：" + saved) }
            }
            Section {
                Text("1. 在 Home Assistant 里点左下角你的名字 → 安全 → 长期访问令牌 → 创建，复制").font(.subheadline)
                Text("2. 只在家用，填 homeassistant.local:8123 或它的局域网地址；出门也想用，填 Nabu Casa 或你自己的外网地址").font(.subheadline)
                Text("3. 点右上角 ✓。连上以后跟 AI 说「把客厅灯关了」就行；开门锁、撤布防、开车库门会先问你").font(.subheadline)
            }
            if !saved.isEmpty {
                Section { Button("断开", role: .destructive) { attempt += 1; trying = false; Hass.unlink(); said = nil; address = "" } }
            }
        }
        .modifier(Floor())
        .navigationTitle("Home Assistant").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if trying { ProgressView() } else {
                    Button { go() } label: { Image(systemName: "checkmark") }
                        .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || key.isEmpty && (saved.isEmpty || moved))
                        .accessibilityLabel("连接")
                }
            }
        }
        .onAppear { if address.isEmpty { address = saved } }
    }

    private func go() {
        attempt += 1
        let mine = attempt
        trying = true
        Task {
            defer { if attempt == mine { trying = false } }
            do {
                let got = try await Hass.check(address, key)
                guard attempt == mine else { return }      // 等的时候点了断开
                guard Hass.save(got.base, got.key) else { bad = true; said = "令牌没存住，再试一次"; return }
                key = ""; bad = false
                said = "接上了，家里有 \(got.count) 个设备"
            } catch {
                guard attempt == mine else { return }
                bad = true
                said = (error as? Hass.Trouble)?.words ?? "\(error)"
            }
        }
    }
}
