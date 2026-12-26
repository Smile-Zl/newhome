import CoreLocation
import UserNotifications

/// 备份里带上排着的提醒、跟进、预约通话、到地方提醒和闹钟；换回备份以后照原来的编号重新排上。
/// 不带的话，换了手机聊天里还写着「定好了」，到点却不响
nonisolated struct Requeue: Codable, Sendable {
    nonisolated struct Note: Codable, Equatable, Sendable {
        var id: String
        var title: String
        var body: String
        var info: [String: String]
        var urgent: Bool
        var kind: String           // 长按有哪几个动作
        var at: Double? = nil      // 一次性的几点
        var rule: Rule? = nil      // 重复的
        var spot: Spot? = nil      // 到地方的
    }
    nonisolated struct Spot: Codable, Equatable, Sendable { var lat: Double; var lon: Double; var radius: Double; var leaving: Bool }

    var notes: [Note]
    var rings: [String: Ringer.Kept]
    var watches: [Watch]

    static let key = "restore.queue"

    /// 从排着的通知里记下来。工作日那种一条拆成五条的，并回一条；主动消息、小应用的不带
    static func notes(_ all: [UNNotificationRequest]) -> [Note] {
        var out: [Note] = []
        for r in all where r.identifier.hasPrefix("later.") && !r.identifier.hasPrefix("later.reach.") {
            let id = Rule.base(r.identifier)
            guard !out.contains(where: { $0.id == id }) else { continue }
            var info: [String: String] = [:]
            for (k, v) in r.content.userInfo { if let k = k as? String, let v = v as? String { info[k] = v } }
            var n = Note(id: id, title: r.content.title, body: r.content.body, info: info, urgent: r.content.interruptionLevel == .timeSensitive, kind: r.content.categoryIdentifier)
            if let t = r.trigger as? UNLocationNotificationTrigger, let c = t.region as? CLCircularRegion {
                n.spot = Spot(lat: c.center.latitude, lon: c.center.longitude, radius: c.radius, leaving: c.notifyOnExit)
            } else if let rule = Rule(r) { n.rule = rule }
            else if let at = (r.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() { n.at = at.timeIntervalSince1970 }
            else { continue }
            out.append(n)
        }
        return out
    }

    /// 换回来以后还要排哪几条：聊天还在、还没过点。现在排着同一条的也照备份重排：备份以后可能改过时间
    static func due(_ all: [Note], chats: Set<String>, now: Date = .now) -> [Note] {
        all.filter { n in
            (n.info["chat"].map(chats.contains) ?? true) && (n.rule != nil || n.spot != nil || (n.at ?? 0) > now.timeIntervalSince1970 + 5)
        }
    }
}

extension Home {
    static var requeuing = false

    /// 现在排着的，打进备份
    static func packQueue() async -> Data? {
        let reqs = await UNUserNotificationCenter.current().pendingNotificationRequests()
        return try? JSONEncoder().encode(Requeue(notes: Requeue.notes(reqs), rings: Ringer.live, watches: Scout.list))
    }

    /// 换回备份以后头一次打开：换掉的那些聊天定的撤掉，备份里的重新排上
    func requeue() async {
        guard !Home.requeuing, let data = UserDefaults.standard.data(forKey: Requeue.key) else { return }
        Home.requeuing = true
        defer { Home.requeuing = false; UserDefaults.standard.removeObject(forKey: Requeue.key) }
        let chats = Set(entries.map(\.id.uuidString)), c = UNUserNotificationCenter.current()
        let now = await c.pendingNotificationRequests().filter { $0.identifier.hasPrefix("later.") }
        let orphan = now.filter { ($0.content.userInfo["chat"] as? String).map { !chats.contains($0) } ?? false }.map(\.identifier)
        c.removePendingNotificationRequests(withIdentifiers: orphan)
        let shown = await c.deliveredNotifications().filter { n in (n.request.content.userInfo["chat"] as? String).map { !chats.contains($0) || !n.request.identifier.hasPrefix("later.") || n.request.identifier.hasPrefix("later.reach.") } ?? false }.map(\.request.identifier)      // 换回以前弹的「某某回复了」也收：那句可能已经不在了
        c.removeDeliveredNotifications(withIdentifiers: shown)      // 通知中心里已经弹出来的也收掉
        Ringer.cancel(Ringer.live.filter { !chats.contains($0.value.chat) }.map(\.key))
        for w in Scout.list where !chats.contains(w.chat) { Scout.remove([w.ticket]) }
        guard let q = try? JSONDecoder().decode(Requeue.self, from: data) else { return }      // 早先的备份没带
        // 备份以后才定的：定它的那几句已经换掉了，不再响（主动消息、「晚点再提醒」的不动）
        // 备份里那条已经过点的：换回去的聊天写的就是那时候，后来改到晚上的那次也不算了
        let kept = Set(Requeue.due(q.notes, chats: chats).map(\.id))
        func rings(_ t: String) -> Bool { q.rings[t].map { chats.contains($0.chat) && ($0.rule != nil || $0.at > Date.now.timeIntervalSince1970 + 5) } ?? false }
        c.removePendingNotificationRequests(withIdentifiers: now.filter { !$0.identifier.hasPrefix("later.reach.") && $0.content.userInfo["from"] == nil && !kept.contains(Rule.base($0.identifier)) }.map(\.identifier))
        Ringer.cancel(Ringer.live.keys.filter { !rings($0) })
        for w in Scout.list where !kept.contains(w.ticket) { Scout.remove([w.ticket]) }
        var notes = Requeue.due(q.notes, chats: chats), missed = 0
        if notes.contains(where: { $0.spot != nil }) {      // 到地方的要用位置：没开、没允许就排不上
            var ok = false
            if Locator.on { ok = await Locator.shared.ask() }
            if !ok { missed += notes.count(where: { $0.spot != nil }); notes.removeAll { $0.spot != nil } }
        }
        func here(_ chat: String?) -> Bool { chat.map { c in entries.contains { $0.id.uuidString == c } } ?? true }      // 等点允许的时候可能删了那段
        if !notes.isEmpty {
            if await Notify.ask() {
                for n in notes where here(n.info["chat"]) {
                    guard await put(n) else { missed += 1; continue }
                    if let w = q.watches.first(where: { $0.ticket == n.id }) { Scout.add(w) }
                }
            } else { missed += notes.count }
        }
        let live = Ringer.live
        let again = q.rings.filter { t, k in !(live[t]?.at == k.at && live[t]?.rule == k.rule) && rings(t) }
        if !again.isEmpty {
            if await Ringer.ask() {
                for (t, k) in again where here(k.chat) { do { try await Ringer.set(t, k, tint: ringTint) } catch { missed += 1 } }
            } else { missed += again.count }
        }
        if missed > 0 { flash(String(localized: "\(missed) 条提醒未能恢复，请重新设定")) }
    }

    private func put(_ n: Requeue.Note) async -> Bool {
        let c = UNMutableNotificationContent()
        c.title = n.title
        c.body = n.body
        c.sound = .default
        c.categoryIdentifier = n.kind
        c.userInfo = n.info
        c.interruptionLevel = n.urgent ? .timeSensitive : .active
        if let s = n.spot {
            let region = CLCircularRegion(center: CLLocationCoordinate2D(latitude: s.lat, longitude: s.lon), radius: s.radius, identifier: n.id)
            (region.notifyOnEntry, region.notifyOnExit) = (!s.leaving, s.leaving)
            return (try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: n.id, content: c, trigger: UNLocationNotificationTrigger(region: region, repeats: false)))) != nil
        }
        return (try? await Notify.place(c, id: n.id, at: n.at.map { Date(timeIntervalSince1970: $0) } ?? n.rule?.next() ?? .now, rule: n.rule)) != nil
    }
}
