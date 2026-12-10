import AVFoundation
import HealthKit
import SwiftUI
import WatchConnectivity
import WatchKit

/// 手表上的新家：三页，上下翻。说一句（回复显示在表上，能朗读）、今天的事（待办能勾）、实时心率（开着的时候 AI 看得到现在的心率）。
/// 自己不存东西、不连网：都是问配对的 iPhone 上的新家，回什么显示什么
@main struct NewhomeWatch: App {
    @State private var link = Link()
    @State private var heart = Heart()

    var body: some Scene {
        WindowGroup {
            TabView {
                AskPage()
                TodayPage()
                HeartPage()
            }
            .tabViewStyle(.verticalPage)
            .environment(link)
            .environment(heart)
        }
    }
}

// MARK: 跟手机之间那条线

@Observable final class Link: NSObject, WCSessionDelegate {
    var reachable = false

    override init() {
        super.init()
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    nonisolated func session(_ s: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let r = s.isReachable
        Task { @MainActor in self.reachable = r }
    }

    nonisolated func sessionReachabilityDidChange(_ s: WCSession) {
        let r = s.isReachable
        Task { @MainActor in self.reachable = r }
    }

    /// 发一句给手机，等它回。read：从回来的字典里取出要的东西（在系统的线程上取，取成能带回来的值）
    func send<T: Sendable>(_ message: [String: Any], _ read: @escaping @Sendable ([String: Any]) -> T?) async -> T? {
        guard WCSession.default.activationState == .activated else { return nil }
        return await withCheckedContinuation { c in
            WCSession.default.sendMessage(message, replyHandler: { r in c.resume(returning: read(r)) }, errorHandler: { _ in c.resume(returning: nil) })
        }
    }
}

// MARK: 说一句

struct AskPage: View {
    @Environment(Link.self) private var link
    @State private var text = ""
    @State private var asked = ""
    @State private var answer = ""
    @State private var busy = false
    @State private var voice = AVSpeechSynthesizer()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("说一句", text: $text).onSubmit(ask)      // 点一下出来听写、手写、键盘
                    if !asked.isEmpty { Text(asked).font(.footnote).foregroundStyle(.secondary) }
                    if busy {
                        HStack(spacing: 8) { ProgressView(); Text("正在回复") }.font(.footnote).foregroundStyle(.secondary)
                    }
                    if !answer.isEmpty {
                        Text(answer)
                        Button("朗读", systemImage: "speaker.wave.2") { speak() }
                    }
                    if !link.reachable, !busy {
                        Text("连接不到 iPhone。请把 iPhone 放在附近。").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("新家")
        }
    }

    private func ask() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !busy else { return }
        (asked, text, answer, busy) = (t, "", "", true)
        voice.stopSpeaking(at: .immediate)
        Task {
            let a = await link.send(["ask": t]) { $0["answer"] as? String }
            answer = a ?? "没有收到回复。请确认 iPhone 在附近，并且新家已连接 AI。"
            busy = false
            WKInterfaceDevice.current().play(a == nil ? .failure : .notification)
        }
    }

    private func speak() {
        if voice.isSpeaking { voice.stopSpeaking(at: .immediate); return }
        let u = AVSpeechUtterance(string: answer)
        u.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        voice.speak(u)
    }
}

// MARK: 今天

nonisolated struct Row: Identifiable, Sendable, Equatable {
    var id: String
    var kind: String      // event 日程 / todo 待办 / remind 提醒
    var time: String
    var title: String
    var done: Bool
    var late: Bool
}

nonisolated struct Day: Sendable, Equatable {
    var title = ""
    var rows: [Row] = []
    var allowed = true      // 手机上给没给日历、提醒事项的权限

    static func read(_ m: [String: Any]) -> Day? {
        guard let items = m["items"] as? [[String: Any]] else { return nil }
        let rows = items.compactMap { i -> Row? in
            guard let id = i["id"] as? String, let title = i["title"] as? String else { return nil }
            return Row(id: id, kind: i["kind"] as? String ?? "event", time: i["time"] as? String ?? "", title: title, done: i["done"] as? Bool ?? false, late: i["late"] as? Bool ?? false)
        }
        return Day(title: m["title"] as? String ?? "", rows: rows, allowed: m["allowed"] as? Bool ?? true)
    }
}

