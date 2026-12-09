import AppIntents
import SwiftUI
import WidgetKit

/// 控制中心、锁屏底部、操作按钮上的两个入口：「新建对话」「语音提问」。
/// 点了以后系统把 App 叫起来，动作在 App 里跑：先记下要去哪，App 一醒就照着走（跟点桌面小组件走的是同一条路）
enum ControlInbox {
    @MainActor static var pending: String?
    static let note = Notification.Name("app.newhome.control")

    @MainActor static func send(_ where_: String) {
        pending = where_
        NotificationCenter.default.post(name: note, object: nil)
    }
}

struct ControlChatIntent: AppIntent {
    static let title: LocalizedStringResource = "新建对话"
    static let openAppWhenRun = true
    static let isDiscoverable = false      // 快捷指令里已经有「新建对话」，这个只给控制中心用

    @MainActor func perform() async throws -> some IntentResult {
        ControlInbox.send("chat")
        return .result()
    }
}

struct ControlAskIntent: AppIntent {
    static let title: LocalizedStringResource = "语音提问"
    static let openAppWhenRun = true
    static let isDiscoverable = false

    @MainActor func perform() async throws -> some IntentResult {
        ControlInbox.send("ask")
        return .result()
    }
}

struct ChatControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.newhome.control.chat") {
            ControlWidgetButton(action: ControlChatIntent()) { Label("新建对话", systemImage: "square.and.pencil") }
        }
        .displayName("新建对话")
        .description("打开新家，开始一段新的对话。")
    }
}

struct AskControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.newhome.control.ask") {
            ControlWidgetButton(action: ControlAskIntent()) { Label("语音提问", systemImage: "mic") }
        }
        .displayName("语音提问")
        .description("打开新家并开始录音，说完发给 AI。")
    }
}
