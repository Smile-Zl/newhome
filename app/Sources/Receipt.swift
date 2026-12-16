import SwiftUI
import UserNotifications

/// 聊天里那张「定好了」的回执：提醒、跟进、预约通话。几点、什么事一眼看清，能改时间、能取消
struct Receipt: View {
    @Environment(Home.self) private var home
    let bubble: Bubble
    let act: Act
    @State private var moving = false
    @State private var pick = Date.now
    @State private var draft: Rule?      // 正在改的重复规则
    @State private var live: Rule?       // 系统里现在排着的
    @State private var note: String?
    @State private var moveNote: String?
    @State private var busy = false
    @State private var cancelling = false
    @State private var lost = false      // 系统里已经没有这条了（被清掉、或者别的原因）
    @Environment(\.scenePhase) private var phase

    private var kind: (title: String, icon: String, cancel: String) {
        switch act.name {
        case "follow_up": ("跟进", "eye", "取消跟进")
        case "call_back": ("语音通话预约", "phone.arrow.up.right", "取消预约")
        default: ("提醒", "bell", "取消提醒")
        }
    }

    var body: some View {
        card
            .confirmationDialog(kind.cancel + "？", isPresented: $cancelling, titleVisibility: .visible) {
                Button(kind.cancel, role: .destructive) {
                    cancelling = false
                    guard act.gone != true else { return }
                    busy = true
                    Task { note = await home.cancelTicket(act, in: bubble); busy = false }
                }
                Button("保留", role: .cancel) {}
            } message: { Text("「\(act.gist)」将不再提醒。之后可以让 AI 重新设定。") }
    }

