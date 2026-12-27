import Intents
import SwiftUI
import UserNotifications

/// 通知：
/// - App 在后台时 AI 回完了：像聊天软件一样，用那个 AI 的头像和名字发一条（通信通知）
/// - AI 帮她定的「几点提醒我」：到点发一条，要紧的标成限时通知，专注模式下也能弹出来
@MainActor enum Notify {
    static var replies: Bool {
        get { UserDefaults.standard.object(forKey: "notify.replies") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "notify.replies") }
    }

    static func allowed() async -> Bool {
        let s = await UNUserNotificationCenter.current().notificationSettings()
        return s.authorizationStatus == .authorized || s.authorizationStatus == .provisional
    }

    /// 问一次要不要通知（只在她在用的时候问）
    @discardableResult static func ask() async -> Bool {
        if await allowed() { return true }
        return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    /// 头像画成图：emoji 或者名字头一个字，底色是强调色
    static func face(_ m: Mind, tint: String) -> INImage? {
        let s = m.avatar.flatMap { $0.hasPrefix("pic:") || $0.hasPrefix("#") ? nil : $0 } ?? String(m.name.prefix(1))
        let size = CGSize(width: 120, height: 120)
        let img = UIGraphicsImageRenderer(size: size).image { _ in
            UIColor(Color(hex: tint)).setFill()
            UIBezierPath(ovalIn: CGRect(origin: .zero, size: size)).fill()
            let a: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 56, weight: .semibold), .foregroundColor: UIColor.white]
            let t = NSAttributedString(string: s, attributes: a), b = t.size()
            t.draw(at: CGPoint(x: (size.width - b.width) / 2, y: (size.height - b.height) / 2))
        }
        return img.pngData().map { INImage(imageData: $0) }
    }

    /// 包成「某某发来消息」的样子；系统不认就原样发
    static func styled(_ c: UNMutableNotificationContent, from m: Mind, chat: String, tint: String) async -> UNNotificationContent {
        let me = INPerson(personHandle: INPersonHandle(value: m.id, type: .unknown), nameComponents: nil, displayName: m.name, image: face(m, tint: tint), contactIdentifier: nil, customIdentifier: m.id)
        let intent = INSendMessageIntent(recipients: nil, outgoingMessageType: .outgoingMessageText, content: c.body, speakableGroupName: nil, conversationIdentifier: chat, serviceName: nil, sender: me, attachments: nil)
        let i = INInteraction(intent: intent, response: nil)
        i.direction = .incoming
        try? await i.donate()
        return (try? c.updating(from: intent)) ?? c
    }

    /// AI 回完了，她不在 App 里：发一条
    static func reply(_ text: String, from m: Mind, chat: UUID, tint: String) {
        guard replies, !text.isEmpty else { return }
        Task {
            guard await allowed() else { return }
            let c = UNMutableNotificationContent()
            c.title = m.name
            c.body = text.count > 300 ? String(text.prefix(300)) + "…" : text
            c.sound = .default
            c.threadIdentifier = chat.uuidString
            c.userInfo = ["chat": chat.uuidString]
            let shown = await styled(c, from: m, chat: chat.uuidString, tint: tint)
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: shown, trigger: nil))
        }
    }

    /// 一段对话删了：给它定的、还没到点的通知一起撤掉（提醒、跟进、回聊）
    nonisolated static func drop(chat: UUID) async {
        let c = UNUserNotificationCenter.current()
        let ids = await c.pendingNotificationRequests().filter { $0.content.userInfo["chat"] as? String == chat.uuidString }.map(\.identifier)
        c.removePendingNotificationRequests(withIdentifiers: ids)
        let shown = await c.deliveredNotifications().filter { $0.request.content.userInfo["chat"] as? String == chat.uuidString }.map(\.request.identifier)
        c.removeDeliveredNotifications(withIdentifiers: shown)
    }

    /// 这段看到了：通知中心里它回完的、主动找来的那几条收掉。提醒、跟进不动
    nonisolated static func seen(chat: UUID) async {
        let c = UNUserNotificationCenter.current()
        let ids = await c.deliveredNotifications().map(\.request).filter { r in
            r.content.userInfo["chat"] as? String == chat.uuidString && (!r.identifier.hasPrefix("later.") || r.identifier.hasPrefix("later.reach."))
        }.map(\.identifier)
        if !ids.isEmpty { c.removeDeliveredNotifications(withIdentifiers: ids) }
        let soon = await c.pendingNotificationRequests().filter { $0.identifier.hasPrefix("later.reach.") && $0.content.userInfo["chat"] as? String == chat.uuidString }.map(\.identifier)      // 话已经放进对话、通知还差几秒没弹的
        if !soon.isEmpty { c.removePendingNotificationRequests(withIdentifiers: soon) }
    }

    /// 一个小程序删了：它定的还没到点的、已经弹出来的都撤
    nonisolated static func drop(app root: Int) async {
        let c = UNUserNotificationCenter.current(), head = "app.\(root)."
        c.removePendingNotificationRequests(withIdentifiers: await c.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(head) })
        c.removeDeliveredNotifications(withIdentifiers: await c.deliveredNotifications().map(\.request.identifier).filter { $0.hasPrefix(head) })
    }

    /// 小程序定的到点提醒（番茄钟、倒计时）：标题是小程序的名字
    nonisolated static func appID(_ root: Int, _ key: String) -> String { "app.\(root).\(key)" }
    /// set 排上了；muted 通知早就关着，到点响不了（刚问、刚点了不允许的不算，自己知道）；full 已经排了八条；crammed 整个 App 排满了 64 条；failed 系统没收
    enum Rung: Sendable { case set, muted, full, crammed, failed }
    nonisolated static func app(root: Int, name: String, key: String, text: String, at: Date) async -> Rung {
        let shut = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
        await ask()
        guard await allowed() else { return shut ? .muted : .set }
        let c = UNUserNotificationCenter.current()
        let all = await c.pendingNotificationRequests().map(\.identifier).filter { $0 != appID(root, key) }
        guard all.filter({ $0.hasPrefix("app.\(root).") }).count < 8 else { return .full }
        guard all.count < 64 else { return .crammed }      // 再排，系统会悄悄丢掉
        let n = UNMutableNotificationContent()
        n.title = name
        n.body = text
        n.sound = .default
        n.userInfo = ["app": root]      // 点开回到这个小应用
        n.interruptionLevel = .timeSensitive      // 计时器到点：专注模式下也该响
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: at)
        do { try await c.add(UNNotificationRequest(identifier: appID(root, key), content: n, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))) } catch { return .failed }
        return .set
    }

    /// AI 改了名字：它定好、还没到点的，标题跟着换。不然每天重复的那种会一直写着旧名字
    /// alone：没有别家也叫原来那个名字。早先定的没记是哪家，只能按名字认
    static func renamed(_ m: Mind, was: String, alone: Bool, tint: String) async {
        let c = UNUserNotificationCenter.current()
        for r in await c.pendingNotificationRequests() where r.identifier.hasPrefix("later.") && !r.identifier.hasPrefix("later.reach.") && r.content.title != m.name {
            let info = r.content.userInfo, whose = info["ai"] as? String
            guard whose == m.id || whose == nil && alone && r.content.title == was, let n = r.content.mutableCopy() as? UNMutableNotificationContent else { continue }
            n.title = m.name
            let plain = info["follow"] != nil || info["call"] != nil || info["place"] != nil      // 跟进、预约通话、到地方的是普通通知，提醒是「谁发来的」那种
            let shown = plain ? n : await styled(n, from: m, chat: info["chat"] as? String ?? "", tint: tint)
            try? await c.add(UNNotificationRequest(identifier: r.identifier, content: shown, trigger: r.trigger))
        }
    }

    /// 定时提醒
    static func later(_ text: String, at date: Date, urgent: Bool, from m: Mind?, chat: UUID?, tint: String, extra: [String: String] = [:], plain: Bool = false, rule: Rule? = nil, id: String = "later." + UUID().uuidString) async -> String? {
        guard await allowed() else { return "对方没允许 Yowo 发通知" }
        let c = UNMutableNotificationContent()
        c.title = m?.name ?? String(localized: "提醒")
        c.body = text
        c.sound = .default
        c.interruptionLevel = urgent ? .timeSensitive : .active
        if extra["call"] == nil, !id.hasPrefix("later.reach.") { c.categoryIdentifier = "remind" }      // 长按能点「晚点再提醒」「完成」（约好的通话、AI 主动发的消息不放）
        c.userInfo = extra.merging(chat.map { ["chat": $0.uuidString] } ?? [:]) { a, _ in a }      // extra 里的 call：约好的回聊，点开直接接通；chat 没有就只提醒、不跳对话
        if let m { c.userInfo["ai"] = m.id }      // 是哪家定的：改了名好找
        let shown = m == nil || plain ? c : await styled(c, from: m!, chat: chat?.uuidString ?? "", tint: tint)      // plain：普通通知，不走通信通知（不突破专注模式）
        do { try await place(shown, id: id, at: date, rule: rule) } catch { return "没定上：\(error.localizedDescription)" }
        if Task.isCancelled { revoke([id]); return "停下了" }      // 正好在排的那一下点了停下：撤回来
        return nil
    }
}

