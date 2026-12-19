import SwiftUI

/// 离开时在哪一页：放后台久了，系统会把 App 关掉腾内存，再点开等于重新启动——照这个回到原来那页，不从首页开始。
/// 自己在后台划掉的不算：从首页开始。怎么分得清——每个窗口在系统那里存着一张小纸条（SceneStorage），
/// 系统为了腾内存关掉 App 时会留着，用户划掉时系统会一起清掉；纸条跟这里记的对得上才回去。
/// 一天以内算数，隔得更久从首页开始。单独一个文件，不进备份（里面可能有正看着的网址）
nonisolated struct Place: Codable, Equatable, Sendable {
    var at = Date.now
    var scene: String? = nil         // 系统给这个窗口的编号
    var seat = ""                    // 那张小纸条上写的
    var path: [String] = []          // 主屏幕版的页面
    var tab = 0                      // 标签版：哪个标签、各自的页面
    var stacks: [[String]] = []
    var chat: UUID?
    var blank = false                // 那段对话还一句没说：编号留着，没发的字才找得回来
    var app: Int?                    // 正开着的小应用
    var web: String?                 // 聊天旁边正开着的网页
    var desk = ""                    // 首页输入框里没发的字
    var pick = ""                    // 对话列表顶上选着的那一类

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
    func keepPlace(_ nav: Nav, seat: String) {
        let web = browsing ? WebDesk.shared.address : ""
        Place(scene: Comeback.scene, seat: seat, path: nav.path.map(\.code), tab: nav.tab, stacks: nav.stacks.map { $0.map(\.code) }, chat: id,
              blank: bubbles.isEmpty && !isGroup && !entries.contains { $0.id == id },      // 建好还没说话的群：成员、名字要照存着的来
              app: playing?.id, web: web.isEmpty ? nil : web, desk: deskText, pick: pastPick).save()
    }

    /// 上回开着的小应用、网页也打开。一启动就被通知、小组件带去了别处的，不管
    func reopen(_ p: Place) {
        guard goChat == 0, pageAsk == 0, playing == nil, !browsing, id == p.chat else { return }
        if let a = p.app, let t = things.first(where: { $0.id == a }) { playing = t }
        else if let w = p.web.flatMap({ URL(string: $0) }), p.chat == id { browse(w) }
    }
}

/// 挂在最底下那一层：先看要不要回到上回那一页，定了再摆出来（不先闪一下首页）
struct Comeback: ViewModifier {
    @Environment(Home.self) private var home
    @Environment(Nav.self) private var nav
    @Environment(\.scenePhase) private var phase
    @SceneStorage("seat") private var seat = ""
    @SceneStorage("seat.late") private var late = ""      // 试：只在离开时写、打开时不碰
    @State private var settled = false
    static var mark: URL { .libraryDirectory.appending(path: "Saved Application State/yowo.seat") }
    static var session: UISceneSession? { UIApplication.shared.connectedScenes.first?.session }
    @State private var more = ""
    static var scene: String? { UIApplication.shared.connectedScenes.first?.session.persistentIdentifier }
    static var tossed = 0

    func body(content: Content) -> some View {
        if settled {
            content.onChange(of: phase) { if phase != .active { late = seat }
                if phase == .background {
                    var u = Comeback.session?.userInfo ?? [:]
                    u["seat"] = seat
                    Comeback.session?.userInfo = u
                    try? Data(seat.utf8).write(to: Comeback.mark)
                    home.keepPlace(nav, seat: seat); Comeback.quit()
                }
            }
                .task {      // 自动测试用：晚一点才来的消息（系统说哪个窗口被划掉了）也记上
                    guard !Comeback.said.isEmpty else { return }
                    try? await Task.sleep(for: .seconds(2))
                    more = " 晚一点看离开时写的：\(late.prefix(4))；关之前存着 \(UserDefaults.standard.string(forKey: "back.disk") ?? "没看")；打开时 \(Comeback.woke)"
                }
                .overlay(alignment: .topLeading) {
                    if !Comeback.said.isEmpty { Text(verbatim: Comeback.said + more).font(.system(size: 1)).opacity(0.02).allowsHitTesting(false).accessibilityIdentifier("回来.说明") }
                }
        } else {
            Color(.systemBackground).ignoresSafeArea().onAppear(perform: settle)
        }
    }

    /// 自动测试用：学系统腾内存那样，在后台把自己直接关掉（测试框架自带的关法，系统不一定当成「腾内存」）
    static func quit() {
        guard CommandLine.arguments.contains("-quitAway") else { return }
        let wait = max(UserDefaults.standard.integer(forKey: "quitAfter"), 2)
        Task.detached { try? await Task.sleep(for: .seconds(wait)); UserDefaults.standard.set(Comeback.disk(), forKey: "back.disk"); try? await Task.sleep(for: .milliseconds(300)); kill(getpid(), SIGKILL) }
    }

    /// 自动测试用：系统替这个窗口存的东西现在有几份、多大、多久以前写的
    nonisolated static func disk() -> String {
        let root = URL.libraryDirectory.appending(path: "Saved Application State")
        guard let all = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]) else { return "没有" }
        var out: [String] = []
        for case let u as URL in all {
            guard let v = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]), v.isRegularFile == true else { continue }
            out.append("\(u.lastPathComponent.prefix(8)) \(v.fileSize ?? 0)字节 \(Int(Date.now.timeIntervalSince(v.contentModificationDate ?? .now)))秒前")
        }
        return out.isEmpty ? "空的" : out.prefix(3).joined(separator: "、")
    }
    static let woke = disk()      // 一打开、还没动过的时候

    /// 自动测试用：这次是照什么决定回不回去的，没回去时好知道差在哪
    static var said = ""

    private func settle() {
        defer { settled = true }
        let was = seat
        if CommandLine.arguments.contains("-keepPlace") { UserDefaults.standard.set(true, forKey: "back.test") }
        if UserDefaults.standard.bool(forKey: "back.test") {
            let s = Comeback.session, p = Place.kept      // 一样样写：连成一长串，编译器要算半天
            var t: [String] = []
            t.append("离开时写的：" + String(late.prefix(4)))
            t.append("窗口带的：" + String(((s?.userInfo?["seat"] as? String) ?? "没有").prefix(4)))
            t.append("活动：" + (s?.stateRestorationActivity == nil ? "没有" : "有"))
            t.append("文件：" + String(((try? String(contentsOf: Comeback.mark, encoding: .utf8)) ?? "没有").prefix(4)))
            t.append("纸条：" + (was.isEmpty ? "没有" : String(was.prefix(4))))
            t.append("记着的：" + String((p?.seat ?? "没有").prefix(4)))
            Comeback.said = t.joined(separator: "；")
        }
        if seat.isEmpty { seat = UUID().uuidString }      // 头一回，或者上回是被划掉的
        guard !was.isEmpty, let p = Place.kept, p.seat == was, home.goChat == 0, home.pageAsk == 0 else { return }      // 一启动就被通知、小组件带去了别处的，听它的
        (home.deskText, home.pastPick) = (p.desk, p.pick)
        let chat = p.chat.map { home.sit($0, blank: p.blank) } ?? false
        nav.restore(p, chat: chat)
        let (tab, stacks, path) = (nav.tab, nav.stacks, nav.path)
        Task {      // 等这一页摆好，再把上回开着的小应用、网页打开；这一会儿自己点去了别处就算了
            try? await Task.sleep(for: .milliseconds(400))
            if nav.tab == tab, nav.stacks == stacks, nav.path == path { home.reopen(p) }
        }
    }
}
