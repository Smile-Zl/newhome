import AVFoundation
import HealthKit
import SwiftUI
import WatchConnectivity
import WatchKit

/// 手表上的新家：三页，上下翻。说一句（回复显示在表上，能朗读）、今天的事（待办能勾）、实时心率（开着的时候 AI 看得到现在的心率）。
/// 自己不存东西、不连网：都是问配对的 iPhone 上的新家，回什么显示什么。两头说的话见手机那边的 Wrist.swift
@main struct NewhomeWatch: App {
    @State private var link = Link()
    @State private var heart = Heart()
    @State private var page = WatchShop.page.flatMap { ["ask", "today", "heart"].contains($0) ? $0 : nil } ?? "ask"

    var body: some Scene {
        WindowGroup {
            NavigationStack {      // 只在最外面套一层：三页各套一层的话，带按钮的那页（今天）一出来就闪退（系统的两条标题栏抢同一个标题）
                TabView(selection: $page) {
                    AskPage().tag("ask")
                    TodayPage().tag("today")
                    HeartPage().tag("heart")
                }
                .tabViewStyle(.verticalPage)
            }
            .task {      // 自动测试：来回翻几遍，看会不会闪退
                guard WatchShop.page == "flip" else { return }
                for _ in 0..<3 { for p in ["ask", "today", "heart", "today"] { withAnimation { page = p }; try? await Task.sleep(for: .seconds(1)) } }
            }
            .environment(link)
            .environment(heart)
        }
    }
}

/// 商店截图用：带着「-shop 哪一页」打开时摆上写好的内容。只有测试用的那一版认，打出去的包里不认
nonisolated enum WatchShop {
#if DEBUG
    static let page: String? = {
        let a = ProcessInfo.processInfo.arguments
        return a.firstIndex(of: "-shop").flatMap { a.dropFirst($0 + 1).first }
    }()
#else
    static let page: String? = nil
#endif
    static func l(_ zh: String, _ en: String) -> String { Bundle.main.preferredLocalizations.first?.hasPrefix("zh") == true ? zh : en }
    static var said: (String, String) { (l("明天要带伞吗", "Do I need an umbrella tomorrow?"), l("要带。下午有小雨，十三度左右。", "Yes. Light rain in the afternoon, around 55°F.")) }
    static var day: Day {
        Day(title: l("今天", "Today"), rows: [Row(id: "1", kind: "todo", time: l("14:00", "2:00 PM"), title: l("交初稿", "Submit first draft"), done: false, late: false),
                                             Row(id: "2", kind: "remind", time: l("17:30", "5:30 PM"), title: l("去取快递", "Pick up package"), done: false, late: false),
                                             Row(id: "3", kind: "remind", time: l("20:00", "8:00 PM"), title: l("给妈妈打电话", "Call Mom"), done: false, late: false)])
    }
}

// MARK: 跟手机之间那条线

@Observable final class Link: NSObject, WCSessionDelegate {
    var reachable = false
    var answers: [String: String] = [:]      // 手机回过来的：哪一问 → 回复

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

    /// 手机回复好了发过来的（当时连着）
    nonisolated func session(_ s: WCSession, didReceiveMessage m: [String: Any]) { took(m) }
    /// 当时没连上、排着队后来送到的
    nonisolated func session(_ s: WCSession, didReceiveUserInfo m: [String: Any] = [:]) { took(m) }

    nonisolated private func took(_ m: [String: Any]) {
        guard let a = m["answer"] as? String, let id = m["for"] as? String else { return }
        Task { @MainActor in self.answers[id] = a }
    }