/// 点通知：回到那段对话
final class Bell: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Bell()

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let chat = (response.notification.request.content.userInfo["chat"] as? String).flatMap(UUID.init(uuidString:))
        let brief = response.notification.request.content.userInfo["brief"] as? Bool == true
        let follow = response.notification.request.content.userInfo["follow"] as? String
        let found = response.notification.request.content.userInfo["found"] != nil      // 后台查好了结果的
        let ticket = response.notification.request.identifier
        let call = response.notification.request.content.userInfo["call"] as? String
        let ai = response.notification.request.content.userInfo["ai"] as? String
        let at = response.notification.date
        let app = response.notification.request.content.userInfo["app"] as? Int
        let every = response.notification.request.content.userInfo["label"] as? String ?? Rule(response.notification.request)?.shown      // 重复的：每周五 18:00
        // 通知上直接点的动作：不打开 App
        switch response.actionIdentifier {
        case "done":      // 跟进的：首页「正在跟进」里也不留了。后台已经查好、还没放进对话的，先放进去：通知里只露得出前面一截
            nonisolated(unsafe) let finish = done
            Task { @MainActor in
                Home.shared?.landFollows()
                Scout.remove([ticket])
                Home.shared?.flush()
                finish()
            }
            return
        case "snooze10": Notify.snooze(response.notification.request, minutes: 10, done: done); return
        case "snooze60": Notify.snooze(response.notification.request, minutes: 60, done: done); return
        default: break
        }
        let tapped = Date.now, somewhere = call != nil || app != nil || brief || found || follow != nil || chat != nil
        let go: @MainActor @Sendable () -> Void = {
            if let call { Home.shared?.calledBack(call, chat: chat, ai: ai, at: at, tapped: tapped); return }      // 点了约好的回聊：直接接通
            if let app, let u = URL(string: "newhome://app/\(app)") { Home.shared?.open(u); return }      // 小应用定的（番茄钟到点）：回到那个小应用
            if brief { Home.shared?.morning(); return }      // 点了「今天的简报」
            if Scout.found(ticket) != nil { Home.shared?.foundFollow(ticket, chat: chat); return }      // 后台已经查好了：直接给结果
            if found, let chat, let h = Home.shared, h.entries.contains(where: { $0.id == chat }) { h.open(chat); h.goChat += 1; return }      // 结果已经放进那段对话了：去看就行，不再办一遍
            if let follow { Scout.remove([ticket]); Home.shared?.followed(follow, chat: chat, every: every, ai: ai, at: at); return }      // 点了「帮我盯着」的
            if let chat, let h = Home.shared, h.entries.contains(where: { $0.id == chat }) { h.open(chat); h.goChat += 1 }
        }
        if somewhere { Task { @MainActor in Home.shared?.whenFree(go) } }      // 正打着电话、正改着东西：换了对话电话就断了、改的字就没了，完了再去
        done()
    }

    /// 在 App 里的时候：提醒照样弹，AI 的回复不弹（对方看得见）；主动消息到的时候正看着那段，也不弹
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent n: UNNotification, withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        let id = n.request.identifier
        if id.hasPrefix("later.reach."), let chat = n.request.content.userInfo["chat"] as? String, chat == Seen.chat { done([]); return }
        done(id.hasPrefix("later.") || id.hasPrefix("app.") || id == "brief.daily" ? [.banner, .sound, .list] : [])      // app.：小应用定的到点提醒（番茄钟），开着 App 也要响
    }
}

