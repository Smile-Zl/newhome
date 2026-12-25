import SwiftUI

/// 编辑页里没存的字：退到后台时留一份，App 被系统关掉后再打开同一份，接着改。存好、放弃了就删，一个礼拜没来接的也删
nonisolated struct Halfway: Codable {
    var was: [String]      // 打开时的样子
    var now: [String]      // 改到哪儿了

    private static let home = URL.cachesDirectory.appending(path: "halfway")
    private static func file(_ key: String) -> URL { home.appending(path: Preset.fingerprint(Data(key.utf8))) }

    static func keep(_ key: String, _ h: Halfway) {
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try? JSONEncoder().encode(h).write(to: file(key), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func drop(_ key: String) { try? FileManager.default.removeItem(at: file(key)) }

    /// 换上了另一份备份：同名的文档、同号的应用不是原来那个了
    static func clear() { try? FileManager.default.removeItem(at: home) }

    /// 拿走就没了
    static func take(_ key: String) -> Halfway? {
        defer { drop(key) }
        guard let d = try? Data(contentsOf: file(key)), let h = try? JSONDecoder().decode(Halfway.self, from: d), h.was.count == h.now.count else { return nil }
        return h
    }

    static func sweep() {
        for u in (try? FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            if let at = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, Date.now.timeIntervalSince(at) > 7 * 86400 { try? FileManager.default.removeItem(at: u) }
        }
    }
}

/// 编辑页：改过还没存的，往下拉不直接关；点「取消」先问一句要不要放弃；改着的时候内容被 AI 改了，存之前先问要不要覆盖
struct KeepEdits: ViewModifier {
    let dirty: Bool
    @Binding var leaving: Bool
    @Binding var clash: Bool
    let save: @MainActor () -> Void
    let key: String?           // 改的是哪一份（见 Halfway）
    let half: Halfway
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @Environment(Home.self) private var home: Home?
    @State private var counted = false

    init(dirty: Bool, leaving: Binding<Bool>, clash: Binding<Bool> = .constant(false), key: String? = nil, half: Halfway = .init(was: [], now: []), save: @escaping @MainActor () -> Void = {}) {
        (self.dirty, _leaving, _clash, self.save) = (dirty, leaving, clash, save)
        (self.key, self.half) = (key, half)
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
            .onChange(of: phase) {
                guard let key else { return }
                if phase == .background, dirty { Halfway.keep(key, half) } else if phase == .active { Halfway.drop(key) }
            }
            .onDisappear {
                count(false)
                if let key { Halfway.drop(key) }
                if let home, home.unsaved == 0, let go = home.jump { home.jump = nil; go() }      // 改完了：这会儿再去刚才点的地方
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
