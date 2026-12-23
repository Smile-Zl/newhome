import AlarmKit
import SwiftUI

/// 系统里那个闹钟长什么样要带的东西：用不上，留空
nonisolated struct RingMeta: AlarmMetadata {}

/// 真闹钟：由系统响，静音、专注模式下也响，一直响到关掉为止。编号用 alarm. 开头，跟提醒的通知编号分开；
/// 系统只记几点响，不记上面写的什么、是哪段对话定的，那些自己留一份
enum Ringer {
    /// sys：系统里现在是哪个。改时间是先排好新的、再撤旧的，所以会换
    nonisolated struct Kept: Codable, Sendable, Equatable { var text: String; var chat: String; var at: Double; var rule: Rule?; var sys = UUID() }

    /// 排着的这一会儿，这个闹钟被取消、删掉了
    nonisolated struct Gone: LocalizedError { var errorDescription: String? { String(localized: "此闹钟已取消") } }

    nonisolated static let head = "alarm."
    nonisolated static func mine(_ ticket: String) -> Bool { ticket.hasPrefix(head) }

    /// 读不懂时是 nil：那时候不能当成一个都没有
    nonisolated private static var read: [String: Kept]? {
        guard let d = UserDefaults.standard.data(forKey: "alarms") else { return [:] }
        return try? JSONDecoder().decode([String: Kept].self, from: d)
    }
    nonisolated static var kept: [String: Kept] {
        get { read ?? [:] }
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

    /// 排上。已经有这个编号的：新的排好了再撤旧的，没排成旧的原样留着
    static func set(_ ticket: String, _ want: Kept, tint: RGB) async throws {
        if read == nil { UserDefaults.standard.set((ids ?? []).map(\.uuidString), forKey: "alarms.spare") }      // 以前的记录坏了：从这回重新记，那时系统里已经有的不去清
        let old = kept[ticket]
        var k = want
        k.sys = UUID()
        let when: Alarm.Schedule
        if let r = k.rule { when = .relative(.init(time: .init(hour: r.hour, minute: r.minute), repeats: .weekly(days(r)))) } else { when = .fixed(Date(timeIntervalSince1970: k.at)) }
        let title: LocalizedStringResource = "\(k.text)"
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) { alert = AlarmPresentation.Alert(title: title) }
        else { alert = AlarmPresentation.Alert(title: title, stopButton: AlarmButton(text: "停止", textColor: .white, systemImageName: "stop.circle")) }
        let look = AlarmAttributes<RingMeta>(presentation: AlarmPresentation(alert: alert), metadata: RingMeta(), tintColor: tint.color)
        arranging.insert(k.sys)
        defer { arranging.remove(k.sys) }
        _ = try await AlarmManager.shared.schedule(id: k.sys, configuration: AlarmManager.AlarmConfiguration<RingMeta>.alarm(schedule: when, attributes: look))
        guard kept[ticket] == old else {      // 等的这一会儿又取消了、或者又改了一次：以那次为准，这次刚排的撤掉
            try? AlarmManager.shared.cancel(id: k.sys)
            throw Gone()
        }
        kept[ticket] = k
        if let old { try? AlarmManager.shared.cancel(id: old.sys) }
    }

    /// 系统里还排着的（响过、关掉了的就没了）。查不到系统那边时回 nil，不当成都没了
    private static var ids: Set<UUID>? { (try? AlarmManager.shared.alarms).map { Set($0.map(\.id)) } }
    private static var arranging: Set<UUID> = []      // 正在排、还没记上的
    static var live: [String: Kept] {
        guard let ids, let was = read else { return [:] }
        let now = was.filter { ids.contains($0.value.sys) }
        // 系统里有、这边没记着的：改时间改到一半 App 被关了，或者旧的没撤掉。留着会多响一次
        let spare = Set((UserDefaults.standard.stringArray(forKey: "alarms.spare") ?? []).compactMap(UUID.init(uuidString:)))
        for id in ids.subtracting(was.values.map(\.sys)).subtracting(arranging).subtracting(spare) { try? AlarmManager.shared.cancel(id: id) }
        if now.count != was.count { kept = now }      // 响完的不留
        return now
    }

    /// 撤掉。撤不掉、系统里还排着的，记录也留着，回 false
    @discardableResult static func cancel(_ tickets: [String]) -> Bool {
        guard var all = read else { return false }      // 记录读不懂：不能存个空的回去，下回会把系统里的全当成没人要的
        var done = true
        for t in tickets {
            guard let k = all[t] else { continue }
            do { try AlarmManager.shared.cancel(id: k.sys) } catch { if ids?.contains(k.sys) ?? true { done = false; continue } }
            all[t] = nil
        }
        kept = all
        return done
    }

    /// 整段对话删了：那段里定的都撤
    static func drop(chat: UUID) { cancel((read ?? [:]).filter { $0.value.chat == chat.uuidString }.map(\.key)) }

    /// 换个时间
    static func move(_ ticket: String, to at: Date, rule: Rule?, tint: RGB) async -> String? {
        guard var k = live[ticket] else { return String(localized: "已到时间或已失效，无法更改") }
        guard rule?.kind != .monthly else { return String(localized: "闹钟不支持每月重复") }
        (k.at, k.rule) = (at.timeIntervalSince1970, rule)
        do { try await set(ticket, k, tint: tint); return nil } catch { return String(localized: "未能修改：\(error.localizedDescription)") }
    }
}

extension Home {
    var ringTint: RGB { Paint(look, dark: false).accent }

    /// 工具 alarm：定一个真闹钟
    func setAlarm(_ one: Act, _ d: [String: Any]) async -> String {
        let said = (d["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let text = said.isEmpty ? String(localized: "闹钟") : String(said.prefix(40))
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
            // 群里两家都来定、同一件事又说了一遍：同一个点不响两个
            if let had = Ringer.live.values.first(where: { $0.rule?.label == rule?.label && (rule != nil || abs($0.at - at.timeIntervalSince1970) < 60) }) { return "没再定：这个时间已经有一个闹钟「\(had.text)」了" }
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
