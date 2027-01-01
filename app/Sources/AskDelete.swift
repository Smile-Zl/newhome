import SwiftUI

/// 删大东西前问一声：写清会一起删掉什么。删一句话那种小的不问（有撤销）
struct AskDelete<T>: ViewModifier {
    @Binding var item: T?
    let title: (T) -> String
    let message: (T) -> String
    var button = String(localized: "删除")
    let action: (T) -> Void
    @Environment(\.horizontalSizeClass) private var width

    func body(content: Content) -> some View {
        let on = Binding { item != nil } set: { if !$0 { item = nil } }
        // iPad 上整页挂的操作菜单会指着整页弹出来：改成屏幕中间的提示框
        if width == .regular {
            content.alert(item.map(title) ?? "", isPresented: on, presenting: item) { t in
                Button(button, role: .destructive) { withAnimation(Motion.pick(Motion.layout)) { action(t) } }
                Button("取消", role: .cancel) {}
            } message: { t in Text(message(t)) }
        } else {
            content.confirmationDialog(item.map(title) ?? "", isPresented: on, titleVisibility: .visible, presenting: item) { t in
                Button(button, role: .destructive) { withAnimation(Motion.pick(Motion.layout)) { action(t) } }
                Button("取消", role: .cancel) {}
            } message: { t in Text(message(t)) }
        }
    }
}

extension View {
    func askDelete<T>(_ item: Binding<T?>, title: @escaping (T) -> String, message: @escaping (T) -> String, button: String = String(localized: "删除"), action: @escaping (T) -> Void) -> some View {
        modifier(AskDelete(item: item, title: title, message: message, button: button, action: action))
    }
}

/// 删的时候会一起删掉什么：各处说法一样
enum DeleteNote {
    static let chat = String(localized: "对话中的所有内容都将被删除，设定的提醒、跟进和通话预约也会取消。记忆、应用和文档不受影响。删除后无法恢复。")
    static let app = String(localized: "应用的所有版本和其中的数据都将被删除，无法恢复。")
    /// 开着同步的自带应用：只从这台上拿掉
    static let synced = String(localized: "将从此设备移除应用及其中的数据。其他设备和 iCloud 中的数据会保留，再次添加此应用后将恢复。")
    /// 开着同步的、自己做的应用：几台都删
    static let everywhere = String(localized: "应用的所有版本和其中的数据都将从所有同步的设备上删除，无法恢复。")
    static let file = String(localized: "删除后无法恢复。")
    /// 开着同步的几台都删
    static let shared = String(localized: "将从所有同步的设备上删除，无法恢复。")
    /// 文档、AI 做的视频
    static func doc(_ u: URL) -> String { Sync.on && (Home.fileKinds.contains(u.pathExtension.lowercased()) || Reel.syncs(u)) ? shared : file }
    /// 资料：开着同步的几台都删
    static func paper(_ c: Carried) -> String {
        switch (Sync.on, c.used.isEmpty) {
        case (false, true): String(localized: "此资料将从 Yowo 中删除，AI 将无法再查看。")
        case (false, false): String(localized: "此资料将从 Yowo 中删除，AI 将无法再查看；已导入应用的数据不受影响。")
        case (true, true): String(localized: "将从所有同步的设备上删除，AI 将无法再查看。")
        case (true, false): String(localized: "将从所有同步的设备上删除，AI 将无法再查看；已导入应用的数据不受影响。")
        }
    }
    static let memory = String(localized: "此记忆及其历史版本都将被删除，无法恢复。")
}

extension Home {
    func deleteNote(_ t: Thing) -> String {
        if t.scene { return Sync.on && syncs(t) ? DeleteNote.shared : DeleteNote.file }
        guard Sync.on else { return DeleteNote.app }
        if preset(t).map({ Sync.apps.contains($0.name) }) == true { return DeleteNote.synced }
        return syncs(t) ? DeleteNote.everywhere : DeleteNote.app
    }
}
