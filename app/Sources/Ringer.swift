import AlarmKit
import SwiftUI

/// 系统里那个闹钟长什么样要带的东西：用不上，留空
nonisolated struct RingMeta: AlarmMetadata {}

/// 真闹钟：由系统响，静音、专注模式下也响，一直响到关掉为止。编号用 alarm. 开头，跟提醒的通知编号分开；
/// 系统只记几点响，不记上面写的什么、是哪段对话定的，那些自己留一份
enum Ringer {
    nonisolated struct Kept: Codable, Sendable, Equatable { var text: String; var chat: String; var at: Double; var rule: Rule? }

    nonisolated static let head = "alarm."
    nonisolated static func mine(_ ticket: String) -> Bool { ticket.hasPrefix(head) }
    nonisolated static func key(_ ticket: String) -> UUID? { mine(ticket) ? UUID(uuidString: String(ticket.dropFirst(head.count))) : nil }

    nonisolated static var kept: [String: Kept] {
        get { UserDefaults.standard.data(forKey: "alarms").flatMap { try? JSONDecoder().decode([String: Kept].self, from: $0) } ?? [:] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "alarms") }
    }

    /// 重复的响在周几。每月的系统做不到，是空的
    nonisolated static func days(_ r: Rule) -> [Locale.Weekday] {
        let week: [Locale.Weekday] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]
        switch r.kind {
        case .daily: return week
        case .weekdays: return Array(week[1...5])
        case .weekly: return [week[(r.weekday + 6) % 7]]
        case .monthly: return []
        }
    }

    /// 对方让不让设闹钟；没问过就问
    static func ask() async -> Bool {
        switch AlarmManager.shared.authorizationState {
        case .authorized: return true
        case .notDetermined: return (try? await AlarmManager.shared.requestAuthorization()) == .authorized
        default: return false
        }
    }

    /// 排上（同一个编号的换掉）
    static func set(_ ticket: String, _ k: Kept, tint: RGB) async throws {
        guard let id = key(ticket) else { throw CancellationError() }
        let when: Alarm.Schedule
        if let r = k.rule { when = .relative(.init(time: .init(hour: r.hour, minute: r.minute), repeats: .weekly(days(r)))) } else { when = .fixed(Date(timeIntervalSince1970: k.at)) }
        let title: LocalizedStringResource = "\(k.text)"
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) { alert = AlarmPresentation.Alert(title: title) }
        else { alert = AlarmPresentation.Alert(title: title, stopButton: AlarmButton(text: "停止", textColor: .white, systemImageName: "stop.circle")) }
        let look = AlarmAttributes<RingMeta>(presentation: AlarmPresentation(alert: alert), metadata: RingMeta(), tintColor: tint.color)
        try? AlarmManager.shared.cancel(id: id)
        _ = try await AlarmManager.shared.schedule(id: id, configuration: AlarmManager.AlarmConfiguration<RingMeta>.alarm(schedule: when, attributes: look))
        kept[ticket] = k
    }

    /// 系统里还排着的（响过、关掉了的就没了）
    static var live: [String: Kept] {
        guard let all = try? AlarmManager.shared.alarms else { return [:] }
        let ids = Set(all.map(\.id)), was = kept
        let now = was.filter { key($0.key).map(ids.contains) ?? false }
        if now.count != was.count { kept = now }      // 响完的不留
        return now
    }

    static func cancel(_ tickets: [String]) {
        let mine = tickets.filter(Ringer.mine)
        guard !mine.isEmpty else { return }
        for t in mine { if let id = key(t) { try? AlarmManager.shared.cancel(id: id) } }
        kept = kept.filter { !mine.contains($0.key) }
    }

    /// 换个时间。没换成就把原来那个排回去
    static func move(_ ticket: String, to at: Date, rule: Rule?, tint: RGB) async -> String? {
        guard let old = live[ticket] else { return "已经到时间或已失效，无法更改" }
        guard rule?.kind != .monthly else { return "闹钟不能每月重复" }
        var k = old
        (k.at, k.rule) = (at.timeIntervalSince1970, rule)
        do { try await set(ticket, k, tint: tint); return nil } catch {
            try? await set(ticket, old, tint: tint)
            return "没改成：\(error.localizedDescription)"
        }
    }
}

extension Home {
    var ringTint: RGB { Paint(look, dark: false).accent }

    /// 工具 alarm：定一个真闹钟
    func setAlarm(_ one: Act, _ d: [String: Any]) async -> String {
        let said = (d["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let text = said.isEmpty ? "闹钟" : String(said.prefix(40))
        let wait = (d["minutes"] as? Double) ?? Double(d["minutes"] as? String ?? "")
        var at = Date.now, rule: Rule?
        if let wait {
            guard wait > 0, wait <= 24 * 60 else { return "minutes 写 1 到 1440；更久的写 at" }
            guard (d["repeat"] as? String ?? "").isEmpty else { return "几分钟后响的不能重复。要重复就写 at 和 repeat" }
        } else {
            guard let w = Phone.when(d["at"] as? String ?? ""), !w.allDay else { return "at 写成 2026-12-18 07:00 这样，要具体到几点几分；几分钟后响的写 minutes" }
            if let bad = Rhythm.wrong(d) { return bad }
            rule = Rule(d, at: w.date)
            guard rule?.kind != .monthly else { return "闹钟不能每月重复。每月的用 remind_at 定提醒" }
            guard rule != nil || w.date > .now else { return "这个时间已经过了" }
            guard w.date < .now.addingTimeInterval(366 * 86_400) else { return "只能定一年以内的" }
            at = w.date
        }
        let chat = id, tint = ringTint      // 等对方点允许的时候可能换了对话：先记下
        guard await Ringer.ask() else { return "对方没允许 Yowo 设闹钟，没定。要用就请对方到 iPhone 的 设置 → Yowo 里打开「闹钟」；也可以先用 remind_at 定一条提醒，但要说清楚：手机静音时不会响" }
        guard !Task.isCancelled else { return "停下了" }
        if let wait { at = .now.addingTimeInterval(wait * 60) }
        guard rule != nil || at > .now else { return "这个时间已经过了" }
        let ticket = Ringer.head + UUID().uuidString
        do { try await Ringer.set(ticket, Ringer.Kept(text: text, chat: chat.uuidString, at: at.timeIntervalSince1970, rule: rule), tint: tint) }
        catch { return "没定上：\(error.localizedDescription)" }
        if Task.isCancelled { Ringer.cancel([ticket]); return "停下了" }      // 正好在排的那一下点了停下
        ticketFor[one.id] = (ticket, rule?.next() ?? at, rule)
        return "定好了：\(rule?.said(from: at) ?? Phone.stamp(at)) 的闹钟「\(text)」。静音、专注模式下也会响，响到对方关掉为止"
    }
}
