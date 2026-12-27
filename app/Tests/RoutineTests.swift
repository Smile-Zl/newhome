import Testing
import Foundation
import UserNotifications
@testable import Newhome

/// 重复的提醒
@MainActor struct RoutineTests {
    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date { Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))! }

    @Test func 几点响写得对() {
        let fri = day(2026, 12, 18, 18)      // 周五
        let d = Rule(.daily, fri), w5 = Rule(.weekdays, fri), w = Rule(.weekly, fri), m = Rule(.monthly, fri)
        #expect([d, w5, w, m].map(\.label) == ["每天 18:00", "周一到周五 18:00", "每周五 18:00", "每月 18 日 18:00"])
        #expect(w5.parts.map(\.tail) == ["#2", "#3", "#4", "#5", "#6"] && w5.parts.map(\.at.weekday) == [2, 3, 4, 5, 6] && w5.parts.allSatisfy { $0.at.hour == 18 && $0.at.day == nil })
        #expect(w.parts.first?.at.weekday == 6 && m.parts.first?.at.day == 18 && d.parts.first?.at.weekday == nil && m.parts.first?.at.weekday == nil)
        // 今天的点过了：从下一次起
        let now = day(2026, 12, 18, 20)
        #expect(d.next(after: now) == day(2026, 12, 19, 18) && w.next(after: now) == day(2026, 12, 25, 18) && m.next(after: now) == day(2027, 1, 18, 18))
        #expect(w5.next(after: now) == day(2026, 12, 21, 18))      // 周五晚上：下一次是周一
        let end = Rule(.monthly, day(2027, 1, 31, 9))
        #expect(end.next(after: day(2027, 2, 1, 0)) == day(2027, 3, 31, 9) && end.label == "每月 31 日 09:00")      // 二月没有 31 号：跳过
        #expect(end.said(from: day(2027, 1, 31, 9), now: day(2027, 1, 30, 0)).contains("没有这一天的月份不会响"))
        // 想从后天开始，手机做不到：要说出来
        #expect(d.said(from: day(2026, 12, 20, 18), now: now).contains("不能指定从哪天开始") && !d.said(from: day(2026, 12, 19, 18), now: now).contains("不能指定"))
        #expect(Rule(["repeat": "weekly"], at: fri) == w && Rule([:], at: fri) == nil && Rhythm.wrong(["repeat": "every friday"]) != nil && Rhythm.wrong([:]) == nil)
    }

    @Test func 只改几点不动周几() {
        let w = Rule(.weekly, day(2026, 12, 18, 18)), m = Rule(.monthly, day(2027, 1, 31, 9))
        #expect(w.at("19:00")?.label == "每周五 19:00" && m.at("8:05")?.label == "每月 31 日 08:05")
        #expect(w.at("2026-12-21 19:00") == nil && w.at("24:00") == nil && w.at("19") == nil && w.at("") == nil)
    }

    @Test func 几条并成一件() {
        let now = Date.now, a = "later.aaa111", rule = Rule(.weekdays, now)
        let all = Queued.from((2...6).map { (a + "#\($0)", "打卡", nil, false, now.addingTimeInterval(Double($0) * 86_400), nil) } + [("later.bbb222", "取快递", nil, false, now.addingTimeInterval(60), nil)])
        let got = Queued.fold(all, rules: Dictionary(uniqueKeysWithValues: (2...6).map { (a + "#\($0)", rule) }))
        #expect(got.map(\.id) == ["later.bbb222", a] && got[1].rule == rule && got[1].at == now.addingTimeInterval(2 * 86_400) && got[0].rule == nil)
        #expect(got[1].line.contains("周一到周五 ") && got[1].code == "aaa111")
        #expect(Rule.base(a + "#4") == a && Rule.ids([a]).count == 6 && Rule.ids([a]).contains(a + "#6"))
    }

    @Test func 从通知里认回来() throws {
        let rule = Rule(.weekly, day(2026, 12, 18, 18, 30)), c = UNMutableNotificationContent()
        c.userInfo = ["every": "weekly"]
        let part = try #require(rule.parts.first)
        let back = Rule(UNNotificationRequest(identifier: "later.x", content: c, trigger: UNCalendarNotificationTrigger(dateMatching: part.at, repeats: true)))
        #expect(back?.label == "每周五 18:30" && back?.kind == .weekly)
        c.userInfo = [:]
        #expect(Rule(UNNotificationRequest(identifier: "later.y", content: c, trigger: UNCalendarNotificationTrigger(dateMatching: part.at, repeats: true))) == nil)
    }
}
