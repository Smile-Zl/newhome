import SwiftUI

/// 换桌面上新家的图标：手动在 设置 → 外观 里换，也能跟 AI 说
nonisolated enum AppIcon: String, CaseIterable, Identifiable, Sendable {
    case standard = "Default", dark = "Dark", blue = "Blue", green = "Green", pink = "Pink", orange = "Orange", purple = "Purple"
    var id: String { rawValue }
    var name: String {
        switch self {
        case .standard: "默认"
        case .dark: "深色"
        case .blue: "蓝色"
        case .green: "绿色"
        case .pink: "粉色"
        case .orange: "橙色"
        case .purple: "紫色"
        }
    }
    /// 资源里的图标名；默认那个是 nil
    var file: String? { self == .standard ? nil : "AppIcon-" + rawValue }
    var preview: String { "IconPreview-" + rawValue }

    @MainActor static var current: AppIcon {
        guard let n = UIApplication.shared.alternateIconName else { return .standard }
        return allCases.first { $0.file == n } ?? .standard
    }

    /// 换上；出错回原因
    @MainActor static func use(_ icon: AppIcon) async -> String? {
        guard UIApplication.shared.supportsAlternateIcons else { return "此设备不支持更换图标" }
        guard icon != current else { return nil }
        do { try await UIApplication.shared.setAlternateIconName(icon.file); return nil }
        catch { return error.localizedDescription }
    }
}

/// 设置 → 外观 里的一排图标
struct AppIconSection: View {
    @State private var now = AppIcon.current
    @State private var trouble: String?

    var body: some View {
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 16)], spacing: 16) {
                ForEach(AppIcon.allCases) { i in
                    Button {
                        Task {
                            trouble = await AppIcon.use(i)
                            now = AppIcon.current
                        }
                    } label: {
                        VStack(spacing: 6) {
                            Image(i.preview).resizable().scaledToFit().frame(width: 60, height: 60)
                                .clipShape(.rect(cornerRadius: 14))
                                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(now == i ? Color.accentColor : Color(.separator), lineWidth: now == i ? 2.5 : 0.5) }
                            Text(i.name).font(.caption).foregroundStyle(now == i ? .primary : .secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(i.name + "图标")
                    .accessibilityAddTraits(now == i ? .isSelected : [])
                }
            }
            .padding(.vertical, 6)
        } header: { Text("App 图标") } footer: {
            Text(trouble ?? "也可以让 AI 帮你更换。")
        }
    }
}

extension Home {
    /// 工具 set_app_icon
    func setAppIcon(_ d: [String: Any]) async -> String {
        let want = (d["icon"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let i = AppIcon.allCases.first(where: { $0.rawValue.lowercased() == want.lowercased() || $0.name == want }) else {
            return "icon 只能是 " + AppIcon.allCases.map(\.rawValue).joined(separator: "、")
        }
        if let bad = await AppIcon.use(i) { return "没换成：" + bad }
        return "换好了：桌面图标现在是\(i.name)的（系统会弹一句提示）"
    }
}
