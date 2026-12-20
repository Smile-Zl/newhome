import AppIntents
import SwiftUI
import WidgetKit

/// 控制中心、锁屏底部、操作按钮上的三个入口：「新建对话」「语音提问」「拍照提问」。
/// 用系统的「打开 App」动作（OpenIntent）：系统先把 App 叫到前台，动作在 App 里跑——记下要去哪，App 照着走（跟点桌面小组件是同一条路）
enum ControlTarget: String, AppEnum {
    case chat, ask, camera

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "入口")
    static let caseDisplayRepresentations: [ControlTarget: DisplayRepresentation] = [.chat: "新建对话", .ask: "语音提问", .camera: "拍照提问"]
}

enum ControlInbox {
    @MainActor static var pending: [String] = []      // 连着点了两下也不丢
    static let note = Notification.Name("app.newhome.control")

    @MainActor static func send(_ to: String) {
        pending.append(to)
        NotificationCenter.default.post(name: note, object: nil)
    }
}

struct ControlOpenIntent: OpenIntent {
    static let title: LocalizedStringResource = "打开 Yowo"
    static let isDiscoverable = false      // 快捷指令里已经有「新建对话」，这个只给控制中心用

    @Parameter(title: "入口")
    var target: ControlTarget

    init() {}
    init(_ target: ControlTarget) { self.target = target }

    @MainActor func perform() async throws -> some IntentResult {
        ControlInbox.send(target.rawValue)
        return .result()
    }
}

struct ChatControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.newhome.control.chat") {
            ControlWidgetButton(action: ControlOpenIntent(.chat)) { Label("新建对话", systemImage: "square.and.pencil") }
        }
        .displayName("新建对话")
        .description("打开 Yowo，开始一段新的对话。")
    }
}

struct AskControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.newhome.control.ask") {
            ControlWidgetButton(action: ControlOpenIntent(.ask)) { Label("语音提问", systemImage: "mic") }
        }
        .displayName("语音提问")
        .description("打开 Yowo 并开始录音，录音结束后发送给 AI。")
    }
}

struct CameraControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.newhome.control.camera") {
            ControlWidgetButton(action: ControlOpenIntent(.camera)) { Label("拍照提问", systemImage: "camera") }
        }
        .displayName("拍照提问")
        .description("打开 Yowo 并拍照，照片会放入输入框。")
    }
}
