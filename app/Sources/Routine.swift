import SwiftUI
import UserNotifications

/// 重复的提醒和跟进：每天、工作日、每周、每月。几点、周几、几号都照定的那个时间来
nonisolated enum Rhythm: String, CaseIterable, Sendable {
    case daily, weekdays, weekly, monthly

    /// 工具里写的 repeat
    init?(_ d: [String: Any]?) { self.init(rawValue: d?["repeat"] as? String ?? "") }

    /// 写了 repeat 但写错的：告诉它能写哪几样，不当成只有一次的定下去
    static func wrong(_ d: [String: Any]) -> String? {
        let r = d["repeat"] as? String ?? ""
        return r.isEmpty || Rhythm(rawValue: r) != nil ? nil : "repeat 只能写 daily、weekdays、weekly、monthly；只有一次的不写"
    }

    /// 交给系统的触发时间。工作日系统没有现成的：周一到周五各排一条，编号后面带上 #周几
    func parts(_ d: Date) -> [(tail: String, at: DateComponents)] {
        let c = Calendar.current.dateComponents([.hour, .minute, .weekday, .day], from: d)
        let time = DateComponents(hour: c.hour, minute: c.minute)
        switch self {
        case .daily: return [("", time)]
        case .weekdays: return (2...6).map { n in var t = time; t.weekday = n; return ("#\(n)", t) }
        case .weekly: var t = time; t.weekday = c.weekday; return [("", t)]
        case .monthly: var t = time; t.day = c.day; return [("", t)]
        }
    }

    /// 从现在起头一次是什么时候
    func next(_ d: Date, after now: Date = .now) -> Date {
        parts(d).compactMap { Calendar.current.nextDate(after: now, matching: $0.at, matchingPolicy: .nextTime) }.min() ?? d
    }

    /// 每周五 18:00
    func label(_ d: Date) -> String {
        let zh = Locale(identifier: "zh_CN"), time = d.formatted(.dateTime.locale(zh).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        switch self {
        case .daily: return "每天 " + time
        case .weekdays: return "工作日 " + time
        case .weekly: return "每" + d.formatted(.dateTime.locale(zh).weekday(.abbreviated)) + " " + time
        case .monthly: return "每月 \(Calendar.current.component(.day, from: d)) 日 " + time
        }
    }

    /// 定好以后告诉 AI 的：每周五 18:00（头一次是 12月18日）
    func said(_ d: Date) -> String {
        let first = next(d), short = self == .monthly && Calendar.current.component(.day, from: d) > 28
        return label(d) + "（头一次是 " + first.formatted(.dateTime.locale(Locale(identifier: "zh_CN")).month().day().weekday(.abbreviated)) + (short ? "；没有这一天的月份不会响" : "") + "）"
    }

    /// 同一件事的几条通知，认前面那个编号
    static func base(_ id: String) -> String { String(id.prefix { $0 != "#" }) }
    /// 撤的时候几条一起撤
    static func ids(_ tickets: [String]) -> [String] { tickets.flatMap { t in [t] + (2...6).map { t + "#\($0)" } } }
}

extension Notify {
    /// 排一条（重复的排它那几条）。同一个编号以前排着的先撤掉
    static func place(_ content: UNNotificationContent, id: String, at date: Date, every: Rhythm?) async throws {
        let c = UNUserNotificationCenter.current()
        guard let every else {
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            return try await c.add(UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        }
        for p in every.parts(date) { try await c.add(UNNotificationRequest(identifier: id + p.tail, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: p.at, repeats: true))) }
    }

    /// 撤掉还没到点的（重复的几条一起）
    static func revoke(_ tickets: [String]) { UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: Rhythm.ids(tickets)) }

    /// 还排着没有
    static func waiting(_ ticket: String) async -> UNNotificationRequest? {
        await UNUserNotificationCenter.current().pendingNotificationRequests().first { Rhythm.base($0.identifier) == ticket }
    }
}

extension Act {
    /// 回执上这件事重不重复
    nonisolated var every: Rhythm? { name == "remind_at" || name == "follow_up" ? Rhythm(JSON.read(input)) : nil }
}

/// 已设定的提醒：AI 帮着排的提醒、跟进、预约通话都在这儿，左滑取消
struct QueuedPage: View {
    @Environment(Home.self) private var home
    @State private var all: [Queued]?

    var body: some View {
        List {
            Group {
                ForEach(all ?? [], id: \.id) { q in
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(q.text).lineLimit(2)
                            Text(when(q)).font(.ui(.footnote)).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: icon(q)) }
                    .accessibilityElement(children: .combine)
                    .swipeActions { Button("取消", role: .destructive) { cancel(q) } }
                }
            }
            .themedRow()
        }
        .modifier(Floor())
        .overlay { if all?.isEmpty == true { ContentUnavailableView("暂无提醒", systemImage: "bell") } }
        .navigationTitle("已设定的提醒").navigationBarTitleDisplayMode(.inline)
        .task { all = await Home.queued() }
    }

    private func when(_ q: Queued) -> String {
        if let p = q.place { return "到「\(p)」附近时" }
        return q.every?.label(q.at) ?? Receipt.label(q.at)
    }

    private func icon(_ q: Queued) -> String {
        if q.every != nil { return "repeat" }
        return ["follow": "eye", "call": "phone.arrow.up.right", "near": "location"][q.kind] ?? "bell"
    }

    private func cancel(_ q: Queued) {
        withAnimation { all?.removeAll { $0.id == q.id } }
        home.cancelQueued(q)
    }
}
