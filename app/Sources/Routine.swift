import SwiftUI
import UserNotifications

/// 多久重复一次
nonisolated enum Rhythm: String, Codable, Sendable {
    case daily, weekdays, weekly, monthly

    /// 写了 repeat 但写错的：告诉它能写哪几样，不当成只有一次的定下去
    static func wrong(_ d: [String: Any]) -> String? {
        let r = d["repeat"] as? String ?? ""
        return r.isEmpty || Rhythm(rawValue: r) != nil ? nil : "repeat 只能写 daily、weekdays、weekly、monthly；只有一次的不写"
    }
}

/// 重复的提醒和跟进：记的是墙上的钟（几点几分、周几、几号），不记哪一刻，换了时区还是那个点响
nonisolated struct Rule: Codable, Equatable, Sendable {
    var kind: Rhythm
    var hour: Int
    var minute: Int
    var weekday: Int      // 1 是周日
    var day: Int

    init(_ kind: Rhythm, _ d: Date) {
        let c = Calendar.current.dateComponents([.hour, .minute, .weekday, .day], from: d)
        (self.kind, hour, minute, weekday, day) = (kind, c.hour ?? 0, c.minute ?? 0, c.weekday ?? 1, c.day ?? 1)
    }

    /// 只改几点（「19:00」）：周几、几号不动
    func at(_ clock: String) -> Rule? {
        guard let t = Rule.clock(clock) else { return nil }
        var r = self
        (r.hour, r.minute) = t
        return r
    }

    /// 「21:30」：几点几分。别的写法（9:30 PM、九点）回 nil
    static func clock(_ s: String) -> (Int, Int)? {
        let p = s.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        guard p.count == 2, let h = p[0], let m = p[1], (0..<24).contains(h), (0..<60).contains(m) else { return nil }
        return (h, m)
    }

    /// 工具里写的 repeat
    init?(_ d: [String: Any], at: Date) {
        guard let k = Rhythm(rawValue: d["repeat"] as? String ?? "") else { return nil }
        self.init(k, at)
    }

    /// 从排着的通知里认回来
    init?(_ r: UNNotificationRequest) {
        guard let k = Rhythm(rawValue: r.content.userInfo["every"] as? String ?? ""), let c = (r.trigger as? UNCalendarNotificationTrigger)?.dateComponents else { return nil }
        self.init(k, .now)
        (hour, minute, weekday, day) = (c.hour ?? 0, c.minute ?? 0, c.weekday ?? 1, c.day ?? 1)
    }

    /// 交给系统的触发时间。工作日系统没有现成的：周一到周五各排一条，编号后面带上 #周几
    var parts: [(tail: String, at: DateComponents)] {
        var t = DateComponents(hour: hour, minute: minute)
        switch kind {
        case .daily: return [("", t)]
        case .weekdays: return (2...6).map { (n: Int) -> (tail: String, at: DateComponents) in
            t.weekday = n
            return ("#\(n)", t)
        }
        case .weekly: t.weekday = weekday
        case .monthly: t.day = day
        }
        return [("", t)]
    }

    /// 下一次什么时候响。每月 31 号：没有 31 号的月份跳过
    func next(after now: Date = .now) -> Date {
        let policy: Calendar.MatchingPolicy = kind == .monthly ? .strict : .nextTime
        return parts.compactMap { Calendar.current.nextDate(after: now, matching: $0.at, matchingPolicy: policy) }.min() ?? now
    }

    static let days = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]

    /// 每周五 18:00
    var label: String {
        let time = String(format: "%02d:%02d", hour, minute)
        switch kind {
        case .daily: return "每天 " + time
        case .weekdays: return "周一到周五 " + time
        case .weekly: return "每" + Rule.days[(weekday + 6) % 7] + " " + time
        case .monthly: return "每月 \(day) 日 " + time
        }
    }

    /// 界面上显示的：跟着系统语言和 12/24 小时制（label 给 AI、通知和测试用，不改）
    var shown: String {
        var cal = Calendar(identifier: .gregorian)      // 拿一个固定的日子、不走夏令时的时区来写：用今天的话，拨快那天的 02:30 会写成 03:00
        cal.timeZone = .gmt
        let time = cal.date(from: DateComponents(year: 2001, month: 1, day: 1, hour: hour, minute: minute))?.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: Locale.shown, calendar: cal, timeZone: .gmt)) ?? String(format: "%02d:%02d", hour, minute)
        let weekdayName = String(localized: String.LocalizationValue(Rule.days[(weekday + 6) % 7]))
        switch kind {
        case .daily: return String(localized: "每天 \(time)")
        case .weekdays: return String(localized: "周一至周五 \(time)")
        case .weekly: return String(localized: "每\(weekdayName) \(time)")
        case .monthly: return String(localized: "每月 \(day) 日 \(time)")
        }
    }

    /// 定好以后告诉 AI 的：每周五 18:00（头一次是 12月18日）。want：对方想从哪天开始
    func said(from want: Date, now: Date = .now) -> String {
        let first = next(after: now)
        var s = label + "（头一次是 " + first.formatted(.ai.month().day().weekday(.abbreviated))
        if first < want.addingTimeInterval(-60) { s += "；手机的重复提醒不能指定从哪天开始，所以会比对方说的早，要告诉对方" }
        if kind == .monthly, day > 28 { s += "；没有这一天的月份不会响" }
        return s + "）"
    }

    /// 同一件事的几条通知，认前面那个编号
    static func base(_ id: String) -> String { String(id.prefix { $0 != "#" }) }
    /// 撤的时候几条一起撤
    static func ids(_ tickets: [String]) -> [String] { tickets.flatMap { t in [t] + (2...6).map { t + "#\($0)" } } }
}

