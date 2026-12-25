import EventKit
import Foundation

/// 改已有的日程和待办：改期、改名、勾完成、删掉。
/// 都是按标题里的字去找；找到不止一个就不动，把候选列给 AI，让它问清楚。删之前让对方确认。重复日程平常只动这一次，写了 all 才连以后的一起动
extension Home {
    /// 改或删一个日程
    func calendarChange(_ d: [String: Any]) async -> String {
        let find = (d["find"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !find.isEmpty else { return "find 没写：写要改的那个日程标题里的字" }
        // 先把要改成什么都认出来；认不出就不碰日历
        var newStart: (date: Date, allDay: Bool)?
        if let raw = d["start"] as? String, !raw.isEmpty {
            guard let w = Phone.when(raw) else { return "start 认不出是什么时候，写成 2026-12-08 15:00（只写日子就是挪到那天、几点不变）" }
            newStart = w
        }
        var newEnd: Date?
        if let raw = d["end"] as? String, !raw.isEmpty {
            guard let w = Phone.when(raw) else { return "end 认不出是什么时候，写成 2026-12-08 16:00" }
            newEnd = w.date
        }
        let minutes = (d["minutes"] as? Int).flatMap { $0 > 0 ? $0 : nil }
        let title = (d["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let location = d["location"] as? String, notes = d["notes"] as? String
        let delete = d["delete"] as? Bool == true
        let wide = d["all_day"] as? Bool == true
        guard delete || newStart != nil || wide || newEnd != nil || minutes != nil || !(title ?? "").isEmpty || location != nil || notes != nil else {
            return "没写要改什么：start、end、minutes、title、location、notes 里至少写一样，或者 delete 写 true"
        }
        if let no = await Phone.allow(.event) { return no }
        if Task.isCancelled { return "停下了，没动" }
        let cal = Calendar.current
        var from = cal.startOfDay(for: .now), days = 92
        if let on = d["on"] as? String, !on.isEmpty {
            guard let w = Phone.when(on) else { return "on 认不出是哪天，写成 2026-12-08" }
            from = cal.startOfDay(for: w.date)
            days = 1
        }
        guard let to = cal.date(byAdding: .day, value: days, to: from) else { return "日子不对" }
        let found = Phone.store.events(matching: Phone.store.predicateForEvents(withStart: from, end: to, calendars: nil))
            .filter { ($0.title ?? "").localizedCaseInsensitiveContains(find) }
            .sorted { $0.startDate < $1.startDate }
        let all = d["all"] as? Bool == true
        guard let e = found.first else { return "没找到标题里有「\(find)」的日程（" + (days == 1 ? Recall.day(from) + " 这天" : "今天起 92 天里") + "）" }
        let one = Set(found.compactMap(\.eventIdentifier)).count == 1      // 都是同一个重复日程的一次次
        if found.count > 1, !(all && one) {
            return "找到 \(found.count) 个，不知道是哪个，没动。加上 on 写清是哪天，或者把 find 写得更准" + (one ? "（是同一个重复日程；对方要的是以后每次都改或都删，就加 all）" : "") + "：\n" + found.prefix(12).map(Phone.line).joined(separator: "\n")
        }
        guard e.calendar?.allowsContentModifications == true else { return "「\(e.title ?? "")」在只读的日历里（订阅的或别人共享的），改不了" }
        let before = Phone.line(e), repeats = e.hasRecurrenceRules
        let span: EKSpan = all && repeats ? .futureEvents : .thisEvent
        if delete {
            guard await sure(String(localized: "AI 请求删除日程：\n\(Phone.shown(e))") + (!repeats ? "" : span == .futureEvents ? String(localized: "\n这是重复日程，此次及以后的都将删除。") : String(localized: "\n这是重复日程，仅删除此次。"))) else { return "对方没让删，日程还在" }
            guard e.refresh(), Phone.line(e) == before else { return "对方确认的这会儿，这个日程被改了或者删了，没动。再看一眼现在的日程" }
            do { try Phone.store.remove(e, span: span) } catch { return "没删掉：\(error.localizedDescription)" }
            return "删掉了：" + before + (!repeats ? "" : span == .futureEvents ? "（重复日程，这次和以后的都删了）" : "（重复日程，只删了这一次）")
        }
        if newStart == nil, wide, !e.isAllDay { newStart = (date: cal.startOfDay(for: e.startDate), allDay: true) }      // 只说改成全天：还是那一天
        if var s = newStart {
            if s.allDay, !e.isAllDay, !wide { s = (Phone.clock(of: e.startDate, on: s.date), false) }      // 「改到周五」没说几点：原来几点还是几点，不变成全天
            let wasAllDay = e.isAllDay, length = e.endDate.timeIntervalSince(e.startDate), cal = Calendar.current
            let days = cal.dateComponents([.day], from: cal.startOfDay(for: e.startDate), to: cal.startOfDay(for: max(e.endDate, e.startDate))).day ?? 0      // 按天数，不按秒数：跨过夏令时的那天差一小时
            e.isAllDay = s.allDay
            e.startDate = s.date
            // 原来多长还是多长（跨几天的全天日程照样跨几天）；全天改成有钟点的先算一小时，有钟点的改成全天就是那一天
            e.endDate = s.allDay ? cal.date(byAdding: .day, value: wasAllDay ? days : 0, to: s.date) ?? s.date : s.date.addingTimeInterval(wasAllDay || length <= 0 ? 3600 : length)
        }
        if let newEnd { e.endDate = newEnd }
        else if let minutes {
            guard !e.isAllDay else { e.reset(); return "这是全天的日程，没有时长，minutes 用不上；要改成有钟点的，start 写上几点" }
            e.endDate = e.startDate.addingTimeInterval(Double(minutes) * 60)
        }
        guard e.isAllDay || e.endDate > e.startDate else { e.reset(); return "结束比开始还早，没改" }
        if let title, !title.isEmpty { e.title = title }
        if let location { e.location = location.isEmpty ? nil : location }
        if let notes { e.notes = notes.isEmpty ? nil : notes }
        do { try Phone.store.save(e, span: span) } catch { e.reset(); return "没改成：\(error.localizedDescription)" }
        return "改好了：" + Phone.line(e) + "\n原来是：" + before + (!repeats ? "" : span == .futureEvents ? "\n（重复日程，这次和以后的都改了）" : "\n（重复日程，只改了这一次）")
    }

    /// 改一条没做完的待办：勾完成、改期、改名、删掉
    func reminderChange(_ d: [String: Any]) async -> String {
        let find = (d["find"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !find.isEmpty else { return "find 没写：写那条待办里的字" }
        var newDue: (date: Date, allDay: Bool)?, clearDue = false
        if let raw = d["due"] as? String, !raw.isEmpty {
            if raw == "none" { clearDue = true }
            else {
                guard let w = Phone.when(raw) else { return "due 认不出是什么时候，写成 2026-12-08 15:00；不要时间了写 none" }
                newDue = w
            }
        }
        var day: Date?
        if let on = d["on"] as? String, !on.isEmpty {
            guard let w = Phone.when(on) else { return "on 认不出是哪天，写成 2026-12-08" }
            day = w.date
        }
        let done = d["done"] as? Bool == true, delete = d["delete"] as? Bool == true
        let title = (d["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = d["notes"] as? String
        let wide = d["all_day"] as? Bool == true
        guard done || delete || newDue != nil || wide || clearDue || !(title ?? "").isEmpty || notes != nil else {
            return "没写要改什么：done、due、title、notes 里至少写一样，或者 delete 写 true"
        }
        if let no = await Phone.allow(.reminder) { return no }
        let pred = Phone.store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let all: [Phone.Hit] = await withCheckedContinuation { c in
            let got: @Sendable ([EKReminder]?) -> Void = { rs in
                c.resume(returning: (rs ?? []).filter { ($0.title ?? "").localizedCaseInsensitiveContains(find) }.map { r in
                    Phone.Hit(id: r.calendarItemIdentifier, title: r.title ?? "（没标题）", due: Phone.due(r.dueDateComponents), allDay: r.dueDateComponents?.hour == nil, list: [r.calendar?.title, r.calendar?.source?.title].compactMap { $0 }.joined(separator: "·"), book: r.calendar?.calendarIdentifier ?? "", notes: r.notes ?? "")
                })
            }
            Phone.store.fetchReminders(matching: pred, completion: got)
        }
        if Task.isCancelled { return "停下了，没动" }      // 正翻着的时候点了停下、换了对话
        func show(_ h: Phone.Hit) -> String { "「\(h.title)」" + (h.due.map { "（" + Phone.stamp($0, allDay: h.allDay) + "）" } ?? "") }
        let list = (d["list"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let hits = (day.map { d in all.filter { h in h.due.map { Calendar.current.isDate($0, inSameDayAs: d) } ?? false } } ?? all).filter { list.isEmpty || $0.list.localizedCaseInsensitiveContains(list) }
        guard let hit = hits.first else { return "没做完的待办里没找到\(day == nil ? "" : "这一天")有「\(find)」的" + (all.isEmpty ? "" : "。别的日子有：\n" + all.prefix(12).map { "- " + show($0) }.joined(separator: "\n")) }
        if !hits.contains(where: { $0.title != hit.title || $0.due != hit.due }), Set(hits.map(\.book)).count > 1 {      // 名字日子都一样，在两个列表里各有一条
            return "找到 \(hits.count) 条一样的，在不同的列表里，不知道是哪条，没动。list 写清是哪个列表：" + hits.prefix(12).map { "〔\($0.list)〕" }.joined(separator: "、")
        }
        if !hits.contains(where: { $0.title != hit.title || $0.due != hit.due }), Set(hits.map(\.notes)).count > 1 {      // 名字日子列表都一样，备注不同：是两件事
            return "找到 \(hits.count) 条，名字和日子都一样，备注不同，这里分不开，没动。告诉对方有这几条，请对方到「提醒事项」里自己改：" + hits.prefix(12).map { $0.notes.isEmpty ? "〔没有备注〕" : "〔\($0.notes.prefix(60))〕" }.joined(separator: "、")
        }
        if hits.contains(where: { $0.title != hit.title || $0.due != hit.due }) { return "找到 \(hits.count) 条，不知道是哪条，没动。把 find 写得更准，名字一样的加上 on 写清是哪天的：\n" + hits.prefix(12).map { "- " + show($0) }.joined(separator: "\n") }
        guard let r = Phone.store.calendarItem(withIdentifier: hit.id) as? EKReminder else { return "刚找到的那条又不见了，再试一次" }
        guard r.calendar?.allowsContentModifications == true else { return show(hit) + " 在只读的列表里，改不了" }
        if delete {
            guard await sure(String(localized: "AI 请求删除待办：\n\(Phone.shown(hit))")) else { return "对方没让删，待办还在" }
            guard r.refresh(), (r.title ?? "（没标题）") == hit.title, (r.calendar?.calendarIdentifier ?? "") == hit.book, Phone.due(r.dueDateComponents) == hit.due, !r.isCompleted else { return "对方确认的这会儿，这条待办被改了、做完了或者删了，没动" }
            do { try Phone.store.remove(r, commit: true) } catch { return "没删掉：\(error.localizedDescription)" }
            return "删掉了：" + show(hit)
        }
        var did: [String] = []
        if let title, !title.isEmpty { r.title = title; did.append("改名为「\(title)」") }
        if let notes { r.notes = notes.isEmpty ? nil : notes; did.append("备注改了") }
        if clearDue {
            r.startDateComponents = nil
            r.dueDateComponents = nil
            for a in r.alarms ?? [] where a.absoluteDate != nil { r.removeAlarm(a) }      // 到地方才响的那种留着
            did.append("不设时间了")
        } else if var w = newDue ?? (wide ? hit.due.map { (date: Calendar.current.startOfDay(for: $0), allDay: true) } : nil) {      // 只说不要几点：还是那一天
            if w.allDay, !hit.allDay, !wide, let old = hit.due { w = (Phone.clock(of: old, on: w.date), false) }      // 「改到明天」没说几点：原来几点响还是几点响
            var greg = Calendar(identifier: .gregorian)
            greg.timeZone = .current
            var parts = greg.dateComponents(w.allDay ? [.year, .month, .day] : [.year, .month, .day, .hour, .minute], from: w.date)
            parts.calendar = greg
            // 原来单独写了开始时间的留着（比到期还晚了才跟着挪）
            if let old = r.startDateComponents.flatMap({ greg.date(from: $0) }) { if old > w.date { r.startDateComponents = parts } } else { r.startDateComponents = parts }
            r.dueDateComponents = parts
            for a in r.alarms ?? [] where a.absoluteDate != nil { r.removeAlarm(a) }      // 旧的到点响换成新的；到地方才响的那种留着
            if !w.allDay { r.addAlarm(EKAlarm(absoluteDate: w.date)) }
            did.append("时间改到 " + Phone.stamp(w.date, allDay: w.allDay))
        }
        guard done || !did.isEmpty else { return "这条本来就没定时间，没改" }
        if done { r.isCompleted = true; did.append("标成做完了") }
        do { try Phone.store.save(r, commit: true) } catch { r.reset(); return "没改成：\(error.localizedDescription)" }
        return "改好了：" + show(hit) + "：" + did.joined(separator: "，")
    }
}

extension Phone {
    /// 那一天的同一个钟点
    nonisolated static func clock(of old: Date, on day: Date) -> Date {
        let c = Calendar.current.dateComponents([.hour, .minute], from: old)
        return Calendar.current.date(bySettingHour: c.hour ?? 0, minute: c.minute ?? 0, second: 0, of: day) ?? day
    }

    /// 确认框里给用户看的那一条，日期跟着界面语言（line 那种是给 AI 看的）
    static func shown(_ e: EKEvent) -> String {
        let a = e.startDate ?? .now, b = max(e.endDate ?? a, a), once = Calendar.current.isDate(a, inSameDayAs: b) && e.isAllDay || a == b
        let when = once ? a.formatted(Date.FormatStyle(date: .abbreviated, time: e.isAllDay ? .omitted : .shortened, locale: .shown))
            : (a..<b).formatted(Date.IntervalFormatStyle(date: .abbreviated, time: e.isAllDay ? .omitted : .shortened, locale: .shown))
        return [e.title ?? "", when].filter { !$0.isEmpty }.joined(separator: "\n")
    }
    static func shown(_ h: Hit) -> String {
        [h.title == "（没标题）" ? "" : h.title, h.due.map { $0.formatted(Date.FormatStyle(date: .abbreviated, time: h.allDay ? .omitted : .shortened, locale: .shown)) } ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// 找到的一条待办：编号拿回主线程再取原件
    nonisolated struct Hit: Sendable { var id: String; var title: String; var due: Date?; var allDay = false; var list = ""; var book = ""; var notes = "" }      // list 给人看（工作·iCloud），book 是那个列表的编号
}
