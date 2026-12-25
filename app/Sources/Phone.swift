import EventKit
import SwiftUI

/// 手机能力：日历和提醒事项。第一次用到才向系统要权限；给了 AI 才看得到、加得进去
enum Phone {
    nonisolated(unsafe) static let store = EKEventStore()      // 系统说明它能在哪条线程上用

    /// 要权限：已经给过就直接过；拒绝过的告诉它去设置里开
    static func allow(_ kind: EKEntityType, adding: Bool = false) async -> String? {
        let s = EKEventStore.authorizationStatus(for: kind)
        let what = kind == .event ? "日历" : "提醒事项"
        switch s {
        case .fullAccess: return nil
        case .writeOnly where adding: return nil      // 只让加不让看：加日程照样行
        case .denied, .restricted: return "对方没让 Yowo 看\(what)。要用的话，去 iPhone 设置 → Yowo 里打开\(what)"
        case .writeOnly where kind == .event: return "对方只让 Yowo 往日历里加、不让看。要看的话，去 iPhone 设置 → Yowo → 日历 改成完全访问"
        default:
            // 用回调的那种：系统在别的线程回，回调不能绑在主线程上
            let ok = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                let done: @Sendable (Bool, (any Error)?) -> Void = { granted, _ in c.resume(returning: granted) }
                if kind == .event { store.requestFullAccessToEvents(completion: done) } else { store.requestFullAccessToReminders(completion: done) }
            }
            return ok ? nil : "对方没让 Yowo 看\(what)"
        }
    }

    /// 它写的时间：2026-12-08 15:00、2026-12-08T15:00、带时区的 ISO，或者只有日子（全天）
    nonisolated static func when(_ raw: String, now: Date = .now) -> (date: Date, allDay: Bool)? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        for o: ISO8601DateFormatter.Options in [[.withInternetDateTime], [.withInternetDateTime, .withFractionalSeconds]] {
            iso.formatOptions = o
            if let d = iso.date(from: t) { return (d, false) }
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        for p in ["yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss", "yyyy/MM/dd HH:mm"] {
            f.dateFormat = p
            if let d = f.date(from: t) { return (d, false) }
        }
        // 只有日子：当全天。写了几点却没认出来的（2026-12-08T15:），不悄悄当成全天
        if t.contains(":") || t.contains("点") || t.contains(" ") || t.contains("T") && t.first?.isNumber == true { return nil }
        if let key = Recall.date(t, from: now), key.count == 10, let d = Recall.parse(key) { return (d, true) }
        return nil
    }

    /// 一条提醒，从系统那边抄出来的样子。allDay：只定了日子、没定几点
    nonisolated struct Due: Sendable { var title: String; var due: Date?; var allDay = false; var list: String; var again = false }

    /// 从几时到几时。全天的可能跨好几天，有钟点的可能过了零点
    nonisolated static func stretch(_ a: Date, _ b: Date, allDay: Bool) -> String {
        let same = b <= a || Calendar.current.isDate(a, inSameDayAs: b)
        if allDay { return Recall.day(a) + (same ? "" : " 到 " + Recall.day(b)) + "（全天）" }
        return stamp(a) + " 到 " + (same ? b.formatted(.dateTime.hour().minute()) : stamp(b))
    }

    /// 重复：每天、周一到周五、每周、每月、每年；every 是隔几个（每两周写 2），until 是到哪天为止。没写就是只有一次
    static func again(_ d: [String: Any]) -> (rule: EKRecurrenceRule?, trouble: String?) {
        guard let kind = d["repeat"] as? String, !kind.isEmpty, kind != "none" else { return (nil, nil) }
        let every = min(max((d["every"] as? Int) ?? 1, 1), 99)
        var end: EKRecurrenceEnd?
        if let raw = d["until"] as? String, !raw.isEmpty {
            guard let w = when(raw), let last = Calendar.current.date(byAdding: DateComponents(day: 1, second: -1), to: Calendar.current.startOfDay(for: w.date)) else { return (nil, "until 认不出是哪天，写成 2027-01-31") }
            end = EKRecurrenceEnd(end: last)
        }
        switch kind {
        case "daily": return (EKRecurrenceRule(recurrenceWith: .daily, interval: every, end: end), nil)
        case "weekdays":
            let days = [EKWeekday.monday, .tuesday, .wednesday, .thursday, .friday].map { EKRecurrenceDayOfWeek($0) }
            return (EKRecurrenceRule(recurrenceWith: .weekly, interval: every, daysOfTheWeek: days, daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: end), nil)
        case "weekly": return (EKRecurrenceRule(recurrenceWith: .weekly, interval: every, end: end), nil)
        case "monthly": return (EKRecurrenceRule(recurrenceWith: .monthly, interval: every, end: end), nil)
        case "yearly": return (EKRecurrenceRule(recurrenceWith: .yearly, interval: every, end: end), nil)
        default: return (nil, "repeat 只能是 daily、weekdays、weekly、monthly、yearly")
        }
    }

    /// 工作日重复、头一次却写在周末：挪到下个周一，不然周末那天也会多出一个
    nonisolated static func workday(_ d: Date) -> Date {
        var d = d
        while [1, 7].contains(Calendar.current.component(.weekday, from: d)), let next = Calendar.current.date(byAdding: .day, value: 1, to: d) { d = next }      // 1 是周日、7 是周六：跟规则里的周一到周五对上
        return d
    }

    /// 待办上写的日子。系统按公历存（手机用佛历、和历的也一样），拿手机的历法去解会差出几百年
    nonisolated static func due(_ c: DateComponents?) -> Date? {
        guard var c else { return nil }
        var greg = Calendar(identifier: .gregorian)
        greg.timeZone = c.timeZone ?? .current
        c.calendar = nil
        return greg.date(from: c)
    }

    nonisolated static func stamp(_ d: Date, allDay: Bool = false) -> String {
        allDay ? Recall.day(d) + "（全天）" : d.formatted(.ai.year().month().day().weekday(.abbreviated).hour().minute())
    }

    /// 一个日程一行
    static func line(_ e: EKEvent) -> String {
        var s = stretch(e.startDate, e.endDate, allDay: e.isAllDay) + (e.hasRecurrenceRules ? "（重复）" : "") + "  " + (e.title ?? "（没标题）")
        if let l = e.location, !l.isEmpty { s += " · " + l }
        if let c = e.calendar?.title { s += " ·〔\(c)〕" }
        return s
    }
}

