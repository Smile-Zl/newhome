import SwiftUI
import UserNotifications

/// 聊天里那张「定好了」的回执：提醒、跟进、预约通话。几点、什么事一眼看清，能改时间、能取消
struct Receipt: View {
    @Environment(Home.self) private var home
    let bubble: Bubble
    let act: Act
    @State private var moving: Slot?     // 正在改的那个时间
    @State private var live: Rule?       // 系统里现在排着的
    @State private var due: Date?        // 系统里现在排着几点：在别的对话里改过，这张回执上的还是旧的
    @State private var note: String?
    @State private var busy = false
    @State private var cancelling = false
    @State private var lost = false      // 系统里已经没有这条了（被清掉、或者别的原因）
    @Environment(\.scenePhase) private var phase

    private var kind: (title: String, icon: String, cancel: String) {
        switch act.name {
        case "alarm": (String(localized: "闹钟"), "alarm", String(localized: "取消闹钟"))
        case "follow_up": (String(localized: "跟进"), "eye", String(localized: "取消跟进"))
        case "call_back": (String(localized: "语音通话预约"), "phone.arrow.up.right", String(localized: "取消预约"))
        default: (String(localized: "提醒"), "bell", String(localized: "取消提醒"))
        }
    }

    var body: some View {
        card
            .confirmationDialog(String(localized: "\(kind.cancel)？"), isPresented: $cancelling, titleVisibility: .visible) {
                Button(kind.cancel, role: .destructive) {
                    cancelling = false
                    guard act.gone != true else { return }
                    busy = true
                    Task { note = await home.cancelTicket(act, in: bubble); busy = false }
                }
                Button("保留", role: .cancel) {}
            } message: { Text("「\(act.gist)」将不再提醒。之后可让 AI 重新设定。") }
    }

    private var card: some View {
        let when = due ?? act.at.map { Date(timeIntervalSince1970: $0) } ?? .now, rule = live ?? act.rule
        return TimelineView(.everyMinute) { ctx in      // 到点、跨了天都跟着变
            let gone = act.gone == true
            let past = !gone && rule == nil && when <= ctx.date
            let open = !gone && !past && !lost
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: kind.icon).foregroundStyle(open ? Color.accentColor : Color.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(kind.title + (gone ? String(localized: " · 已取消") : past ? String(localized: " · 已过预定时间") : lost ? String(localized: " · 已失效") : ""))
                            .font(.ui(.caption)).foregroundStyle(.secondary)
                        Text(rule?.shown ?? Receipt.label(when, now: ctx.date)).font(.ui(.headline)).strikethrough(gone)
                        if !act.gist.isEmpty { Text(act.gist).font(.ui(.subheadline)).foregroundStyle(.secondary) }
                    }
                }
                .accessibilityElement(children: .combine)
                if open {
                    HStack(spacing: 18) {
                        Button("更改时间", systemImage: "clock") { moving = Slot(at: when, rule: rule) }
                            .accessibilityLabel("更改「\(act.gist)」的时间")
                            .accessibilityIdentifier("更改时间")
                        Button(kind.cancel, systemImage: "xmark", role: .destructive) { cancelling = true }
                        .accessibilityLabel("取消「\(act.gist)」")
                        .accessibilityIdentifier("取消提醒")
                    }
                    .font(.ui(.subheadline))
                    .disabled(busy)
                }
                if lost, !gone { Text("系统中已找不到此提醒，可让 AI 重新设定。").font(.ui(.caption)).foregroundStyle(.secondary) }
                if open, act.name == "follow_up", rule == nil { Text("在提醒时间之前，系统允许时会提前在后台完成查询，计入用量。").font(.ui(.caption)).foregroundStyle(.secondary) }
                if let note { Text(note).font(.ui(.caption)).foregroundStyle(.red) }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
        .task(id: "\(act.at ?? 0)\(phase == .active)\(note ?? "")") {      // 回到聊天、回到前台、操作失败后，核对系统里还有没有这条
            guard let t = act.ticket, act.gone != true else { return }
            if Ringer.mine(t) {
                let k = Ringer.live[t]
                (live, due) = (k?.rule, k.flatMap { $0.rule == nil ? Date(timeIntervalSince1970: $0.at) : nil })
                lost = k == nil && (act.rule != nil || (act.at ?? 0) > Date.now.timeIntervalSince1970)      // 响过了的不算失效
                return
            }
            let now = await Notify.waiting(t)
            live = now.flatMap { Rule($0) }      // 在别处改过时间的：照系统里排着的显示
            due = live == nil ? (now?.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() : nil
            lost = now == nil && (act.rule != nil || (act.at ?? 0) > Date.now.timeIntervalSince1970)
        }
        .sheet(item: $moving) { s in MoveSheet(slot: s, limit: Home.ticketLimit(act.name)) { at, rule in
            let bad = await home.moveTicket(act, in: bubble, to: at, rule: rule)
            if bad == nil { (live, due) = (rule, nil) }
            return bad
        }.modifier(Follow()) }
    }

