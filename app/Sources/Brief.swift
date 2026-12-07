import SwiftUI
import UserNotifications

/// 早间简报：每天她定的时间弹一条通知，点开 AI 就帮她看今天（天气、日程、待办、要注意的）。
/// 不要服务器：到点由系统发通知，点开才开始问 AI（不在后台偷偷花她的钱）
enum Brief {
    static let id = "brief.daily"
    static var on: Bool {
        get { UserDefaults.standard.bool(forKey: "brief.on") }
        set { UserDefaults.standard.set(newValue, forKey: "brief.on") }
    }
    static var minutes: Int {      // 一天里的第几分钟，默认 8:00
        get { UserDefaults.standard.object(forKey: "brief.at") as? Int ?? 8 * 60 }
        set { UserDefaults.standard.set(newValue, forKey: "brief.at") }
    }

    /// 按开关和时间重排每天那条通知
    @discardableResult static func schedule() async -> Bool {
        let c = UNUserNotificationCenter.current()
        c.removePendingNotificationRequests(withIdentifiers: [id])
        guard on else { return true }
        let n = UNMutableNotificationContent()
        n.title = "今天的简报"
        n.body = "点开，让 AI 帮你看看今天的天气、日程和待办。"
        n.sound = .default
        n.userInfo = ["brief": true]
        let t = UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: minutes / 60, minute: minutes % 60), repeats: true)
        do { try await c.add(UNNotificationRequest(identifier: id, content: n, trigger: t)); return true } catch { return false }
    }

    static let ask = "〔今天的简报〕帮我看看今天：天气（我在哪你记得就直接查，不知道就问我）、今天的日程和待办、有什么要提前准备或者注意的。简短一点，像早上随口跟我说那样，最后一句问问我今天有没有要你帮忙盯着的事。"
}

extension Home {
    /// 点开简报通知、或者在设置里点「现在试一下」：开一段新的，替她问一句
    func morning() {
        guard mind != nil else { choosing = true; return }
        if !bubbles.isEmpty { fresh() }
        playing = nil
        goChat += 1
        _ = say(Brief.ask, quick: true)
    }
}

extension Home {
    /// 工具 follow_up：她让它「帮我盯着」的事，到点发通知；她点开，它接着去查、去跟进
    func followUp(_ d: [String: Any]) async -> String {
        let about = (d["about"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !about.isEmpty else { return "没写要盯什么" }
        guard let w = Phone.when(d["at"] as? String ?? ""), !w.allDay else { return "时间写成 2026-12-08 15:00 这样，要具体到几点几分" }
        guard w.date > .now, w.date < .now.addingTimeInterval(366 * 86_400) else { return "时间要在现在到一年以内" }
        await Notify.ask()
        guard await Notify.allowed() else { return "对方没允许新家发通知" }
        guard w.date > .now.addingTimeInterval(5) else { return "这个时间已经过了" }      // 等她点允许的时候可能过了点
        let n = UNMutableNotificationContent()
        n.title = (speaker ?? mind)?.name ?? "跟进"
        n.body = "到时间了：" + String(about.prefix(120)) + "。点开我接着帮你看。"
        n.sound = .default
        n.userInfo = ["chat": id.uuidString, "follow": String(about.prefix(300))]
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: w.date)
        do { try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "later.follow." + UUID().uuidString, content: n, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))) }
        catch { return "没定上" }
        return "记下了：\(w.date.formatted(date: .abbreviated, time: .shortened)) 提醒对方，对方点开后你接着跟进「\(about)」"
    }

    /// 她点开了跟进的通知：回到那段对话，替她问一句
    func followed(_ about: String, chat: UUID?) {
        if let chat, entries.contains(where: { $0.id == chat }) { open(chat) }
        else if !bubbles.isEmpty { fresh() }      // 原来那段对话删了：开一段新的，不混进眼前这段
        playing = nil
        goChat += 1
        guard mind != nil else { return }
        _ = say("〔跟进〕你之前说到时间帮我盯着：" + about + "。现在帮我看看怎么样了。", quick: true)
    }
}

/// 设置 → 聊天 里
struct BriefSection: View {
    @Environment(Home.self) private var home
    @AppStorage("brief.on") private var on = false
    @AppStorage("brief.at") private var at = 8 * 60
    @State private var denied = false

    var body: some View {
        Section {
            Toggle("早间简报", isOn: $on)
                .onChange(of: on) { _, v in
                    Task {
                        if v { await Notify.ask(); if !(await Notify.allowed()) { on = false; denied = true; return } }
                        denied = false
                        if !(await Brief.schedule()) { on = false; denied = true }
                    }
                }
            if on {
                DatePicker("时间", selection: Binding {
                    Calendar.current.date(bySettingHour: at / 60, minute: at % 60, second: 0, of: .now) ?? .now
                } set: { d in
                    let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                    at = (c.hour ?? 8) * 60 + (c.minute ?? 0)
                    Task { await Brief.schedule() }
                }, displayedComponents: .hourAndMinute)
                Button("现在试一下") { home.switching = false; home.morning() }
            }
        } header: { Text("主动帮你") } footer: {
            Text(denied ? "未能开启：请在「设置 → 通知 → 新家」中允许通知后再试。" : "每天到点发一条通知，点开后 AI 会帮你看今天的天气、日程和待办。没点开就不会调用 AI，不产生费用。")
        }
    }
}
