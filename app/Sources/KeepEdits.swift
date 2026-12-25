import SwiftUI

/// 编辑页：改过还没存的，往下拉不直接关；点「取消」先问一句要不要放弃；改着的时候内容被 AI 改了，存之前先问要不要覆盖
struct KeepEdits: ViewModifier {
    let dirty: Bool
    @Binding var leaving: Bool
    @Binding var clash: Bool
    let save: @MainActor () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(Home.self) private var home: Home?
    @State private var counted = false

    init(dirty: Bool, leaving: Binding<Bool>, clash: Binding<Bool> = .constant(false), save: @escaping @MainActor () -> Void = {}) {
        (self.dirty, _leaving, _clash, self.save) = (dirty, leaving, clash, save)
    }

    /// 让 Home 知道有东西正改着没存：点通知、小组件进来的，不把这一页收掉
    private func count(_ on: Bool) {
        guard on != counted, let home else { return }
        counted = on
        home.unsaved += on ? 1 : -1
    }

    func body(content: Content) -> some View {
        content
            .interactiveDismissDisabled(dirty)
            .onChange(of: dirty) { count(dirty) }
            .onAppear { count(dirty) }      // 刚打开，或者上面盖过整页的东西、又露出来
            .onDisappear {
                count(false)
                if let home, home.unsaved == 0, home.jumpLater { home.jumpLater = false; home.goChat += 1 }      // 改完了：这会儿再去刚才点的那段对话
            }
            .confirmationDialog("放弃更改？", isPresented: $leaving, titleVisibility: .visible) {
                Button("放弃更改", role: .destructive) { dismiss() }
                Button("继续编辑", role: .cancel) {}
            }
            .alert("内容已有更新", isPresented: $clash) {
                Button("覆盖", role: .destructive) { save() }
                Button("取消", role: .cancel) {}
            } message: { Text("编辑期间内容已被更改，保存将覆盖这些更改。") }
    }
}
