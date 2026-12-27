import Foundation
import Testing
@testable import Newhome

/// 翻以前的原话、说到日子、遗忘
@MainActor struct SaidTests {
    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date { Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }
    private func shelf() -> Shelf { Shelf(.temporaryDirectory.appending(path: UUID().uuidString)) }
    private func line(_ mine: Bool, _ t: String, _ at: Date) -> Page.Line { var l = Page.Line(id: UUID(), mine: mine, text: t); l.at = at; return l }

    @Test func 原话翻得到跟着改跟着删() async throws {
        let s = shelf(), chat = UUID(), other = UUID(), d = day(2026, 12, 7)
        var page = Page(id: chat, lines: [line(true, "昨天去的那家店真不错，下次还想去", d), line(false, "叫什么名字呀", d), line(true, "叫莫干小馆，招牌是笋干老鸭煲", d), line(false, "记住啦", d)])
        let all = [Entry(id: chat, title: "吃饭", date: d, who: "kimi"), Entry(id: other, title: "别的", date: d, who: "deepseek")]
        try s.save(page, all)
        try s.save(Page(id: other, lines: [line(true, "今天开会开了一天", d)]), all)
        let said = try SaidIndex(at: URL.temporaryDirectory.appending(path: UUID().uuidString), protect: false)
        let ids = all.map { (id: $0.id, owner: $0.who) }
        try await said.sync(s, ids)
        #expect(try await said.count() == 5)
        let hit = try #require(try await said.find("那家店叫什么").first)
        #expect(hit.chat == chat && hit.mine)
        let beside = try await said.beside(try #require(try await said.find("老鸭煲").first))
        #expect(beside.map(\.text) == ["叫什么名字呀", "记住啦"] && beside.first?.who == "kimi")
        #expect(try await said.find("老鸭煲", only: [other]).isEmpty)
        #expect(try await said.find("老鸭煲", skip: [page.lines[2].id]).first?.line != page.lines[2].id)
        #expect(try await said.find("老鸭煲", days: day(2026, 12, 1)...day(2026, 12, 2)).isEmpty)
        #expect(try await said.during(day(2026, 12, 7, 0)...day(2026, 12, 8, 0)).count == 3)
        let was = try await said.find("老鸭煲")
        #expect(try await said.fresh(was, s).count == 1)
        // 改了一句、删了一段：目录跟着变
        page.lines[2].text = "叫山里人家，招牌是酸菜鱼"
        try await Task.sleep(for: .milliseconds(20))
        try s.save(page, all)
        try await said.sync(s, ids)
        #expect(try await said.fresh(was, s).isEmpty)      // 先翻出来、后来才改掉的，也不拿出来
        #expect(try await said.find("老鸭煲").isEmpty)
        #expect(try await said.find("酸菜鱼").count == 1)
        try await said.sync(s, [ids[1]])
        #expect(try await said.find("酸菜鱼").isEmpty)
        #expect(try await said.count() == 1)
    }

    @Test func 说到的日子认得出() {
        let now = day(2026, 12, 17)      // 周四
        func d(_ s: String) -> String? { Recall.span(s, now: now).map { Recall.day($0.lowerBound) + "~" + Recall.day($0.upperBound) } }
        #expect(d("我昨天说的那个") == "2026-12-16~2026-12-16" && d("三天前我去哪了") == "2026-12-14~2026-12-14")
        #expect(d("上周三我们聊了什么") == "2026-12-09~2026-12-09" && d("上周我都干嘛了") == "2026-12-07~2026-12-13" && d("上周末去哪了") == "2026-12-12~2026-12-13")
        #expect(d("12月5号那天") == "2026-12-05~2026-12-05" && d("上个月花了多少") == "2026-11-01~2026-11-30" && d("10月我去过哪") == "2026-10-01~2026-10-31")
        #expect(d("去年12月5号") == "2025-12-05~2025-12-05" && d("上上周末") == "2026-12-05~2026-12-06" && d("上个月底") == "2026-11-24~2026-11-30" && d("明天12月18号去哪") == nil)
        #expect(d("去年冬天") == "2025-01-01~2025-12-31" && d("今天好累") == nil && d("你在干嘛") == nil && d("明年三月去玩") == nil)
        #expect(Recall.topic("上次那家店叫什么来着") == "店" && Recall.topic("昨天我们聊了什么？").count <= 4 && Recall.dangling("那她呢") && !Recall.dangling("帮我看看下个月去大理的机票"))
        #expect(Recall.past("上次那家店叫什么来着") && Recall.past("昨天我说几点走？") && !Recall.past("昨天没睡好") && !Recall.past("帮我写个请假条"))
        #expect(!Recall.past("之前的先不说，明天去哪家店？") && Recall.past("我们以前去过的那家店，叫什么？") && !Recall.past("我以前住在北京"))
        #expect(Recall.thin(Recall.topic("那她呢")) && Recall.thin(Recall.topic("她昨天去哪了")) && !Recall.thin(Recall.topic("昨天钥匙放哪了")))
    }

    @Test func 小事慢慢淡反复提的记得牢() async throws {
        let v = try Vault(at: URL.temporaryDirectory.appending(path: UUID().uuidString), protect: false)
        func add(_ t: String, _ k: Memo.Kind, days: Double) async throws -> Memo { try await v.add(.init(text: t, subject: .user, kind: k, proof: .selfSaid), ai: "main", project: nil, by: "ai", at: .now.addingTimeInterval(-days * 86_400)) }
        let nap = try await add("下午在公园长椅上睡着了", .event, days: 90), hike = try await add("周末去公园跑步", .event, days: 3), shrimp = try await add("对虾过敏", .boundary, days: 900), tea = try await add("喜欢去公园喝茶", .preference, days: 90)
        #expect(nap.faded && !hike.faded && !shrimp.faded && !tea.faded && shrimp.strength() == 1)
        for i in 0..<12 { _ = try await add("公园里的第 \(i) 件新鲜事", .event, days: Double(i)) }
        let now = try await v.blend("想去公园走走", scopes: [Vault.daily], limit: 40, semantic: false, fade: true).map(\.text)
        #expect(now.contains("周末去公园跑步") && !now.contains("下午在公园长椅上睡着了"))      // 三个月前的小事不自己冒出来
        #expect(try await v.blend("那回在长椅上睡着了", scopes: [Vault.daily], limit: 40, semantic: false).contains { $0.id == nap.id })      // 问以前的事：还在
        #expect(try await v.blend("那回在长椅上睡着了", scopes: [Vault.daily], limit: 40, semantic: false, fade: true).first?.id == nap.id)      // 正好说到它：也想得起来
        try await v.again(nap.id)
        try await v.again(nap.id)
        let warm = try #require(try await v.memo(nap.id))
        #expect(warm.times == 1 && !warm.faded && warm.strength() > 0.9)      // 又说起了：新鲜了；同一天说两回只算一次
        // 同一句原话重新整理一遍：不算又说起。换一句才算
        let one = Quote(source: "chat", chat: "c", message: "m1", start: 0, end: 4), two = Quote(source: "chat", chat: "c", message: "m2", start: 0, end: 4)
        let wide = Quote(source: "chat", chat: "c", message: "m1", start: 0, end: 9), late = Quote(source: "chat", chat: "c", message: "m1", start: 2, end: 9)
        for (q, d) in [(one, 0.0), (one, 1), (wide, 2), (late, 3), (two, 4)] { try await v.again(tea.id, quotes: [q], at: .now.addingTimeInterval(d * 86_400)) }
        #expect(try await v.memo(tea.id)?.times == 2)
        let around = try await v.within(Date.now.addingTimeInterval(-4 * 86_400)...Date.now.addingTimeInterval(-2 * 86_400))
        #expect(around.contains { $0.id == hike.id } && !around.contains { $0.id == tea.id })
    }

    @Test func 问以前的事连原话一起带() async throws {
        let s = shelf(), chat = UUID(), d = Date.now.addingTimeInterval(-40 * 86_400), me = UUID().uuidString
        try s.save(Page(id: chat, lines: [line(true, "昨天去的那家店真不错，叫莫干小馆", d), line(false, "记住啦", d)], owner: me), [Entry(id: chat, title: "吃饭", date: d, who: nil)])
        let h = Home(shelf: s)
        h.fresh()
        h.bubbles = [Bubble(mine: true, text: "上次那家店叫什么来着")]
        let got = await h.memoryBlock("上次那家店叫什么来着", latest: "上次那家店叫什么来着")
        #expect(got.contains("莫干小馆") && got.contains("以前聊天里的原话"))
        #expect(await h.memoryBlock("帮我写个请假条", latest: "帮我写个请假条").contains("莫干小馆") == false)
    }

    /// 翻原话的考题：60 句平常聊天，20 个问以前的问法（很多换了说法）。要的那句在前四条里算想起来。分数打在日志里（✔ 原话评测）
    @Test func 问以前的事翻得到原话() async throws {
        let s = shelf(), chat = UUID(), d = day(2026, 11, 1)
        let lines = SaidTests.talk.split(separator: "\n").map(String.init)
        try s.save(Page(id: chat, lines: lines.enumerated().map { line(true, $0.element, d.addingTimeInterval(Double($0.offset) * 3600)) }), [Entry(id: chat, title: "聊天", date: d, who: "kimi")])
        let h = Home(shelf: s)
        h.fresh()
        await Sense.prepare([.simplifiedChinese])
        await h.freshenEchoes()
        let said = try #require(h.echoes())
        func score(_ name: String, _ find: (String) async throws -> [SaidIndex.Hit]) async throws -> Double {
            var hit = 0, lost: [String] = []
            for q in SaidTests.asks {
                let got = try await find(q.0).prefix(4).map(\.text)
                if got.contains(where: { $0.contains(q.1) }) { hit += 1 } else { lost.append(q.0) }
            }
            print("✔ 原话评测 \(name)：\(hit)/\(SaidTests.asks.count)；没想起来：\(lost.joined(separator: "、"))")
            return Double(hit) / Double(SaidTests.asks.count)
        }
        let words = try await score("按字") { q in try await said.find(Recall.topic(q)) }
        if Sense.ready != nil { _ = try await score("按意思") { q in try await said.near(Recall.topic(q)) } }
        let both = try await score("合起来") { q in await h.dig(q, limit: 4, only: nil) }
        #expect(both >= words - 0.05 && both >= 0.6, "按字 \(words) 合起来 \(both)")
    }

    static let asks: [(String, String)] = [
        ("上次那家吃鸭子的店叫什么来着", "莫干小馆"), ("我之前说孩子对什么过敏来着", "芒果"), ("上回聚餐的地点在哪", "湖滨那家火锅"), ("我说过驾照什么时候到期吗", "驾驶证"),
        ("记得我车停哪层吗", "负二层"), ("之前修空调的师傅电话留了没", "空调师傅"), ("上次看的那部让我哭的电影叫什么", "小偷家族"), ("我以前提过的那个大学室友现在在哪", "阿宁"),
        ("我上次体检哪项不正常", "尿酸"), ("之前想买的那个相机是什么型号", "富士"), ("那次旅行我们住的民宿叫什么", "云上"), ("我跟你说过我奶奶的生日吧，几号", "腊月初八"),
        ("上次给猫换的粮是哪个牌子", "渴望"), ("我之前面试的那家公司叫什么", "青禾"), ("上回说要还给谁钱来着", "表姐"), ("我的健身卡什么时候办的来着", "健身房"),
        ("之前那个菜谱放多少糖", "两勺冰糖"), ("记得我说的那个噩梦吗", "电梯一直往下掉"), ("上次吵架是因为什么", "忘了纪念日"), ("我之前学的那首曲子叫什么", "卡农"),
    ]

    static let talk = """
    中午去了莫干小馆，他们家笋干老鸭煲真好喝
    带宝宝去了趟医院，医生说是芒果过敏，嘴边一圈红
    今天部门团建，定在湖滨那家火锅，人太多了排了一小时
    驾驶证明年三月就要换了，别让我忘了
    我把车停在负二层 C 区，等下别找不到
    空调师傅姓刘，号码是尾号 3307 那个，修得还挺快
    昨晚看了小偷家族，最后那一段我眼泪止不住
    阿宁是我大学上铺，她去年搬去成都开花店了
    体检报告出来了，尿酸偏高，医生让少喝汤
    看中了富士 X-T50，就是有点贵，再等等双十一
    我们在莫干山住的那家叫云上，老板娘还送了一篮杨梅
    奶奶是腊月初八生的，每年都要回去吃一顿
    猫最近软便，给它换成渴望的鸡肉味了
    下午去青禾面试，聊了一个多小时，感觉还行
    表姐上个月垫了八百块，发工资了要转给她
    在公司楼下的健身房办了张年卡，才去了两次
    红烧肉我放了两勺冰糖，下次少一点，太甜了
    做了个梦，电梯一直往下掉，醒来一身汗
    他忘了纪念日，我一个晚上没理他
    钢琴老师让我练卡农，左手老是跟不上
    今天好累啊，什么都不想干
    外面又下雨了，鞋全湿了
    帮我写一段请假的话，明天上午不去
    午饭吃的牛肉面，一般般
    地铁上有人一直外放视频，烦死了
    老板又改需求了，下班前才说
    晚上想吃点清淡的
    快递放门口被人拿错了，后来又送回来了
    新买的耳机有点夹耳朵
    周末想睡到自然醒
    楼下新开了一家面包店，队排得老长
    同事送了我一盆绿萝，放在显示器旁边
    刚开完会，嗓子都哑了
    今天走了一万三千步
    手机屏幕又摔了一道裂
    妈妈打电话来问我过年回不回去
    公司楼下的咖啡涨价了
    洗衣机转起来声音好大
    今天把衣柜收拾了，扔了两大袋
    晚上跟朋友打了两局游戏，全输了
    有点感冒，喝了包冲剂
    刚把报告交了，松了口气
    楼上装修，一早就开始钻
    买了两张话剧票，下个月的
    路上看见一只特别胖的橘猫
    今天被夸了，说我方案写得清楚
    牙有点疼，不知道是不是智齿
    晚饭自己煮了粥，配咸鸭蛋
    刚下单了一箱牛奶
    头发长了，想去剪短一点
    今天风好大，伞都吹翻了
    跟客户吃饭，喝了点酒，有点晕
    作业还差一点，今晚肯定写得完
    新同事是个很安静的人
    刚追完一部剧，结局太仓促了
    电脑又卡了，重启了三回
    阳台的月季开了一朵
    晚上十点才到家
    想学游泳，就是怕水
    今天发工资了，先存一半
    """
}
