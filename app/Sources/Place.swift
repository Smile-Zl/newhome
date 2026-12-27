import SwiftUI

/// 离开时在哪一页：放后台久了，系统会把 App 关掉腾内存，再点开等于重新启动——照这个回到原来那页，不从首页开始。
/// 自己在后台划掉的不算：从首页开始。怎么分得清，有一样说是划掉的就算划掉的：
/// 一、App 还醒着的时候被划掉（从那一页直接上滑、划走），系统会先知会一声（willTerminate）；系统自己腾内存不知会。听到就把记着的位置扔掉；
/// 二、睡着以后才被划掉的，没有人知会：看离开时排的那个任务（Tether）还在不在。
/// 窗口在系统那里存的小纸条（SceneStorage）只记下来对照，不拿它做主：划掉过以后它有时就不再留了（12-19 在模拟器上量的）。
/// 一天以内算数，隔得更久从首页开始。单独一个文件，不进备份（里面可能有正看着的网址）
nonisolated struct Place: Codable, Equatable, Sendable {
    var at = Date.now
    var knot: String? = nil          // 离开时在系统那儿排的那个任务（Tether）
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

/// 每次打开时怎么定的：诊断信息里看得到，留最近十次。code：W1 被划掉时系统知会过；D1 这次打开系统说过有窗口被划掉（来得晚，只记着看）；N 没有记着位置；P 纸条在不在；T 任务在不在，后面是为什么、用了多久
nonisolated struct Opening: Codable, Equatable, Identifiable, Sendable {
    var id: Date { at }
    var at = Date.now
    var back: Bool      // 回到了上回那页
    var code: String

    static var all: [Opening] { UserDefaults.standard.data(forKey: "openings").flatMap { try? JSONDecoder().decode([Opening].self, from: $0) } ?? [] }
    static func note(_ back: Bool, _ code: String) { UserDefaults.standard.set(try? JSONEncoder().encode(Array(([Opening(back: back, code: code)] + all).prefix(10))), forKey: "openings") }
}

extension Route {
    nonisolated var code: String {
        switch self {
        case .chat: "chat"
        case .past: "past"
        case .works: "works"
        case .apps: "apps"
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
        case "apps": self = .apps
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
        if beside, stacks.contains(where: { $0.contains(.chat) }) { chatting = false; tab = 1 }      // 分着左右的：聊天在右边，不推进列表那一栏
    }
}

extension Home {
    /// 退到后台时记一下
    func keepPlace(_ nav: Nav, seat: String, knot: String? = nil) {
        let web = browsing ? WebDesk.shared.address : ""
        Place(knot: knot, seat: seat, path: nav.path.map(\.code), tab: nav.tab, stacks: nav.stacks.map { $0.map(\.code) }, chat: id,
              blank: bubbles.isEmpty && !isGroup && !entries.contains { $0.id == id },      // 建好还没说话的群：成员、名字要照存着的来
              app: playing?.id, web: web.isEmpty ? nil : web, desk: deskText, pick: pastPick).save()
    }

    /// 上回开着的小应用、网页也打开。一启动就被通知、小组件带去了别处的，不管
    func reopen(_ p: Place) {
        guard goChat == 0, pageAsk == 0, inviting == nil, inviteWaiting == nil, playing == nil, !browsing, !covered, id == p.chat else { return }      // 这一会儿自己打开了设置：不再往上盖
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
    @State private var settled = false
    @State private var asked = false
    @State private var left = false

    func body(content: Content) -> some View {
        if settled {
            content.onChange(of: phase) {
                if phase == .background, !Comeback.closing {
                    left = true
                    home.keepPlace(nav, seat: seat, knot: Tether.shared.tie())
                    if CommandLine.arguments.contains("-quitAway") { UIApplication.shared.beginBackgroundTask(); Task.detached { try? await Task.sleep(for: .seconds(2)); kill(getpid(), SIGKILL) } }      // 自动测试用（先要一点后台时间，不然两秒没走完就睡着了）：学系统腾内存，后台里直接没掉，谁也不知会
                }
                if phase == .active, left { left = false; Tether.shared.loose() }      // 回来了：那个任务用不着了
            }
                .overlay(alignment: .topLeading) {
                    if !Comeback.said.isEmpty { Text(verbatim: Comeback.said).font(.system(size: 1)).opacity(0.02).allowsHitTesting(false).accessibilityIdentifier("回来.说明") }
                }
        } else {
            Color(.systemBackground).ignoresSafeArea().onAppear(perform: settle)
        }
    }

    /// 正在被划掉：位置扔掉，也别再记
    static var closing = false
    static var discarded = false      // 这次打开时，系统说上回那个窗口是被划掉的
    static func watch() {
        NotificationCenter.default.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { closing = true }
            try? FileManager.default.removeItem(at: Place.file)
            UserDefaults.standard.set(true, forKey: "closedByHand")
        }
    }

    /// 自动测试用：这次是照什么决定回不回去的，没回去时好知道差在哪
    static var said = ""

    private func settle() {
        guard !asked else { return }
        asked = true
        let was = seat
        if seat.isEmpty { seat = UUID().uuidString }      // 头一回，或者上回是被划掉的
        let told = UserDefaults.standard.bool(forKey: "closedByHand")
        UserDefaults.standard.removeObject(forKey: "closedByHand")
        guard let p = Place.kept else { return done(false, told ? "W1" : "N") }
        if UserDefaults.standard.object(forKey: "desk.text") == nil { home.deskText = p.desk }      // 以前的版本跟位置记在一起
        let tossed = CommandLine.arguments.contains("-tossed")      // 自动测试用：装作是睡着以后划掉的（模拟器划掉时不撤排着的任务，真机才撤）
        let paper = !was.isEmpty && p.seat == was
        Task {
            let (held, why) = await Tether.shared.held(p.knot)
            let go = held && !tossed && !told      // 不听 didDiscardSceneSessions（D1）：它来得晚，12-20 量的——划掉以后要再开一回它才说，会把上上回的划掉算到这回头上
            if go { back(p) }
            done(go, "P\(paper ? 1 : 0) T\(held ? 1 : 0) \(why)" + (told ? " W1" : "") + (Comeback.discarded ? " D1" : ""))
        }
    }

    private func done(_ back: Bool, _ code: String) {
        Opening.note(back, code)
        if CommandLine.arguments.contains("-keepPlace") { Comeback.said = code }
        settled = true
        Task.detached(priority: .utility) { Tether.shared.sweep(); Halfway.sweep() }      // 隔了一天以上、位置已经作废的也一起撤
    }

    private func back(_ p: Place) {
        guard home.goChat == 0, home.pageAsk == 0 else { return }      // 一启动就被通知、小组件带去了别处的，听它的
        home.pastPick = p.pick
        let chat = p.chat.map { home.sit($0, blank: p.blank) } ?? false
        nav.restore(p, chat: chat)
        let (tab, stacks, path) = (nav.tab, nav.stacks, nav.path)
        Task {      // 等这一页摆好，再把上回开着的小应用、网页打开；这一会儿自己点去了别处就算了
            try? await Task.sleep(for: .milliseconds(400))
            if nav.tab == tab, nav.stacks == stacks, nav.path == path { home.reopen(p) }
        }
    }
}

/// 上回是系统关的，还是对方划掉的：离开时在系统那儿排一个后台下载，定在一天以后才开始（回来就撤，不会真去下载）。
/// 系统腾内存关掉 App，排着的任务照样留着；对方在后台划掉，系统会把它一起取消——苹果文档写明的（userForceQuitApplication）
nonisolated final class Tether: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let shared = Tether()
    private let lock = NSLock()
    private var gone: [String: String] = [:]      // 已经没了的：为什么
    private var now: String?      // 这会儿该留着的那个
    private var line: URLSession!

    override init() {
        super.init()
        let c = URLSessionConfiguration.background(withIdentifier: "app.newhome.tether")
        c.sessionSendsLaunchEvents = false
        c.timeoutIntervalForResource = Place.good + 600      // 一直没回来：到点自己作废，不反复重试
        line = URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }

    /// 排上一个，回它的编号
    func tie() -> String {
        let knot = UUID().uuidString
        lock.withLock { now = knot }      // 先登记再排：正好有一遍清扫在跑，也不会把它扫掉
        let t = line.downloadTask(with: URL(string: "https://127.0.0.1/")!)      // 万一真开始了，也只是找手机自己，什么都不往外发
        t.taskDescription = knot
        t.earliestBeginDate = .now + Place.good
        t.resume()
        return knot
    }

    /// 撤掉。查名单要一会儿，这当口又离开、新排上的那个不能误撤
    func loose() {
        lock.withLock { now = nil }
        sweep()
    }

    /// 除了这会儿该留着的那个，都撤掉
    func sweep() {
        line.getAllTasks { all in
            let keep = self.lock.withLock { self.now }
            for t in all where t.taskDescription != nil && t.taskDescription != keep { t.cancel() }      // 还没写上编号的是正在排的那个
        }
    }

    /// 还在不在。最多等一秒，问不出来当不在
    func held(_ knot: String?) async -> (Bool, String) {
        guard let knot else { return (false, "none") }
        let start = Date.now
        @Sendable func spent() -> String { " \(Int(Date.now.timeIntervalSince(start) * 1000))ms" }
        // 不用 TaskGroup：它要等里面每一个都完，系统那边一直不回话，开 App 就会跟着卡住
        return await withCheckedContinuation { (c: CheckedContinuation<(Bool, String), Never>) in
            let turn = Turn()
            @Sendable func say(_ ok: Bool, _ why: String) { if turn.first() { c.resume(returning: (ok, why + spent())) } }
            line.getAllTasks { all in
                let state = all.first { $0.taskDescription == knot }?.state
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.15) {      // 取消的消息可能紧跟着才到
                    if let why = self.lock.withLock({ self.gone[knot] }) { return say(false, why) }
                    switch state {
                    case .running?, .suspended?: say(true, "alive")
                    case nil: say(false, "missing")
                    default: say(false, "cancelled")
                    }
                }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) { say(false, "timeout") }
        }
    }

    /// 两头谁先到算谁的，只答一次
    private final class Turn: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func first() -> Bool { lock.withLock { defer { done = true }; return !done } }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let k = task.taskDescription else { return }
        let why = (error as? URLError)?.backgroundTaskCancelledReason
        lock.withLock { gone[k] = why == .userForceQuitApplication ? "quit" : "ended(\(why?.rawValue ?? -1),\((error as? URLError)?.errorCode ?? 0))" }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
