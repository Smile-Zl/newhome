import CoreLocation
import Foundation
import UserNotifications

/// 新家自己排着、还没到点的一件事：提醒、帮着盯的跟进、约好的通话
nonisolated struct Queued: Sendable, Equatable {
    var id: String
    var kind: String        // alarm 闹钟 / remind 提醒 / follow 跟进 / call 预约通话 / near 到地方提醒
    var text: String
    var at: Date            // 到地方的那种没有钟点：记成很久以后，排在最后
    var place: String? = nil
    var leaving = false        // 离开那里时才响（不是到了响）
    var rule: Rule? = nil      // 重复的：at 是下一次
    var chat: String? = nil    // 在哪段对话里定的

    var name: String { ["alarm": "闹钟", "remind": "提醒", "follow": "跟进", "call": "预约通话", "near": "到地方提醒"][kind] ?? "提醒" }
    var code: String { String(id.suffix(6)) }      // 给 AI 认的短编号：几条字一样（比如两通预约通话）时靠它分
    var line: String { "- 〔\(name)〕" + (place.map { leaving ? "离开「\($0)」时" : "到「\($0)」附近时" } ?? rule?.label ?? Phone.stamp(at)) + "  " + text + "（编号 \(code)）" }

    /// 重复的那几条（工作日有五条）并成一件，时间是最近那一次
    static func fold(_ all: [Queued], rules: [String: Rule]) -> [Queued] {
        var out: [Queued] = []
        for q in all {
            let id = Rule.base(q.id)
            if let i = out.firstIndex(where: { $0.id == id }) { out[i].at = min(out[i].at, q.at); continue }
            var one = q
            (one.id, one.rule) = (id, rules[q.id])
            out.append(one)
        }
        return out.sorted { $0.at != $1.at ? $0.at < $1.at : $0.id < $1.id }
    }

    /// 从排着的通知里挑出新家定的（主动消息、小应用的提醒不算），按时间先后；到地方的排最后
    static func from(_ all: [(id: String, body: String, follow: String?, call: Bool, at: Date?, place: String?)]) -> [Queued] {
        all.compactMap { r in
            guard r.id.hasPrefix("later."), !r.id.hasPrefix("later.reach.") else { return nil }
            if let p = r.place { return Queued(id: r.id, kind: "near", text: r.body, at: .distantFuture, place: p) }
            guard let at = r.at else { return nil }
            return Queued(id: r.id, kind: r.call ? "call" : r.id.hasPrefix("later.follow.") ? "follow" : "remind", text: r.follow ?? r.body, at: at)
        }
        .sorted { $0.at != $1.at ? $0.at < $1.at : $0.id < $1.id }
    }
}

