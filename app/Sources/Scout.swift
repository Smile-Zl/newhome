import SwiftUI
import BackgroundTasks
import UserNotifications

/// 「帮我盯着」的事：到点前系统有机会时先在后台查好，查到了通知里直接带结果。
/// 系统给不给后台时间由 iOS 定；没给、没查到，就照原来：到点提醒，点开再查
nonisolated struct Watch: Codable, Equatable, Sendable {
    var ticket: String
    var about: String
    var chat: String
    var ai: String
    var at: Double
    var found: String? = nil      // 查好的结果
    var tries = 0                 // 查过几回（最多两回，免得一直花钱）
}

nonisolated enum Scout {
    static let task = "app.newhome.scout"
    static let ahead: TimeInterval = 15 * 60      // 提前多久开始查
    static let maxTries = 2

    static var list: [Watch] {
        get { (UserDefaults.standard.data(forKey: "scout.list")).flatMap { try? JSONDecoder().decode([Watch].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "scout.list") }
    }

    static func add(_ w: Watch) { list = list.filter { $0.ticket != w.ticket } + [w]; plan() }
    static func remove(_ tickets: [String]) { guard !tickets.isEmpty else { return }; list = list.filter { !tickets.contains($0.ticket) }; plan() }
    static func remove(chat: UUID) { list = list.filter { $0.chat != chat.uuidString }; plan() }
    static func move(_ ticket: String, to at: Date) {
        list = list.map { var w = $0; if w.ticket == ticket { w.at = at.timeIntervalSince1970; w.found = nil; w.tries = 0 }; return w }
        plan()
    }
    static func watch(_ ticket: String) -> Watch? { list.first { $0.ticket == ticket } }
    static func found(_ ticket: String) -> String? { watch(ticket)?.found }

    /// 过了一天的不再留（查好了还没放进对话的，多留几天）
    static func tidy() { list = list.filter { $0.at > Date.now.timeIntervalSince1970 - ($0.found == nil ? 1 : 7) * 86_400 } }

    /// 还没查到、快到点、还能再试的
    static func due(now: Date = .now) -> [Watch] {
        list.filter { $0.found == nil && $0.tries < maxTries && $0.at - now.timeIntervalSince1970 < ahead && $0.at > now.timeIntervalSince1970 }
    }

    /// 下一次请系统叫醒：最早那件的前 15 分钟（提交失败就留着原来那次）
    /// 跟进下一次要早查的时间
    static var nextCheck: Double? { list.filter { $0.found == nil && $0.tries < maxTries && $0.at > Date.now.timeIntervalSince1970 }.map { $0.at - ahead }.min() }

    /// 请系统叫醒一次：跟进和主动消息共用这一个（iOS 一次只排一个），取两边最早的
    static func plan() {
        let jobs = Jobs.open.isEmpty ? nil : Date.now.timeIntervalSince1970 + ahead      // 电脑上还有没做完的：一刻钟后看一眼
        guard let next = [nextCheck, Reach.earliest, jobs].compactMap({ $0 }).min() else { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: task); return }
        let r = BGAppRefreshTaskRequest(identifier: task)
        r.earliestBeginDate = max(Date.now, Date(timeIntervalSince1970: next))
        try? BGTaskScheduler.shared.submit(r)      // 同一个标识再提交会替换原来那次
    }

    /// 启动时登记（必须在启动完成前）。回调放在主线程，跟 App 里别的东西在一处
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: task, using: .main) { t in
            nonisolated(unsafe) let bg = t
            let work = Task { @MainActor in
                await Home.shared?.scout()
                await Home.shared?.checkJobs()      // 交给电脑的事做完没有
                await Home.shared?.reach()      // 主动消息也在这一次里醒
                Scout.finish(bg, ok: !Task.isCancelled)
            }
            bg.expirationHandler = {
                work.cancel()
                Task { @MainActor in Scout.finish(bg, ok: false); Scout.plan() }
            }
        }
    }

    /// 后台任务只报一次完成
    @MainActor private static var finished = Set<ObjectIdentifier>()
    @MainActor static func finish(_ t: BGTask, ok: Bool) {
        guard finished.insert(ObjectIdentifier(t)).inserted else { return }
        t.setTaskCompleted(success: ok)
    }

    static func ask(_ about: String, hits: String, now: Date) -> String {
        "要跟进的事：" + about + "\n现在是 " + now.formatted(date: .abbreviated, time: .shortened)
            + (hits.isEmpty ? "" : "\n\n刚搜到的资料：\n" + hits)
    }

    /// 没查到时通知原来写的那句
    static func plain(_ about: String) -> String { let what = String(about.prefix(120)); return String(localized: "已到跟进时间：\(what)。轻点以继续跟进。") }
}