extension Home {
    /// 读到她生活里东西的工具：结果只在这一回合里带着
    nonisolated static let lifeReads: Set<String> = ["calendar_read", "reminders_read", "home_devices", "apple_home", "health_read", "location", "contact", "photos"]

    /// 这一回合读到的现在还能带着吗：开关还开着、系统权限还在、还连着
    func readOK(_ name: String, key: String? = nil) -> Bool {
        guard !off.contains(.make) else { return false }
        switch name {
        case "calendar_read": return !gripsOff.contains(.readPhone) && EKEventStore.authorizationStatus(for: .event) == .fullAccess
        case "reminders_read": return !gripsOff.contains(.readPhone) && EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
        case "home_devices": return !gripsOff.contains(.readHome) && Hass.linked && (key.map { lifeEra[$0] == Hass.era } ?? true)      // 读完又换了一个 Home Assistant：旧的不带
        case "apple_home": return !gripsOff.contains(.readHome) && Nest.on
        case "health_read": return !gripsOff.contains(.readHealth)
        case "location": return Locator.shared.usable
        case "photos": return !gripsOff.contains(.readPhotos) && Album.allowed
        case "contact": return !gripsOff.contains(.readPeople) && People.allowed
        case let n where n.hasPrefix(Mcp.prefix): return Mcp.find(n).map { granted("mcp", $0.0.id) } ?? false      // 外部工具：这会儿关了、删了、收回允许了
        default: return true
        }
    }

