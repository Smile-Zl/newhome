import Foundation
import Network

nonisolated struct Turn: Equatable, Sendable { var mine: Bool; var text: String }

nonisolated enum Trouble: Error, Equatable {
    case key, money, busy, road, offline, address, other(String)

    var words: String {
        switch self {
        case .key: "密钥不对"
        case .money: "这个账户没有余额了"
        case .busy: "它现在太忙了"
        case .road: "这条网络连不上它"
        case .offline: "手机没有网"
        case .address: "地址不对"
        case .other(let s): s
        }
    }

    init(status: Int, body: String) {
        let low = body.lowercased()
        func has(_ any: String...) -> Bool { any.contains { low.contains($0) } }
        if has("location is not supported", "unsupported_country", "request not allowed") { self = .road; return }
        switch status {
        case 401, 403: self = .key
        case 400 where has("valid api key", "api key not valid"): self = .key
        case 402: self = .money
        case 429: self = has("quota", "balance", "余额") ? .money : .busy
        case 404: self = .address
        case 500...: self = .busy
        default: self = .other((try? JSONDecoder().decode(Chunk.self, from: Data(body.utf8)))?.error?.message ?? "出错了（\(status)）")
        }
    }

    init(_ e: any Error) {
        if let t = e as? Trouble { self = t; return }
        switch (e as? URLError)?.code {
        case .notConnectedToInternet?, .dataNotAllowed?: self = .offline
        case .badURL?, .unsupportedURL?, .appTransportSecurityRequiresSecureConnection?: self = .address
        case .some: self = .road
        case nil: self = .other("出错了")
        }
    }
}

/// 两种服务商的流，字段并在一起认
nonisolated struct Chunk: Decodable {
    struct Delta: Decodable { var text: String?; var content: String?; var stop_reason: String? }
    struct Choice: Decodable { var delta: Delta? }
    struct Problem: Decodable { var message: String? }
    var delta: Delta?
    var choices: [Choice]?
    var error: Problem?

    /// 一行流里的字；没有字就是 nil
    static func words(in line: String) throws -> String? {
        guard line.hasPrefix("data:") else { return nil }
        let raw = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard raw != "[DONE]", let c = try? JSONDecoder().decode(Chunk.self, from: Data(raw.utf8)) else { return nil }
        if let e = c.error { throw Trouble.other(e.message ?? "出错了") }
        if c.delta?.stop_reason == "refusal" { throw Trouble.other("这句它不肯接") }
        return c.delta?.text ?? c.choices?.first?.delta?.content
    }
}

nonisolated struct Client: Sendable {
    var base: String
    var style: Provider.Style
    var key: String
    var proxy = ""

    func models() async throws -> [String] {
        struct List: Decodable { struct One: Decodable { var id: String; var created: Double? }; var data: [One] }
        let (session, request) = try open(style == .claude ? "models?limit=100" : "models", wait: 12)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Trouble(status: status, body: String(decoding: data, as: UTF8.self)) }
        guard let list = try? JSONDecoder().decode(List.self, from: data).data else { throw Trouble.address }
        return list.enumerated().sorted { ($0.element.created ?? 0, -$0.offset) > ($1.element.created ?? 0, -$1.offset) }.map(\.element.id)      // 新的在前
    }

    func reply(_ turns: [Turn], model: String, system: String) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { out in
            let work = Task {
                do {
                    var (session, request) = try open(style == .claude ? "messages" : "chat/completions", wait: 120)
                    defer { session.finishTasksAndInvalidate() }
                    request.httpMethod = "POST"
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    if backup(model) { request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta") }
                    request.httpBody = try JSONSerialization.data(withJSONObject: body(turns, model: model, system: system))
                    let (bytes, response) = try await session.bytes(for: request)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    if status != 200 {
                        var text = ""
                        for try await line in bytes.lines { text += line }
                        throw Trouble(status: status, body: text)
                    }
                    for try await line in bytes.lines { if let s = try Chunk.words(in: line) { out.yield(s) } }
                    out.finish()
                } catch { out.finish(throwing: error) }
            }
            out.onTermination = { _ in work.cancel() }
        }
    }

    func body(_ turns: [Turn], model: String, system: String) -> [String: Any] {
        var said = turns.map { ["role": $0.mine ? "user" : "assistant", "content": $0.text] }
        switch style {
        case .claude:
            var all: [String: Any] = ["model": model, "max_tokens": 32000, "stream": true, "system": system, "messages": said, "cache_control": ["type": "ephemeral"]]
            if backup(model) { all["fallbacks"] = "default" }
            return all
        case .openai:
            said.insert(["role": "system", "content": system], at: 0)
            return ["model": model, "stream": true, "messages": said]
        }
    }

    /// 官方的新模型不肯接一句话时，能让服务器换个模型接着答
    private func backup(_ model: String) -> Bool {
        base.hasPrefix("https://api.anthropic.com") && ["claude-opus-5", "claude-sonnet-5-5", "claude-fable-5-1", "claude-fable-5-2"].contains { model.hasPrefix($0) }
    }

    private func open(_ path: String, wait: TimeInterval) throws -> (URLSession, URLRequest) {
        guard let url = URL(string: base + "/" + path), url.host() != nil else { throw Trouble.address }
        var request = URLRequest(url: url, timeoutInterval: wait)
        if style == .claude {
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        } else {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        let config = URLSessionConfiguration.ephemeral
        if !proxy.isEmpty {
            guard let p = Client.road(proxy) else { throw Trouble.address }
            config.proxyConfigurations = [p]
        }
        return (URLSession(configuration: config), request)
    }

    /// 人贴进来的地址什么样都有，补成能用的
    static func tidy(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty, !t.contains("://") { t = "https://" + t }
        while t.hasSuffix("/") { t.removeLast() }
        for tail in ["/chat/completions", "/messages", "/models"] where t.hasSuffix(tail) { t.removeLast(tail.count) }
        if let u = URL(string: t), u.host() != nil, u.path().isEmpty { t += "/v1" }
        return t
    }

    /// socks5://主机:端口 或 http://名字:密码@主机:端口，不写开头当 socks5
    static func road(_ s: String) -> ProxyConfiguration? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URLComponents(string: t.contains("://") ? t : "socks5://" + t), let scheme = u.scheme, ["socks5", "socks", "http", "https"].contains(scheme),
              let host = u.host, !host.isEmpty, let n = u.port, let raw = UInt16(exactly: n), let port = NWEndpoint.Port(rawValue: raw) else { return nil }
        let end = NWEndpoint.hostPort(host: .init(host), port: port)
        var p = scheme.hasPrefix("http") ? ProxyConfiguration(httpCONNECTProxy: end) : ProxyConfiguration(socksv5Proxy: end)
        if let name = u.user { p.applyCredential(username: name, password: u.password ?? "") }
        return p
    }
}
