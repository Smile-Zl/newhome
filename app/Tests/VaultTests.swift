import Foundation
import Testing
@testable import Newhome

struct VaultTests {
    private func open() throws -> (Vault, URL) {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
        return (try Vault(at: dir, protect: false), dir)
    }

    @Test func 这台机器能全文检索() throws {
        let (v, _) = try open()
        #expect(v.canSearch || Vault.diagnose() == "看看卡在哪")
    }

    @Test func 改要对版本忘了就找不到() async throws {
        let (v, _) = try open()
        let a = try await v.add(.init(text: "首页用米色", proof: .selfSaid), ai: "main", project: "陶瓷店网站", by: "ai")
        let b = try await v.add(.init(text: "周末想去爬莫干山"), ai: "main", project: nil, by: "ai")
        _ = try await v.add(.init(text: "莫干山的民宿订好了"), ai: "main", project: "旅行", by: "ai")
        #expect(a.rev == 1 && a.project == "陶瓷店网站" && b.project == nil)

        let c = try await v.change(a.id, expect: 1, .correct, .init(text: "首页用浅灰"), by: "user")
        #expect(c.rev == 2 && c.text == "首页用浅灰" && c.head.facts.proof == .edited)
        await #expect(throws: VaultError.conflict(2)) { try await v.change(a.id, expect: 1, .correct, .init(text: "首页用深灰"), by: "ai") }
        #expect(try await v.history(a.id).map(\.facts.text) == ["首页用米色", "首页用浅灰"])

        // 范围只看给的那几个
        let site = try await v.scope("陶瓷店网站"), trip = try await v.scope("旅行")
        #expect(try await v.search("莫干山", scopes: [Vault.daily]).map(\.id) == [b.id])
        #expect(try await v.search("莫干山", scopes: [Vault.daily, trip]).count == 2)
        #expect(try await v.search("米色", scopes: [site]).isEmpty)
        #expect(try await v.search("浅灰", scopes: [site]).map(\.id) == [a.id])

        let r = try await v.change(a.id, expect: 2, .revoke, by: "user")
        #expect(r.status == .revoked && !r.head.facts.proactive)
        #expect(try await v.search("浅灰", scopes: [site]).isEmpty)

        try await v.forget(b.id, expect: 1, purge: true, by: "user")
        #expect(try await v.search("莫干山", scopes: [Vault.daily]).isEmpty)
        #expect(try await v.history(b.id).allSatisfy { $0.facts.text.isEmpty })
        #expect(try await v.all(nil).isEmpty)
        await #expect(throws: VaultError.conflict(2)) { try await v.forget(b.id, expect: 1, purge: false, by: "user") }
        #expect(try await v.projects() == ["陶瓷店网站", "旅行"])      // 刚撤回过的那个最近动过
    }

    @Test func 各种语言都搜得到() async throws {
        let (v, _) = try open()
        func keep(_ s: String) async throws -> String { try await v.add(.init(text: s), ai: "main", project: nil, by: "ai").id }
        func hits(_ q: String) async throws -> Set<String> { Set(try await v.search(q, scopes: [Vault.daily], limit: 20).map(\.id)) }
        let zh = try await keep("周末想去爬莫干山")
        let tw = try await keep("下週要去臺北開會")
        let ja = try await keep("明日は東京駅でラーメンを食べる")
        let ko = try await keep("내일 학교에서 친구를 만나요")
        let th = try await keep("ฉันชอบกินข้าวผัด")
        let en = try await keep("She prefers the GitHub dark theme")
        let es = try await keep("Mañana vamos al café del año pasado")
        let mix = try await keep("下周 deadline 前把 newhome 的记忆库写完")
        #expect(try await hits("莫干山") == [zh])
        #expect(try await hits("干山") == [zh])
        #expect(try await hits("臺北") == [tw])
        #expect(try await hits("東京") == [ja])
        #expect(try await hits("食べる") == [ja])
        #expect(try await hits("학교") == [ko])
        #expect(try await hits("ข้าวผัด") == [th])
        #expect(try await hits("ＧｉｔＨｕｂ") == [en])
        #expect(try await hits("github") == [en])
        let esText = "Mañana vamos al café del año pasado"
        let cafe = try await hits("cafe")
        #expect(cafe == [es] || "\(cafe.count) \(Cut.alike("cafe", esText)) \(Cut.terms(esText))" == "看看")
        #expect(try await hits("café") == [es])
        #expect(try await hits("ano").isEmpty)
        #expect(try await hits("año") == [es])
        #expect(try await hits("deadline") == [mix])
        #expect(try await hits("记忆库") == [mix])
        #expect(try await hits("\"; DROP TABLE items; --").isEmpty)
        #expect(try await v.count() == 8)
    }

