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
    /// 连接换过几次（连上、断开都算）：半路的请求发现换过了就作废
    static var era = 0

    /// 这一次用的连接：地址、令牌、是第几次连的
    struct Link { let base: String, key: String, era: Int }
    static var now: Link? { linked ? Link(base: url, key: token, era: era) : nil }
    static func still(_ l: Link) -> Bool { era == l.era && url == l.base }

    nonisolated enum Trouble: Error, Equatable {
        case address, token, road, shut, late, odd, moved, status(Int)
        var words: String {
            switch self {
            case .address: String(localized: "地址无效")
            case .late: "发过去了，但没等到回音，不知道动没动。先用 home_devices 看看现在的状态，别直接再发一次"
            case .odd: String(localized: "无法识别返回内容，请检查地址是否为 Home Assistant")
            case .moved: "Home Assistant 刚断开或者换了，没动"
            case .token: String(localized: "访问令牌无效或已失效")
            case .road: String(localized: "无法连接。请确认与 Home Assistant 处于同一网络，或使用外网地址")
            case .shut: Lan.words
            case .status(let n): String(localized: "Home Assistant 返回错误（\(n)）")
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
    static func call(_ path: String, method: String = "GET", body: Any? = nil, base: String, token: String) async throws -> Any {
        guard let u = URL(string: base + path), u.host() != nil else { throw Trouble.address }
        var r = URLRequest(url: u, timeoutInterval: 12)
        r.httpMethod = method
        r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let body {
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let data: Data, resp: URLResponse
        do { (data, resp) = try await URLSession.shared.data(for: r, delegate: NoRedirect()) }
        catch {
            if Lan.shut(error) { throw Trouble.shut }
            // 改东西的请求：除非压根没连上，否则那边可能已经动了，不能当没动
            let never: Set<URLError.Code> = [.cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .notConnectedToInternet, .badURL, .unsupportedURL, .appTransportSecurityRequiresSecureConnection]
            if method != "GET", let c = (error as? URLError)?.code, !never.contains(c) { throw Trouble.late }
            throw Trouble.road
        }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 || code == 403 { throw Trouble.token }
        // 改东西的请求：网关超时、回的看不懂，都可能已经动了
        if method != "GET", code >= 500 || (200..<300).contains(code) && (try? JSONSerialization.jsonObject(with: data)) == nil { throw Trouble.late }
        guard (200..<300).contains(code) else { throw Trouble.status(code) }
        guard let got = try? JSONSerialization.jsonObject(with: data) else { throw Trouble.odd }
        return got
    }

    /// 全部设备，形状对不上就不当真
    static func states(_ l: Link) async throws -> [[String: Any]] {
        guard let all = try await call("/api/states", base: l.base, token: l.key) as? [[String: Any]], all.allSatisfy(Hass.shaped) else { throw Trouble.odd }
        return all
    }

    nonisolated static func shaped(_ s: [String: Any]) -> Bool { s["entity_id"] is String && s["state"] is String && s["attributes"] is [String: Any] }

    nonisolated final class NoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
        // 回调写法（async 那种写法这版编译器生成桥接时会崩）
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    /// 试着连一下（不存）：回家里有多少个设备。没填新令牌只能是原来那个地址，旧令牌不发给新地方
    static func check(_ address: String, _ key: String) async throws -> (base: String, key: String, count: Int) {
        let base = tidy(address)
        var k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if k.isEmpty, base == url { k = token }
        guard !base.isEmpty, !k.isEmpty else { throw Trouble.token }
        let all = try await states(Link(base: base, key: k, era: era))
        return (base, k, all.count)
    }

    static func save(_ base: String, _ key: String) -> Bool {
        guard Keychain.write("hass.token", key) else { return false }
        url = base
        era += 1
        return true
    }

    static func unlink() { Keychain.write("hass.token", ""); url = ""; era += 1 }

    /// 一个设备一行：编号「名字」：状态（单位、几个要紧的属性）
    nonisolated static func line(_ s: [String: Any]) -> String {
        let id = s["entity_id"] as? String ?? "", state = s["state"] as? String ?? ""
        let a = s["attributes"] as? [String: Any] ?? [:]
        var out = id + (a["friendly_name"].map { "「\($0)」" } ?? "") + "：" + state + ((a["unit_of_measurement"] as? String).map { " " + $0 } ?? "")
        let keys = ["brightness", "color_temp_kelvin", "temperature", "target_temp_low", "target_temp_high", "current_temperature", "min_temp", "max_temp", "hvac_modes", "preset_mode", "percentage", "current_position", "volume_level", "media_title", "device_class"]
        let extra = keys.compactMap { k in a[k].map { "\(k)=\(JSON.text($0))" } }
        if !extra.isEmpty { out += "（" + extra.joined(separator: "，") + "）" }
        return out
    }

    /// 放心直接动的几类；别的（门锁、安防、脚本、自动化、场景、按钮、遥控器……）都先问
    nonisolated static let easy: Set<String> = ["light", "fan", "climate", "media_player", "vacuum", "humidifier", "water_heater", "switch", "cover"]

    /// 要先问对方的：不在放心的几类里、按区域或设备一锅端的、没写设备的、认不出来的、一组好几个的、开关和窗帘里其实是门和锁的
    nonisolated static func risky(_ domain: String, _ ids: [String], _ body: [String: Any], states: [[String: Any]]) -> Bool {
        guard easy.contains(domain), !ids.isEmpty else { return true }
        if ["area_id", "device_id", "floor_id", "label_id"].contains(where: { body[$0] != nil }) { return true }
        let doorish = ["garage", "gate", "door", "lock", "车库", "大门", "门锁", "锁", "门"]
        for id in ids {
            guard id.hasPrefix(domain + ".") else { return true }      // 写的设备跟这一类对不上
            guard let s = states.first(where: { $0["entity_id"] as? String == id }), let a = s["attributes"] as? [String: Any] else { return true }      // 认不出来
            if a["entity_id"] != nil { return true }      // 是一组（灯组、风扇组也算）：里面有什么说不准
            guard domain == "switch" || domain == "cover" else { continue }
            if ["garage", "gate", "door", "lock"].contains(a["device_class"] as? String ?? "") { return true }
            let name = (id + " " + (a["friendly_name"] as? String ?? "")).lowercased()
            if doorish.contains(where: name.contains) { return true }
        }
        return false
    }
}

extension Home {
    /// 写进开头的一句：接着 Home Assistant 就告诉它能用
    func hassBrief(_ pool: Set<String>) -> String {
        let see = pool.contains("home_devices"), touch = pool.contains("home_control")
        guard Hass.linked, see || touch else { return "" }
        return "\n\n对方家里的智能设备接在 Home Assistant 上：" + [see ? "home_devices 看有什么、现在什么状态" : nil, touch ? "home_control 开关、调节" : nil].compactMap { $0 }.joined(separator: "，") + "。"
    }

    func homeDevices(_ d: [String: Any], key: String = "") async -> String {
        lifeEra[key] = Hass.era      // 读的是第几次连的那个（换了以后旧的不再带）
        let words = (d["words"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let domain = (d["domain"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let link = Hass.now else { return "Home Assistant 没连着" }
        do {
            let all = try await Hass.states(link)
            guard Hass.still(link) else { return Hass.Trouble.moved.words }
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
            // 空调上的温度不带单位，要另外问它家里用的是哪种
            if hit.contains(where: { ($0["entity_id"] as? String ?? "").hasPrefix("climate.") || ($0["entity_id"] as? String ?? "").hasPrefix("water_heater.") }),
               let c = try? await Hass.call("/api/config", base: link.base, token: link.key) as? [String: Any], let unit = (c["unit_system"] as? [String: Any])?["temperature"] as? String {
                out += "（空调、热水器的温度都是 \(unit)，设的时候也写成 \(unit)）\n"
            }
            return out + (n < hit.count ? "（还有 \(hit.count - n) 个没列，写 words 或 domain 缩小）" : "")
        } catch { return "没看成：" + ((error as? Hass.Trouble)?.words ?? "\(error)") }
    }

    func homeControl(_ d: [String: Any]) async -> String {
        let domain = (d["domain"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let service = (d["service"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789_")
        guard !domain.isEmpty, !service.isEmpty, domain.unicodeScalars.allSatisfy(plain.contains), service.unicodeScalars.allSatisfy(plain.contains) else { return "没写清楚 domain 和 service（比如 light、turn_on）" }
        guard let link = Hass.now else { return "Home Assistant 没连着" }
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
        let states: [[String: Any]]
        do { states = targets.isEmpty ? [] : try await Hass.states(link) }      // 看看是不是一组、是不是门
        catch { return "没动：" + ((error as? Hass.Trouble)?.words ?? "\(error)") }
        guard Hass.still(link) else { return Hass.Trouble.moved.words }
        if Hass.risky(domain, targets, body, states: states) {
            let what = "\(domain).\(service)" + (targets.isEmpty ? "（没写具体设备）" : "：" + targets.joined(separator: "、"))
            let extra = ["area_id", "device_id", "floor_id", "label_id"].compactMap { k in body[k].map { "\(k)=\(JSON.text($0))" } }
            let named = targets.map { id in (states.first { $0["entity_id"] as? String == id }?["attributes"] as? [String: Any])?["friendly_name"] as? String ?? id }      // 写设备的名字，不写一串编号
            let list = named.joined(separator: String(localized: "、"))      // 确认框里给人看的；what 是回给 AI 的
            let shown = (targets.isEmpty ? String(localized: "\(Home.deed("\(domain).\(service)"))（未指定设备）") : String(localized: "\(Home.deed("\(domain).\(service)"))：\(list)")) + extra.map { String(localized: "，") + $0 }.joined()
            guard await sure(shown + "\n" + String(localized: "门锁、安防、车库门、脚本等操作每次都需要你确认。")) else { return "对方没让动「\(what)」" }
        }
        guard Hass.still(link) else { return Hass.Trouble.moved.words }      // 等她点的时候断开或换了：不发给新的那个
        guard !Task.isCancelled else { return "停下了，没动" }
        do {
            // 回的应该是一串设备状态（空的也算）；别的样子说不准动没动
            guard let changed = try await Hass.call("/api/services/\(domain)/\(service)", method: "POST", body: body, base: link.base, token: link.key) as? [[String: Any]],
                  changed.allSatisfy(Hass.shaped) else { return Hass.Trouble.late.words }
            guard Hass.still(link) else { return "发过去了，可 Home Assistant 刚断开或换了，回来的状态不算" }
            if changed.isEmpty { return "发过去了（\(domain).\(service)），状态没变或者它没回" }
            return "好了，现在：\n" + changed.prefix(20).map(Hass.line).joined(separator: "\n")
        } catch Hass.Trouble.late {
            return Hass.Trouble.late.words
        } catch { return "没动成：" + ((error as? Hass.Trouble)?.words ?? "\(error)") }
    }

    /// 确认框里写的动作：认得的说人话，不认得的照原样
    nonisolated static func deed(_ s: String) -> String {
        switch s.split(separator: ".").last.map(String.init) ?? s {
        case "on", "turn_on": String(localized: "开启")
        case "off", "turn_off": String(localized: "关闭")
        case "lock": String(localized: "上锁")
        case "unlock": String(localized: "解锁")
        case "open", "open_cover": String(localized: "打开")
        case "close", "close_cover": String(localized: "关上")
        default: s
        }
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

/// 设置 → 外部连接 → Home Assistant：填地址和长期访问令牌
struct HassPage: View {
    @AppStorage("hass.url") private var saved = ""
    @State private var address = ""
    @State private var key = ""
    @State private var trying = false
    @State private var said: String?
    @State private var bad = false
    @State private var attempt = 0      // 第几次点连接：晚回来的旧那次不管转圈、不改表单
    @State private var unlinking = false

    private var moved: Bool { Hass.tidy(address) != saved }

    var body: some View {
        Form {
          Group {
            Section {
                TextField("服务器地址（如 homeassistant.local:8123）", text: $address)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField(saved.isEmpty || moved ? "长期访问令牌" : "长期访问令牌（留空则不更改）", text: $key)
            } footer: { Group {
                if let said { Text(said).foregroundStyle(bad ? Color.red : Color.secondary) }
                else if !saved.isEmpty { Text("已连接：\(saved)") } }.foot() }
            Section {
                Text("1. 在 Home Assistant 中打开「个人资料」→「安全」→「长期访问令牌」，创建并复制令牌").font(.ui(.subheadline))
                Text("2. 仅在家中使用时，填写 homeassistant.local:8123 或局域网地址；外出时也要使用，请填写 Nabu Casa 或其他外网地址").font(.ui(.subheadline))
                Text("3. 轻点右上角的「连接」完成连接。之后可直接让 AI 控制设备；门锁、安防、车库门等操作每次都会先请你确认").font(.ui(.subheadline))
            }
            if !saved.isEmpty {
                Section { Button("断开连接", role: .destructive) { unlinking = true } }
            }
          }
          .themedRow()      // 行底跟着「表面」走
        }
        .modifier(Floor())
        .navigationTitle("Home Assistant").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("断开 Home Assistant？", isPresented: $unlinking, titleVisibility: .visible) {
            Button("断开连接", role: .destructive) { unlinking = false; attempt += 1; Hass.unlink(); trying = false; said = nil; address = ""; key = "" }
        } message: { Text("已保存的地址和令牌将被删除，AI 将无法查看和控制家中的设备。") }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if trying { ProgressView() } else {
                    Button("连接") { go() }
                        .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || key.isEmpty && (saved.isEmpty || moved))
                }
            }
        }
        .onAppear { if address.isEmpty { address = saved } }
        .onChange(of: address) { if !key.isEmpty { key = "" } }      // 令牌是给填的那个地址的：地址一改就清掉，免得发给别处
    }

    private func go() {
        let era = Hass.era      // 等的时候在哪儿断开、连了别的：这次的结果不算
        let asked = Hass.tidy(address), typed = key      // 等的时候地址、令牌又改了：这次的结果也不算
        attempt += 1
        let mine = attempt
        trying = true
        Task {
            defer { if attempt == mine { trying = false } }
            do {
                let got = try await Hass.check(address, key)
                guard Hass.era == era, attempt == mine, Hass.tidy(address) == asked, key == typed else { return }
                guard Hass.save(got.base, got.key) else { bad = true; said = String(localized: "令牌保存失败，请重试"); return }
                key = ""; bad = false
                said = String(localized: "已连接，共 \(got.count) 个设备")
            } catch {
                guard Hass.era == era, attempt == mine, Hass.tidy(address) == asked, key == typed else { return }
                key = ""      // 没连上：填的令牌清掉，免得改了地址又发给别处
                bad = true
                said = (error as? Hass.Trouble)?.words ?? "\(error)"
            }
        }
    }
}