    /// 今天 15:00 / 明天 08:00 / 12月20日 周日 09:30
    nonisolated static func label(_ d: Date, now: Date = .now) -> String {
        let cal = Calendar.current
        let time = d.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: Locale.shown))
        if cal.isDate(d, inSameDayAs: now) { return String(localized: "今天 \(time)") }
        if let t = cal.date(byAdding: .day, value: 1, to: now), cal.isDate(d, inSameDayAs: t) { return String(localized: "明天 \(time)") }
        if let t = cal.date(byAdding: .day, value: 2, to: now), cal.isDate(d, inSameDayAs: t) { return String(localized: "后天 \(time)") }
        let day = Date.FormatStyle(locale: Locale.shown).month().day().weekday(.abbreviated)      // 不写年份的不能用 .year(.omitted)：系统会把钟点也带上，写成「15:00 15:00」
        return d.formatted(cal.component(.year, from: d) == cal.component(.year, from: now) ? day : day.year()) + " " + time
    }
}

/// 要改的那个时间：一次性的是哪天几点，重复的是哪条规则
struct Slot: Identifiable { let id = UUID(); var at: Date; var rule: Rule? }

/// 更改时间：一次性的选日期和钟点，重复的选星期几（几号）和钟点
struct MoveSheet: View {
    @Environment(\.dismiss) private var dismiss
    let limit: Date      // 最远能改到哪天
    let save: (Date, Rule?) async -> String?      // 没改成回为什么
    @State private var slot: Slot
    @State private var note: String?
    @State private var busy = false

    init(slot: Slot, limit: Date, save: @escaping (Date, Rule?) async -> String?) {
        (self.limit, self.save) = (limit, save)
        _slot = State(initialValue: slot)
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    if let r = slot.rule {
                        if r.kind == .weekly { Picker("重复", selection: Binding { slot.rule?.weekday ?? 1 } set: { slot.rule?.weekday = $0 }) { ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { Text(String(localized: "每\(Projects.weekday($0 - 1))")).tag($0) } } }
                        if r.kind == .monthly { Picker("重复", selection: Binding { slot.rule?.day ?? 1 } set: { slot.rule?.day = $0 }) { ForEach(1...31, id: \.self) { Text("每月 \($0) 日").tag($0) } } }
                        DatePicker("时间", selection: clock, displayedComponents: .hourAndMinute)
                    } else {
                        DatePicker("时间", selection: $slot.at, in: Date.now.addingTimeInterval(60)...limit, displayedComponents: [.date, .hourAndMinute])
                            .datePickerStyle(.graphical)
                    }
                    if let note { Text(note).foregroundStyle(.red) }
                }
                .themedRow()      // 行底跟着「表面」走
            }
            .disabled(busy)      // 存的那一下不能再改：改了也存不上
            .modifier(Floor())
            .navigationTitle("更改时间")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        busy = true
                        let s = slot
                        Task {
                            note = await save(s.rule?.next() ?? s.at, s.rule)
                            busy = false
                            if note == nil { dismiss() }
                        }
                    }
                    .disabled(busy)
                }
            }
        }
        .presentationDetents(slot.rule != nil ? [.medium] : [.large])
        .interactiveDismissDisabled(busy)
    }

    /// 重复的只改几点几分
    private var clock: Binding<Date> {
        Binding { Calendar.current.date(bySettingHour: slot.rule?.hour ?? 0, minute: slot.rule?.minute ?? 0, second: 0, of: .now) ?? .now } set: { d in
            let c = Calendar.current.dateComponents([.hour, .minute], from: d)
            slot.rule?.hour = c.hour ?? 0
            slot.rule?.minute = c.minute ?? 0
        }
    }
}

