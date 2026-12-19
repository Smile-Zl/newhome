import Foundation

/// 离开时在哪一页：放后台久了，系统会把 App 关掉腾内存，再点开等于重新启动——照这个回到原来那页，不从首页开始。
/// 一天以内算数，隔得更久从首页开始。单独一个文件，不进备份（里面可能有正看着的网址）
nonisolated struct Place: Codable, Equatable, Sendable {
    var at = Date.now
    var path: [String] = []          // 主屏幕版的页面
    var tab = 0                      // 标签版：哪个标签、各自的页面
    var stacks: [[String]] = []
    var chat: UUID?
    var blank = false                // 那段对话还一句没说：编号留着，没发的字才找得回来
    var app: Int?                    // 正开着的小应用
    var web: String?                 // 聊天旁边正开着的网页

    static var file: URL { .libraryDirectory.appending(path: "place.json") }
    static let good: TimeInterval = 24 * 3600

    /// 这次启动该回到哪。读一次就删：万一是那一页让 App 退出的，下次启动从首页来，不会反复
    static let kept: Place? = {
        let args = ProcessInfo.processInfo.arguments      // 自动测试指定了从哪一页开始，就照它的
        if ["-tabs", "-desk", "-chatFirst"].contains(where: args.contains), !args.contains("-keepPlace") { return nil }
        return take()
    }()

    static func take(_ f: URL = file, now: Date = .now) -> Place? {
        defer { try? FileManager.default.removeItem(at: f) }
        guard let d = try? Data(contentsOf: f), let p = try? JSONDecoder().decode(Place.self, from: d) else { return nil }
        let gone = now.timeIntervalSince(p.at)
        return gone >= -60 && gone < good ? p : nil
    }

    func save(_ f: URL = file) { try? JSONEncoder().encode(self).write(to: f, options: .atomic) }
}

extension Route {
    nonisolated var code: String {
        switch self {
        case .chat: "chat"
        case .past: "past"
        case .works: "works"
        case .folder(.ai(let id)): "ai:" + id
        case .folder(.groups): "groups"
        case .folder(.loose): "loose"
        }
    }

    nonisolated init?(code: String) {
        switch code {
        case "chat": self = .chat
        case "past": self = .past
        case "works": self = .works
        case "groups": self = .folder(.groups)
        case "loose": self = .folder(.loose)
        case let s where s.hasPrefix("ai:"): self = .folder(.ai(String(s.dropFirst(3))))
        default: return nil
        }
    }
}

extension Nav {
    /// 回到上回那一页。chat：那段对话还在不在，不在就停在它外面那一层
    func restore(_ p: Place, chat: Bool) {
        func pages(_ a: [String]) -> [Route] { a.compactMap(Route.init(code:)).filter { chat || $0 != .chat } }
        path = pages(p.path)
        if p.stacks.count == stacks.count, stacks.indices.contains(p.tab) { (tab, stacks) = (p.tab, p.stacks.map(pages)) }
    }
}

extension Home {
    /// 退到后台时记一下
    func keepPlace(_ nav: Nav) {
        let web = browsing ? WebDesk.shared.address : ""
        Place(path: nav.path.map(\.code), tab: nav.tab, stacks: nav.stacks.map { $0.map(\.code) }, chat: id, blank: bubbles.isEmpty,
              app: playing?.id, web: web.isEmpty ? nil : web).save()
    }

    /// 上回开着的小应用、网页也打开。一启动就被通知、小组件带去了别处的，不管
    func reopen(_ p: Place) {
        guard goChat == 0, pageAsk == 0 else { return }
        if let a = p.app, let t = things.first(where: { $0.id == a }) { playing = t }
        else if let w = p.web.flatMap({ URL(string: $0) }), p.chat == id { browse(w) }
    }
}