extension Home {
    /// 把快到点的跟进先查好，换进那条还没发的通知里。前台、后台同时进来只查一回
    func scout() async {
        defer { Scout.plan() }
        if !stuck { takeReach() }
        landFollows()
        Scout.tidy()
        for w in Scout.due() {
            if Task.isCancelled { return }
            guard !scouting.contains(w.ticket) else { continue }
            // 每条查之前重新看一眼：可能刚被改了时间、取消了、到点了
            guard let now = Scout.watch(w.ticket), now.found == nil, now.tries < Scout.maxTries,
                  now.at > Date.now.timeIntervalSince1970 + 30, now.at - Date.now.timeIntervalSince1970 < Scout.ahead else { continue }
            guard canLook(now) else {      // 查不了新东西：不问模型，也别老在后台排着，到点照原来那句提醒
                Scout.list = Scout.list.map { var x = $0; if x.ticket == now.ticket { x.tries = Scout.maxTries }; return x }
                continue
            }
            scouting.insert(w.ticket)
            defer { scouting.remove(w.ticket) }
            Scout.list = Scout.list.map { var x = $0; if x.ticket == now.ticket { x.tries += 1 }; return x }      // 先记上查过（查失败也算一回）
            guard let text = await look(now), !Task.isCancelled else { continue }
            // 查完再核对：还在、时间没动、还没到点
            guard let still = Scout.watch(now.ticket), still.at == now.at, still.at > Date.now.timeIntervalSince1970 + 5 else { continue }
            let c = UNUserNotificationCenter.current()
            guard let old = await c.pendingNotificationRequests().first(where: { $0.identifier == now.ticket }),
                  let n = old.content.mutableCopy() as? UNMutableNotificationContent else { continue }
            guard let again = Scout.watch(now.ticket), again.at == now.at else { continue }      // 读通知这一会儿被取消、改期了
            n.body = String(oneLine(text).prefix(180))
            n.userInfo["found"] = "1"
            do { try await c.add(UNNotificationRequest(identifier: now.ticket, content: n, trigger: old.trigger)) } catch { continue }
            if Scout.watch(now.ticket)?.at != now.at {      // 换进去的同时被取消或改期：以她的操作为准
                if Scout.watch(now.ticket) == nil { c.removePendingNotificationRequests(withIdentifiers: [now.ticket]) }
                continue
            }
            Scout.list = Scout.list.map { var x = $0; if x.ticket == now.ticket { x.found = text }; return x }
        }
    }

    /// 查好的跟进到点了：像发消息一样放进那段对话，不等对方点通知（不点的话，过一天就丢了，查的钱也白花）
    func landFollows(_ all: [Watch] = Scout.list) {
        for w in all where w.at <= Date.now.timeIntervalSince1970 {
            guard let text = w.found, let chat = UUID(uuidString: w.chat), entries.contains(where: { $0.id == chat }) else { continue }
            bring(text, who: w.ai.isEmpty ? using : w.ai, chat: chat, at: Date(timeIntervalSince1970: w.at))
            Scout.remove([w.ticket])
        }
    }

    /// 查得到新东西才去：手机上配了搜索，或者那一家自己能联网
    private func canLook(_ w: Watch) -> Bool {
        guard let m = minds.first(where: { $0.id == w.ai }) else { return false }
        return Seek.ready || surfs(m)
    }
    /// 那一家自己能联网，也没说过不让
    private func surfs(_ m: Mind) -> Bool { Client.native(style: m.style, base: m.base, model: m.model) != nil && !Client.noSearch(m.base + "|" + m.model) }