/// 现在屏幕上开着的是哪段聊天（通知那边要看，不在主线程上）
enum Seen {
    nonisolated(unsafe) static var chat: String?
}

extension Home {
    /// 工具 remind_at：几点提醒对方
    func remindAt(_ d: [String: Any], ticket: String) async -> String {
        let text = (d["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "没写提醒什么" }
        guard let w = Phone.when(d["at"] as? String ?? ""), !w.allDay else { return "时间写成 2026-12-08 15:00 这样，要具体到几点几分" }
        if let bad = Rhythm.wrong(d) { return bad }
        let rule = Rule(d, at: w.date)
        guard rule != nil || w.date > .now else { return "这个时间已经过了" }      // 重复的：今天的点过了，从下一次起
        guard w.date < .now.addingTimeInterval(366 * 86_400) else { return "只能定一年以内的" }
        let chat = id, who = speaker ?? mind, tint = paintHex(\.accent)      // 等她点允许的时候可能换了对话：先记下
        await Notify.ask()
        guard !Task.isCancelled else { return "停下了" }
        guard rule != nil || w.date > .now.addingTimeInterval(5) else { return "这个时间已经过了" }
        let urgent = d["urgent"] as? Bool ?? false
        let sensitive = await UNUserNotificationCenter.current().notificationSettings().timeSensitiveSetting == .enabled
        let kept = String(text.prefix(200))
        let short = kept == text ? "" : "（通知只放得下 200 字，后面的没放进去，跟对方说一声）"
        if let bad = await Notify.later(kept, at: w.date, urgent: urgent, from: who, chat: chat, tint: tint, extra: rule.map { ["every": $0.kind.rawValue] } ?? [:], rule: rule, id: ticket) { return bad }
        return "定好了：\(rule?.said(from: w.date) ?? w.date.formatted(date: .abbreviated, time: .shortened)) 提醒「\(kept)」\(short)" + (urgent ? (sensitive ? "（限时通知，专注模式下也会弹出）" : "（对方关了限时通知，专注模式下可能不弹）") : "")
    }
}

/// 设置 → 聊天 里的通知开关
struct NotifySection: View {
    @AppStorage("notify.replies") private var replies = true
    @State private var status: UNAuthorizationStatus = .authorized
    @Environment(\.scenePhase) private var phase
    var body: some View {
        Section {
            Toggle("在后台接收回复完成通知", isOn: $replies)
                .onChange(of: replies) { _, on in if on { Task { await Notify.ask(); await check() } } }
            NavigationLink("已设定的提醒") { QueuedPage() }
            if replies, status == .notDetermined {
                Button("允许通知") { Task { await Notify.ask(); await check() } }
            } else if status == .denied {      // 上面那个开关关着也提：定好的提醒一样弹不出来
                Button("在系统设置中开启通知") { if let u = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(u) } }
            }
        } header: { Text("通知").head() } footer: { Text("通知会以对应 AI 的头像和名称显示。AI 为你设定的提醒不受此开关影响。").foot() }
        .task { await check() }
        .onChange(of: phase) { if phase == .active { Task { await check() } } }      // 去系统设置里开关了再回来：这页还开着，重新看一眼
    }
    private func check() async { status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus }
}
