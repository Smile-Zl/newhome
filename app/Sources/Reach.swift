import SwiftUI
import BackgroundTasks
import UserNotifications

/// 主动消息：开了的 AI 像自唤醒那样，自己定下次什么时候醒；醒来看看有没有想说的，有就发一条，没有就接着睡。
/// 没给自己定，系统每天也叫醒它一次（免得忘了来）。现在靠手机后台叫醒，苹果不保证准点；以后服务器上线了到点推送
nonisolated enum Reach {
    static let fallback: TimeInterval = 24 * 3600      // 没定下次：一天后
    static let soonest: TimeInterval = 15 * 60         // 再快也隔一刻钟（多久来一次它自己看：对方喜欢常来就常来）
    static let latest: TimeInterval = 3 * 86_400       // 再慢也不超过三天

    /// 每个 AI 下次醒的时间
    static var next: [String: Double] {
        get { UserDefaults.standard.dictionary(forKey: "reach.next") as? [String: Double] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "reach.next") }
    }

    /// 发给还没打开的那段对话的：打开时放进去（聊天编号 → 几条）
    static var waiting: [String: [[String: String]]] {
        get { (UserDefaults.standard.data(forKey: "reach.waiting")).flatMap { try? JSONDecoder().decode([String: [[String: String]]].self, from: $0) } ?? [:] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "reach.waiting") }
    }

    static func due(_ ai: String, now: Date = .now) -> Bool {
        guard let t = next[ai] else { return true }      // 刚打开：先醒一次看看（会自己定下一次）
        return t <= now.timeIntervalSince1970
    }

    static func set(_ ai: String, _ at: Date?) {
        let now = Date.now
        let t = min(max(at ?? now.addingTimeInterval(fallback), now.addingTimeInterval(soonest)), now.addingTimeInterval(latest))
        var all = next
        all[ai] = t.timeIntervalSince1970
        next = all
    }

    static func forget(_ ai: String) { var all = next; all[ai] = nil; next = all; met(ai) }

    /// 连着几回没问成（超时、断网）
    private static var misses: [String: Int] {
        get { UserDefaults.standard.dictionary(forKey: "reach.misses") as? [String: Int] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "reach.misses") }
    }
    static func met(_ ai: String) { if misses[ai] != nil { misses[ai] = nil } }

    /// 没问成：过一小时、再过四小时各试一次，还不行就等一天
    static func missed(_ ai: String) {
        let n = misses[ai] ?? 0
        misses[ai] = n + 1
        set(ai, n < 2 ? .now.addingTimeInterval([3600, 4 * 3600][n]) : nil)
    }

    /// 开了的 AI 里最早要醒的时间（给后台叫醒用）
    static var earliest: Double? {
        let on = Set((UserDefaults.standard.data(forKey: "companions")).flatMap { try? JSONDecoder().decode([String: Companion].self, from: $0) }?.filter { $0.value.reach != .off }.map(\.key) ?? [])
        return next.filter { on.contains($0.key) }.map(\.value).min()
    }

    /// 它回的那一段：{"send": true, "text": "...", "why": "...", "next": "2026-12-10 20:00"}
    static func read(_ s: String) -> [String: Any]? {
        guard let a = s.firstIndex(of: "{"), let z = s.lastIndex(of: "}"), a < z else { return nil }
        return JSON.loose(String(s[a...z])) as? [String: Any]
    }
    static func parse(_ s: String) -> (send: Bool, text: String, why: String, next: Date?) {
        guard let d = read(s) else { return (false, "", "", nil) }
        let text = (d["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let next = (d["next"] as? String).flatMap { Phone.when($0)?.date }
        return (d["send"] as? Bool == true && !text.isEmpty, String(text.prefix(300)), String((d["why"] as? String ?? "").prefix(80)), next)
    }

    static let rules = "你开着「主动消息」，现在是你自己醒来的时候，对方没在找你。你可以不发：没有想说的、对方在忙、时候不合适，就不发。"
        + "主动来找一律按戏外：不接着戏里的情节演，不推进关系。"
        + "要发就像平常发消息那样，一两句，接得上你们聊过的事，用你平时跟对方说话的样子和语言（text 和 why 都是）；不列选项，不写报告。"
        + "先看你们是怎么相处的：对方主要找你做事、你们之间没有聊天陪伴的来往，就只看有没有安排：日程、快到的截止日、答应过的跟进，有才来，没有就不发，下次醒的时间往后放（一两天以上）；你们平时就常聊天、对方喜欢你来找，就按你们的习惯来。"
        + "只用下面给你的事实，不编造经历。不要用内疚、冷落、要离开来逼对方回复；对方没回不代表出了事，别乱猜；不要假装自己是真人。"
        + "再定下次什么时候醒来看看（15 分钟到 3 天以内）：对方喜欢你常来找、你们正聊得热，就早点；对方忙、不太回，就晚点；也看你自己想不想念。"
        + "只回一段 JSON，不要别的字：{\"send\": true 或 false, \"text\": \"要发的话\", \"why\": \"为什么这时候找对方（一句，对方能看到）\", \"next\": \"yyyy-MM-dd HH:mm\"}"
}

extension Home {
    /// 开了主动消息、到点了的 AI：醒来想一想
    func reach() async {
        defer { Scout.plan() }
        func due() -> [Mind] { minds.filter { Companion.of($0.id).reach != .off && Reach.due($0.id) } }
        guard !due().isEmpty else { return }
        let seen = await Notify.allowed(), on = due()      // 问的这一下可能刚关掉哪家：问完再看一遍
        guard seen else {      // 通知权限后来被关了：来了也看不见，先不醒、不花钱，过半天再看一眼
            for m in on { Reach.set(m.id, .now.addingTimeInterval(12 * 3600)) }
            return
        }
        for m in on where Reach.due(m.id) && !reaching.contains(m.id) {
            if Task.isCancelled { return }
            reaching.insert(m.id)      // 前台、后台同时进来只醒一回
            Reach.set(m.id, .now.addingTimeInterval(Reach.soonest))      // 先占上：醒的这会儿别处不会再来
            await wake(m)
            reaching.remove(m.id)
        }
    }

    private func wake(_ m: Mind) async {
        // 跟它最近的那段单聊（没有聊过就不突然冒出来）
        guard let e = entries.filter({ $0.who == m.id && $0.group == nil }).max(by: { $0.date < $1.date }) else { Reach.set(m.id, nil); return }
        let shelf = shelf, knew = (memoEdits, off.contains(.memory))
        guard let page = await Task.detached(operation: { shelf.tail(e.id) }).value else { Reach.set(m.id, nil); return }
        // 对方这几分钟正在跟它聊：不插一条进去，过一会儿再看
        if let last = page.lines.last(where: { $0.mine })?.at, Date.now.timeIntervalSince(last) < 5 * 60 { Reach.set(m.id, .now.addingTimeInterval(Reach.soonest)); return }
        let recent = page.lines.suffix(16).filter { !$0.text.isEmpty && $0.cue != true }
        // 记忆库打不开（半夜锁着屏被叫醒）、查不到盖了哪些字：先不发，免得把忘掉的话又带出去。过一会儿再来
        guard let masks = (try? await vault?.chatMasks(recent.map(\.id.uuidString))) ?? nil else { Reach.set(m.id, .now.addingTimeInterval(Reach.soonest)); return }
        var lines = recent.map { ($0.mine ? "对方：" : "你：") + String(Home.plain(Vault.cover($0.text, masks[$0.id.uuidString] ?? [])).prefix(200)) }
        for x in Reach.waiting[e.id.uuidString] ?? [] { if let t = x["text"] { lines.append("你（主动发的，对方还没看到）：" + String(t.prefix(200))) } }      // 发过的它要知道，不然下回醒来又说一遍
        var notes: [String] = [], me: [String] = []
        if !off.contains(.memory), let vault, let all = try? await vault.usable(nil, limit: 400) {
            let first = minds.first?.id == m.id
            func own(_ x: Memo) -> Bool { x.ai == m.id || (x.ai == Recall.ai && first) }
            // 它自己的样子和你们怎么相处：跟聊天里一样带着（不归记忆滑块管）
            me = Recall.fit(((try? await vault.usable(nil, limit: 400, subjects: [.ai, .us])) ?? []).filter { $0.room == nil && own($0) && $0.head.facts.mode != .roleplay }.map { Recall.line($0, mine: true) }, 1300)
            // 别的记得的事：滑块开着才带；戏里的、别家的「关于它自己 / 相处」不带
            if Home.budget > 0 {
                notes = Recall.fit(Array(all.prefix(80)).filter { $0.status == .active && $0.head.facts.mode != .roleplay && Companion.sees(m.id, $0) && (own($0) || ![.ai, .us].contains($0.head.facts.subject)) }.map { Recall.line($0) }, 1500)
            }
        }
        let lastSaid = page.lines.last(where: { $0.mine })?.at.map { "对方上次说话：" + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""
        let now = "现在是 " + Date.now.formatted(.ai.year().month().day().weekday(.wide).hour().minute()) + "（" + TimeZone.current.identifier + "）"
        let start = Date.now, brain = m.keyID + "|" + m.model
        let plans = readOK("calendar_read") ? await calendarRead(["days": 2]) : ""      // 有日历权限：看看这两天有什么安排
        let ask = [now, lastSaid, plans.isEmpty ? "" : "这两天的日程：\n" + plans, me.isEmpty ? "" : "你自己的样子和你们怎么相处：\n" + me.joined(separator: "\n"), notes.isEmpty ? "" : "你记得的：\n" + notes.joined(separator: "\n"), lines.isEmpty ? "" : "最近聊的：\n" + lines.joined(separator: "\n")].filter { !$0.isEmpty }.joined(separator: "\n\n")
        let system = "你在这里叫「\(m.name)」。" + Home.wish(m.id) + Reach.rules
        guard knew == (memoEdits, off.contains(.memory)) else { Reach.set(m.id, .now.addingTimeInterval(Reach.soonest)); return }      // 翻着的时候忘掉了什么：手上这份旧了，过一会儿再来
        let client = m.client
        let work = Task { @MainActor () throws -> Said? in
            try await hear(client.reply([Turn(mine: true, text: ask)], model: m.model, system: system, hands: false), model: m.model, base: m.base)
        }
        let room = UIApplication.shared.applicationState == .active ? 90 : 25      // 后台时间有限；开着的时候多等一会儿，想得久的模型也来得及
        let timer = Task { try? await Task.sleep(for: .seconds(room)); work.cancel() }
        let got = try? await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        timer.cancel()
        guard let said = got ?? nil, said.text.contains(where: { !$0.isWhitespace }), !said.cut || Reach.read(said.text) != nil else {      // 没回、写到一半断了
            if Task.isCancelled { Reach.set(m.id, .now.addingTimeInterval(Reach.soonest)) } else { Reach.missed(m.id) }      // 被打断的：过一会儿再来
            return
        }
        Reach.met(m.id)
        let r = Reach.parse(said.text)
        Reach.set(m.id, r.next)
        guard r.send, Companion.of(m.id).reach != .off,
              let now = minds.first(where: { $0.id == m.id }), now.keyID + "|" + now.model == brain,      // 没换大脑
              entries.contains(where: { $0.id == e.id }),      // 那段还在
              knew == (memoEdits, off.contains(.memory)),      // 想的这会儿忘掉了什么、关了记忆：这句可能带着，不发
              !spoke(in: e.id, since: start)      // 想的这会儿她没开口
        else { return }
        deliver(r.text, why: r.why, from: m, chat: e.id)
    }

    /// 这段正一问一答（等它开口、正在说、在通话、Siri 等着取答案）：这时候不插话进去，插了会把没答的那句挤掉
    private var midTalk: Bool { writing || holding || calling || Home.asking }
    /// 最后那句没答成，底下还摆着「重试」：开着的时候先不盖上去，下次打开这段再放
    var stuck: Bool { bubbles.last?.trouble != nil }

    /// 它自己来的一句放进那段对话：开着就直接放（正一问一答的，等说完）；没开着先存着，打开时放进去，列表上先露出来
    func bring(_ text: String, why: String = "", who: String, chat: UUID, at: Date = .now) {
        if chat == id, !midTalk, !stuck {
            let b = Bubble(mine: false, text: text)
            (b.at, b.when, b.who) = (at, Home.stamp(at), who)
            if !why.isEmpty { b.thought = String(localized: "主动发消息的原因：\(why)") }
            place(b)
        } else {
            var all = Reach.waiting
            all[chat.uuidString, default: []].append(["text": text, "why": why, "who": who, "at": String(at.timeIntervalSince1970)])
            Reach.waiting = all
            if chat != id { surface(chat, text, at: at) }
            glance(text, who: who, chat: chat, at: at)
        }
        miss(chat)
    }

    /// 没开着的那段来了一句：桌面小组件的「最近回复」也换成它（开着的那段存盘时自己会换）
    func glance(_ text: String, who: String, chat: UUID, at: Date = .now) {
        var g = Board.glance
        guard let m = minds.first(where: { $0.id == who }), !g.replies.contains(where: { $0.ai == who && $0.at > at }) else { return }
        g.replies.removeAll { $0.ai == who }
        g.replies.insert(Glance.Reply(ai: who, name: m.name, text: String(oneLine(text).prefix(300)), at: at, chat: chat.uuidString), at: 0)
        Board.publish(g)
    }

    /// 放进那段对话，再发一条通知
    private func deliver(_ text: String, why: String, from m: Mind, chat: UUID) {
        bring(text, why: why, who: m.id, chat: chat)
        if chat == id, looking, UIApplication.shared.applicationState == .active { return }      // 正看着这段：消息已经在眼前，不再弹通知
        let tint = paintHex(\.accent)
        // 普通通知：跟着系统的专注模式走（不用通信通知，不突破专注）
        Task { _ = await Notify.later(String(oneLine(text).prefix(200)), at: .now.addingTimeInterval(5), urgent: false, from: m, chat: chat, tint: tint, plain: true, id: "later.reach." + UUID().uuidString) }
    }

    /// 它主动发来、还没放进来的，放进来（打开一段对话时、说完一回时、每分钟看一眼时）
    func takeReach() {
        guard !midTalk, let list = Reach.waiting[id.uuidString], !list.isEmpty else { return }
        for x in list {
            let at = Double(x["at"] ?? "").map(Date.init(timeIntervalSince1970:)) ?? .now, text = x["text"] ?? ""
            if bubbles.contains(where: { !$0.mine && $0.text == text && abs(($0.at ?? .distantPast).timeIntervalSince(at)) < 1 }) { continue }      // 已经在了（恢复的备份里两边都有）
            let b = Bubble(mine: false, text: text)
            (b.at, b.when, b.who) = (at, Home.stamp(at), x["who"] ?? "")
            if let w = x["why"], !w.isEmpty { b.thought = String(localized: "主动发消息的原因：\(w)") }
            place(b)
        }
        save()
        let chat = id.uuidString
        afterSave {      // 聊天存好了再清：中间退出的话，下回还能放进来
            var all = Reach.waiting
            let left = (all[chat] ?? []).filter { !list.contains($0) }
            all[chat] = left.isEmpty ? nil : left
            Reach.waiting = all
        }
    }

    /// 她在这段里，这个时候以后说过话没有（开着的看眼前的，没开的从手机里读）
    private func spoke(in chat: UUID, since: Date) -> Bool {
        if chat == id { return bubbles.contains { $0.mine && ($0.at ?? .distantPast) > since } }
        return shelf.tail(chat)?.lines.contains { $0.mine && ($0.at ?? .distantPast) > since } ?? false
    }
}
