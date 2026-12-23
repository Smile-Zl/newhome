import AuthenticationServices
import CryptoKit
import Network
import SwiftUI

/// MCP 服务的网页登录（OAuth 2.1，MCP 规范里写的那一套）：填地址、点「连接」，对方要登录就打开它的登录页，登好自己回来。
/// 登录换来的令牌只存这台手机的钥匙串，只发给那个服务；快到期自己换新的，换不动了才请对方重新登
nonisolated enum McpLogin {
    /// 登好以后留下的，整份存钥匙串
    struct Pass: Codable, Equatable, Sendable {
        var token: String
        var refresh: String?
        var until: Date?        // 到什么时候；对方没说是 nil
        var door: URL           // 在哪儿换新的
        var client: String      // 登记时对方给的编号
        var secret: String?
        var basic = false       // secret 放在请求头里（不然放正文）
        var resource: String?
    }

    /// 对方的登录在哪几个地址
    struct Gate: Equatable, Sendable {
        var issuer: String
        var authorize: URL
        var token: URL
        var register: URL
        var resource: String
        var scope: String?
        var signs = false       // 回来的地址里会写明是哪一家回的：该写没写的不收
        var renews = true       // 能不能续期
        var way = "none"        // 换令牌时怎么说自己是谁
    }

    /// 登录窗口认的回跳：从本机那个口子（McpDoor）转过来的最后一步。对方只收网站和 localhost 的地址，不收这种
    static let scheme = "app.newhome"
    static let back = "app.newhome://mcp/callback"

    static func pass(_ id: String) -> Pass? { try? JSONDecoder().decode(Pass.self, from: Data(Keychain.read("mcp.pass." + id).utf8)) }
    @discardableResult static func keep(_ id: String, _ p: Pass?) -> Bool {
        guard let p else { return Keychain.write("mcp.pass." + id, "") }
        guard let d = try? JSONEncoder().encode(p) else { return false }
        return Keychain.write("mcp.pass." + id, String(decoding: d, as: UTF8.self))
    }

    // MARK: 登一次

    /// 拿工具列表；对方要登录的，打开登录页登好再拿。填了密钥的不登：密钥不对就说不对
    /// id：已经加好的那个服务（用它存着的）；新加的是 nil
    @MainActor static func open(_ server: URL, id: String?, key typed: String, _ web: WebAuthenticationSession) async throws -> (tools: [McpTool], pass: Pass?) {
        do {
            var key = typed
            if let id { key = try await McpKeys.shared.key(id) }
            return (try await Mcp.list(server, key: key), nil)
        } catch let e as Mcp.Trouble where [.key, .barred, .login].contains(e) && typed.isEmpty {
            let p = try await enter(server, web)
            return (try await Mcp.list(server, key: p.token), p)
        }
    }

    @MainActor private static func enter(_ server: URL, _ web: WebAuthenticationSession) async throws -> Pass {
        let g = try await gate(server), door = McpDoor()
        defer { door.close() }
        guard let port = await door.open() else { throw Mcp.Trouble.net }
        // 登到一半切出去看邮箱里的验证码：系统会把那个口子收走，回来照原样再开
        let watch = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { _ in door.reopen() }
        defer { NotificationCenter.default.removeObserver(watch) }
        let home = "http://localhost:\(port)/callback"
        let me = try await enroll(g, back: home)
        let verifier = dice(32), state = dice(16)
        guard let page = Self.page(g, client: me.client, back: home, verifier: verifier, state: state) else { throw Mcp.Trouble.shape }
        try Task.checkCancellation()      // 找地方、登记的时候点了取消：不再弹登录页
        let came: URL
        do { came = try await web.authenticate(using: page, callbackURLScheme: scheme) }
        catch let e as ASWebAuthenticationSessionError where e.code == .canceledLogin { throw CancellationError() }      // 自己关掉的：不算出错
        let code = try Self.code(came, state: state, issuer: g.issuer, signs: g.signs)
        let blank = Pass(token: "", door: g.token, client: me.client, secret: me.secret, basic: me.basic, resource: g.resource)
        return try await trade(blank, [("grant_type", "authorization_code"), ("code", code), ("redirect_uri", home), ("code_verifier", verifier)])
    }

    /// 换一张新的（旧的到期了、或者对方不认了）
    static func renew(_ p: Pass) async throws -> Pass {
        guard let r = p.refresh else { throw Mcp.Trouble.login }
        return try await trade(p, [("grant_type", "refresh_token"), ("refresh_token", r)])
    }

    // MARK: 找登录的地方

    /// 先问那个服务「登录去哪儿」，再去登录那边读它的说明。没有登录这回事的（只认密钥）报 .key
    static func gate(_ server: URL) async throws -> Gate {
        let hint = await challenge(server)
        var about: [String: Any]?
        for u in [param("resource_metadata", in: hint).flatMap(secure)].compactMap({ $0 }) + places(server, "oauth-protected-resource") {
            if let d = await read(u), d["authorization_servers"] is [String] { about = d; break }
        }
        let resource = about?["resource"] as? String ?? server.absoluteString
        guard covers(resource, server) else { throw Mcp.Trouble.shape }      // 说的是别的服务：不当真
        // 它写了几家能登的，挨个看；没写的（老一点的服务）就是它自己
        let doors = ((about?["authorization_servers"] as? [String]) ?? [origin(server)]).prefix(3).compactMap(secure)
        var odd = false      // 有能登的，可是用的办法我们不会：别的几家都试完了才说
        for (from, u) in doors.flatMap({ d in spots(d).map { (d, $0) } }) {
            guard let d = await read(u), let issuer = d["issuer"] as? String, let a = secure(d["authorization_endpoint"] as? String), let t = secure(d["token_endpoint"] as? String) else { continue }
            // 说明得是它本人的：不然能把别家的登录码骗去。老一点的服务没写登录去哪儿，只要是同一家的网站就行
            guard about == nil ? kin(URL(string: issuer), server) : same(issuer, from.absoluteString) else { continue }
            if let list = d["protected_resources"] as? [String], !list.contains(where: { same($0, resource) }) { continue }      // 登录那边写了它管哪几个服务，这个不在里面：不把登录交给它
            guard let reg = secure(d["registration_endpoint"] as? String) else { continue }      // 要先在它后台登记应用的（GitHub）：只能填密钥
            guard (d["code_challenge_methods_supported"] as? [String])?.contains("S256") == true else { odd = true; continue }
            var scope = param("scope", in: hint) ?? (about?["scopes_supported"] as? [String])?.joined(separator: " ")
            if let s = scope, !s.isEmpty, (d["scopes_supported"] as? [String])?.contains("offline_access") == true, !s.split(separator: " ").contains("offline_access") { scope = s + " offline_access" }      // 能自己续期的那一项
            let ways = d["token_endpoint_auth_methods_supported"] as? [String] ?? ["none"]
            guard let way = ["none", "client_secret_post", "client_secret_basic"].first(where: ways.contains) else { odd = true; continue }
            return Gate(issuer: issuer, authorize: a, token: t, register: reg, resource: resource, scope: scope, signs: d["authorization_response_iss_parameter_supported"] as? Bool == true,
                        renews: (d["grant_types_supported"] as? [String])?.contains("refresh_token") ?? true, way: way)
        }
        throw odd ? Mcp.Trouble.said(String(localized: "暂不支持此服务的登录方式")) : Mcp.Trouble.key
    }

    /// 一家登录服务的说明可能放的几个地方
    static func spots(_ d: URL) -> [URL] {
        let slim = d.absoluteString.hasSuffix("/") ? String(d.absoluteString.dropLast()) : d.absoluteString
        var out = places(d, "oauth-authorization-server") + places(d, "openid-configuration")
        if let u = secure(slim + "/.well-known/openid-configuration"), !out.contains(u) { out.append(u) }
        return out
    }

    /// 不带密钥敲一下门，看它回的「登录去哪儿」（WWW-Authenticate）
    private static func challenge(_ server: URL) async -> String {
        var r = URLRequest(url: server, timeoutInterval: 20)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        r.httpBody = Data(JSON.write(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": Mcp.versions[0], "capabilities": [String: Any](), "clientInfo": ["name": "newhome", "version": "1.0"]] as [String: Any]]).utf8)
        let s = URLSession(configuration: .ephemeral, delegate: Seek.Stay(), delegateQueue: nil)
        defer { s.invalidateAndCancel() }
        guard let (_, response) = try? await s.bytes(for: r) else { return "" }
        return (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "WWW-Authenticate") ?? ""
    }

    /// 从那一行里取一项：name="…" 或 name=…
    static func param(_ name: String, in line: String) -> String? {
        guard let r = line.range(of: "(^|[\\s,])" + name + "\\s*=\\s*(\"[^\"]*\"|[^\\s,\"]+)", options: [.regularExpression, .caseInsensitive]), let eq = line[r].firstIndex(of: "=") else { return nil }
        let v = line[r][line.index(after: eq)...].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
        return v.isEmpty ? nil : v
    }

    /// 说明可能放的几个地方：先带路径的，再根上的
    static func places(_ u: URL, _ name: String) -> [URL] {
        let path = u.path(percentEncoded: true)
        let tail = path.hasSuffix("/") ? String(path.dropLast()) : path
        return (tail.isEmpty ? [""] : [tail, ""]).compactMap { secure(origin(u) + "/.well-known/" + name + $0) }
    }

    static func origin(_ u: URL) -> String { (u.scheme ?? "https").lowercased() + "://" + (u.host() ?? "").lowercased() + (u.port.map { ":\($0)" } ?? "") }
    static func secure(_ s: String?) -> URL? { s.flatMap { URL(string: $0) }.flatMap { $0.scheme?.lowercased() == "https" && !($0.host() ?? "").isEmpty ? $0 : nil } }
    static func same(_ a: String, _ b: String) -> Bool { (a.hasSuffix("/") ? String(a.dropLast()) : a) == (b.hasSuffix("/") ? String(b.dropLast()) : b) }

    /// 它说的那个服务管不管得着我们连的地址：同一个网站，路径在它底下
    static func covers(_ resource: String, _ server: URL) -> Bool {
        guard let r = URL(string: resource), origin(r) == origin(server) else { return false }
        let a = r.path(), b = server.path()
        return a.isEmpty || a == "/" || a == b || (b + "/").hasPrefix(a.hasSuffix("/") ? a : a + "/")
    }

    /// 是不是同一家的网站（mcp.a.com 和 auth.a.com）
    static func kin(_ a: URL?, _ b: URL) -> Bool {
        let two = { (u: URL?) in (u?.host() ?? "").lowercased().split(separator: ".").suffix(2).joined(separator: ".") }
        return two(a) == two(b) && !two(b).isEmpty
    }

    // MARK: 登录那几步

    /// 在它那儿登记一下「我是谁、登好回哪儿」，它给一个编号
    private static func enroll(_ g: Gate, back: String) async throws -> (client: String, secret: String?, basic: Bool) {
        var body: [String: Any] = ["client_name": "Yowo", "redirect_uris": [back], "application_type": "native", "grant_types": ["authorization_code"] + (g.renews ? ["refresh_token"] : []),
                                   "response_types": ["code"], "token_endpoint_auth_method": g.way]
        if let s = g.scope, !s.isEmpty { body["scope"] = s }
        var r = URLRequest(url: g.register, timeoutInterval: 20)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data(JSON.write(body).utf8)
        let (m, status) = try await send(r)
        guard (200..<300).contains(status), let id = m["client_id"] as? String, !id.isEmpty else { throw words(m, status) }
        let secret = m["client_secret"] as? String
        let way = m["token_endpoint_auth_method"] as? String ?? (secret == nil ? "none" : g.way == "none" ? "client_secret_basic" : g.way)
        return (id, way == "none" ? nil : secret, way == "client_secret_basic" && secret != nil)
    }

    /// 登录页的地址
    static func page(_ g: Gate, client: String, back: String, verifier: String, state: String) -> URL? {
        var q = [("response_type", "code"), ("client_id", client), ("redirect_uri", back), ("code_challenge", stamp(verifier)), ("code_challenge_method", "S256"), ("state", state), ("resource", g.resource)]
        if let s = g.scope, !s.isEmpty { q.append(("scope", s)) }
        let base = g.authorize.absoluteString
        return URL(string: base + (base.contains("?") ? "&" : "?") + form(q))
    }

    /// 登好以后回来的地址里取登录码。不是这一次的、不是那一家回的都不要
    static func code(_ u: URL, state: String, issuer: String, signs: Bool) throws -> String {
        let q = Dictionary((URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        guard q["state"] == state else { throw Mcp.Trouble.shape }
        if let iss = q["iss"] ?? (signs ? "" : nil), !same(iss, issuer) { throw Mcp.Trouble.shape }
        if let e = q["error"] {
            if e == "access_denied" { throw CancellationError() }      // 在登录页点了不同意
            throw Mcp.Trouble.said(q["error_description"] ?? e)
        }
        guard let c = q["code"], !c.isEmpty else { throw Mcp.Trouble.shape }
        return c
    }

    /// 拿登录码、或者旧的续期码，换一张能用的
    private static func trade(_ old: Pass, _ fields: [(String, String)]) async throws -> Pass {
        var p = old, q = fields
        var r = URLRequest(url: p.door, timeoutInterval: 20)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if p.basic, let s = p.secret {
            r.setValue("Basic " + Data((escaped(p.client) + ":" + escaped(s)).utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        } else {
            q.append(("client_id", p.client))
            if let s = p.secret { q.append(("client_secret", s)) }
        }
        if let x = p.resource { q.append(("resource", x)) }
        r.httpBody = Data(form(q).utf8)
        let (m, status) = try await send(r)
        guard (200..<300).contains(status), let token = m["access_token"] as? String, !token.isEmpty else {
            if ["invalid_grant", "invalid_client", "unauthorized_client"].contains(m["error"] as? String ?? "") || status == 401 { throw Mcp.Trouble.login }
            throw words(m, status)
        }
        p.token = token
        if let n = m["refresh_token"] as? String, !n.isEmpty { p.refresh = n }      // 没给新的就接着用旧的
        let life = (m["expires_in"] as? NSNumber)?.doubleValue ?? (m["expires_in"] as? String).flatMap { Double($0) }
        p.until = life.map { Date.now.addingTimeInterval($0) }
        return p
    }

    private static func words(_ m: [String: Any], _ status: Int) -> Mcp.Trouble {
        if let e = m["error_description"] as? String ?? m["error"] as? String { return .said(e) }
        return (200..<300).contains(status) ? .shape : .status(status)
    }

    private static func read(_ u: URL) async -> [String: Any]? {
        var r = URLRequest(url: u, timeoutInterval: 15)
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (m, status) = try? await send(r), status == 200, !m.isEmpty else { return nil }
        return m
    }

    /// 发一次。不跟跳转（登录码、令牌不能被带到别处），不留 cookie
    private static func send(_ r: URLRequest) async throws -> ([String: Any], Int) {
        let s = URLSession(configuration: .ephemeral, delegate: Seek.Stay(), delegateQueue: nil)
        defer { s.finishTasksAndInvalidate() }
        guard let (d, response) = try? await s.data(for: r), let http = response as? HTTPURLResponse else { throw Mcp.Trouble.net }
        guard d.count < 1_000_000 else { throw Mcp.Trouble.shape }
        return (JSON.read(String(decoding: d, as: UTF8.self)) ?? [:], http.statusCode)
    }

    static func stamp(_ verifier: String) -> String { Backstage.b64url(Data(SHA256.hash(data: Data(verifier.utf8)))) }
    private static func dice(_ n: Int) -> String { Backstage.b64url(Data((0..<n).map { _ in UInt8.random(in: 0...255) })) }
    static func escaped(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? "" }
    static func form(_ q: [(String, String)]) -> String { q.map { $0.0 + "=" + escaped($0.1) }.joined(separator: "&") }
}

/// 每个 MCP 服务现在该用的那把：登录来的快到期就先换新的，没登录的是填的密钥。
/// 几个工具一起跑也只换一次（续期码用过就作废，换两次会把自己弄掉线）
actor McpKeys {
    static let shared = McpKeys()
    private var making: [String: Task<McpLogin.Pass, any Error>] = [:]
    private var loose: [String: (old: McpLogin.Pass, new: McpLogin.Pass)] = [:]      // 换到了新的、钥匙串却没写进去：旧的那边已经不认了，先拿在手上，下回再写

    /// bad：对方刚说不认的那一把，还是它就换一张
    func key(_ id: String, bad: String? = nil) async throws -> String {
        guard let kept = McpLogin.pass(id) else { loose[id] = nil; return Mcp.key(id) }
        let p = loose[id].flatMap { $0.old == kept ? $0.new : nil } ?? kept
        if let l = loose[id], l.old != kept || McpLogin.keep(id, l.new) { loose[id] = nil }
        let spent = p.until.map { $0.timeIntervalSinceNow < (p.refresh == nil ? 0 : 60) } ?? false      // 能续的提前一分钟换；续不了的用到真到期
        guard spent || p.token == bad else { return p.token }
        if let t = making[id] {
            let new = try await t.value
            guard let now = McpLogin.pass(id) else { throw Mcp.Trouble.login }      // 等的时候删了这个服务：不再交出去
            return now == kept || now == p || now == new ? new.token : now.token      // 等的时候重新登过：用现在这个
        }
        let t = Task { try await McpLogin.renew(p) }
        making[id] = t
        defer { making[id] = nil }
        let new = try await t.value
        guard let now = McpLogin.pass(id) else { throw Mcp.Trouble.login }
        guard now == kept || now == p else { return now.token }
        if !McpLogin.keep(id, new) { loose[id] = (now, new) }      // 等的时候删了服务、重新登过：不盖回去
        return new.token
    }
}

/// 登录那一会儿，在手机自己身上开的一个口子：规范只许登录页回到网站或者 localhost。
/// 登录页回到这里，这里再转一下手，交给系统的登录窗口（它认 app.newhome:// 开头的，看到就自己关上）。只有这台手机连得到，登完就关
nonisolated final class McpDoor: @unchecked Sendable {      // 里面的东西只在 queue 上动
    private let queue = DispatchQueue(label: "app.newhome.mcp.door")
    private var listener: NWListener?
    private var port = NWEndpoint.Port.any
    private var waiting: (@Sendable (UInt16?) -> Void)?

    /// 开起来，回它的端口；开不了是 nil
    func open() async -> UInt16? {
        await withCheckedContinuation { c in
            queue.async {
                self.start { c.resume(returning: $0) }
                self.queue.asyncAfter(deadline: .now() + 3) { self.told(nil) }      // 三秒还没开起来：算开不了，不一直等
            }
        }
    }

    /// 收掉旧的，一收干净马上照原来的端口再开
    func reopen() {
        queue.async {
            guard let old = self.listener else { return }
            let again: @Sendable () -> Void = { [weak self, weak old] in
                guard let self, let now = self.listener, now === old else { return }      // 登完关掉了、已经重开过了
                self.start { _ in }
            }
            old.stateUpdateHandler = { if case .cancelled = $0 { again() } }
            old.cancel()
            self.queue.asyncAfter(deadline: .now() + 0.5, execute: again)      // 早就坏掉的那种不一定会再说一声
        }
    }

    func close() { queue.async { self.listener?.cancel(); self.listener = nil; self.told(nil) } }

    private func told(_ p: UInt16?) {
        let w = waiting
        waiting = nil
        w?(p)
    }

    private func start(_ done: @escaping @Sendable (UInt16?) -> Void) {
        waiting = done
        let how = NWParameters.tcp
        how.requiredInterfaceType = .loopback
        how.allowLocalEndpointReuse = true
        guard let l = try? NWListener(using: how, on: port) else { return told(nil) }
        listener = l
        l.stateUpdateHandler = { [weak l, weak self] s in
            guard let self, let l, self.listener === l else { return }
            switch s {
            case .ready:
                if let p = l.port { self.port = p }
                self.told(l.port?.rawValue)
            case .failed, .cancelled: self.told(nil)
            default: break
            }
        }
        l.newConnectionHandler = { [weak self] c in
            guard let self else { return c.cancel() }
            c.start(queue: self.queue)
            self.read(c, Data())
        }
        l.start(queue: queue)
    }

    private func read(_ c: NWConnection, _ had: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] d, _, end, error in
            let all = had + (d ?? Data())
            if all.range(of: Data("\r\n\r\n".utf8)) != nil {      // 问的话收全了
                let line = String(decoding: all, as: UTF8.self).components(separatedBy: "\r\n").first ?? ""
                c.send(content: Data(McpDoor.answer(line).utf8), contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
            } else if end || error != nil || all.count > 65_536 { c.cancel() } else { self?.read(c, all) }
        }
    }

    /// 头一行是「GET /callback?code=… HTTP/1.1」：转到登录窗口认的那个地址。别的都说没有
    static func answer(_ line: String) -> String {
        let parts = line.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET", parts[1].hasPrefix("/callback?") else { return "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" }
        return "HTTP/1.1 302 Found\r\nLocation: " + McpLogin.back + String(parts[1].dropFirst("/callback".count)) + "\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
    }
}
