import SwiftUI
import BackgroundTasks
import UserNotifications

/// 主动消息：开了的 AI 像自唤醒那样，自己定下次什么时候醒；醒来看看有没有想说的，有就发一条，没有就接着睡。
/// 没给自己定，系统每天也叫醒它一次（免得忘了来）。现在靠手机后台叫醒，苹果不保证准点；以后服务器上线了到点推送
nonisolated enum Reach {
    static let task = "app.newhome.reach"
    static let fallback: TimeInterval = 24 * 3600      // 没定下次：一天后
    static let soonest: TimeInterval = 2 * 3600        // 再快也隔两小时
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

    static func forget(_ ai: String) { var all = next; all[ai] = nil; next = all }

    /// 请系统在最早要醒的那个时间叫一下
    static func plan(_ on: [String]) {
        let times = on.compactMap { next[$0] }
        guard !on.isEmpty else { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: task); return }
        let r = BGAppRefreshTaskRequest(identifier: task)
        r.earliestBeginDate = Date(timeIntervalSince1970: times.min() ?? Date.now.timeIntervalSince1970)
        try? BGTaskScheduler.shared.submit(r)
    }

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: task, using: .main) { t in
            nonisolated(unsafe) let bg = t
            let work = Task { @MainActor in
                await Home.shared?.reach()
                Scout.finish(bg, ok: !Task.isCancelled)
            }
            bg.expirationHandler = {
                work.cancel()
                Task { @MainActor in Scout.finish(bg, ok: false) }
            }
        }
    }

    /// 它回的那一段：{"send": true, "text": "...", "why": "...", "next": "2026-12-10 20:00"}
    static func parse(_ s: String) -> (send: Bool, text: String, why: String, next: Date?) {
        guard let a = s.firstIndex(of: "{"), let z = s.lastIndex(of: "}"), a < z,
              let d = JSON.read(String(s[a...z])) else { return (false, "", "", nil) }
        let text = (d["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let next = (d["next"] as? String).flatMap { Phone.when($0)?.date }
        return (d["send"] as? Bool == true && !text.isEmpty, String(text.prefix(300)), String((d["why"] as? String ?? "").prefix(80)), next)
    }

    static let rules = "你开着「主动消息」，现在是你自己醒来的时候，对方没在找你。你可以不发：没有想说的、对方在忙、时候不合适，就不发。"
        + "要发就像平常发消息那样，一两句，接得上你们聊过的事，用你平时跟对方说话的样子；不列选项，不写报告。"
        + "只用下面给你的事实，不编造经历。不要用内疚、冷落、要离开来逼对方回复；对方没回不代表出了事，别乱猜；不要假装自己是真人。"
        + "再定下次什么时候醒来看看（2 小时到 3 天以内，看你们的情况和你自己想不想念）。"
        + "只回一段 JSON，不要别的字：{\"send\": true 或 false, \"text\": \"要发的话\", \"why\": \"为什么这时候找对方（一句，对方能看到）\", \"next\": \"yyyy-MM-dd HH:mm\"}"
}

extension Home {
    /// 开了主动消息、到点了的 AI：醒来想一想
    func reach() async {
        let on = minds.filter { Companion.of($0.id).reach != .off }
        defer { Reach.plan(minds.filter { Companion.of($0.id).reach != .off }.map(\.id)) }
        for m in on where Reach.due(m.id) {
            if Task.isCancelled { return }
            await wake(m)
        }
    }

    private func wake(_ m: Mind) async {
        // 跟它最近的那段单聊（没有聊过就不突然冒出来）
        guard let e = entries.filter({ $0.who == m.id && $0.group == nil }).max(by: { $0.date < $1.date }) else { Reach.set(m.id, nil); return }
        let shelf = shelf
        guard let page = await Task.detached(operation: { shelf.page(e.id) }).value else { Reach.set(m.id, nil); return }
        // 对方刚刚还在聊：先不打扰，过两小时再看
        if let last = page.lines.last(where: { $0.mine })?.at, Date.now.timeIntervalSince(last) < 45 * 60 { Reach.set(m.id, .now.addingTimeInterval(Reach.soonest)); return }
        let lines = page.lines.suffix(16).filter { !$0.text.isEmpty && $0.cue != true }.map { ($0.mine ? "对方：" : "你：") + String(Home.plain($0.text).prefix(200)) }
        var notes: [String] = []
        if let vault, let all = try? await vault.usable(nil, limit: 80) {
            notes = Recall.fit(all.filter { $0.status == .active && Companion.sees(m.id, owner: $0.ai, subject: $0.head.facts.subject) }.map(Recall.line), 1500)
        }
        let lastSaid = page.lines.last(where: { $0.mine })?.at.map { "对方上次说话：" + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""
        let now = "现在是 " + Date.now.formatted(.dateTime.locale(Locale(identifier: "zh_CN")).year().month().day().weekday(.wide).hour().minute())
        let ask = [now, lastSaid, notes.isEmpty ? "" : "你记得的：\n" + notes.joined(separator: "\n"), lines.isEmpty ? "" : "最近聊的：\n" + lines.joined(separator: "\n")].filter { !$0.isEmpty }.joined(separator: "\n\n")
        let system = "你在这里叫「\(m.name)」。" + Reach.rules
        let client = m.client
        let work = Task { @MainActor () throws -> Said? in
            var said: Said?
            for try await news in client.reply([Turn(mine: true, text: ask)], model: m.model, system: system, hands: false) { if case .end(let s) = news { said = s } }
            return said
        }
        let timer = Task { try? await Task.sleep(for: .seconds(25)); work.cancel() }      // 后台时间有限
        let got = try? await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        timer.cancel()
        guard let said = got ?? nil else { Reach.set(m.id, nil); return }
        spend(said.usage, on: nil, model: m.model, base: m.base)
        let r = Reach.parse(said.text)
        Reach.set(m.id, r.next)
        guard r.send, Companion.of(m.id).reach != .off, minds.contains(where: { $0.id == m.id }) else { return }
        deliver(r.text, why: r.why, from: m, chat: e.id)
    }

    /// 放进那段对话（开着就直接放，没开着等打开时放），再发一条通知
    private func deliver(_ text: String, why: String, from m: Mind, chat: UUID) {
        if chat == id {
            let b = Bubble(mine: false, text: text)
            (b.at, b.when, b.who) = (.now, Home.stamp(.now), m.id)
            if !why.isEmpty { b.thought = "主动来找你：" + why }
            place(b)
        } else {
            var all = Reach.waiting
            all[chat.uuidString, default: []].append(["text": text, "why": why, "who": m.id, "at": String(Date.now.timeIntervalSince1970)])
            Reach.waiting = all
        }
        let tint = paintHex(\.accent)
        Task { _ = await Notify.later(String(text.prefix(200)), at: .now.addingTimeInterval(1), urgent: false, from: m, chat: chat, tint: tint, id: "later.reach." + UUID().uuidString) }
    }

    /// 打开一段对话：它主动发来、还没放进来的，放进来
    func takeReach() {
        var all = Reach.waiting
        guard let list = all.removeValue(forKey: id.uuidString) else { return }
        Reach.waiting = all
        for x in list {
            let at = Double(x["at"] ?? "").map(Date.init(timeIntervalSince1970:)) ?? .now
            let b = Bubble(mine: false, text: x["text"] ?? "")
            (b.at, b.when, b.who) = (at, Home.stamp(at), x["who"] ?? "")
            if let w = x["why"], !w.isEmpty { b.thought = "主动来找你：" + w }
            bubbles.append(b)
        }
        save()
    }
}
