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
                if let home, home.unsaved == 0, let go = home.jump { home.jump = nil; home.whenFree(go) }      // 改完了：这会儿再去刚才点的地方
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

/// 写代码、改文件的框：系统爱把 " 换成弯引号、把 -- 换成长横，代码就坏了。SwiftUI 没有这个开关，等框拿到光标时关掉
struct PlainKeys: ViewModifier {
    func body(content: Content) -> some View {
        content.onReceive(NotificationCenter.default.publisher(for: UITextView.textDidBeginEditingNotification)) { n in
            guard let t = n.object as? UITextView, t.smartQuotesType != .no else { return }
            (t.smartQuotesType, t.smartDashesType, t.smartInsertDeleteType) = (.no, .no, .no)
            t.reloadInputViews()
        }
    }
}

extension Home {
    /// 从通知、小组件、控制中心带去别处：正打着电话、正改着没存的东西，先不走，挂了、存好了再去
    func whenFree(_ go: @escaping @MainActor () -> Void) {
        if calling { afterCall = go } else if unsaved > 0 { jump = go } else { go() }
    }

    /// 有字数上限的框：多了只截刚放进去的那一截，后面原来的字不动
    nonisolated static func fit(_ was: String, _ now: String, _ most: Int) -> String {
        guard now.count > most else { return now }
        let a = Array(was), b = Array(now)
        guard a.count <= most else { return String(now.prefix(most)) }
        var head = 0, tail = 0
        while head < min(a.count, b.count), a[head] == b[head] { head += 1 }
        while tail < min(a.count, b.count) - head, a[a.count - 1 - tail] == b[b.count - 1 - tail] { tail += 1 }
        let fresh = b[head..<(b.count - tail)].prefix(most - head - tail)
        return String(b.prefix(head)) + String(fresh) + String(b.suffix(tail))
    }

    /// 拼音还没选字就发送、换对话：先让输入法把手里的交出来。不然框清空以后，那几个字母还会冒回来
    static func settleKeys() {
        UIApplication.shared.sendAction(#selector(UITextInput.unmarkText), to: nil, from: nil, for: nil)
    }
}