struct TodayPage: View {
    @Environment(Link.self) private var link
    @State private var day = Day()
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(day.rows) { r in row(r) }
                if loaded, day.rows.isEmpty {
                    Text(day.allowed ? "今天没有安排" : "请在 iPhone 的新家首页允许访问日历和提醒事项").font(.footnote).foregroundStyle(.secondary)
                }
                if !loaded { Text(link.reachable ? "正在读取" : "连接不到 iPhone").font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle(day.title.isEmpty ? "今天" : day.title)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("刷新", systemImage: "arrow.clockwise") { Task { await load() } } } }
        }
        .task { await load() }
        .onChange(of: link.reachable) { _, on in if on { Task { await load() } } }
    }

    @ViewBuilder private func row(_ r: Row) -> some View {
        if r.kind == "todo" {
            Button { toggle(r) } label: {
                HStack(spacing: 8) {
                    Image(systemName: r.done ? "checkmark.circle.fill" : "circle")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(r.title).strikethrough(r.done).lineLimit(2)
                        Text(r.time).font(.caption2).foregroundStyle(r.late && !r.done ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    }
                }
            }
            .accessibilityLabel((r.done ? "已完成，" : "待办，") + r.title)
        } else {
            VStack(alignment: .leading, spacing: 1) {
                Text(r.title).lineLimit(2)
                Text(r.time).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func load() async {
        guard let d = await link.send(["today": true], Day.read) else { return }
        // 刚勾掉的先留着（手机那边没做完的列表里已经没有它了）
        let kept = day.rows.filter { old in old.done && !d.rows.contains { $0.id == old.id } }
        day = Day(title: d.title, rows: d.rows + kept, allowed: d.allowed)
        loaded = true
    }

    private func toggle(_ r: Row) {
        guard let i = day.rows.firstIndex(where: { $0.id == r.id }) else { return }
        let on = !r.done
        Task {
            let ok = await link.send(["done": r.id, "on": on]) { $0["ok"] as? Bool } ?? false
            guard ok, i < day.rows.count, day.rows[i].id == r.id else { WKInterfaceDevice.current().play(.failure); return }
            day.rows[i].done = on
            WKInterfaceDevice.current().play(.success)
        }
    }
}

// MARK: 实时心率

/// 开着的时候，手表像运动时那样一直测心率，每五秒把最新的一个数发给手机，AI 问到心率时看得到。
/// 关掉就停，不保存成一次运动记录
@Observable final class Heart: NSObject, HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    var on = false
    var bpm = 0
    var note = ""
    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var sent = Date.distantPast

    func start() async {
        guard HKHealthStore.isHealthDataAvailable() else { note = "这块手表读不了健康数据"; return }
        do {
            try await store.requestAuthorization(toShare: [HKQuantityType.workoutType()], read: [HKQuantityType(.heartRate)])
            let c = HKWorkoutConfiguration()
            c.activityType = .other
            c.locationType = .unknown
            let s = try HKWorkoutSession(healthStore: store, configuration: c)
            let b = s.associatedWorkoutBuilder()
            b.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: c)
            s.delegate = self
            b.delegate = self
            s.startActivity(with: .now)
            try await b.beginCollection(at: .now)
            (session, builder, on, note) = (s, b, true, "")
        } catch {
            (on, note) = (false, "没有开启成功。请在手表的「设置 → 健康」里允许新家读取心率。")
        }
    }

    func stop() async {
        session?.end()
        if let b = builder {
            try? await b.endCollection(at: .now)
            b.discardWorkout()      // 不留运动记录
        }
        (session, builder, on, bpm) = (nil, nil, false, 0)
    }

    private func took(_ v: Int) {
        bpm = v
        guard Date.now.timeIntervalSince(sent) >= 5, WCSession.default.isReachable else { return }
        sent = .now
        WCSession.default.sendMessage(["hr": v, "at": Date.now.timeIntervalSince1970], replyHandler: nil, errorHandler: nil)
    }

    nonisolated func workoutSession(_ s: HKWorkoutSession, didChangeTo to: HKWorkoutSessionState, from: HKWorkoutSessionState, date: Date) {}

    nonisolated func workoutSession(_ s: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in (self.on, self.note) = (false, "测心率中断了，请重新开启。") }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ b: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(_ b: HKLiveWorkoutBuilder, didCollectDataOf types: Set<HKSampleType>) {
        let rate = HKQuantityType(.heartRate)
        guard types.contains(rate), let q = b.statistics(for: rate)?.mostRecentQuantity() else { return }
        let v = Int(q.doubleValue(for: HKUnit.count().unitDivided(by: .minute())).rounded())
        Task { @MainActor in self.took(v) }
    }
}

struct HeartPage: View {
    @Environment(Heart.self) private var heart
    @State private var working = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("实时心率", isOn: Binding { heart.on } set: { on in
                        guard !working else { return }
                        working = true
                        Task {
                            if on { await heart.start() } else { await heart.stop() }
                            working = false
                        }
                    })
                    .disabled(working)
                    if heart.on {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(heart.bpm > 0 ? "\(heart.bpm)" : "--").font(.system(.largeTitle, design: .rounded).weight(.semibold)).monospacedDigit()
                            Text("次/分").font(.footnote).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Text(heart.note.isEmpty ? "开启后，手表会持续测量心率，AI 可以看到你现在的心率。会多耗一些手表电量；关闭后不保存运动记录。" : heart.note)
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("心率")
        }
    }
}
