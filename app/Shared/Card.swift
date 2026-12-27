import Foundation
import WidgetKit

/// 桌面小组件：用户（或者 AI）用积木拼出来的一张卡。App 和小组件两边都编这个文件。
/// 卡和 App 那边的近况（glance）放在 App Group 里，小组件只读
nonisolated struct Card: Codable, Identifiable, Equatable, Sendable {
    var id = UUID().uuidString
    var name: String
    var bricks: [Brick]
    var tint: String? = nil      // 强调色 #RRGGBB，不写跟着 App 的外观
    var ground: String? = nil    // 底色 #RRGGBB，不写跟着 App 的外观
}

nonisolated struct Brick: Codable, Identifiable, Equatable, Sendable {
    nonisolated enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case text, reply, chat, ask, weather, agenda, usage, app, countdown, note
        var id: String { rawValue }
        var name: String {
            switch self {
            case .text: String(localized: "文字")
            case .reply: String(localized: "最近回复")
            case .chat: String(localized: "对话入口")
            case .ask: String(localized: "语音提问")
            case .weather: String(localized: "天气")
            case .agenda: String(localized: "今日日程")
            case .usage: String(localized: "用量")
            case .app: String(localized: "小程序入口")
            case .countdown: String(localized: "倒数日")
            case .note: String(localized: "小程序数据")
            }
        }
        var icon: String {
            switch self {
            case .text: "textformat"
            case .reply: "text.bubble"
            case .chat: "bubble.left.and.bubble.right"
            case .ask: "mic"
            case .weather: "cloud.sun"
            case .agenda: "calendar"
            case .usage: "chart.bar"
            case .app: "square.grid.2x2"
            case .countdown: "hourglass"
            case .note: "doc.text"
            }
        }
    }
    var id = UUID().uuidString
    var kind: Kind
    var text: String? = nil      // 文字的内容、倒数日的名字、天气的地点
    var date: Date? = nil        // 倒数到哪天
    var day: String? = nil       // 同一天写成 2027-01-10：换了时区还是这天
    var ai: String? = nil        // 哪个 AI（最近回复、对话入口），不写是正在用的
    var app: Int? = nil          // 哪个小程序（入口、数据）
}

/// App 那边的近况：小组件画的时候用
nonisolated struct Glance: Codable, Equatable, Sendable {
    nonisolated struct Mind: Codable, Equatable, Sendable { var id: String; var name: String; var mark: String? }
    nonisolated struct Reply: Codable, Equatable, Sendable { var ai: String; var name: String; var text: String; var at: Date; var chat: String? = nil }      // chat：哪段对话里说的，那段删了它也撤
    nonisolated struct App: Codable, Equatable, Sendable { var root: Int; var name: String }
    nonisolated struct Note: Codable, Equatable, Sendable {
        nonisolated struct Later: Codable, Equatable, Sendable { var at: Date; var value: String; var title: String? = nil }
        var title: String
        var value: String
        var at: Date
        var later: [Later]? = nil      // 到了哪一刻换成什么，先后排好的：过了零点、到了下个月，应用不开着也会换
        func shown(_ now: Date = .now) -> (title: String, value: String) {
            let l = later?.last { $0.at <= now }
            return (l?.title ?? title, l?.value ?? value)
        }
    }
    nonisolated struct Chat: Codable, Equatable, Sendable { var id: String; var name: String }      // 正开着的那段：分享页写明会发给谁
    var chat: Chat? = nil
    nonisolated struct Colors: Codable, Equatable, Sendable { var ground: String; var ink: String; var accent: String; var soft: String }

    var minds: [Mind] = []
    var using: String? = nil           // 现在跟谁聊：没指定哪一家的小组件用它（见 mind）
    var replies: [Reply] = []          // 每家最近一句，新的在前
    var today = 0, month = 0           // token
    var day: String? = nil             // 上面两个数是哪天的（以前存的没写）：过了这天、这个月，小组件上写 0
    func used(_ now: Date = .now) -> (today: Int, month: Int) {
        let k = DayKey.key(now)
        return (day ?? k == k ? today : 0, (day ?? k).prefix(7) == k.prefix(7) ? month : 0)
    }
    var apps: [App] = []
    var notes: [String: Note] = [:]    // 小程序 root → 它放上来的一条
    var light = Colors(ground: "#f7f5f2", ink: "#1f1f1f", accent: "#7f77dd", soft: "#ece9e4")
    var dark = Colors(ground: "#1c1c1e", ink: "#f2f2f2", accent: "#9f98ee", soft: "#2c2c2e")

    func reply(_ ai: String?) -> Reply? { ai.map { a in replies.first { $0.ai == a } } ?? replies.first }
    /// 指定了哪一家：断开了就是没有，不拿别家顶上
    func mind(_ id: String?) -> Mind? { minds.first { $0.id == (id ?? using) } ?? (id == nil ? minds.first : nil) }
}