extension Home {
    /// 现在还排着的
    static func queued() async -> [Queued] {
        let reqs = await UNUserNotificationCenter.current().pendingNotificationRequests()
        let rules = Dictionary(reqs.compactMap { r in Rule(r).map { (r.identifier, $0) } }, uniquingKeysWith: { a, _ in a })
        let all = Queued.from(reqs.map { r in
            (r.identifier, r.content.body, r.content.userInfo["follow"] as? String, r.content.userInfo["call"] != nil, (r.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate(),
             r.trigger is UNLocationNotificationTrigger ? (r.content.userInfo["place"] as? String ?? "某个地方") : nil)
        })
        let rings = Ringer.live.map { t, k in Queued(id: t, kind: "alarm", text: k.text, at: k.rule?.next() ?? Date(timeIntervalSince1970: k.at), rule: k.rule, chat: k.chat) }
        let out = Set(reqs.filter { ($0.trigger as? UNLocationNotificationTrigger)?.region.notifyOnExit == true }.map(\.identifier))
        let chats = Dictionary(reqs.compactMap { r in (r.content.userInfo["chat"] as? String).map { (Rule.base(r.identifier), $0) } }, uniquingKeysWith: { a, _ in a })
        let mine = Queued.fold(all, rules: rules).map { q in var q = q; q.leaving = out.contains(q.id); q.chat = chats[q.id]; return q }
        return (mine + rings).sorted { $0.at != $1.at ? $0.at < $1.at : $0.id < $1.id }
    }

    /// 取消一件：通知撤掉，替它查的也停，聊天里的回执跟着变
    @discardableResult func cancelQueued(_ one: Queued) -> Bool {
        if Ringer.mine(one.id), !Ringer.cancel([one.id]) { return false }      // 系统那边没撤掉：还会响，不能说取消了
        Notify.revoke([one.id])
        Scout.remove([one.id])
        let change: @Sendable (inout Act) -> Void = { a in a.gone = true; a.result = Home.restate(a.result, "（对方在聊天里取消了）") }
        markTicket(one.id, change)
        if let c = one.chat.flatMap(UUID.init(uuidString:)) { markStored(c, one.id, change) }      // 在别的对话里定的：那边的回执也跟着变
        return true
    }

    /// 工具 pending：看排着哪些、取消一条、改个时间。对方说「我定了哪些提醒」「三点那个不用了」「改到明天」时用
    func pending(_ d: [String: Any]) async -> String {
        let action = d["action"] as? String ?? "list"
        let all = await Home.queued()
        if action == "list" {
            return all.isEmpty ? "现在没有排着的闹钟、提醒、跟进、预约通话和到地方提醒" : all.prefix(40).map(\.line).joined(separator: "\n") + (all.count > 40 ? "\n（一共 \(all.count) 件，只列了前 40 件；要找后面的，cancel、move 时 find 写那条里的字）" : "")
        }
        guard action == "cancel" || action == "move" else { return "action 只能写 list、cancel、move" }
        let find = (d["find"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let code = (d["id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !find.isEmpty || !code.isEmpty else { return "find 和 id 至少写一个：find 写那条里的字，id 写 list 里看到的编号" }
        let hits = all.filter { code.isEmpty ? $0.text.localizedCaseInsensitiveContains(find) : $0.code == code }
        guard let one = hits.first else {
            return "排着的里面没找到" + (code.isEmpty ? "有「\(find)」的" : "编号 \(code)") + (all.isEmpty ? "，现在什么都没排" : "。现在排着的：\n" + all.prefix(12).map(\.line).joined(separator: "\n"))
        }
        if hits.count > 1 { return "找到 \(hits.count) 条，不知道是哪条，没动。用 id 写清是哪个编号：\n" + hits.prefix(12).map(\.line).joined(separator: "\n") }
        if action == "cancel" {
            guard cancelQueued(one) else { return "没取消成，系统里还排着，再试一次" }
            return "取消了：" + one.line
        }
        guard one.kind != "near" else { return "到地方的提醒没有时间可改。要换地方，先取消这条再用 remind_near 重新定" }
        let to = (d["to"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines), clock = one.rule?.at(to)
        guard let w = clock.map({ (date: $0.next(), allDay: false) }) ?? Phone.when(to), !w.allDay else { return "to 写成 2026-12-08 15:00 这样，要具体到几点几分" + (one.rule == nil ? "" : "；重复的只改几点，就写 19:00") }
        guard one.rule != nil || w.date > .now.addingTimeInterval(30) else { return "这个时间已经过了" }
        guard w.date <= .now.addingTimeInterval((one.kind == "call" ? 30 : 366) * 86_400) else { return one.kind == "call" ? "预约通话只能排 30 天以内" : "只能排一年以内" }
        let rule = clock ?? one.rule.map { Rule($0.kind, w.date) }
        if let bad = await moveQueued(one, to: rule?.next() ?? w.date, rule: rule) { return "没改成：" + bad }
        return "改好了：" + (rule?.said(from: w.date) ?? Phone.stamp(w.date)) + (one.kind == "alarm" ? " 的闹钟「\(one.text)」" : "  " + one.text) + "（原来是 " + (one.rule?.label ?? Phone.stamp(one.at)) + "）"
    }

    /// 排着的一件换个时间：「已设定的提醒」里点开改、AI 替对方改都走这儿。没改成回为什么
    func moveQueued(_ one: Queued, to date: Date, rule: Rule?) async -> String? {
        guard rule != nil || date > .now.addingTimeInterval(30), date <= Home.ticketLimit(one.kind == "call" ? "call_back" : "") else { return one.kind == "call" ? String(localized: "请选择 30 天以内的未来时间") : String(localized: "请选择一年以内的未来时间") }
        if Ringer.mine(one.id) {
            if let bad = await Ringer.move(one.id, to: date, rule: rule, tint: ringTint) { return bad }
            moved(one.id, chat: Ringer.kept[one.id]?.chat, to: date, rule: rule)
            return nil
        }
        guard let old = await Notify.waiting(one.id) else { return String(localized: "已到时间或已失效，无法更改") }
        var content: UNNotificationContent = old.content
        if old.content.userInfo["found"] != nil, let n = old.content.mutableCopy() as? UNMutableNotificationContent {      // 后台查好的结果是按旧时间查的：换回普通提醒，到新时间再查
            n.body = Scout.plain(one.text)
            n.userInfo["found"] = nil
            content = n
        }
        let before = Scout.watch(one.id)
        Scout.move(one.id, to: date)      // 先改这边记的时间：后台正好在查的话，不会拿旧时间把通知排回去
        do { try await Notify.place(content, id: one.id, at: date, rule: rule) }
        catch {
            if let before { Scout.add(before) }
            return String(localized: "未能更改：\(error.localizedDescription)")
        }
        moved(one.id, chat: old.content.userInfo["chat"] as? String, to: date, rule: rule)
        return nil
    }

    /// 换过时间了：回执和 AI 看到的那句都跟着变，在别的对话里定的也是
    func moved(_ ticket: String, chat: String?, to date: Date, rule: Rule?) {
        let said = "（对方改到了 \(rule?.label ?? date.formatted(date: .abbreviated, time: .shortened))，以这个为准）"
        let change: @Sendable (inout Act) -> Void = { a in
            (a.at, a.rule) = (date.timeIntervalSince1970, rule)
            a.result = Home.restate(a.result, said)
        }
        markTicket(ticket, change)
        if let c = chat.flatMap(UUID.init(uuidString:)) { markStored(c, ticket, change) }
    }

    /// 眼前这段对话里那张回执跟着变（别的对话里的回执，打开时自己会去对通知还在不在）
    func markTicket(_ id: String, _ change: (inout Act) -> Void) {
        var touched = false
        for b in bubbles {
            if let i = b.acts.firstIndex(where: { $0.ticket == id || $0.spot == id }) { change(&b.acts[i]); touched = true }
        }
        if touched { save() }
    }
}

extension Notify {
    /// 提醒弹出来时，长按（或下拉）能直接点的动作：晚点再提醒、完成。不用打开 App
    static func registerActions() {
        let soon = UNNotificationAction(identifier: "snooze10", title: String(localized: "10 分钟后再提醒"))
        let hour = UNNotificationAction(identifier: "snooze60", title: String(localized: "1 小时后再提醒"))
        let done = UNNotificationAction(identifier: "done", title: String(localized: "完成"))
        UNUserNotificationCenter.current().setNotificationCategories([UNNotificationCategory(identifier: "remind", actions: [soon, hour, done], intentIdentifiers: [])])
    }

    /// 点了「晚点再提醒」：同一条换个时间重新排。排上了才改跟进和回执的时间，都弄完再告诉系统处理好了
    nonisolated static func snooze(_ req: UNNotificationRequest, minutes: Double, done: @escaping () -> Void) {
        let at = Date.now.addingTimeInterval(minutes * 60)
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: at)
        let again = req.content.userInfo["every"] != nil      // 重复的：另外排一条只响一次的，原来那条照旧每次响
        let id = again ? (req.identifier.hasPrefix("later.follow.") ? "later.follow." : "later.") + UUID().uuidString : req.identifier, from = req.identifier
        var content: UNNotificationContent = req.content
        if again, let n = req.content.mutableCopy() as? UNMutableNotificationContent {
            n.userInfo["label"] = Rule(req)?.shown      // 点开时还知道这是每周五那件
            n.userInfo["from"] = Rule.base(req.identifier)      // 原来那件取消了，这条也跟着撤
            n.userInfo["every"] = nil
            content = n
        }
        if req.content.userInfo["found"] != nil, let n = req.content.mutableCopy() as? UNMutableNotificationContent {      // 带着后台查好的旧结果：换回普通提醒，到新时间再查
            n.body = Scout.plain(n.userInfo["follow"] as? String ?? n.body)
            n.userInfo["found"] = nil
            content = n
        }
        let before = Scout.watch(id), chat = req.content.userInfo["chat"] as? String
        Scout.move(id, to: at)
        nonisolated(unsafe) let finish = done      // 系统给的回调，只调一次
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))) { error in
            if error != nil {
                if let before { Scout.add(before) }      // 没排上：记的时间改回去
            } else {
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [from])      // 通知中心里那条旧的收掉，到点出新的
                if !again { Task { @MainActor in Home.shared?.moved(id, chat: chat, to: at, rule: nil); Home.shared?.flush(); finish() }; return }      // 回执改好了才说处理完：说早了系统马上让 App 睡下
            }
            finish()
        }
    }
}