    /// 替它去查一次：手机上配了搜索就先搜好塞进去，模型自己能联网的也让它搜。两样都没有就不查（查不到新东西，白花钱）
    private func look(_ w: Watch) async -> String? {
        let work = Task { @MainActor in await lookNow(w) }
        let timer = Task { try? await Task.sleep(for: .seconds(25)); work.cancel() }      // 后台时间有限：搜索加问模型一共最多 25 秒
        defer { timer.cancel() }
        return await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }

    private func lookNow(_ w: Watch) async -> String? {
        guard let m = minds.first(where: { $0.id == w.ai }) else { return nil }      // 原来那家断开了：不换别家去查，到点照常提醒
        guard !blocked.contains("web_search"), !toolsOff.contains(.make) else { return nil }      // 她关了联网搜索
        var hits = ""
        if Seek.ready, let found = try? await Seek.find(String(w.about.prefix(100)), kind: Seek.kind, key: Seek.key(Seek.kind), address: Seek.address) {
            hits = found.prefix(5).map { "- " + $0.title + "：" + String($0.text.prefix(300)) + "（" + $0.url + "）" }.joined(separator: "\n")
        }
        if Task.isCancelled { return nil }
        if hits.isEmpty, !surfs(m) { return nil }      // 什么都没搜到、它自己也不能联网：问了也是白问
        let client = m.client
        let system = "你是「\(m.name)」。你之前答应对方：到时间帮对方跟进一件事。现在快到时间了，对方还没打开 App。"
            + "根据下面的资料（你能联网就自己再查），写一条直接发给对方的消息：先说结论，一到三句，像发消息那样，跟「要跟进的事」那句用同一种语言；查不到确切结果就直说，并说接下来可以怎么办。不寒暄，不要列表。"
        let others = Set(Tool.all.map(\.name)).subtracting(["web_search"])      // 只留联网搜索（服务商自带的那种）
        let turns = [Turn(mine: true, text: Scout.ask(w.about, hits: hits, now: .now))]
        let ask = Task { @MainActor () throws -> Said? in
            try await hear(client.reply(turns, model: m.model, system: system, blocked: others), model: m.model, base: m.base)
        }
        let got = try? await withTaskCancellationHandler { try await ask.value } onCancel: { ask.cancel() }
        guard let said = got ?? nil, !Task.isCancelled else { return nil }
        // 半路停的、想调工具的、没搜到任何新东西的：都不算查好
        guard !said.paused, said.acts.isEmpty, !hits.isEmpty || said.searched else { return nil }
        let t = said.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !said.sources.isEmpty, !t.contains("](http") else { return t.isEmpty ? nil : t }
        // 它在那边搜到的网页：结果是一句话存着的，出处写在后面，点得开
        let from = said.sources.prefix(3).map { s in "[\((s.title.isEmpty ? s.host : s.title).filter { !"[]()\n".contains($0) })](\(s.url))" }
        return t + "\n\n" + String(localized: "来源：\(from.joined(separator: String(localized: "、")))")
    }

    /// 点开了查好的跟进：结果直接作为它的话放进那段对话，不再花一次钱（同一条只放一次）
    func foundFollow(_ ticket: String, chat: UUID?) {
        guard let w = Scout.watch(ticket), let text = w.found else { return }
        playing = nil
        goChat += 1
        Scout.remove([ticket])
        guard let chat, entries.contains(where: { $0.id == chat }) else { lay(Drop(chat: id, text: text, pictures: [], files: [])); return }
        open(chat)
        guard id == chat else { return }
        bring(text, who: w.ai.isEmpty ? using : w.ai, chat: chat)
    }

    /// App 开着的时候，每分钟看一眼有没有快到点的
    func keepScouting(_ on: Bool) {
        scoutLoop?.cancel()
        guard on else { scoutLoop = nil; return }
        scoutLoop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.scout()
                await self?.reach()      // 开了主动消息、到点了的 AI 也醒一下
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }
}