    /// 发一句给手机，等它回。read：从回来的字典里取出要的东西（在系统的线程上取，取成能带回来的值）。没送到是 nil
    func send<T: Sendable>(_ message: [String: Any], _ read: @escaping @Sendable ([String: Any]) -> T?) async -> T? {
        guard WCSession.default.activationState == .activated else { return nil }
        return await withCheckedContinuation { (c: CheckedContinuation<T?, Never>) in
            // 这两个回调系统在别的线程上叫：写明不跟着主线程
            WCSession.default.sendMessage(message, replyHandler: { @Sendable r in c.resume(returning: read(r)) }, errorHandler: { @Sendable _ in c.resume(returning: nil) })
        }
    }
}

// MARK: 说一句

/// 手机对一问的头一个回话：已经有回复了，还是收到了正在回
nonisolated enum Got: Sendable, Equatable {
    case answer(String), working

    static func read(_ m: [String: Any]) -> Got? {
        if let a = m["answer"] as? String { return .answer(a) }
        return m["got"] != nil || m["wait"] != nil ? .working : nil
    }
}

struct AskPage: View {
    @Environment(Link.self) private var link
    @State private var text = ""
    @State private var asked = ""
    @State private var answer = ""
    @State private var note = ""
    @State private var failed: (text: String, id: String, at: Date)?      // 没送到的那句：两分钟里原样再发就用同一个编号，手机其实收到了的不会问两遍
    @State private var waiting = ""      // 正在等的那一问的编号；空的是没在等
    @State private var voice = AVSpeechSynthesizer()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                TextField("发消息", text: $text).onSubmit(ask)      // 点一下出来听写、手写、键盘
                if !asked.isEmpty { Text(asked).font(.footnote).foregroundStyle(.secondary) }
                if !waiting.isEmpty {
                    HStack(spacing: 8) { ProgressView(); Text("正在回复") }.font(.footnote).foregroundStyle(.secondary)
                }
                if !answer.isEmpty {
                    Text(answer)
                    Button("朗读", systemImage: "speaker.wave.2") { speak() }
                }
                if !note.isEmpty {
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                } else if !link.reachable, waiting.isEmpty, WatchShop.page == nil {
                    Text("无法连接 iPhone。请将 iPhone 放在附近。").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .scenePadding(.horizontal)      // 不留的话字贴着边，圆角屏会切掉
        }
        .onAppear { if WatchShop.page != nil { (asked, answer) = WatchShop.said } }
        .navigationTitle("Yowo")
    }

    private func ask() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, waiting.isEmpty else { return }
        let id = failed.flatMap { $0.text == t && Date.now.timeIntervalSince($0.at) < 120 ? $0.id : nil } ?? UUID().uuidString
        failed = nil
        link.answers[id] = nil      // 用同一个编号再问的：上回的原因不当成这回的答案（真答成过的，手机会马上再给一遍）
        (asked, text, answer, note, waiting) = (t, "", "", "", id)
        voice.stopSpeaking(at: .immediate)
        Task {
            let first = await link.send(["ask": t, "id": id], Got.read)
            guard waiting == id else { return }
            switch first {
            case .answer(let a): show(a)
            case .working: await wait(id)
            case nil:      // 没送到：话放回输入框，好再发一次
                failed = (t, id, .now)
                (text, asked, waiting, note) = (t, "", "", String(localized: "发送失败。请将 iPhone 放在附近后重试。"))
                WKInterfaceDevice.current().play(.failure)
            }
        }
    }

    /// 手机说收到了：等它把回复发过来。每十秒自己再去要一次，免得那一条没送到
    private func wait(_ id: String) async {
        for i in 0..<150 {
            if let a = link.answers[id] { show(a); return }
            try? await Task.sleep(for: .seconds(1))
            guard waiting == id else { return }
            if i % 10 == 9, case .answer(let a) = await link.send(["result": id], Got.read) { show(a); return }
        }
        guard waiting == id else { return }
        if let a = link.answers[id] { show(a); return }      // 最后一刻到的
        failed = (asked, id, .now)      // 话放回输入框：原样再发用同一个编号，手机其实答完了的不会问两遍
        (text, asked, waiting, note) = (asked, "", "", String(localized: "等待回复超时，请稍后重试。"))
        WKInterfaceDevice.current().play(.failure)
    }

    private func show(_ a: String) {
        (answer, waiting, note) = (a, "", "")
        WKInterfaceDevice.current().play(.notification)
    }

    private func speak() {
        if voice.isSpeaking { voice.stopSpeaking(at: .immediate); return }
        let u = AVSpeechUtterance(string: answer)
        u.voice = AVSpeechSynthesisVoice(language: AskPage.tongue(answer))
        voice.speak(u)
    }

    /// 照这段字是哪种语言念：有假名是日文、有谚文是韩文、有汉字是中文；别的照手表上设的语言，手表是中文的就用英文
    nonisolated static func tongue(_ s: String) -> String {
        let u = s.unicodeScalars
        if u.contains(where: { (0x3040...0x30FF).contains($0.value) }) { return "ja-JP" }
        if u.contains(where: { (0xAC00...0xD7AF).contains($0.value) }) { return "ko-KR" }
        if u.contains(where: { (0x3400...0x9FFF).contains($0.value) }) { return "zh-CN" }
        let mine = AVSpeechSynthesisVoice.currentLanguageCode()
        return ["zh", "ja", "ko", "yue"].contains { mine.hasPrefix($0) } ? "en-US" : mine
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
    var events = true      // 手机上给没给日历的权限
    var todos = true       // 给没给提醒事项的权限
    var still: [String]? = nil      // 表上勾掉的那几条，手机上还在、还是做完的有哪些（早先的手机版本不说）

    static func read(_ m: [String: Any]) -> Day? {
        guard let items = m["items"] as? [[String: Any]] else { return nil }
        let rows = items.compactMap { i -> Row? in
            guard let id = i["id"] as? String, let title = i["title"] as? String else { return nil }
            return Row(id: id, kind: i["kind"] as? String ?? "event", time: i["time"] as? String ?? "", title: title, done: i["done"] as? Bool ?? false, late: i["late"] as? Bool ?? false)
        }
        return Day(title: m["title"] as? String ?? "", rows: rows, events: m["events"] as? Bool ?? true, todos: m["todos"] as? Bool ?? true, still: m["still"] as? [String])
    }

    /// 新读来的一份，接上刚在表上勾掉的（手机那边没做完的列表里已经没有它们了）。换了一天、或者提醒事项的权限收回了，就不留
    /// asked：问的时候表上勾着哪几条。问完才勾的，手机没答到，照样留着
    func merged(into old: Day, asked: [String]) -> Day {
        guard old.title == title, todos else { return self }
        let kept = old.rows.filter { o in o.kind == "todo" && o.done && !rows.contains { $0.id == o.id } && (still?.contains(o.id) != false || !asked.contains(o.id)) }
        return Day(title: title, rows: rows + kept, events: events, todos: todos)
    }

    /// 列表下面那句说明；没什么要说的是 nil
    var hint: String? {
        if !events, !todos { return String(localized: "请在 iPhone 的 Yowo 首页允许访问日历和提醒事项") }
        if rows.isEmpty { return events ? (todos ? String(localized: "今天没有日程") : String(localized: "今天没有日程（未允许访问提醒事项）")) : String(localized: "今天没有日程（未允许访问日历）") }
        return events ? (todos ? nil : String(localized: "未允许访问提醒事项，此处仅显示日程")) : String(localized: "未允许访问日历，此处仅显示待办")
    }
}