/// 排不下了：系统一个 App 最多留 64 条，多了会悄悄丢
nonisolated struct Crammed: LocalizedError { var errorDescription: String? { String(localized: "已设定的提醒过多，系统最多保留 64 条，请先取消部分提醒") } }

extension Notify {
    /// 排一条（重复的排它那几条）。中间有一条没排上：都撤掉，原来的排回去
    static func place(_ content: UNNotificationContent, id: String, at date: Date, rule: Rule?) async throws {
        let c = UNUserNotificationCenter.current()
        let all = await c.pendingNotificationRequests(), old = all.filter { Rule.base($0.identifier) == id }
        let once = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let todo = rule?.parts ?? [("", once)]
        guard all.count - old.count + todo.count <= 64 else { throw Crammed() }
        do {
            for p in todo { try await c.add(UNNotificationRequest(identifier: id + p.tail, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: p.at, repeats: rule != nil))) }
        } catch {
            c.removePendingNotificationRequests(withIdentifiers: Rule.ids([id]))
            for o in old { try? await c.add(o) }
            throw error
        }
    }

    /// 撤掉：排着的（重复的几条一起）、通知中心里还摆着的、「晚点再提醒」另排的
    static func revoke(_ tickets: [String]) {
        Ringer.cancel(tickets)      // 里面是闹钟的，撤闹钟
        let c = UNUserNotificationCenter.current(), ids = Rule.ids(tickets)
        c.removePendingNotificationRequests(withIdentifiers: ids)
        c.removeDeliveredNotifications(withIdentifiers: ids)
        Task {
            let mine: (UNNotificationRequest) -> Bool = { tickets.contains($0.content.userInfo["from"] as? String ?? "") }
            let later = await c.pendingNotificationRequests().filter(mine).map(\.identifier)
            let shown = await c.deliveredNotifications().map(\.request).filter(mine).map(\.identifier)
            c.removePendingNotificationRequests(withIdentifiers: later)
            c.removeDeliveredNotifications(withIdentifiers: shown)
        }
    }

    /// 还排着没有
    static func waiting(_ ticket: String) async -> UNNotificationRequest? {
        await UNUserNotificationCenter.current().pendingNotificationRequests().first { Rule.base($0.identifier) == ticket }
    }
}

/// 已设定的提醒：AI 帮着排的闹钟、提醒、跟进、预约通话都在这儿。点一条改时间，左滑取消
struct QueuedPage: View {
    @Environment(Home.self) private var home
    @Environment(\.scenePhase) private var phase
    @State private var all: [Queued]?
    private struct Moving: Identifiable { let one: Queued; var id: String { one.id } }
    @State private var moving: Moving?      // 正在改时间的那条

    var body: some View {
        List {
            Group {
                ForEach(all ?? [], id: \.id) { q in
                    Button { if q.place == nil { moving = Moving(one: q) } } label: { Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(q.text).lineLimit(2)
                            Text(when(q)).font(.ui(.footnote)).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: icon(q)).foregroundStyle(.tint) }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }
                    .buttonStyle(.plain)
                    .accessibilityHint(q.place == nil ? String(localized: "更改时间") : "")
                    .swipeActions { Button("取消", role: .destructive) { cancel(q) } }
                }
            }
            .themedRow()
        }
        .modifier(Floor())
        .overlay { if all?.isEmpty == true { ContentUnavailableView("暂无提醒", systemImage: "bell") } }
        .navigationTitle("已设定的提醒").navigationBarTitleDisplayMode(.inline)
        .task(id: phase) {      // 开着的时候响过的、在通知上推迟的：跟着换
            while !Task.isCancelled {
                let now = await Home.queued()
                guard !Task.isCancelled else { return }
                all = now
                let next = now.filter { $0.place == nil }.map(\.at.timeIntervalSinceNow).filter { $0 > 0 }.min() ?? 60
                try? await Task.sleep(for: .seconds(min(next + 1, 60)))
            }
        }
        .sheet(item: $moving) { m in
            MoveSheet(slot: Slot(at: max(m.one.at, .now.addingTimeInterval(120)), rule: m.one.rule), limit: Home.ticketLimit(m.one.kind == "call" ? "call_back" : "")) { at, rule in
                let bad = await home.moveQueued(m.one, to: at, rule: rule)
                all = await Home.queued()
                return bad
            }
            .modifier(Follow())
        }
    }

    private func when(_ q: Queued) -> String {
        if let p = q.place { return q.leaving ? String(localized: "离开「\(p)」附近时") : String(localized: "到达「\(p)」附近时") }
        return q.rule?.shown ?? Receipt.label(q.at)
    }

    private func icon(_ q: Queued) -> String {
        if q.kind == "alarm" { return "alarm" }
        if q.rule != nil { return "repeat" }
        return ["follow": "eye", "call": "phone.arrow.up.right", "near": "location"][q.kind] ?? "bell"
    }

    private func cancel(_ q: Queued) {
        guard home.cancelQueued(q) else { home.flash(String(localized: "未能取消，请重试")); return }
        withAnimation { all?.removeAll { $0.id == q.id } }
    }
}
