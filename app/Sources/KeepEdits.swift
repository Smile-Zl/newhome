import SwiftUI

/// 编辑页：改过还没存的，往下拉不直接关；点「取消」先问一句要不要放弃
struct KeepEdits: ViewModifier {
    let dirty: Bool
    @Binding var leaving: Bool
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            .interactiveDismissDisabled(dirty)
            .confirmationDialog("放弃更改？", isPresented: $leaving, titleVisibility: .visible) {
                Button("放弃更改", role: .destructive) { dismiss() }
                Button("继续编辑", role: .cancel) {}
            }
    }
}
