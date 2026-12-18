import AppIntents
import EventKit
import UserNotifications

/// 不经过 AI 的系统动作：对 Siri 说一句、在快捷指令里点一下就办成。不用等模型，也不花 token。
/// 「添加待办」进系统的「提醒事项」；「定时提醒」到点由新家发一条通知

struct AddTodoIntent: AppIntent {
    static let title: LocalizedStringResource = "添加待办"
    static let description = IntentDescription("向「提醒事项」添加一条待办，可以指定提醒时间。")

    @Parameter(title: "内容", requestValueDialog: "要记录什么？")
    var text: String
    @Parameter(title: "提醒时间")
    var due: Date?

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return .result(dialog: "未收到内容") }
        if let no = await Phone.addTodo(t, due: due) { return .result(dialog: IntentDialog(stringLiteral: no)) }
        let said = due.map { String(localized: "已添加待办「\(t)」，将于 \($0.formatted(.dateTime.locale(Locale.shown).year().month().day().weekday(.abbreviated).hour().minute())) 提醒") } ?? String(localized: "已添加待办「\(t)」")      // 中文界面跟原来 Phone.stamp 一样
        return .result(dialog: IntentDialog(stringLiteral: said))
    }
}

struct RemindLaterIntent: AppIntent {
    static let title: LocalizedStringResource = "定时提醒"
    static let description = IntentDescription("到指定时间由 Yowo 发送一条提醒通知。")

    @Parameter(title: "提醒内容", requestValueDialog: "提醒内容是什么？")
    var text: String
    @Parameter(title: "时间", requestValueDialog: "要在什么时间提醒？")
    var at: Date

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return .result(dialog: "未收到提醒内容") }
        guard at > Date.now.addingTimeInterval(5) else { throw $at.needsValueError("该时间已过，请指定之后的时间") }      // 当场再问一遍，不用从头来
        guard at < Date.now.addingTimeInterval(366 * 86_400) else { return .result(dialog: "只能设置一年以内的提醒") }
        guard await Notify.allowed() else { return .result(dialog: "Yowo 尚未获得通知权限。请打开 Yowo，在「设置 → 聊天」中允许通知") }
        // 点通知回到现在这段对话（要是存过的）；没有就只提醒
        let chat = Home.shared.flatMap { h in h.entries.contains { $0.id == h.id } ? h.id : nil }
        let failed = await Notify.later(String(t.prefix(200)), at: at, urgent: false, from: nil, chat: chat, tint: "", plain: true)
        if failed != nil { return .result(dialog: "未能设置提醒，请稍后重试") }
        return .result(dialog: IntentDialog(stringLiteral: String(localized: "好的，将于 \(at.formatted(.dateTime.locale(Locale.shown).year().month().day().weekday(.abbreviated).hour().minute())) 提醒你「\(t)」")))
    }
}

extension Phone {
    /// 直接加一条待办（Siri、快捷指令用，不经过 AI）。加上了是 nil，没加上是给用户看的原因
    static func addTodo(_ title: String, due: Date?) async -> String? {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess: break
        case .notDetermined:      // 还没问过：在后台问不出来，问到了就接着加
            if await allow(.reminder) != nil { return String(localized: "Yowo 尚未获得「提醒事项」权限。请打开 Yowo，让 AI 添加一次待办并选择「允许」") }
        default: return String(localized: "Yowo 没有「提醒事项」权限。请在 iPhone 的「设置 → Yowo」中开启")
        }
        guard let into = store.defaultCalendarForNewReminders() else { return String(localized: "此设备上没有可添加待办的列表") }
        let r = EKReminder(eventStore: store)
        r.title = title
        r.calendar = into
        if let due {
            // 系统要的是公历的年月日时分（手机用别的历法也一样），截止要配上开始
            var greg = Calendar(identifier: .gregorian)
            greg.timeZone = .current
            var parts = greg.dateComponents([.year, .month, .day, .hour, .minute], from: due)
            parts.calendar = greg
            r.startDateComponents = parts
            r.dueDateComponents = parts
            r.addAlarm(EKAlarm(absoluteDate: due))      // 到点响
        }
        do { try store.save(r, commit: true) } catch { return String(localized: "未能添加待办，请稍后重试") }
        return nil
    }
}
