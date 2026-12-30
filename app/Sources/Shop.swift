import SwiftUI

/// 商店截图用的画面：测试带着「-shop 哪一张」打开时摆出来，只在那一次打开里，不存。
/// 只编进测试用的那一版，打出去的包里没有；真手机上也不认（会往记账、记忆里写假的）
nonisolated enum Shop {
#if DEBUG && targetEnvironment(simulator)
    static let page: String? = {
        let a = ProcessInfo.processInfo.arguments
        return a.firstIndex(of: "-shop").flatMap { a.dropFirst($0 + 1).first }
    }()
#else
    static let page: String? = nil
#endif
    static var on: Bool { page != nil }
}

#if DEBUG
extension Shop {
    @MainActor static func l(_ zh: String, _ en: String) -> String { Locale.chinese ? zh : en }

    /// 今天的几件事
    @MainActor static func today() -> [TodayItem] {
        func at(_ h: Int, _ m: Int) -> Date { Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: .now) ?? .now }
        return [TodayItem(id: "t.1", kind: .todo, at: at(9, 0), title: l("回客户邮件", "Reply to client email"), done: true),
                TodayItem(id: "t.2", kind: .todo, at: at(14, 0), title: l("交初稿", "Submit first draft")),
                TodayItem(id: "r.1", kind: .remind, at: at(17, 30), title: l("去取快递", "Pick up package")),
                TodayItem(id: "r.2", kind: .remind, at: at(20, 0), title: l("给妈妈打电话", "Call Mom"))]
    }

    /// 首页：日程、一张照片、便签、倒数日
    @MainActor static func slabs(_ photo: String) -> [Slab] {
        let up = UIDevice.current.userInterfaceIdiom == .pad ? 1.25 : 0.85      // 往上收，倒数日的数字不被输入框挡住；iPad 的格子大，多收一点
        let all = [Slab(kind: .timeline, w: 4, h: 2, x: 0, y: 0),
         Slab(kind: .photo, text: l("周末的山", "Weekend hike"), photo: photo, turn: -4, x: 0, y: 2.25, style: "polaroid", tape: "#F2D6A2"),
         Slab(kind: .note, text: l("带给小雨\n· 那本书\n· 陶瓷杯\n· 桂花糕", "For Emma\n· that novel\n· ceramic mug\n· ginger cookies"), turn: 2.5, x: 2, y: 2.4, style: "lined"),
         Slab(kind: .countdown, text: l("京都", "Kyoto"), date: Calendar.current.date(byAdding: .day, value: 12, to: .now), turn: 1.5, x: 0.1, y: 4.65),
         Slab(kind: .note, h: 1, text: l("先做最难的那件", "Hardest thing first"), turn: -2, x: 2, y: 4.8, style: "sticky", paper: "#CFE3CF")]
        return all.map { var s = $0; if let y = s.y, y > 0 { s.y = y - up }; return s }
    }

    /// 一张清早的山：天，三层远近不一的山
    @MainActor static func hills(_ home: Home) -> String? {
        let size = CGSize(width: 1200, height: 1200)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            let c = ctx.cgContext
            let sky = [UIColor(red: 0.62, green: 0.76, blue: 0.86, alpha: 1).cgColor, UIColor(red: 0.98, green: 0.88, blue: 0.78, alpha: 1).cgColor] as CFArray
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: sky, locations: [0, 1]) {
                c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: 820), options: [.drawsAfterEndLocation])
            }
            UIColor(red: 1, green: 0.96, blue: 0.88, alpha: 1).setFill()
            c.fillEllipse(in: CGRect(x: 780, y: 300, width: 130, height: 130))
            let rows: [(CGFloat, CGFloat, CGFloat, UIColor)] = [(620, 130, 0.4, UIColor(red: 0.62, green: 0.72, blue: 0.78, alpha: 1)), (770, 110, 2.1, UIColor(red: 0.40, green: 0.55, blue: 0.60, alpha: 1)),
                                                                (930, 90, 4.0, UIColor(red: 0.20, green: 0.36, blue: 0.38, alpha: 1))]
            for (base, tall, shift, color) in rows {
                let p = UIBezierPath()
                p.move(to: CGPoint(x: 0, y: size.height))
                for x in stride(from: CGFloat(0), through: size.width, by: 6) {
                    let t: CGFloat = x / size.width * .pi * 2
                    let a: CGFloat = 0.6 * sin(t * 1.1 + shift), b: CGFloat = 0.3 * sin(t * 2.7 + shift * 2), d: CGFloat = 0.1 * sin(t * 6.3 + shift)
                    p.addLine(to: CGPoint(x: x, y: base - tall * (a + b + d)))
                }
                p.addLine(to: CGPoint(x: size.width, y: size.height))
                p.close()
                color.setFill()
                p.fill()
            }
        }
        return img.jpegData(compressionQuality: 0.9).flatMap { home.keepPicture($0) }
    }

    /// 四种样子：旧书页、清晨的雾、夜里的松林、傍晚的云
    @MainActor static var looks: [[String: Any]] {
        [["name": l("旧书页", "Old Pages"), "background": ["#F6EFE2", "#EFE3CF"], "text": "#3A2F26", "my_bubble": "#DCC9A9", "accent": "#8A6444"],
         ["name": l("清晨的雾", "Morning Fog"), "background": ["#DFE9EC", "#F2F0E9"], "text": "#22333B", "my_bubble": "#C3D6DC", "accent": "#3F6F80"],
         ["name": l("夜里的松林", "Night Pines"), "background": ["#14231D", "#0A120E"], "text": "#E4EDE6", "my_bubble": "#2C4A3C", "accent": "#7FB495"],
         ["name": l("傍晚的云", "Evening Clouds"), "background": ["#F7E0D6", "#DCCDE5"], "text": "#402B3A", "my_bubble": "#E8B7BE", "accent": "#A4506B"]]
    }
}

