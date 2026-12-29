import EventKit
import SwiftUI
import UserNotifications

/// 首页时间线上的一件事：日历里的日程、提醒事项里的待办、新家自己到点发的提醒
nonisolated struct TodayItem: Identifiable, Equatable, Sendable {
    enum Kind: Sendable { case event, todo, remind }
    var id: String
    var kind: Kind
    var at: Date?           // 没有就是全天、没写几点
    var title: String
    var late = false        // 待办：今天以前就该做的
    var done = false

    /// 排在时间线上的先后：逾期的、全天的在前，其余按钟点
    var rank: Double { late ? -2 : at == nil ? -1 : at!.timeIntervalSinceReferenceDate }
}

/// 把今天的事从系统里取出来（没给权限的那一样就是空的）
enum Today {
    nonisolated static var canSeeEvents: Bool { Shop.on || EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    static var canSeeTodos: Bool { Shop.on || EKEventStore.authorizationStatus(for: .reminder) == .fullAccess }
    /// 还没问过权限（问过又拒了的，要去系统设置里开）
    static var neverAsked: Bool {
        EKEventStore.authorizationStatus(for: .event) == .notDetermined || EKEventStore.authorizationStatus(for: .reminder) == .notDetermined
    }

    nonisolated static func events(_ now: Date = .now) -> [TodayItem] {
        guard canSeeEvents else { return [] }
        let cal = Calendar.current, from = cal.startOfDay(for: now)
        guard let to = cal.date(byAdding: .day, value: 1, to: from) else { return [] }
        return Phone.store.events(matching: Phone.store.predicateForEvents(withStart: from, end: to, calendars: nil)).map { e in
            TodayItem(id: "e." + (e.eventIdentifier ?? "") + "." + String(Int(e.startDate.timeIntervalSince1970)), kind: .event,
                      at: e.isAllDay ? nil : e.startDate, title: e.title ?? String(localized: "（无标题）"))
        }
    }

    /// 没做完、今天到期或者早就该做的待办
    static func todos(_ now: Date = .now) async -> [TodayItem] {
        guard canSeeTodos else { return [] }
        let cal = Calendar.current, dayStart = cal.startOfDay(for: now)
        guard let to = cal.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        let pred = Phone.store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: to, calendars: nil)
        return await withCheckedContinuation { c in
            let got: @Sendable ([EKReminder]?) -> Void = { rs in
                c.resume(returning: (rs ?? []).compactMap { r in
                    guard let parts = r.dueDateComponents, let due = Phone.due(parts) else { return nil }
                    return TodayItem(id: "t." + r.calendarItemIdentifier, kind: .todo, at: parts.hour == nil ? nil : due, title: r.title ?? String(localized: "（无标题）"), late: due < dayStart)
                })
            }
            Phone.store.fetchReminders(matching: pred, completion: got)
        }
    }

    /// 新家自己到点发的提醒里，今天还没到点的（跟进、约好的通话、主动消息不算）
    static func reminds(_ now: Date = .now) async -> [TodayItem] {
        let cal = Calendar.current
        return await UNUserNotificationCenter.current().pendingNotificationRequests().compactMap { r in
            let id = r.identifier
            guard id.hasPrefix("later."), !id.hasPrefix("later.follow."), !id.hasPrefix("later.reach."), r.content.userInfo["call"] == nil,
                  let at = (r.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate(), cal.isDate(at, inSameDayAs: now) else { return nil }
            return TodayItem(id: "r." + id, kind: .remind, at: at, title: r.content.body)
        }
    }

    static func all(_ now: Date = .now) async -> [TodayItem] {
#if DEBUG
        if Shop.on { return Shop.today() }
#endif
        let e = await Task.detached { events(now) }.value      // 日历要跟系统来回问，放在后台：不让首页卡一下
        async let t = todos(now), r = reminds(now)
        return (e + (await t) + (await r)).sorted { $0.rank != $1.rank ? $0.rank < $1.rank : $0.title < $1.title }
    }

    /// 勾上、取消勾一条待办。成了回 true
    static func setDone(_ id: String, _ done: Bool) -> Bool {
        guard id.hasPrefix("t."), let r = Phone.store.calendarItem(withIdentifier: String(id.dropFirst(2))) as? EKReminder else { return false }
        r.isCompleted = done
        do { try Phone.store.save(r, commit: true); return true } catch { r.reset(); return false }
    }

    /// 这条待办在系统里还在，而且确实是做完的
    static func isDone(_ id: String) -> Bool {
        guard id.hasPrefix("t."), let r = Phone.store.calendarItem(withIdentifier: String(id.dropFirst(2))) as? EKReminder else { return false }
        return r.isCompleted
    }

    /// 时间线左边那一格写什么
    /// 钟点那一栏多宽：英文带 AM、PM，要宽一些
    static var wide: CGFloat { Locale.chinese ? 44 : 70 }

    static func stamp(_ i: TodayItem) -> String {
        if i.late { return String(localized: "逾期") }
        guard let at = i.at else { return i.kind == .event ? String(localized: "全天") : String(localized: "今天") }
        return at.formatted(.dateTime.hour().minute().locale(.shown))
    }
}