struct TodayPage: View {
    @Environment(Link.self) private var link
    @Environment(\.scenePhase) private var phase
    @State private var day = Day()
    @State private var loaded = false
    @State private var at = Date.distantPast      // 手上这份是什么时候读的
    @State private var failed = false
    @State private var round = 0      // 第几次读：晚回来的旧结果不要
    @State private var sending: Set<String> = []      // 正在勾的那几条：没回来之前不让再点

    var body: some View {
        List {
            ForEach(day.rows) { r in row(r) }
            if loaded {
                if let h = day.hint { Text(h).font(.footnote).foregroundStyle(.secondary) }
            }
            if failed || !loaded { Text(failed ? "未能读取。请将 iPhone 放在附近，然后轻点右上角的刷新。" : "正在读取").font(.footnote).foregroundStyle(.secondary) }
        }
        .navigationTitle(day.title.isEmpty ? String(localized: "今天") : day.title)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("刷新", systemImage: "arrow.clockwise") { Task { await load(byHand: true) } } } }
        .task(id: phase) {      // 抬腕看一眼就取一次；一直亮着的，两分钟再取：手机上改过、过了零点都跟着
            guard phase == .active || !loaded else { return }
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(120))
            }
        }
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
            .disabled(sending.contains(r.id))
            .accessibilityLabel(r.done ? String(localized: "已完成，\(r.title)") : String(localized: "待办，\(r.title)"))
        } else {
            VStack(alignment: .leading, spacing: 1) {
                Text(r.title).lineLimit(2)
                Text(r.time).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    /// byHand：自己点的刷新。没读到要说一声；到点自己读的，手上有今天的那份就不打扰
    private func load(byHand: Bool = false) async {
        if WatchShop.page != nil { (day, loaded, failed, at) = (WatchShop.day, true, false, .now); return }
        round += 1
        let mine = round
        let asked = day.rows.filter { $0.kind == "todo" && $0.done }.map(\.id)
        let d = await link.send(["today": true, "kept": asked], Day.read)
        guard mine == round else { return }
        guard let d else {      // 连不上手机：今天的那份留着；昨天的收掉，不当成今天的
            if !Calendar.current.isDateInToday(at) { (day, loaded) = (Day(), false) }
            failed = byHand || !loaded
            return
        }
        (day, loaded, failed, at) = (d.merged(into: day, asked: asked), true, false, .now)
    }

    /// 按编号找：中间可能刷新过
    private func mark(_ id: String, _ done: Bool) {
        if let i = day.rows.firstIndex(where: { $0.id == id }) { day.rows[i].done = done }
    }

    private func toggle(_ r: Row) {
        guard !sending.contains(r.id) else { return }
        sending.insert(r.id)
        let on = !r.done
        round += 1      // 正在路上的那次刷新不要了：它可能已经不带这一条，晚到会把它抹掉
        mark(r.id, on)      // 先画上，没成再改回来。这会儿刷新到了，做完的这条也留得住
        Task {
            let ok = await link.send(["done": r.id, "on": on]) { $0["ok"] as? Bool } ?? false
            sending.remove(r.id)
            mark(r.id, ok ? on : !on)
            WKInterfaceDevice.current().play(ok ? .success : .failure)
        }
    }
}

// MARK: 实时心率

/// 开着的时候，手表像运动时那样一直测心率，每五秒把最新的一个数发给手机，AI 问到心率时看得到。
/// 关掉就停、告诉手机不测了，不保存成一次运动记录
@Observable final class Heart: NSObject, HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    var on = false
    var bpm = 0
    var note = ""
    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var sent = Date.distantPast
    private var heard = Date.distantPast      // 最近一次测到是什么时候
    private var round = 0      // 第几次开：上一次留下的回调、等待都不算数

    func start() async {
        guard HKHealthStore.isHealthDataAvailable() else { note = String(localized: "此手表无法读取健康数据"); return }
        await close()
        let mine = round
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
            (session, builder) = (s, b)      // 先记下：下面哪一步没成都收得干净
            s.startActivity(with: .now)
            try await b.beginCollection(at: .now)
            guard mine == round else { return }
            (on, bpm, note) = (true, 0, "")
        } catch {
            guard mine == round else { return }
            await close()
            note = String(localized: "未能开启。如果正在进行体能训练，请先结束，并确认已在 iPhone 的「健康」中允许 Yowo 读取心率。")
            return
        }
        // 开了一阵还没有数：多半是没允许读心率（系统不告诉我们拒没拒），或者没戴好
        Task {
            try? await Task.sleep(for: .seconds(45))
            guard mine == round, on, bpm == 0 else { return }
            await close()
            note = String(localized: "未能读取心率，已关闭。请确认已佩戴好手表，并在 iPhone 的「健康」中允许 Yowo 读取心率。")
        }
        Task {      // 一分半没有新的（表摘下来了）：不挂着旧的那个数
            while mine == round, on {
                try? await Task.sleep(for: .seconds(15))
                if mine == round, on, bpm > 0, Date.now.timeIntervalSince(heard) > 90 { bpm = 0 }
            }
        }
    }

    func stop() async {
        await close()
        note = ""
    }

    /// 收干净：先不再往外发，再停测量、丢掉这次记录，最后告诉手机不测了
    private func close() async {
        round += 1
        let (s, b, was) = (session, builder, on)
        (session, builder, on, bpm) = (nil, nil, false, 0)
        s?.end()
        if let b {
            try? await b.endCollection(at: .now)
            b.discardWorkout()      // 不留运动记录
        }
        if was, WCSession.default.isReachable { WCSession.default.sendMessage(["hr": 0], replyHandler: nil, errorHandler: nil) }
    }

    private func took(_ v: Int) {
        guard on else { return }
        (bpm, heard) = (v, .now)
        guard Date.now.timeIntervalSince(sent) >= 5, WCSession.default.isReachable else { return }
        sent = .now
        WCSession.default.sendMessage(["hr": v], replyHandler: nil, errorHandler: nil)
    }

    /// 是不是现在这一次的（上一次的回调晚到了不理）
    private func current(_ key: ObjectIdentifier) -> Bool {
        session.map(ObjectIdentifier.init) == key || builder.map(ObjectIdentifier.init) == key
    }

    nonisolated func workoutSession(_ s: HKWorkoutSession, didChangeTo to: HKWorkoutSessionState, from: HKWorkoutSessionState, date: Date) {
        guard to == .ended || to == .stopped else { return }      // 不是我们关的却停了：别的 App 开始了体能训练
        let key = ObjectIdentifier(s)
        Task { @MainActor in
            guard self.current(key) else { return }
            await self.close()
            self.note = String(localized: "心率测量已停止。")
        }
    }

    nonisolated func workoutSession(_ s: HKWorkoutSession, didFailWithError error: Error) {
        let key = ObjectIdentifier(s)
        Task { @MainActor in
            guard self.current(key) else { return }
            await self.close()
            self.note = String(localized: "心率测量已中断，请重新开启。")
        }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ b: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(_ b: HKLiveWorkoutBuilder, didCollectDataOf types: Set<HKSampleType>) {
        let rate = HKQuantityType(.heartRate)
        guard types.contains(rate), let q = b.statistics(for: rate)?.mostRecentQuantity() else { return }
        let v = Int(q.doubleValue(for: HKUnit.count().unitDivided(by: .minute())).rounded())
        let key = ObjectIdentifier(b)
        Task { @MainActor in if self.current(key) { self.took(v) } }
    }
}

struct HeartPage: View {
    @Environment(Heart.self) private var heart
    @State private var working = false

    var body: some View {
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
                    if heart.bpm > 0 {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("\(heart.bpm)").font(.system(.largeTitle, design: .rounded).weight(.semibold)).monospacedDigit()
                            Text("次/分").font(.footnote).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    } else {
                        HStack(spacing: 8) { ProgressView(); Text("正在测量") }.font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Text(heart.note.isEmpty ? String(localized: "开启后，Apple Watch 将持续测量心率，AI 可以了解你当前的心率。这会消耗更多电量；关闭后不保存体能训练记录。") : heart.note)
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .scenePadding(.horizontal)
        }
        .onAppear { if WatchShop.page != nil { (heart.on, heart.bpm) = (true, 68) } }
        .navigationTitle("心率")
    }
}