    private var card: some View {
        let when = act.at.map { Date(timeIntervalSince1970: $0) } ?? .now, rule = live ?? act.rule
        return TimelineView(.everyMinute) { ctx in      // 到点、跨了天都跟着变
            let gone = act.gone == true
            let past = !gone && rule == nil && when <= ctx.date
            let open = !gone && !past && !lost
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: kind.icon).foregroundStyle(open ? Color.accentColor : Color.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(kind.title + (gone ? " · 已取消" : past ? " · 已过预定时间" : lost ? " · 已失效" : ""))
                            .font(.ui(.caption)).foregroundStyle(.secondary)
                        Text(rule?.label ?? Receipt.label(when, now: ctx.date)).font(.ui(.headline)).strikethrough(gone)
                        if !act.gist.isEmpty { Text(act.gist).font(.ui(.subheadline)).foregroundStyle(.secondary) }
                    }
                }
                .accessibilityElement(children: .combine)
                if open {
                    HStack(spacing: 18) {
                        Button("更改时间", systemImage: "clock") { pick = when; draft = rule; moveNote = nil; moving = true }
                            .accessibilityLabel("更改「\(act.gist)」的时间")
                            .accessibilityIdentifier("更改时间")
                        Button(kind.cancel, systemImage: "xmark", role: .destructive) { cancelling = true }
                        .accessibilityLabel("取消「\(act.gist)」")
                        .accessibilityIdentifier("取消提醒")
                    }
                    .font(.ui(.subheadline))
                    .disabled(busy)
                }
                if lost, !gone { Text("系统中已找不到这条通知，可以让 AI 重新设定。").font(.ui(.caption)).foregroundStyle(.secondary) }
                if open, act.name == "follow_up", rule == nil { Text("到时间前，系统允许时会先在后台查好，会计入用量。").font(.ui(.caption)).foregroundStyle(.secondary) }
                if let note { Text(note).font(.ui(.caption)).foregroundStyle(.red) }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
        .task(id: "\(act.at ?? 0)\(phase == .active)\(note ?? "")") {      // 回到聊天、回到前台、操作失败后，核对系统里还有没有这条
            guard let t = act.ticket, act.gone != true, rule != nil || when > .now else { return }
            let now = await Notify.waiting(t)
            lost = now == nil
            live = now.flatMap { Rule($0) }      // 在别处改过时间的：照系统里排着的显示
        }
        .sheet(isPresented: $moving) {
            NavigationStack {
                Form {
                  Group {
                    if let d = draft {
                        if d.kind == .weekly { Picker("重复", selection: Binding { draft?.weekday ?? 1 } set: { draft?.weekday = $0 }) { ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { Text("每" + Rule.days[$0 - 1]).tag($0) } } }
                        if d.kind == .monthly { Picker("重复", selection: Binding { draft?.day ?? 1 } set: { draft?.day = $0 }) { ForEach(1...31, id: \.self) { Text("每月 \($0) 日").tag($0) } } }
                        DatePicker("时间", selection: clock, displayedComponents: .hourAndMinute)
                    } else {
                        DatePicker("时间", selection: $pick, in: Date.now.addingTimeInterval(60)...Home.ticketLimit(act.name), displayedComponents: [.date, .hourAndMinute])
                            .datePickerStyle(.graphical)
                    }
                    if let moveNote { Text(moveNote).foregroundStyle(.red) }
                  }
                  .themedRow()      // 行底跟着「表面」走
                }
                .modifier(Floor())
                .navigationTitle("更改时间")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { moving = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            busy = true
                            Task {
                                moveNote = await home.moveTicket(act, in: bubble, to: draft?.next() ?? pick, rule: draft)
                                busy = false
                                if moveNote == nil { live = draft; moving = false }
                            }
                        }
                        .disabled(busy)
                    }
                }
            }
            .presentationDetents(draft != nil ? [.medium] : [.large])
            .interactiveDismissDisabled(busy)
        }
    }

    /// 重复的只改几点几分
    private var clock: Binding<Date> {
        Binding { Calendar.current.date(bySettingHour: draft?.hour ?? 0, minute: draft?.minute ?? 0, second: 0, of: .now) ?? .now } set: { d in
            let c = Calendar.current.dateComponents([.hour, .minute], from: d)
            draft?.hour = c.hour ?? 0
            draft?.minute = c.minute ?? 0
        }
    }

    /// 今天 15:00 / 明天 08:00 / 12月20日 周日 09:30
    nonisolated static func label(_ d: Date, now: Date = .now) -> String {
        let cal = Calendar.current
        let time = d.formatted(date: .omitted, time: .shortened)
        if cal.isDate(d, inSameDayAs: now) { return "今天 " + time }
        if let t = cal.date(byAdding: .day, value: 1, to: now), cal.isDate(d, inSameDayAs: t) { return "明天 " + time }
        if let t = cal.date(byAdding: .day, value: 2, to: now), cal.isDate(d, inSameDayAs: t) { return "后天 " + time }
        let year = cal.component(.year, from: d) == cal.component(.year, from: now)
        return d.formatted(.dateTime.year(year ? .omitted : .defaultDigits).month().day().weekday(.abbreviated)) + " " + time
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
        guard let t = a.ticket, here(b, a) != nil else { return "请回到原对话再操作" }
        guard await Notify.waiting(t) != nil else { return "已经到时间或已失效，无法取消" }
        guard let i = here(b, a), b.acts[i].gone != true else { return nil }
        Notify.revoke([t])
        Scout.remove([t])
        b.acts[i].gone = true
        b.acts[i].result = Home.restate(b.acts[i].result, "（对方在聊天里取消了）")
        save()
        return nil
    }

    /// 改时间：同一条通知换个时间重新排
    func moveTicket(_ a: Act, in b: Bubble, to date: Date, rule: Rule? = nil) async -> String? {
        guard let t = a.ticket, here(b, a) != nil else { return "请回到原对话再操作" }
        guard rule != nil || date > .now.addingTimeInterval(30), date <= Home.ticketLimit(a.name) else { return a.name == "call_back" ? "请选 30 天以内、现在以后的时间" : "请选一年以内、现在以后的时间" }
        if a.name == "call_back", isGroup { return "群聊里不能预约语音通话" }
        let c = UNUserNotificationCenter.current()
        guard let old = await Notify.waiting(t) else { return "已经到时间或已失效，无法更改" }
        guard let i = here(b, a), b.acts[i].gone != true else { return "这条已经取消了" }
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
            return "没改成：\(error.localizedDescription)"
        }
        guard let j = here(b, a) else {
            if let r = removed, r.groups.contains(where: { $0.lines.contains { $0 === b } }) {      // 改的那一会儿被删了：以删除为准
                Notify.revoke([t])
                return nil
            }
            // 改的那一会儿切走了：存不上，换回原来那条
            if let before { Scout.add(before) }
            if rule == nil { try? await c.add(old) } else { try? await Notify.place(old.content, id: t, at: date, rule: Rule(old)) }
            return "请回到原对话再操作"
        }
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
