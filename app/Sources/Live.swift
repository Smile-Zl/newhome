import ActivityKit
import SwiftUI

/// AI 回复超过 3 秒：在灵动岛和锁屏上显示谁在回复、在干什么；回完停一分钟再收起。
/// 设置 → 外观 → 桌面小组件 里能关
@MainActor enum Live {
    static var now: Activity<ReplyLive>?
    static var last: ReplyLive.ContentState?
    static var renewed = Date.distantPast
    /// 过了这时候还没续上，就是 App 被系统停了：锁屏上不再假装还在回复
    private static var stale: Date { renewed = .now; return .now.addingTimeInterval(45) }

    static var on: Bool { UserDefaults.standard.object(forKey: "live") as? Bool ?? true }
    /// 锁屏上显示回复的内容（默认不显示，只显示进度：旁人也看得见锁屏）
    static var preview: Bool { UserDefaults.standard.bool(forKey: "live.preview") }

    static func start(_ home: Home) {
        guard on, now == nil, UIApplication.shared.applicationState == .active, ActivityAuthorizationInfo().areActivitiesEnabled, let m = home.speaker ?? home.mind else { return }
        let mark = m.avatar.flatMap { $0.hasPrefix("pic:") || $0.hasPrefix("#") ? nil : $0 }
        let a = ReplyLive(name: m.name, mark: mark, tint: home.paintHex(\.accent), chat: home.id.uuidString)
        let s = state(home, done: false)
        now = try? Activity.request(attributes: a, content: ActivityContent(state: s, staleDate: stale), pushType: nil)
        last = s
    }

    static func update(_ home: Home) {
        guard let a = now else { return }
        nonisolated(unsafe) let act = a      // 系统的 Activity 没标 Sendable；只在这一个任务里用
        let s = state(home, done: false)
        guard s != last || Date.now.timeIntervalSince(renewed) > 15 else { return }
        last = s
        let until = stale
        Task { await act.update(ActivityContent(state: s, staleDate: until)) }
    }

    static func end(_ home: Home) {
        if home.bubbles.last(where: { !$0.mine })?.trouble != nil { drop(); return }
        guard let a = now else { return }
        nonisolated(unsafe) let act = a
        let s = state(home, done: true)
        now = nil
        last = nil
        Task { await act.end(ActivityContent(state: s, staleDate: nil), dismissalPolicy: .after(.now.addingTimeInterval(60))) }
    }

    /// 自己点了停、出错了：马上收起来，不写「回复了」
    static func drop() {
        guard let a = now else { return }
        nonisolated(unsafe) let act = a
        (now, last) = (nil, nil)
        Task { await act.end(nil, dismissalPolicy: .immediate) }
    }

    /// 关掉 App 时还挂着的（上回没收起来的）都收掉
    static func clear() {
        for one in Activity<ReplyLive>.activities {
            nonisolated(unsafe) let a = one
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
        now = nil
    }

    /// 关了「同时显示回复内容」：回完还留在锁屏上的那条带着字，收掉。正在回的那条下一次更新就没字了
    static func hush() {
        for one in Activity<ReplyLive>.activities where one.id != now?.id {
            nonisolated(unsafe) let a = one
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
    }

    private static func state(_ home: Home, done: Bool) -> ReplyLive.ContentState {
        let b = home.bubbles.last { !$0.mine }
        let text = !preview ? "" : b.map { home.oneLine($0.shown) } ?? ""
        let line = !preview ? "" : text.count > 80 ? "…" + String(text.suffix(80)) : text
        return ReplyLive.ContentState(doing: done ? "" : (b?.doing ?? ""), line: line, done: done, started: last?.started ?? b?.at ?? .now)
    }
}

/// 跟着「它在回复」开、更新、收
struct LiveWatch: ViewModifier {
    @Environment(Home.self) private var home
    func body(content: Content) -> some View {
        content
            .task { Live.clear() }
            .task(id: home.writing) {
                guard home.writing else { Live.end(home); return }
                // 回着的时候锁屏、切走：跟系统要点时间把这一句回完（长的还是会被系统停下，回到 App 接着）
                let lease = Lease("AI 回复")
                defer { lease.end() }
                try? await Task.sleep(for: .seconds(3))      // 一下就回完的不打扰
                guard home.writing, !Task.isCancelled else { return }
                Live.start(home)
                while home.writing, !Task.isCancelled {
                    Live.update(home)
                    try? await Task.sleep(for: .seconds(1.5))
                }
            }
    }
}