    @Test func 以前的记忆搬过来() async throws {
        let (v, _) = try open()
        var m = Memory()
        m.keep("怕吃香菜", project: nil)
        m.keep("首页用米色", project: "陶瓷店网站")
        #expect(try await v.adopt(m, ai: "main") == 2)
        #expect(try await v.adopt(m, ai: "main") == 2)
        #expect(try await v.count() == 2)
        #expect(try await v.memo(legacy: 2)?.project == "陶瓷店网站")
        #expect(try await v.all(nil).map(\.text) == ["怕吃香菜"])
    }

    // MARK: 搬家小样（全是编的）

    private func line(_ d: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: d, options: [.sortedKeys]), as: UTF8.self)
    }

    private func pack(_ memos: [String], _ messages: [String], sha: String? = nil) throws -> URL {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let m = Data(memos.joined(separator: "\n").utf8), l = Data((messages.joined(separator: "\n") + "\n").utf8)
        try m.write(to: dir.appending(path: "memories.jsonl"))
        try l.write(to: dir.appending(path: "messages.jsonl"))
        let manifest = Manifest(schema: 1, source: "solace-test", cutoff: "2026-12-06T00:00:00Z",
                                memories: .init(name: "memories.jsonl", count: memos.count, sha256: sha ?? Move.sha(m)),
                                messages: .init(name: "messages.jsonl", count: messages.count, sha256: Move.sha(l)))
        try JSONEncoder().encode(manifest).write(to: dir.appending(path: "manifest.json"))
        return dir
    }

    private var sample: ([String], [String]) {
        let messages = [
            line(["id": "m1", "from": "user", "text": "我不吃香菜，一点都不行", "time": 1_780_000_000_000]),
            line(["id": "m2", "from": "sweetie", "text": "记住了，你不吃香菜", "time": "2026-06-01T10:00:00Z"]),
            line(["from": "user", "text": "这句没有编号"]),
            line(["id": "m4", "from": "system", "text": "系统提示"]),
        ]
        let memos = [
            line(["id": "a", "text": "住在杭州", "superseded": true, "supersededBy": "b", "status": "superseded", "scope": "main"]),
            line(["id": "b", "text": "住在上海", "replaces": "a", "superseded": true, "supersededBy": "c", "supersededReason": "搬家了", "scope": "main"]),
            line(["id": "c", "text": "住在墨尔本", "replaces": "b", "scope": "main", "subject": "user", "kind": "stable_fact", "schemaVersion": 3]),
            line(["id": "d", "text": "喜欢绿色", "superseded": true, "scope": "main"]),
            line(["id": "e", "text": "喜欢蓝色", "replaces": "d", "scope": "main"]),
            line(["id": "f", "text": "喜欢紫色", "replaces": "d", "scope": "main"]),
            line(["id": "g", "text": "口味偏甜", "path": "宝宝/口味", "scope": "main"]),
            line(["id": "h", "text": "口味偏辣", "path": "宝宝/口味", "scope": "main"]),
            line(["id": "i", "text": "不吃香菜", "src": "user", "srcQuote": "我不吃香菜", "sourceMessageIds": ["m1"], "subject": "user", "kind": "preference"]),
            line(["id": "j", "text": "不吃香菜（AI 说的）", "srcQuote": "你不吃香菜", "sourceMessageIds": ["m2"]]),
            line(["id": "k", "text": "那晚在雨里跳舞。这是戏里的话", "draft": true]),
            line(["id": "l", "text": "去了一次海边（这件事只发生过这一次）", "provenanceStatus": "unavailable"]),
            line(["id": "n", "text": "首页先做米色", "scope": "workspace:陶瓷店网站", "replaces": "不存在的"]),
            line(["id": "c", "text": "编号重复的一条"]),
            "{这一行坏了",
        ]
        return (memos, messages)
    }

    @Test func 搬家逐条对账() async throws {
        let (v, _) = try open()
        let (memos, messages) = sample
        let p = try Move.read(try pack(memos, messages))
        #expect(p.memos.count == 14 && p.unreadable.count == 1 && p.lines.count == 4 && p.lines[2].id == "line:3")
        let r = try await v.move(p, ai: "main", batch: 2)
        #expect(r.closed && r.total == 15)
        #expect(r.outcomes == ["imported": 8, "conflict": 5, "duplicate": 1, "unreadable": 1])
        #expect(r.newMessages == 4 && r.flags["superseded"] == 3 && r.flags["draft"] == 1)
        #expect(!r.issues.contains { $0.why.contains("香菜") })

        // 杭州→上海→墨尔本串成一件事，现在是墨尔本
        let home = try await v.all(nil).filter { $0.text.hasPrefix("住在") }
        #expect(home.count == 1 && home[0].text == "住在墨尔本" && home[0].rev == 3 && home[0].head.facts.subject == .user)
        #expect(try await v.history(home[0].id).map(\.facts.text) == ["住在杭州", "住在上海", "住在墨尔本"])
        #expect(try await v.history(home[0].id).last?.reason == "搬家了")

        let all = try await v.all(nil)
        func one(_ t: String) -> Memo? { all.first { $0.text == t } }
        // 分叉、本子同位置两条都在用：每条单放，不自己拿出来用
        for t in ["喜欢绿色", "喜欢蓝色", "喜欢紫色", "口味偏甜", "口味偏辣"] where t != "喜欢绿色" {
            #expect(one(t)?.head.facts.review == .disputed && one(t)?.head.facts.proactive == false)
        }
        // 原话对得上她说的才算
        let i = try #require(one("不吃香菜"))
        #expect(i.head.facts.proof == .selfSaid && i.head.facts.kind == .preference)
        let q = try await v.quotes(i.id, rev: 1)
        #expect(q.count == 1 && q[0].message == "m1")
        let said = try #require(try await v.archived(source: "solace-test", message: "m1"))
        #expect(said.speaker == "user" && String(decoding: Array(said.text.utf8)[q[0].start..<q[0].end], as: UTF8.self) == "我不吃香菜")
        #expect(one("不吃香菜（AI 说的）")?.head.facts.proof == .imported)
        #expect(one("那晚在雨里跳舞。这是戏里的话").map { $0.head.facts.mode == .roleplay && $0.head.facts.review == .pending && !$0.head.facts.proactive } == true)
        #expect(one("去了一次海边（这件事只发生过这一次）").map { $0.head.facts.lasting == .once && !$0.head.facts.proactive } == true)
        #expect(try await v.all("陶瓷店网站").map(\.text) == ["首页先做米色"])

        // 再搬一次：什么都不变
        let before = try await v.count()
        let again = try await v.move(try Move.read(try pack(memos, messages)), ai: "main")
        let after = try await v.count()
        #expect(again.closed && again.outcomes["already"] == 13 && again.newMessages == 0 && after == before)

        // 忘掉一条，再搬也不回来，原话也盖住
        try await v.forget(i.id, expect: 1, purge: false, by: "user")
        let third = try await v.move(try Move.read(try pack(memos, messages)), ai: "main")
        let left = try await v.count()
        #expect(third.outcomes["hushed"] == 1 && left == before - 1)
        #expect(try await v.archived(source: "solace-test", message: "m1")?.text == "…，一点都不行")

        // 旧库改了以前的一版（杭州那条）：记下来，现在的墨尔本不动
        var edited = memos
        edited[0] = line(["id": "a", "text": "住在杭州西湖边", "superseded": true, "supersededBy": "b", "status": "superseded", "scope": "main"])
        let fourth = try await v.move(try Move.read(try pack(edited, messages)), ai: "main")
        #expect(fourth.closed && fourth.outcomes["history_changed"] == 1)
        #expect(try await v.all(nil).contains { $0.text == "住在墨尔本" && $0.rev == 3 })

        // 旧库给墨尔本接了新的，可这边已经亲手改过：先放着，不顶掉
        let home2 = try #require(try await v.all(nil).first { $0.text == "住在墨尔本" })
        try await v.change(home2.id, expect: 3, .correct, .init(text: "住在墨尔本东南区"), by: "user")
        var grown = edited
        grown[2] = line(["id": "c", "text": "住在墨尔本", "replaces": "b", "superseded": true, "supersededBy": "z", "scope": "main", "subject": "user", "kind": "stable_fact", "schemaVersion": 3])
        grown.insert(line(["id": "z", "text": "住在悉尼", "replaces": "c", "scope": "main"]), at: 3)
        let fifth = try await v.move(try Move.read(try pack(grown, messages)), ai: "main")
        #expect(fifth.closed && fifth.outcomes["changed_both"] == 1 && fifth.outcomes["history_changed"] == 1)
        let now = try await v.all(nil).map(\.text)
        #expect(now.contains("住在墨尔本东南区") && !now.contains("住在悉尼"))
    }

    @Test func 过期的和还没到的不自己拿出来() async throws {
        let (v, _) = try open()
        func keep(_ s: String, from: String? = nil, to: String? = nil) async throws -> String {
            var f = Memo.Facts(text: s, proof: .selfSaid)
            (f.validFrom, f.validTo) = (from, to)
            return try await v.add(f, ai: "main", project: nil, by: "ai").id
        }
        let month = String(Date.now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day()).prefix(7))
        let always = try await keep("喜欢喝燕麦拿铁")
        let old = try await keep("这周在杭州出差喝燕麦拿铁", to: "2000-01-01")
        let later = try await keep("明年起改喝燕麦拿铁", from: "2999-01")
        let thisMonth = try await keep("这个月戒燕麦拿铁", to: month)
        let fuzzy = try await keep("下周以前不喝燕麦拿铁", to: "下周三")
        let words = try await keep("2000年以前爱喝燕麦拿铁", to: "2000年以前")
        _ = try await keep("坏日子燕麦拿铁一", to: "2999-12-99")
        _ = try await keep("坏日子燕麦拿铁二", to: "2999-99")
        _ = try await keep("坏日子燕麦拿铁三", to: "2999-12-31 等通知")
        _ = try await keep("坏日子燕麦拿铁四", to: "2999-12-31T99:99")
        _ = try await keep("坏日子燕麦拿铁五", to: "2999-12-31T09:30:99")
        _ = try await keep("坏日子燕麦拿铁六", to: "2999-12-31T09:30junk")
        let timed = try await keep("带时间的燕麦拿铁", to: "2999-12-31T09:30:00+08:00")
        let got = Set(try await v.usable(Vault.daily).map(\.id))
        #expect(got == [always, thisMonth, timed])      // 认不出日期的（下周三、2000年以前）不自己拿出来，免得每周三都算
        let found = Set(try await v.search("燕麦拿铁", scopes: [Vault.daily], limit: 20, usable: true).map(\.id))
        #expect(found == [always, thisMonth, timed])
        // 要翻的时候都还在（以前的事也能问）
        #expect(Set(try await v.search("燕麦拿铁", scopes: [Vault.daily], limit: 20).map(\.id)).isSuperset(of: [old, later, fuzzy, words]))
    }

    @Test func 以前的说法问得到() async throws {
        let (v, _) = try open()
        let a = try await v.add(.init(text: "住在杭州", proof: .selfSaid), ai: "main", project: nil, by: "ai")
        _ = try await v.change(a.id, expect: 1, .update, .init(text: "住在上海"), by: "ai")
        let b = try await v.add(.init(text: "首页用米色", proof: .selfSaid), ai: "main", project: nil, by: "ai")
        _ = try await v.change(b.id, expect: 1, .correct, .init(text: "首页用浅灰"), by: "ai")      // 记错的不算以前
        #expect(try await v.search("杭州", scopes: [Vault.daily]).isEmpty)
        #expect(try await v.searchFormer("杭州", scopes: [Vault.daily]).map(\.id) == [a.id])
        #expect(try await v.searchFormer("米色", scopes: [Vault.daily]).isEmpty)
        #expect(try await v.formerly([a.id, b.id])[a.id]?.map(\.text) == ["住在杭州"])
        #expect(try await v.formerly([a.id, b.id])[b.id] == nil)
        let c = try await v.add(.init(text: "在学吉他", proof: .selfSaid), ai: "main", project: nil, by: "ai")
        _ = try await v.change(c.id, expect: 1, .update, .init(text: "在学钢琴"), by: "ai")
        _ = try await v.change(c.id, expect: 2, .revoke, by: "user")
        _ = try await v.change(c.id, expect: 3, .correct, .init(text: "在学尤克里里"), by: "user")      // 撤回以后又改：撤回以前的不回来
        #expect(try await v.searchFormer("吉他", scopes: [Vault.daily]).isEmpty)
        #expect(try await v.formerly([c.id])[c.id] == nil)
        _ = try await v.change(c.id, expect: 4, .update, .init(text: "在学小提琴"), by: "ai")      // 撤回以后重新确认的那版，之后变了：算以前
        #expect(try await v.formerly([c.id])[c.id]?.map(\.text) == ["在学尤克里里"])
        try await v.forget(a.id, expect: 2, purge: false, by: "user")      // 忘掉了，以前的也不找
        #expect(try await v.searchFormer("杭州", scopes: [Vault.daily]).isEmpty)
        #expect(try await v.formerly([a.id])[a.id] == nil)
    }

    /// 改述的问法：按字找不到的，按意思能不能找到。数字打在日志里（✔ 那行），够好才默认打开
    @Test func 意思相近也找得到() async throws {
        let (v, _) = try open()
        let pairs: [(String, String)] = [
            ("对猫毛过敏", "家里能不能养只小猫"), ("每周三休息", "她哪天不上班"), ("不吃香菜", "做饭要避开什么调料"),
            ("住在墨尔本", "她在哪个城市生活"), ("生日是1月27日", "什么时候给她过生日"), ("喜欢喝燕麦拿铁", "去咖啡店给她点什么"),
            ("大学读的是市场营销", "她学的什么专业"), ("怕打雷", "下暴雨的晚上要注意什么"), ("最近在减肥", "晚饭要不要少吃点"),
            ("养了一只叫豆豆的狗", "她的宠物叫什么"), ("一般半夜一点才睡", "她作息怎么样"), ("讨厌别人迟到", "约会可以晚点到吗"),
            ("用的手机是 iPhone 17 Pro", "她手机什么型号"), ("周末喜欢去爬山", "放假一般去哪玩"), ("不喜欢太长的回复", "回答要写多长"),
            ("对花生过敏", "能吃坚果吗"), ("在准备雅思考试", "她最近在复习什么"), ("喜欢听周杰伦", "给她推荐点歌"),
            ("坐车会晕车", "坐长途大巴要准备什么"), ("每天早上跑五公里", "她平时运动吗"),
        ]
        let noise = ["首页用浅灰", "陶瓷店网站要做英文版", "下周交小组作业", "妈妈下个月来看她", "想换一个新的手机壳", "冬天手容易冰凉",
                     "不喜欢被叫全名", "家里的猫粮快吃完了要提醒", "上次的拿铁太甜了", "想学做蛋糕"]
        var ids: [String] = []
        for (m, _) in pairs { ids.append(try await v.add(.init(text: m, proof: .selfSaid), ai: "main", project: nil, by: "ai").id) }
        for n in noise { _ = try await v.add(.init(text: n, proof: .selfSaid), ai: "main", project: nil, by: "ai") }
        var words = 0, both = 0, alone = 0
        for (i, (_, q)) in pairs.enumerated() {
            if try await v.blend(q, scopes: [Vault.daily], limit: 5, semantic: false).contains(where: { $0.id == ids[i] }) { words += 1 }
            if try await v.blend(q, scopes: [Vault.daily], limit: 5, semantic: true).contains(where: { $0.id == ids[i] }) { both += 1 }
            if try await v.near(q, scopes: [Vault.daily], limit: 5, floor: -1).contains(where: { $0.id == ids[i] }) { alone += 1 }
        }
        print("✔ 意思相近评测 模型=\(Sense.ready ?? "没有") 前五命中：按字 \(words)/\(pairs.count)，只按意思 \(alone)/\(pairs.count)，合起来 \(both)/\(pairs.count)")
        #expect(both >= words)      // 合起来不能比只按字差
        guard Sense.ready != nil else { return }      // 这台机器没有中文句向量：下面的不用看
        #expect(alone > 0)
        // 忘掉、改过的：一改就删向量，不等下次查
        let cat = ids[0], home = ids[3]
        #expect(try await v.vectors(cat) == 1)
        #expect(try await v.vectors(home) == 1)
        try await v.forget(cat, expect: 1, purge: true, by: "user")
        _ = try await v.change(home, expect: 1, .correct, .init(text: "住在悉尼"), by: "user")
        #expect(try await v.vectors(cat) == 0)
        #expect(try await v.vectors(home) == 0)
        #expect(try await v.near("家里能不能养只小猫", scopes: [Vault.daily], limit: 20, floor: -1).contains { $0.id == cat } == false)
    }

    @Test func 过没过期() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 10))!
        func past(_ s: String?) -> Bool { Notes.expired(Memo.Facts(text: "x", validTo: s), now: now) }
        #expect(past("2026-12-08") && past("2026-11") && past("2025") && past("2026-12-08T09:00"))
        #expect(!past("2026-12-09") && !past("2026-12") && !past("2026") && !past(nil) && !past("下周三") && !past("2026-12-08 等通知"))
        #expect(Notes.yesterday(now) == "2026-12-08")
    }

    @Test func 说的日子换成具体日期() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let wed = cal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 15))!      // 2026-12-09 周三
        func d(_ s: String, ahead: Bool = true) -> String? { Recall.date(s, from: wed, ahead: ahead) }
        #expect(d("下周三") == "2026-12-16")
        #expect(d("下周三前") == "2026-12-16")
        #expect(d("这周五") == "2026-12-11")
        #expect(d("周一") == "2026-12-14")      // 期限：往后找
        #expect(d("周一", ahead: false) == "2026-12-07")      // 发生过的：往前找
        #expect(d("下下周日") == "2026-12-27")
        #expect(d("明天") == "2026-12-10")
        #expect(d("3天后") == "2026-12-12")
        #expect(d("两周前") == "2026-11-25")
        #expect(d("12月20号") == "2026-12-20")
        #expect(d("3月5日") == "2027-03-05")
        #expect(d("3月5日", ahead: false) == "2026-03-05")
        #expect(d("二十号") == "2026-12-20")
        #expect(d("5号") == "2027-01-05")
        #expect(d("月底") == "2026-12-31")
        #expect(d("下个月") == "2027-01")
        #expect(d("2027年1月") == "2027-01")
        #expect(d("2026-12-16T10:00:00+08:00") == "2026-12-16")
        #expect(d("2026/2/30") == nil)
        #expect(d("等她考完试") == nil)
        #expect(d("2000年以前") == "2000")
        #expect(d("3天之前", ahead: false) == "2026-12-06")
        #expect(d("2026-12 等通知") == nil)
        #expect(d("周末", ahead: false) == "2026-12-06")
        #expect(d("周末") == "2026-12-13")
        let sat = cal.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 9))!
        #expect(Recall.date("周末", from: sat, ahead: false) == "2026-12-12")
        #expect(Recall.date("这周末", from: sat, ahead: false) == "2026-12-12")
        #expect(Recall.date("这周末", from: sat) == "2026-12-13")
        let may1 = cal.date(from: DateComponents(year: 2026, month: 5, day: 1, hour: 9))!
        #expect(Recall.date("31号", from: may1, ahead: false) == "2026-03-31")
        #expect(Recall.date("31号", from: may1) == "2026-05-31")
        let mar1 = cal.date(from: DateComponents(year: 2024, month: 3, day: 1, hour: 9))!
        #expect(Recall.date("2月29号", from: mar1) == "2028-02-29")
        #expect(Recall.date("2月29号", from: mar1, ahead: false) == "2024-02-29")
    }

    @Test func 忘掉的不能再拿来作证() async throws {
        let (v, _) = try open()
        let q = Quote(source: "chat", chat: "c", message: "m", start: 0, end: 6)
        let a = try await v.add(.init(text: "怕猫"), ai: "main", project: nil, quotes: [q], by: "ai")
        try await v.forget(a.id, expect: 1, purge: false, by: "user")
        await #expect(throws: VaultError.self) { try await v.add(.init(text: "怕猫咪"), ai: "main", project: nil, quotes: [q], by: "ai") }
        #expect(try await v.chatMasks(["m"])["m"] == [0..<6])
    }

    @Test func 正文里的零字符也存得住() async throws {
        let (v, _) = try open()
        let a = try await v.add(.init(text: "前\u{0}后"), ai: "main", project: nil, by: "ai")
        #expect(try await v.memo(a.id)?.text == "前\u{0}后")
    }

    @Test func 包不对就不搬() throws {
        let (memos, messages) = sample
        #expect(throws: Move.Trouble.sha("memories.jsonl")) { try Move.read(try pack(memos, messages, sha: String(repeating: "0", count: 64))) }
        let dir = try pack(memos, messages)
        try Data(memos.dropLast().joined(separator: "\n").utf8).write(to: dir.appending(path: "memories.jsonl"))
        #expect(throws: (any Error).self) { try Move.read(dir) }
    }

    @Test func 切词一致() {
        #expect(Cut.norm("ＧｉｔＨｕｂ") == "github")
        #expect(Cut.folded("café") == "cafe" && Cut.folded("año") == "año")
        #expect(Cut.grams(Array("食べる")) == ["食べ", "べる"])
        #expect(Cut.match("   ", scopes: ["s1"]) == nil)
        #expect(Cut.match("莫干山", scopes: []) == nil)
        #expect(Cut.match("a\"b c", scopes: ["s1"])?.contains("\"a\"\"b") != false)
    }

    @Test func 原话要对得上() {
        let chat = UUID(), a = UUID(), b = UUID()
        let lines = [(id: a, mine: true, text: "我叫小树 最怕吃香菜啦"), (id: b, mine: false, text: "小树你好，香菜记住了，你最怕吃香菜")]
        let s = Recall.locate("「最怕吃香菜」", chat: chat, in: lines)
        #expect(s?.mine == true && s?.quote.message == a.uuidString && s?.quote.start == "我叫小树 ".utf8.count)
        #expect(Recall.locate("小树你好", chat: chat, in: lines)?.mine == false)
        #expect(Recall.locate("香菜", chat: chat, in: [(id: a, mine: true, text: "香菜香菜")]) == nil)      // 两处，指不准
        #expect(Recall.locate("没说过的话", chat: chat, in: lines) == nil)
        let m = Memo(id: "x", n: 7, ai: "main", scope: Vault.daily, project: nil, path: nil, legacy: nil,
                     head: .init(rev: 2, action: .correct, status: .active, facts: .init(text: "怕香菜", subject: .user, mode: .roleplay, lasting: .once, proof: .imported), by: "ai", reason: nil, at: .now))
        let l = Recall.line(m)
        #expect(l.hasPrefix("- #7·2 [about=user;") && l.contains("mode=roleplay") && l.contains("once") && l.contains("unverified") && l.hasSuffix("怕香菜"))
    }
}
