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
    static let chat = String(localized: "此对话中的消息、草稿、图片、语音和通话记录都将被删除，对话中设定的提醒、跟进和通话预约也将取消。记忆、应用和文档不受影响。删除后无法恢复。")
    static let app = String(localized: "此应用的所有版本、文件及应用中存储的数据都将被删除。删除后无法恢复。")
    static let file = String(localized: "此文档将从本机删除。删除后无法恢复。")
    static let memory = String(localized: "此记忆及其所有历史版本都将被删除，AI 之后不会再想起。删除后无法恢复。")
}
