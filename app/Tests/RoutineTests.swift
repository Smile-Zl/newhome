import Testing
import Foundation
@testable import Newhome

/// 重复的提醒
@MainActor struct RoutineTests {
    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date { Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))! }

    @Test func 几点响写得对() {
        let fri = day(2026, 12, 18, 18)      // 周五
        #expect(Rhythm.daily.label(fri) == "每天 18:00" && Rhythm.weekdays.label(fri) == "工作日 18:00" && Rhythm.weekly.label(fri) == "每周五 18:00" && Rhythm.monthly.label(fri) == "每月 18 日 18:00")
        #expect(Rhythm.weekdays.parts(fri).map(\.tail) == ["#2", "#3", "#4", "#5", "#6"] && Rhythm.weekdays.parts(fri).allSatisfy { $0.at.hour == 18 && $0.at.day == nil })
        #expect(Rhythm.weekly.parts(fri).first?.at.weekday == 6 && Rhythm.monthly.parts(fri).first?.at.day == 18 && Rhythm.daily.parts(fri).first?.at.weekday == nil)
        // 今天的点过了：从下一次起
        let now = day(2026, 12, 18, 20)
        #expect(Rhythm.daily.next(fri, after: now) == day(2026, 12, 19, 18))
        #expect(Rhythm.weekdays.next(fri, after: now) == day(2026, 12, 21, 18))      // 周五晚上：下一次是周一
        #expect(Rhythm.weekly.next(fri, after: now) == day(2026, 12, 25, 18))
        #expect(Rhythm.monthly.next(fri, after: now) == day(2027, 1, 18, 18))
        #expect(Rhythm.monthly.said(day(2027, 1, 31, 9)).contains("没有这一天的月份不会响") && !Rhythm.monthly.said(fri).contains("没有这一天"))
        #expect(Rhythm(["repeat": "weekly"]) == .weekly && Rhythm([:]) == nil && Rhythm.wrong(["repeat": "every friday"]) != nil && Rhythm.wrong([:]) == nil)
    }

    @Test func 几条并成一件() {
        let now = Date.now, a = "later.aaa111"
        let all = Queued.from((2...6).map { (a + "#\($0)", "打卡", nil, false, now.addingTimeInterval(Double($0) * 86_400), nil) } + [("later.bbb222", "取快递", nil, false, now.addingTimeInterval(60), nil)])
        let got = Queued.fold(all, every: Dictionary(uniqueKeysWithValues: (2...6).map { (a + "#\($0)", Rhythm.weekdays) }))
        #expect(got.map(\.id) == ["later.bbb222", a] && got[1].every == .weekdays && got[1].at == now.addingTimeInterval(2 * 86_400) && got[0].every == nil)
        #expect(got[1].line.contains("工作日 ") && got[1].code == "aaa111")
        #expect(Rhythm.base(a + "#4") == a && Rhythm.ids([a]).count == 6 && Rhythm.ids([a]).contains(a + "#6"))
        // 回执认得重不重复
        #expect(Act(id: "1", name: "remind_at", input: "{\"repeat\":\"daily\"}").every == .daily && Act(id: "2", name: "remind_at", input: "{}").every == nil && Act(id: "3", name: "call_back", input: "{\"repeat\":\"daily\"}").every == nil)
    }
}