extension Act {
    /// 回执上写的那件事
    nonisolated var gist: String {
        guard let d = JSON.read(input) else { return "" }
        return ((d["text"] as? String) ?? (d["about"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension Home {
    /// 改时间最远能改到哪（跟 AI 定的时候一样）
    nonisolated static func ticketLimit(_ name: String) -> Date { .now.addingTimeInterval((name == "call_back" ? 30 : 366) * 86_400) }

    /// 结果里只留原话加最新状态，改几次也不越写越长
    nonisolated static func restate(_ result: String, _ state: String) -> String {
        let base = ["（对方在聊天里取消了）", "（对方改到了"].reduce(result) { r, mark in r.range(of: mark).map { String(r[..<$0.lowerBound]) } ?? r }
        return base + state
    }

    /// 这张回执还在眼前这段对话里（切走了就不动，免得改了存不上）
    private func here(_ b: Bubble, _ a: Act) -> Int? {
        guard bubbles.contains(where: { $0 === b }) else { return nil }
        return b.acts.firstIndex { $0.id == a.id && $0.ticket == a.ticket }
    }

    /// 取消：撤掉还没发的通知，记录里也写上（AI 下次看得到）
    func cancelTicket(_ a: Act, in b: Bubble) async -> String? {
        guard let t = a.ticket, here(b, a) != nil else { return String(localized: "请返回原对话再进行操作") }
        if Ringer.mine(t) { guard Ringer.live[t] != nil else { return String(localized: "已到时间或已失效，无法取消") } }
        else { guard await Notify.waiting(t) != nil else { return String(localized: "已到时间或已失效，无法取消") } }
        guard let i = here(b, a), b.acts[i].gone != true else { return nil }
        if Ringer.mine(t), !Ringer.cancel([t]) { return String(localized: "未能取消，此项仍在系统中排定，请重试") }
        Notify.revoke([t])
        Scout.remove([t])
        b.acts[i].gone = true
        b.acts[i].result = Home.restate(b.acts[i].result, "（对方在聊天里取消了）")
        save()
        return nil
    }

    /// 改时间：同一条通知换个时间重新排
    func moveTicket(_ a: Act, in b: Bubble, to date: Date, rule: Rule? = nil) async -> String? {
        guard let t = a.ticket, here(b, a) != nil else { return String(localized: "请返回原对话再进行操作") }
        guard rule != nil || date > .now.addingTimeInterval(30), date <= Home.ticketLimit(a.name) else { return a.name == "call_back" ? String(localized: "请选择 30 天以内的未来时间") : String(localized: "请选择一年以内的未来时间") }
        if a.name == "call_back", isGroup { return String(localized: "群聊中无法预约语音通话") }
        if Ringer.mine(t) {
            let was = Ringer.kept[t]
            if let bad = await Ringer.move(t, to: date, rule: rule, tint: ringTint) { return bad }
            guard let j = here(b, a) else {
                if removed?.groups.contains(where: { $0.lines.contains { $0 === b } }) == true { Ringer.cancel([t]); return nil }      // 改的那一会儿被删了：以删除为准
                if let was, Ringer.kept[t] != nil { try? await Ringer.set(t, was, tint: ringTint) }      // 切走了：存不上，换回原来的
                return String(localized: "请返回原对话再进行操作")
            }
            return settled(b, j, t, date, rule)
        }
        let c = UNUserNotificationCenter.current()
        guard let old = await Notify.waiting(t) else { return String(localized: "已到时间或已失效，无法更改") }
        guard let i = here(b, a), b.acts[i].gone != true else { return String(localized: "此项已取消") }
        var content = old.content
        if old.content.userInfo["found"] != nil, let n = old.content.mutableCopy() as? UNMutableNotificationContent {      // 查好的结果是旧时间的：换回普通提醒
            n.body = Scout.plain(a.gist)
            n.userInfo["found"] = nil
            content = n
        }
        let before = Scout.watch(t)
        Scout.move(t, to: date)
        do { try await Notify.place(content, id: t, at: date, rule: rule) }
        catch {
            if let before { Scout.add(before) }
            return String(localized: "未能更改：\(error.localizedDescription)")
        }
        guard let j = here(b, a) else {
            if let r = removed, r.groups.contains(where: { $0.lines.contains { $0 === b } }) {      // 改的那一会儿被删了：以删除为准
                Notify.revoke([t])
                return nil
            }
            // 改的那一会儿切走了：存不上，换回原来那条
            if let before { Scout.add(before) }
            if rule == nil { try? await c.add(old) } else { try? await Notify.place(old.content, id: t, at: date, rule: Rule(old)) }
            return String(localized: "请返回原对话再进行操作")
        }
        return settled(b, j, t, date, rule)
    }

    /// 系统那边改好了：回执和记录跟着改
    private func settled(_ b: Bubble, _ j: Int, _ t: String, _ date: Date, _ rule: Rule?) -> String? {
        guard b.acts[j].gone != true else {      // 改的那一会儿又被取消了：以取消为准
            Notify.revoke([t])
            return nil
        }
        (b.acts[j].at, b.acts[j].rule) = (date.timeIntervalSince1970, rule)
        b.acts[j].result = Home.restate(b.acts[j].result, "（对方改到了 \(rule?.label ?? date.formatted(date: .abbreviated, time: .shortened))，以这个为准）")
        save()
        return nil
    }
}