extension Home {
    /// 摆出第几张商店图的画面
    func seatShop(_ page: String) async {
        let l = Shop.l, now = Date.now
        func m(_ id: String, _ name: String) -> Mind { Mind(id: id, name: name, base: "http://127.0.0.1:8099/v1", style: .openai, models: ["demo"], model: "demo") }
        let first = l("小满", "Juno")
        seat([m("one", first), m("two", l("阿柚", "Theo")), m("three", l("木木", "Iris"))], using: "one")
        func say(_ mine: Bool, _ text: String, _ acts: [Act] = [], who: String? = nil, at: Date? = nil) -> Page.Line {
            var x = Page.Line(id: UUID(), mine: mine, text: text, at: at ?? now)
            x.acts = acts.isEmpty ? nil : acts
            x.who = who
            return x
        }
        unseat()
        if ["act", "group", "computer", "look"].contains(page) {      // iPad 上左边看得到对话列表：先垫几段
            let had: [(String, String, String, Double)] = [("three", l("搬家清单", "Moving checklist"), l("先从不常用的柜子开始收", "Start with the closets you rarely open"), 9), ("two", l("读书笔记", "Reading notes"), l("第三章的重点我列在下面了", "Key points from chapter 3 are below"), 5),
                                                           ("one", l("一周的晚饭", "Dinners this week"), l("周四换成番茄牛腩，买菜清单也改好了", "Thursday is now beef stew. Shopping list updated."), 2), ("two", l("给房东的邮件", "Email to landlord"), l("改短了，语气也客气些", "Shorter now, and a bit more polite"), 1)]
            for (who, title, last, days) in had {
                let day = now.addingTimeInterval(-days * 86_400)
                seat(title, [say(true, title, at: day), say(false, last, at: day)], who: who, date: day, last: last)
            }
        }
        switch page {
        case "act":
            // 下一个周五三点
            let cal = Calendar.current, week = cal.component(.weekday, from: now)
            let ahead = (6 - week + 7) % 7, day = cal.date(byAdding: .day, value: ahead < 3 ? ahead + 7 : ahead, to: now).flatMap { cal.date(bySettingHour: 15, minute: 0, second: 0, of: $0) } ?? now
            let f = DateFormatter()
            (f.locale, f.dateFormat) = (Locale(identifier: "en_US_POSIX"), "yyyy-MM-dd HH:mm")
            var bell = Act(id: "r", name: "remind_at", input: JSON.write(["text": l("该出门去看牙了，带上伞", "Time to leave for the dentist. Bring an umbrella."), "at": f.string(from: day.addingTimeInterval(-3600))]), result: "定好了")
            (bell.ticket, bell.at) = ("later.demo", day.addingTimeInterval(-3600).timeIntervalSince1970)
            let set = [Act(id: "k", name: "calendar_add", input: JSON.write(["title": l("看牙", "Dentist"), "start": f.string(from: day)]), result: "加好了"), bell,
                       Act(id: "m", name: "maps", input: JSON.write(["action": "time", "place": l("城西口腔医院", "Westside Dental")]), result: "路程：18 分钟，6.2 公里")]
            seat(l("看牙", "Dentist"), [say(true, l("周五会下雨吗", "Is it going to rain on Friday?")), say(false, l("会。下午有小雨，十三度左右，出门带把伞。", "Yes. Light rain in the afternoon, around 55°F. Bring an umbrella.")),
                                       say(true, l("那天三点去看牙，别让我忘了", "I have a dentist appointment at 3 that day. Don’t let me forget.")), say(false, "", set),
                                       say(false, l("都安排好了，两点提醒你出门，伞也写进去了。", "All set. I’ll remind you at 2 to head out, umbrella included."))], who: "one", last: l("都安排好了，两点提醒你出门", "All set. I’ll remind you at 2"))
        case "app":
            guard let p = Preset.all.first(where: { $0.name == "记账" }) else { return }
            for t in things where p.names.contains(t.name) { bin(t) }      // 上一趟是另一种语言装的，名字不对
            guard let u = Bundle.main.url(forResource: p.name, withExtension: "html", subdirectory: "Presets"), var html = try? String(contentsOf: u, encoding: .utf8) else { return }
            if Locale.chinese {      // 模拟器的系统是英文，网页的日期框跟着写英文；中文的手机上是这个样子
                html = html.replacingOccurrences(of: #"<input id="day" type="date""#, with: #"<input id="day""#)
                    .replacingOccurrences(of: "$('#day').value=x?x.d:ymd(new Date())", with: #"$('#day').value=(x?x.d:ymd(new Date())).replace(/(\d+)-0?(\d+)-0?(\d+)/,'$1年$2月$3日')"#)
            }
            _ = await make(["name": p.called, "kind": "page", "html": html])
            guard let t = made(p.called) else { return }
            let cal = Calendar.current, today = cal.component(.day, from: now), f = DateFormatter()
            (f.locale, f.dateFormat) = (Locale(identifier: "en_US_POSIX"), "yyyy-MM-dd")
            // 分类、几块钱（分）、备注、几天前。只落在这个月里
            let rows: [(String, Int, String, Int)] = [("餐饮", 3800, l("午饭", "Lunch"), 0), ("交通", 600, l("地铁", "Subway"), 0), ("餐饮", 2600, l("咖啡豆", "Coffee beans"), 1), ("购物", 15900, l("围巾", "Scarf"), 2), ("娱乐", 8900, l("电影票两张", "Two movie tickets"), 3),
                                                      ("餐饮", 21400, l("和小雨吃火锅", "Hot pot with Emma"), 4), ("生活", 12600, l("水电费", "Utilities"), 6), ("交通", 4300, l("打车", "Taxi"), 7), ("餐饮", 9700, l("买菜", "Groceries"), 8), ("购物", 6900, l("书", "Books"), 10)]
            var items: [[String: Any]] = []
            for (i, r) in rows.enumerated() {
                let day = cal.date(byAdding: .day, value: -min(r.3, today - 1), to: now) ?? now
                items.append(["t": now.timeIntervalSince1970 * 1000 - Double(i), "d": f.string(from: day), "k": "out", "c": r.0, "f": r.1, "n": r.2])
            }
            guard let data = try? JSONSerialization.data(withJSONObject: items) else { return }
            _ = stash.change(t.root, set: ["items": String(decoding: data, as: UTF8.self)], remove: [], clear: false)
            play(t)
        case "memory":
            guard let vault else { return }
            for m in (try? await vault.all(nil)) ?? [] { try? await vault.forget(m.id, expect: m.rev, purge: true, by: "user") }      // 上一趟是另一种语言记的
            let all: [(String, Memo.Kind, Bool)] = [(l("对海鲜过敏，点菜时要避开", "Allergic to shellfish; avoid it when ordering"), .fact, true), (l("在准备一家卖陶瓷杯的小店，明年三月开张", "Opening a small ceramics shop next March"), .fact, false),
                                                    (l("每周二、周四晚上去游泳", "Swims on Tuesday and Thursday evenings"), .fact, false), (l("喜欢短句，不喜欢感叹号", "Prefers short sentences and no exclamation points"), .preference, false),
                                                    (l("上午十点以前不安排会议", "No meetings before 10 a.m."), .preference, false), (l("妈妈的生日是 4 月 12 日", "Mom’s birthday is April 12"), .fact, false), (l("出差习惯坐靠窗的位置", "Likes a window seat when traveling"), .preference, false)]
            for (i, one) in all.enumerated().reversed() {
                _ = try? await vault.add(.init(text: one.0, subject: .user, kind: one.1, mode: .real, lasting: .ongoing, proof: .selfSaid, pinned: one.2), ai: "one", project: nil, by: "ai", at: now.addingTimeInterval(-Double(i) * 86_400 * 2.5))
            }
            recalling = true
        case "group":
            let lines = [say(true, l("下个月去京都四天，怎么排？", "Four days in Kyoto next month. Where do we start?")),
                         say(false, l("先定住处。住在四条附近，去哪儿都顺路。第一天到得晚，只安排晚饭。", "Lodging first. Stay near Shijo and everything is on the way. You land late on day one, so just plan dinner."), who: "one"),
                         say(false, l("补一条：清水寺早上七点前去，人少很多，光线也好。", "One more: get to Kiyomizu-dera before 7 a.m. Fewer people, better light."), who: "two"),
                         say(true, l("第三天留空，我想随便走走", "Leave day three open. I want to wander.")),
                         say(false, l("好，第三天不排。只留两家下雨也能待的店，用不上就算了。", "Done. I’ll just keep two rainy-day cafés on the list in case you need them."), who: "three")]
            let page = Page(id: UUID(), lines: lines, members: ["one", "two", "three"], name: l("京都四天", "Kyoto"))
            keepGroup(page.id, ["one", "two", "three"], name: page.name)
            try? shelf.save(page, entries)
            open(page.id)
        case "computer":
            func job(_ id: String, _ title: String) -> Act { Act(id: "a" + id, name: "hand_off", input: JSON.write(["title": title]), result: "交给电脑了", job: Job(id: id, title: title, phone: "demo", by: first)) }
            var going = Job.Seen(), done = Job.Seen()
            (going.run, going.state, going.by) = ("g.1", "running", first)
            going.steps = (1...14).map { Job.Step(act: "read", arg: "\($0).pdf") } + [Job.Step(act: "note", arg: l("按主题归类", "Grouping by topic")), Job.Step(act: "write", arg: l("本周资料.docx", "This Week.docx"))]
            (done.run, done.state, done.by, done.took, done.active) = ("c.1", "done", first, 184, false)
            (done.files, done.words) = ([l("报价对比.xlsx", "Quote Comparison.xlsx")], "")
            Jobs.shared.put(["g": going, "c": done])
            seat(l("周报", "Weekly report"), [say(true, l("把三家的报价做成一张表", "Compare these three quotes")), say(false, "", [job("c", l("整理报价", "Compare Quotes"))]),
                                            say(false, l("做好了。第二家最便宜，但要多等一周。", "Done. The second is cheapest but a week slower.")),
                                            say(true, l("再把这周的资料整理成一份文档", "Now write up this week’s files")), say(false, l("好，交给电脑了。", "On it. Your computer is working on this."), [job("g", l("整理本周资料", "Organize This Week"))])], who: "one", last: l("好，交给电脑了。", "On it. Your computer is working on this."))
        case "look":
            let act = Act(id: "l", name: "change_look", input: JSON.write(["looks": Shop.looks]), result: "摆出来了，等对方挑")
            seat(l("换个样子", "New look"), [say(true, l("换个安静一点的样子", "Give this a calmer look")), say(false, l("挑了四种，喜欢哪个点一下就换上。", "Here are four. Tap one to use it."), [act])], who: "one", last: l("挑了四种，喜欢哪个点一下就换上", "Here are four. Tap one to use it"))
            var pushed = false
            var fog = Look(Shop.looks[1])
            fog.name = nil
            setLook(fog.over(look), pushed: &pushed)
        default: break
        }
    }
}
#endif