    /// 看日程：从今天起几天，或者某一天；words 按标题找
    func calendarRead(_ d: [String: Any]) async -> String {
        if let no = await Phone.allow(.event) { return no }
        let cal = Calendar.current
        let words = (d["words"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var start = cal.startOfDay(for: .now)
        if let f = d["from"] as? String, !f.isEmpty {
            guard let w = Phone.when(f) else { return "from 认不出是哪天，写成 2026-12-08" }
            start = cal.startOfDay(for: w.date)
        }
        let days = min(max((d["days"] as? Int) ?? 7, 1), 92)
        guard let end = cal.date(byAdding: .day, value: days, to: start) else { return "日子不对" }
        let found = Phone.store.events(matching: Phone.store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .filter { words.isEmpty || ($0.title ?? "").localizedCaseInsensitiveContains(words) || ($0.location ?? "").localizedCaseInsensitiveContains(words) }
            .sorted { $0.startDate < $1.startDate }
        if found.isEmpty { return "\(Recall.day(start)) 起 \(days) 天里没有\(words.isEmpty ? "" : "跟「\(words)」有关的")日程" }
        return found.prefix(80).map(Phone.line).joined(separator: "\n") + (found.count > 80 ? "\n（还有 \(found.count - 80) 个没列）" : "")
    }

    /// 加一个日程
    func calendarAdd(_ d: [String: Any]) async -> String {
        let title = (d["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return "没写标题" }
        guard var s = (d["start"] as? String).flatMap({ Phone.when($0) }) else { return "start 认不出是什么时候，写成 2026-12-08 15:00（只有日子就是全天）" }
        let again = Phone.again(d)
        if let no = again.trouble { return no + "，没加" }
        let asked = s.date
        if d["repeat"] as? String == "weekdays" { s.date = Phone.workday(s.date) }
        if let end = again.rule?.recurrenceEnd?.endDate, s.date > end { return "头一次就已经过了 until 那天，一次都轮不上，没加" }
        var until: Date?
        if let endRaw = d["end"] as? String, !endRaw.isEmpty {
            guard let end = Phone.when(endRaw), end.date > asked || end.date == asked && s.allDay else { return "end 认不出，或者比开始还早，没加" }
            until = end.date.addingTimeInterval(s.date.timeIntervalSince(asked))
        }
        if let no = await Phone.allow(.event, adding: true) { return no }
        if Task.isCancelled { return "停下了，没加" }      // 等点允许的时候停下的
        guard let into = Phone.store.defaultCalendarForNewEvents else { return "手机上没有能加日程的日历" }
        let e = EKEvent(eventStore: Phone.store)
        e.title = title
        e.calendar = into
        e.isAllDay = s.allDay
        e.startDate = s.date
        if let until { e.endDate = until }
        else { e.endDate = s.allDay ? s.date : s.date.addingTimeInterval(Double((d["minutes"] as? Int) ?? 60) * 60) }
        if let l = d["location"] as? String, !l.isEmpty { e.location = l }
        if let n = d["notes"] as? String, !n.isEmpty { e.notes = n }
        if let a = d["alarm"] as? Int, a >= 0 { e.addAlarm(EKAlarm(relativeOffset: -Double(a) * 60)) }
        if let rule = again.rule { e.addRecurrenceRule(rule) }
        do { try Phone.store.save(e, span: again.rule == nil ? .thisEvent : .futureEvents) } catch { return "没加上：\(error.localizedDescription)" }
        return "加好了：" + Phone.line(e)
    }

    /// 看提醒事项：默认没做完的
    func remindersRead(_ d: [String: Any]) async -> String {
        if let no = await Phone.allow(.reminder) { return no }
        let words = (d["words"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let done = d["done"] as? Bool ?? false
        let pred = done ? Phone.store.predicateForCompletedReminders(withCompletionDateStarting: Calendar.current.date(byAdding: .day, value: -30, to: .now), ending: .now, calendars: nil)
                        : Phone.store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let all: [Phone.Due] = await withCheckedContinuation { c in
            let got: @Sendable ([EKReminder]?) -> Void = { rs in
                c.resume(returning: (rs ?? []).map { r in Phone.Due(title: r.title ?? "（没标题）", due: Phone.due(r.dueDateComponents), allDay: r.dueDateComponents?.hour == nil, list: r.calendar?.title ?? "", again: r.hasRecurrenceRules) })
            }
            Phone.store.fetchReminders(matching: pred, completion: got)
        }
        let found = all.filter { words.isEmpty || $0.title.localizedCaseInsensitiveContains(words) }
            .sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
        if found.isEmpty { return done ? "最近 30 天没做完过提醒" : "没有没做完的提醒" + (words.isEmpty ? "" : "跟「\(words)」有关") }
        let lines: [String] = found.prefix(100).map { r in "- " + r.title + (r.due.map { "（" + Phone.stamp($0, allDay: r.allDay) + (r.again ? "，重复" : "") + "）" } ?? "") + (r.list.isEmpty ? "" : " ·〔\(r.list)〕") }
        return lines.joined(separator: "\n") + (found.count > 100 ? "\n（一共 \(found.count) 条，只列了前 100 条；words 写几个字能找后面的）" : "")
    }

    /// 加一条提醒
    func reminderAdd(_ d: [String: Any]) async -> String {
        let title = (d["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return "没写要提醒什么" }
        var due: (date: Date, allDay: Bool)?
        if let raw = d["due"] as? String, !raw.isEmpty {
            guard let w = Phone.when(raw) else { return "due 认不出是什么时候，写成 2026-12-08 15:00" }
            due = w
        }
        let again = Phone.again(d)
        if let no = again.trouble { return no + "，没加" }
        if again.rule != nil {
            guard let w = due else { return "要重复就得写 due：头一次是什么时候" }
            if d["repeat"] as? String == "weekdays" { due = (Phone.workday(w.date), w.allDay) }
            if let end = again.rule?.recurrenceEnd?.endDate, let first = due?.date, first > end { return "头一次就已经过了 until 那天，一次都轮不上，没加" }
        }
        if let no = await Phone.allow(.reminder) { return no }
        if Task.isCancelled { return "停下了，没加" }
        guard let into = Phone.store.defaultCalendarForNewReminders() else { return "手机上没有能加提醒的列表" }
        let r = EKReminder(eventStore: Phone.store)
        r.title = title
        r.calendar = into
        if let n = d["notes"] as? String, !n.isEmpty { r.notes = n }
        if let due {
            // 系统要的是公历的年月日（手机用别的历法也一样），截止要配上开始
            var greg = Calendar(identifier: .gregorian)
            greg.timeZone = .current
            var parts = greg.dateComponents(due.allDay ? [.year, .month, .day] : [.year, .month, .day, .hour, .minute], from: due.date)
            parts.calendar = greg
            r.startDateComponents = parts
            r.dueDateComponents = parts
            if !due.allDay { r.addAlarm(EKAlarm(absoluteDate: due.date)) }      // 到点响
            if let rule = again.rule { r.addRecurrenceRule(rule) }
        }
        do { try Phone.store.save(r, commit: true) } catch { return "没加上：\(error.localizedDescription)" }
        return "加好了：" + title + (due.map { "（" + Phone.stamp($0.date, allDay: $0.allDay) + (again.rule == nil ? "" : "，重复") + "）" } ?? "")
    }
}