/// 日子写成 2027-01-10 存着，不跟着时区跑
nonisolated enum DayKey {
    private static var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = .current; return c }
    static func key(_ d: Date) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    /// 那天当地的零点
    static func date(_ k: String?) -> Date? {
        guard let p = k?.split(separator: "-").compactMap({ Int($0) }), p.count == 3 else { return nil }
        return cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }
}

extension Brick {
    /// 倒数到的那天，当地零点
    nonisolated var when: Date? { DayKey.date(day) ?? date }
    nonisolated mutating func aim(_ d: Date) { (date, day) = (d, DayKey.key(d)) }
}

extension Card {
    /// 摆在 App 首页上：垫的是首页自己的底，不用它定的底色（字色也就跟着 App）
    nonisolated var groundless: Card { var c = self; c.ground = nil; return c }
    /// 要存了：还没写是哪天的（以前存的、刚建的）补上
    nonisolated var kept: Card { var c = self; for i in c.bricks.indices where c.bricks[i].day == nil { c.bricks[i].day = c.bricks[i].date.map(DayKey.key) }; return c }
}

/// 卡和近况存在哪：App Group 里；没开通 App Group（开发时）就放 App 自己的文件夹，小组件那边看不到
nonisolated enum Board {
    static let group = "group.app.newhome"
    static let changed = Notification.Name("app.newhome.board")      // 卡或近况换了：App 里摆着它们的地方跟着换

    static var folder: URL {
        if let u = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) { return u }
        return URL.applicationSupportDirectory.appending(path: "board")
    }
    static var shared: Bool { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil }

    static func read<T: Decodable>(_ name: String, as: T.Type) -> T? {
        try? JSONDecoder().decode(T.self, from: Data(contentsOf: folder.appending(path: name)))
    }
    @discardableResult static func write<T: Encodable>(_ value: T, _ name: String) -> Bool {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try? JSONEncoder().encode(value).write(to: folder.appending(path: name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil
    }

    static var cards: [Card] { read("cards.json", as: [Card].self) ?? [] }
    static var glance: Glance { read("glance.json", as: Glance.self) ?? Glance() }

    /// 回 false：没写进去（手机满了），还是原来那几张
    @discardableResult static func save(_ cards: [Card]) -> Bool {
        let ok = write(cards.map(\.kept), "cards.json")
        WidgetCenter.shared.reloadAllTimelines()
        NotificationCenter.default.post(name: changed, object: nil)
        return ok
    }

    /// 近况没变就不写、不叫小组件重画（省电）
    static func publish(_ g: Glance) {
        guard g != glance else { return }
        write(g, "glance.json")
        WidgetCenter.shared.reloadAllTimelines()
        NotificationCenter.default.post(name: changed, object: nil)
    }

    /// 点小组件打开 App 的地址
    static func link(_ b: Brick, _ g: Glance = Glance()) -> URL? {
        switch b.kind {
        case .reply where g.reply(b.ai)?.chat != nil: URL(string: "newhome://chat/" + (g.reply(b.ai)?.chat ?? ""))      // 显示的是哪段里的话，就开哪段
        case .chat, .reply: URL(string: "newhome://chat" + (b.ai.map { "?ai=" + ($0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "") } ?? ""))
        case .ask: URL(string: "newhome://ask")
        case .app, .note: b.app.map { URL(string: "newhome://app/\($0)")! }
        default: nil
        }
    }

    /// 倒数：还有几天（今天是 0，过了是负的）
    static func days(to d: Date, from now: Date = .now) -> Int {
        let c = Calendar.current
        return c.dateComponents([.day], from: c.startOfDay(for: now), to: c.startOfDay(for: d)).day ?? 0
    }
}
