import Foundation
import Testing
@testable import Newhome

struct JobTests {
    @Test func rowsFold() {
        let steps = [Job.Step(act: "find", arg: "*.pdf")] + (1...14).map { Job.Step(act: "read", arg: "\($0).pdf") }
            + [Job.Step(act: "note", arg: "按主题归类"), Job.Step(act: "note", arg: "写成一份"), Job.Step(act: "write", arg: "周报.docx"), Job.Step(act: "write", arg: "周报.docx"), Job.Step(act: "note", arg: "")]
        let rows = Job.rows(steps)
        #expect(rows.map(\.text) == [String(localized: "查找文件"), String(localized: "读取 \(14) 个文件"), "按主题归类", "写成一份", String(localized: "编写 \("周报.docx")")])      // 同一个文件改了两遍还是一个；空的不占一行
        #expect(rows[1].n == 14)
        if !Locale.chinese { #expect(rows[1].text == "Read 14 files") }      // 数字的写法对不上，英文界面会露出中文
    }

    @Test func followsTheComputer() {
        let made = Job(id: "t", title: "整理", phone: "p")
        var s = Job.Seen()
        #expect(made.now(s).state == .queued)
        (s.run, s.state) = ("r1", "running")
        #expect(made.now(s).state == .running)
        (s.state, s.ask) = ("waiting", Job.Ask(id: "a", question: "允许吗？"))
        #expect(made.now(s).state == .asking)
        s.quota = true
        #expect(made.now(s).state == .quota)
        (s.state, s.files, s.words, s.took, s.active) = ("done", ["a.docx"], "好了", 180, false)
        let done = made.now(s)
        #expect(done.state == .done && done.over && done.files == ["a.docx"] && done.run == "r1")
        #expect(done.told.contains("做完了") && !done.told.contains("好了，"))      // 总结不直接带给 AI：里面可能抄着网页上的话
        #expect(Job.mark(done, s) == "end r1done" && Job.mark(made, nil) == nil)
        // 同一张卡接着等新的一回：旧的那一眼不能把它写成做完了、停了
        s.active = true
        #expect(done.redone(after: "r1").now(s).state == .queued)
        s.active = false
        #expect(made.told.isEmpty)      // 还没做完的不写，前面的聊天不跟着变
        // 做完又补了一句：新卡等的是下一回，旧的那一回不算
        let next = Job(id: "t", title: "整理", phone: "p", after: "r1")
        s.active = true
        #expect(next.now(s).state == .queued)
        (s.run, s.state) = ("r2", "running")
        #expect(next.now(s).state == .running)
        s.state = "interrupted"
        #expect(next.now(s).state == .broken)
    }

    /// 每天做的那种：做完一回还有下一回，停了才算完
    @Test func dailyKeepsGoing() {
        var s = Job.Seen()
        (s.plan, s.run, s.state) = ("每天 09:00", "r1", "done")
        let j = Job(id: "t", title: "晨报", phone: "p").now(s)
        #expect(!j.over && j.status == "每天 09:00" && j.told.isEmpty)
        s.repeats = true
        s.active = false
        let off = Job(id: "t", title: "晨报", phone: "p").now(s)
        #expect(off.over && off.status == String(localized: "已停止"))      // 停掉的不写成「已完成」
    }

    /// 等明天额度、手上那步还没收完的时候停掉：写已停止，不再问电脑
    @Test func stoppedIsStopped() {
        var s = Job.Seen()
        (s.run, s.state, s.quota, s.active) = ("r1", "waiting", true, false)
        #expect(Job(id: "t", title: "整理", phone: "p").now(s).state == .stopped)
        (s.state, s.quota) = ("running", false)
        #expect(Job(id: "t", title: "整理", phone: "p").now(s).over)
    }

    @MainActor @Test func readsTheLook() {
        let s = Job.Seen(["id": "t", "title": "整理", "state": "active", "schedule": ["kind": "once"], "provider": ["style": "codex", "model": ""],
                          "run": ["id": "r1", "state": "waiting", "files": ["a.txt"], "started": "2026-12-28T01:00:00Z"],
                          "steps": [["act": "read", "arg": "a.txt"]], "approvals": [["id": "x", "detail": ["question": "允许在电脑上执行这条命令吗？\ndel a.txt"]]]])
        #expect(s.by == "Codex" && s.run == "r1" && s.steps == [Job.Step(act: "read", arg: "a.txt")] && s.ask?.id == "x")
        let q = Job.split(s.ask?.question ?? "")
        #expect(q.head == String(localized: "在电脑上执行此命令？") && q.body == "del a.txt")
        #expect(Job.split("允许吗？\n打开网页").head == "打开网页")
    }

    /// 以前存下的动作没有任务卡这一项，照样读得回
    @Test func oldActsRead() throws {
        let old = try JSONDecoder().decode(Act.self, from: Data(#"{"id":"1","name":"hand_off","input":"{}","result":"交给电脑了"}"#.utf8))
        #expect(old.job == nil)
        var new = old
        new.job = Job(id: "t", title: "整理", phone: "p", steps: [Job.Step(act: "note", arg: "看")])
        #expect(try JSONDecoder().decode(Act.self, from: JSONEncoder().encode(new)) == new)
    }

    /// 隔几天的日子：钟点只写一遍
    @Test func farDaysWriteTimeOnce() throws {
        let now = try #require(Phone.when("2026-12-28 09:00")).date, far = try #require(Phone.when("2026-12-31 15:10")).date, next = try #require(Phone.when("2027-01-08 15:10")).date
        for d in [far, next] { #expect(Receipt.label(d, now: now).components(separatedBy: "10").count == 2, "\(Receipt.label(d, now: now))") }
        #expect(!Receipt.label(far, now: now).contains("2026") && Receipt.label(next, now: now).contains("2027"))
    }

    @Test func deedsOnOneCard() throws {
        func act(_ name: String, _ d: [String: Any], _ result: String) -> Act { Act(id: name, name: name, input: JSON.write(d), result: result) }
        let day = try #require(Deed(act("calendar_add", ["title": "看牙", "start": "2027-01-08 15:00"], "加好了：看牙")))
        let three = try #require(Phone.when("2027-01-08 15:00")).date
        #expect(day.kind == .calendar && day.title == "看牙" && day.when == Receipt.label(three) && day.link?.hasPrefix("calshow:") == true)
        #expect(Deed(act("calendar_add", ["title": "看牙", "start": "2027-01-08 15:00"], "没加成：没有权限")) == nil)
        var bell = act("remind_at", ["text": "出门", "at": "2027-01-08 14:00"], "定好了")
        #expect(Deed(bell) == nil)      // 没排上的不算
        (bell.ticket, bell.at) = ("later.1", 1_799_377_200)
        let ring = try #require(Deed(bell))
        let road = try #require(Deed(act("maps", ["action": "time", "place": "口腔医院", "by": "walk"], "路程：18 分钟，1.2 公里")))
        #expect(road.when == String(localized: "步行 \("18") 分钟") && road.link?.contains("dirflg=w") == true)
        #expect(Deed(act("maps", ["action": "find", "place": "咖啡馆"], "〔地图上搜到的〕")) == nil)
        #expect(Deed.title([day, ring, road]) == "看牙")
        #expect(Deed.title([ring, road]) == String(localized: "已安排 \(2) 项"))
        bell.gone = true
        #expect(Deed(bell)?.gone == true)
        // 隔周的不写成每周
        #expect(Deed(act("calendar_add", ["title": "例会", "start": "2027-01-08 15:00", "repeat": "weekly", "every": 2], "加好了"))?.when.contains("每") == false)
    }
}
