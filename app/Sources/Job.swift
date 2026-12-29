import SwiftUI
import UserNotifications

/// 交给电脑的一件事：聊天里那张卡上写的。跟着那句话一起存，电脑关了、断开了，最后的样子还看得到
nonisolated struct Job: Codable, Equatable, Sendable {
    /// 电脑那头记的一步：做了什么、对着什么（怎么写成一句，见 Job.rows）
    struct Step: Codable, Equatable, Sendable { var act: String; var arg: String }
    enum State: String, Codable, Sendable { case queued, running, asking, quota, done, failed, stopped, broken }

    var id: String               // 电脑上任务的编号
    var title: String
    var phone: String            // 是跟哪台电脑配对时交的：换了电脑，编号对不上，就不再问
    var state = State.queued
    var steps: [Step] = []
    var run: String? = nil       // 现在写的是哪一回
    var after: String? = nil     // 接着上次的再做一回：等的是比它新的那一回
    var files: [String] = []
    var words: String? = nil     // 做完的总结，或者没做成的原因
    var by: String? = nil        // 哪个 AI 做的
    var took: Int? = nil         // 用了多少秒
    var plan: String? = nil      // 每天、每周、监测网页；空的是只做一次
    var ended: Bool? = nil       // 每天、每周的那种：已经停了

    /// 不会再变了：不用再问电脑
    var over: Bool { plan == nil ? [.done, .failed, .stopped, .broken].contains(state) : ended == true }

    /// 电脑那头要对方点头的一件
    struct Ask: Equatable, Sendable { var id: String; var question: String }

    /// 电脑那头回的一眼
    struct Seen: Equatable, Sendable {
        var title = ""
        var active = true
        var plan: String?
        var by: String?
        var run: String?
        var state = ""
        var quota = false
        var files: [String] = []
        var words: String?
        var took: Int?
        var steps: [Step] = []
        var ask: Ask?
        var repeats = false       // 每天、每周的
        var next: Double?         // 下一次什么时候
    }

    /// 照电脑那头的一眼，这张卡现在该是什么样
    func now(_ s: Seen) -> Job {
        var j = self
        if !s.title.isEmpty { j.title = s.title }
        (j.plan, j.by, j.ended) = (s.plan, s.by ?? by, s.active ? nil : true)
        guard let r = s.run, r != after else {      // 还没开始
            j.state = s.active ? .queued : .stopped
            return j
        }
        j.run = r
        (j.files, j.words, j.took, j.steps) = (s.files, s.words, s.took, s.steps)
        j.state = switch s.state {
        case "running": .running
        case "waiting": s.quota ? .quota : .asking
        case "done": .done
        case "cancelled": .stopped
        case "interrupted": .broken
        default: .failed
        }
        if !s.active, s.repeats || [.running, .asking, .quota].contains(j.state) { j.state = .stopped }      // 停掉了：手上那步还没收完、在等额度的，也写已停止
        return j
    }

    /// 同一张卡接着等新的一回
    func redone(after last: String?) -> Job {
        var j = self
        (j.state, j.run, j.steps, j.files, j.words, j.took, j.ended, j.after) = (.queued, nil, [], [], nil, nil, nil, last)
        return j
    }

    /// 走到了要让人知道的一步：等点头的那一件、做完的那一回。同一步只通知一次
    static func mark(_ j: Job, _ s: Seen?) -> String? {
        switch j.state {
        case .asking: return s?.ask.map { "ask " + $0.id }
        case .queued, .running, .quota: return nil
        default: return j.plan != nil && s?.repeats != true && !j.over ? nil : "end " + (j.run ?? "") + j.state.rawValue      // 盯着的网页一时没打开：还会再看，不算完
        }
    }

    /// 值得存一回：步子一直在走，不一步一存
    func moved(from old: Job) -> Bool { (state, run, files, words, plan, ended) != (old.state, old.run, old.files, old.words, old.plan, old.ended) }

    /// 步骤写成几行：连着做的同一种并成一行（读取 14 个文件），不一行行刷
    struct Line: Equatable, Sendable { var text: String; var n: Int }
    static func rows(_ steps: [Step]) -> [Line] {
        var out: [Line] = [], i = 0
        while i < steps.count {
            let s = steps[i]
            var same = [s.arg], k = i + 1
            if !["note", "say", "ask", "tool"].contains(s.act) { while k < steps.count, steps[k].act == s.act { same.append(steps[k].arg); k += 1 } }
            out.append(Line(text: words(s.act, same), n: k - i))
            i = k
        }
        return out.filter { !$0.text.isEmpty }
    }

    private static func words(_ act: String, _ args: [String]) -> String {
        let one = args.last ?? "", n = args.count, kinds = Set(args).count      // 同一个文件改了三遍，还是一个文件
        return switch act {
        case "read": kinds > 1 ? String(localized: "读取 \(kinds) 个文件") : String(localized: "读取 \(one)")
        case "write": kinds > 1 ? String(localized: "编写 \(kinds) 个文件") : String(localized: "编写 \(one)")
        case "find": String(localized: "查找文件")
        case "web": kinds > 1 ? String(localized: "查看 \(kinds) 个网页") : String(localized: "查看网页 \(one)")
        case "search": n > 1 ? String(localized: "搜索 \(n) 次") : String(localized: "搜索「\(one)」")
        case "run": n > 1 ? String(localized: "执行 \(n) 条命令") : String(localized: "执行命令：\(one)")
        case "browse": one.isEmpty ? String(localized: "操作网页") : String(localized: "操作网页 \(one)")
        case "shot": String(localized: "截取画面")
        case "mail": String(localized: "查看邮件")
        case "calendar": String(localized: "查看日历")
        case "ask": String(localized: "请求确认：\(one)")
        case "say": String(localized: "收到补充：\(one)")
        case "tool": String(localized: "使用工具：\(one)")
        default: one
        }
    }

    var status: String {
        if let plan, ended != true, ![.running, .asking].contains(state) { return plan }
        return switch state {
        case .queued: String(localized: "等待开始")
        case .running: String(localized: "进行中")
        case .asking: String(localized: "等待允许")
        case .quota: String(localized: "今日额度已用完，明天继续")
        case .done: String(localized: "已完成")
        case .failed: String(localized: "未完成")
        case .stopped: String(localized: "已停止")
        case .broken: String(localized: "已中断")
        }
    }

    /// 底下那行小字：谁做的、在哪、用了多久
    var foot: String {
        var parts = [by, String(localized: "我的电脑")].compactMap { $0 }
        if over, let took, took > 0 { parts.append(Duration.seconds(took).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide, maximumUnitCount: 1).locale(Locale.shown))) }
        return parts.joined(separator: " · ")
    }

    /// 接着聊的时候告诉 AI 后来怎样了（做完才写：一直在变的不写，前面的聊天不跟着变）。
    /// 总结里可能抄着网页、文件里的话，不直接带：它要看就用 computer_task，那一步算读了外面的东西，之后动别的先问
    var told: String {
        guard over, plan == nil else { return "" }
        let what = switch state {
        case .stopped: "对方把它停了"
        case .failed: "电脑没做完就停下了，原因用 computer_task 的 look 看"
        case .done: "电脑做完了" + (files.isEmpty ? "" : "，交了 \(files.count) 个文件，对方在聊天里那张卡上能打开") + "。做成什么样，用 computer_task 的 look 看"
        default: "电脑中途断了，这件事只做了一半"
        }
        return "\n〔后来：" + what + "〕"
    }
}

/// 聊天里那些卡共用的一份：有卡露着才问电脑，几张卡一趟问完
@Observable final class Jobs {
    static let shared = Jobs()
    private(set) var seen: [String: Job.Seen] = [:]
    private(set) var lost = false      // 这会儿连不上电脑
    @ObservationIgnored private var watching: [String: Int] = [:]
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var asked = 0               // 问过几趟
    @ObservationIgnored private var took: [String: Int] = [:]      // 每件事现在这一眼是第几趟回来的：晚到的旧结果不盖新的

    /// 刚接着开了一回：手上那一眼是上一回的，还在路上的也不算数
    func wake(_ id: String) {
        took[id] = asked
        if seen[id] != nil { seen[id]?.active = true }
    }

    /// 隔几秒再问：正在做的勤一点；等点头的慢些；等明天额度、每天每周还没到点的，半分钟
    private var pace: Double {
        let all = watching.keys.map { seen[$0] }
        if all.contains(where: { s in s.map { $0.state == "running" || $0.active && $0.plan == nil && $0.state != "waiting" } ?? true }) { return 2.5 }
        return all.contains { $0?.state == "waiting" && $0?.quota == false } ? 6 : 30
    }

    /// 卡露着的时候跟着；不露了（切走、滚出去、做完了）就不再问
    func follow(_ id: String) async {
        watching[id, default: 0] += 1
        run()
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
        watching[id] = (watching[id] ?? 1) > 1 ? (watching[id] ?? 1) - 1 : nil
        if watching.isEmpty { loop?.cancel(); loop = nil }
    }

    /// 新来一张卡就重新开始问：正歇着半分钟的，也不让它干等
    private func run() {
        loop?.cancel()
        loop = Task { [weak self] in
            var bad = 0
            while !Task.isCancelled, let self {
                let ok = await look(Array(watching.keys))
                bad = ok ? 0 : bad + 1
                try? await Task.sleep(for: .seconds(ok ? pace : min(30, 4 * Double(bad))))
            }
        }
    }

    /// 现在就去看一眼（点了允许、停了、补了一句以后）
    @discardableResult func look(_ ids: [String]) async -> Bool {
        if demo { return true }
        guard !ids.isEmpty, Backstage.paired else { return false }
        asked += 1
        let turn = asked
        do {
            guard let d = try await Backstage.call("look", ["tasks": ids]) as? [String: Any] else { return false }
            for t in d["tasks"] as? [[String: Any]] ?? [] where turn > took[t.rowID, default: 0] {
                took[t.rowID] = turn
                let now = Job.Seen(t)
                if seen[t.rowID] != now { withAnimation(Motion.pick(Motion.layout)) { seen[t.rowID] = now } }      // 卡变高变矮，下面的聊天一起慢慢让开
            }
            if lost { lost = false }
            return true
        } catch {
            if !Task.isCancelled, !lost { lost = true }
            return false
        }
    }

    /// 自动测试、截图用：摆好的几张卡，不真去问电脑
    @ObservationIgnored private(set) var demo = false
    func put(_ all: [String: Job.Seen]) { withAnimation(Motion.pick(Motion.layout)) { (seen, demo) = (all, true) } }
    /// 点开那几张假卡时，电脑本来会给的那一份
    func sample(_ id: String, _ title: String) -> [String: Any] {
        let s = seen[id] ?? Job.Seen()
        let task: [String: Any] = ["id": id, "title": title, "prompt": title, "state": s.active ? "active" : "ended", "mode": "auto", "schedule": ["kind": "once"]]
        let run: [String: Any] = ["id": s.run ?? "", "task": id, "state": s.state, "wait": s.ask == nil ? "" : "approval", "files": s.files, "summary": s.words ?? ""]
        return ["tasks": [task], "runs": [run]]
    }
}

extension Job {
    /// 电脑上的哪个 AI：命令行的写名字，自己的 API 写模型
    static func maker(_ p: [String: String]) -> String? {
        switch p["style"] {
        case "claude-code": "Claude Code"
        case "codex": "Codex"
        default: p["model"].flatMap { $0.isEmpty ? nil : Home.short($0) }
        }
    }
}

extension Job.Seen {
    @MainActor init(_ d: [String: Any]) {
        self.init()
        title = d["title"] as? String ?? ""
        active = d["state"] as? String == "active"
        let kind = (d["schedule"] as? [String: Any])?["kind"] as? String ?? ""
        repeats = kind == "daily" || kind == "weekly"
        if d["watch"] != nil || repeats { plan = Projects.when(d) }
        // 正在跑的时候，电脑把下一次记成了很远的日子占着：不当真
        if repeats, let t = (d["next_at"] as? String).flatMap(Projects.date), t < .now.addingTimeInterval(40 * 86_400) { next = t.timeIntervalSince1970 }
        by = (d["provider"] as? [String: String]).flatMap(Job.maker)
        steps = (d["steps"] as? [[String: Any]] ?? []).map { Job.Step(act: $0["act"] as? String ?? "note", arg: $0["arg"] as? String ?? "") }
        guard let r = d["run"] as? [String: Any] else { return }
        (run, state, quota) = (r["id"] as? String, r["state"] as? String ?? "", r["wait"] as? String == "quota")
        files = r["files"] as? [String] ?? []
        words = (r["summary"] as? String)?.nilIfEmpty ?? (r["error"] as? String)?.nilIfEmpty
        if let a = (r["started"] as? String).flatMap(Projects.date), let z = (r["ended"] as? String).flatMap(Projects.date), z > a { took = Int(z.timeIntervalSince(a)) }
        if let a = (d["approvals"] as? [[String: Any]])?.first, let id = a["id"] as? String {
            let q = a["detail"] as? [String: String] ?? [:]
            ask = Job.Ask(id: id, question: q["question"]?.nilIfEmpty ?? q["title"] ?? "")
        }
    }
}

/// 聊天里的一张任务卡：做到哪一步、要不要点头、做完的文件。灰底、线条图标，跟别的回执一个样
struct JobCard: View {
    @Environment(Home.self) private var home
    let bubble: Bubble
    let act: Act
    @State private var busy = false
    @State private var trouble: String?
    @State private var loading: String?      // 正在取哪个文件
    @State private var open: URL?
    @State private var detail = false
    @State private var stopping = false
    @State private var spread = false        // 没有详情页的那种，文件多的在卡上展开

    /// 在电脑上聊、收回来的那几句交的文件（见 Ferry）：不是一件任务，电脑上没有详情可看
    private var talked: Bool { act.id.hasPrefix(Ferry.card) }
    private var saved: Job { act.job ?? Job(id: "", title: "", phone: "") }
    private var here: Bool { Jobs.shared.demo || Backstage.link?.phone == saved.phone }

    var body: some View {
        let seen = saved.over ? nil : Jobs.shared.seen[saved.id]
        let job = seen.map(saved.now) ?? saved
        card(job, seen)
            .contextMenu {
                if here, !talked { Button("查看详情", systemImage: "list.bullet") { detail = true } }
                if let w = job.words { Button("复制结果", systemImage: "doc.on.doc") { UIPasteboard.general.string = w } }
                if here, !job.over { Button("停止此任务", systemImage: "stop.circle", role: .destructive) { stopping = true } }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("任务卡")
            .task(id: saved.over || !here) { if !saved.over, here { await Jobs.shared.follow(saved.id) } }
            .onChange(of: seen, initial: true) {
                if job.moved(from: saved) { home.keepJob(act, in: bubble, job) } else if seen?.ask != nil { Jobs.remember(job, chat: home.id) }      // 又问了一件：对方在卡上看到了，后台不再为它发通知
            }
            .doc($open)
            .confirmationDialog("停止此任务？", isPresented: $stopping, titleVisibility: .visible) {
                Button("停止", role: .destructive) { send("cancel", ["task": saved.id]) }
            }
            .sheet(isPresented: $detail) { JobSheet(id: saved.id, title: job.title).modifier(Follow()) }
    }

    private func card(_ job: Job, _ seen: Job.Seen?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if talked { head(job) } else { Button { detail = true } label: { head(job).contentShape(.rect) }.buttonStyle(.plain).disabled(!here) }
            steps(job)
            if job.state == .asking, let ask = seen?.ask {
                Divider().transition(AnyTransition.swap)
                JobAsk(task: saved.id, ask: ask).id(ask.id).transition(AnyTransition.swap)
            }
            results(job).transition(AnyTransition.swap)
            if let trouble { Text(trouble).font(.ui(.caption)).foregroundStyle(.red) }
            Text(note(job) ?? job.foot).font(.ui(.caption)).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: 480, alignment: .leading)
        .clipped()      // 正在长高、缩回去的时候，按钮和字不露到卡外面
        .card()
    }

    private func head(_ job: Job) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "desktopcomputer").font(.ui(.subheadline)).accessibilityHidden(true)
            Text(job.title).font(.ui(.headline)).multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            Text(job.status).font(.ui(.footnote)).foregroundStyle(.secondary).multilineTextAlignment(.trailing).contentTransition(.opacity)
        }
        .accessibilityElement(children: .combine)
    }

    /// 还在做的：最近几步，最后一步转着。做完就收起来（点开卡片看得到全部）
    @ViewBuilder private func steps(_ job: Job) -> some View {
        if [.running, .asking].contains(job.state) {
            let all = Array(Job.rows(job.steps).enumerated()), some = all.suffix(4)      // 按第几步认行：新的一步从下面进来，最早那行淡出，不是四行字一起换
            if some.isEmpty {
                line(String(localized: "正在准备"), going: true).transition(AnyTransition.swap)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(some, id: \.offset) { i, l in line(l.text, going: job.state == .running && i == all.count - 1).transition(AnyTransition.swap) }
                }
                .transition(AnyTransition.swap)
            }
        }
    }

    private func line(_ text: String, going: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Group {
                if going { ProgressView().controlSize(.mini).tint(Color.secondary).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 } } else { Image(systemName: "checkmark").font(.ui(.caption).weight(.medium)) }
            }
            .frame(width: 18)
            .accessibilityHidden(true)
            Text(text).font(.ui(.subheadline)).lineLimit(2).foregroundStyle(going ? Color.primary : Color.secondary).contentTransition(.numericText())
        }
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func results(_ job: Job) -> some View {
        let ended = [.done, .failed, .broken, .stopped].contains(job.state)
        if ended, job.files.isEmpty || job.state != .done, let w = job.words, job.state != .stopped {
            Text(Past.plain(w)).font(.ui(.subheadline)).foregroundStyle(job.state == .done ? Color.primary : Color.secondary).lineLimit(6)
        }
        if ended, !job.files.isEmpty {
            VStack(spacing: 8) {
                ForEach(job.files.prefix(spread ? job.files.count : 4), id: \.self) { f in file(f, run: job.run ?? "") }
                if job.files.count > 4, !spread {
                    Button("查看全部 \(job.files.count) 个文件") { if talked { withAnimation(Motion.pick(Motion.layout)) { spread = true } } else { detail = true } }.font(.ui(.footnote)).disabled(!talked && !here)
                }
            }
        }
        if [.failed, .broken].contains(job.state), here, job.plan == nil {
            Button("继续", systemImage: "arrow.clockwise") { again(job) }.font(.ui(.subheadline)).disabled(busy)
        }
    }

    private func file(_ name: String, run: String) -> some View {
        Button {
            loading = name
            trouble = nil
            Task {
                do { open = try await Backstage.file(run: run, name: name) } catch { trouble = Backstage.words(error) }
                loading = nil
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: Job.icon(name)).foregroundStyle(.secondary)
                Text(name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                if loading == name { ProgressView().controlSize(.small) } else { Text("打开").foregroundStyle(.secondary) }
            }
            .font(.ui(.subheadline))
            .padding(.horizontal, 12).frame(minHeight: 44)
            .background(.fill.quaternary, in: .rect(cornerRadius: 12))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(loading != nil)
        .accessibilityLabel(String(localized: "打开 \(name)"))
    }

    /// 底下那行小字换成要紧的一句：连不上、换了电脑
    private func note(_ job: Job) -> String? {
        guard !saved.over else { return nil }
        if !here { return String(localized: "已断开与此电脑的连接，进度不再更新") }
        return Jobs.shared.lost ? String(localized: "暂时无法连接电脑，任务仍会在电脑上继续") : nil
    }

    private func send(_ method: String, _ d: [String: Any]) {
        busy = true
        trouble = nil
        Task {
            do { _ = try await Backstage.call(method, d) } catch { trouble = Backstage.words(error) }
            await Jobs.shared.look([saved.id])
            busy = false
        }
    }

    /// 没做完的接着做：还是这张卡
    private func again(_ job: Job) {
        busy = true
        trouble = nil
        Task {
            do {
                let r = try await Backstage.call("say", ["task": job.id, "text": String(localized: "上次没有做完，请接着做完。")]) as? [String: Any]
                if r?["fresh"] as? Bool != false {      // 别处已经又开了一回的：接着看就行
                    Jobs.shared.wake(job.id)
                    withAnimation(Motion.pick(Motion.layout)) { home.keepJob(act, in: bubble, job.redone(after: r?["last"] as? String)) }
                }
                await Jobs.shared.look([job.id])
            } catch { trouble = Backstage.words(error) }
            busy = false
        }
    }
}

/// 电脑停下来等点头的一件：问的是什么（长的能展开看全）、允许或不允许。聊天里的卡和任务详情共用
struct JobAsk: View {
    @Environment(\.paint) private var paint
    let task: String
    let ask: Job.Ask
    @State private var busy = false
    @State private var whole = false
    @State private var trouble: String?

    var body: some View {
        let parts = Job.split(ask.question), long = parts.body.count > 280 || parts.body.filter { $0 == "\n" }.count > 7
        VStack(alignment: .leading, spacing: 12) {
            Text(parts.head).font(.ui(.subheadline))
            if !parts.body.isEmpty {
                Text(parts.body).font(.ui(.footnote).monospaced()).foregroundStyle(.secondary).lineLimit(long && !whole ? 8 : nil).textSelection(.enabled)
                if long { Button(whole ? "收起" : "显示全部") { whole.toggle() }.font(.ui(.footnote)).buttonStyle(.borderless) }
            }
            HStack(spacing: 10) {
                choice("不允许", false).buttonStyle(.bordered).tint(Color.primary)
                choice("允许", true).buttonStyle(.borderedProminent).foregroundStyle(paint.accent.contrast(RGB(r: 1, g: 1, b: 1)) > 2.4 ? Color.white : Color.black)      // 卡里的字有自己的颜色，会盖过按钮的：写明
            }
            .buttonBorderShape(.capsule).controlSize(.large)
            .disabled(busy)
            if let trouble { Text(trouble).font(.ui(.caption)).foregroundStyle(.red) }
        }
    }

    private func choice(_ name: LocalizedStringKey, _ yes: Bool) -> some View {
        Button { answer(yes) } label: { Text(name).font(.ui(.subheadline).weight(.semibold)).frame(maxWidth: .infinity) }
    }

    private func answer(_ yes: Bool) {
        busy = true
        trouble = nil
        Task {
            do { _ = try await Backstage.call("answer", ["approval": ask.id, "yes": yes]) } catch { trouble = Backstage.words(error) }
            await Jobs.shared.look([task])
            busy = false
        }
    }
}

extension Job {
    /// 电脑问的那一句：头一行是问什么（电脑那头固定的几句，界面是英文时换成英文），下面是要执行的内容
    static func split(_ q: String) -> (head: String, body: String) {
        let lines = q.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true).map(String.init)
        let head = lines.first ?? "", body = lines.count > 1 ? lines[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let known: [String: String] = ["允许在电脑上执行这条命令吗？": String(localized: "在电脑上执行此命令？"), "允许写这个文件吗？": String(localized: "写入此文件？")]
        if head == "允许吗？" { return (body, "") }
        return (known[head] ?? head, body)
    }

    static func icon(_ name: String) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "csv", "tsv", "xlsx", "xls": "tablecells"
        case "png", "jpg", "jpeg", "gif", "webp", "svg", "heic": "photo"
        case "html", "htm": "globe"
        case "mp4", "mov": "film"
        case "zip": "doc.zipper"
        case "py", "js", "ts", "swift", "go", "java", "c", "cpp", "sh", "json": "chevron.left.forwardslash.chevron.right"
        default: "doc.text"
        }
    }
}

/// 点开任务卡：每一步、全部文件、补一句、停止（跟「作品 → 项目」里点开的是同一页）
struct JobSheet: View {
    @Environment(\.dismiss) private var dismiss
    let id: String
    let title: String
    @State private var data: [String: Any]?
    @State private var trouble: String?

    var body: some View {
        NavigationStack {
            ZStack {      // 不能用 Group：换内容那一下标题栏会跟着拆了重装
                if data != nil {
                    TaskDetail(taskID: id, data: $data) { await load() }
                } else if let trouble {
                    ContentUnavailableView { Label("无法连接电脑", systemImage: "desktopcomputer.trianglebadge.exclamationmark") } description: { Text(trouble) } actions: { Button("重试") { Task { await load() } } }
                } else { ProgressView() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(Floor())
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
        }
        .task(id: stamp) { await load() }
        .task { await Jobs.shared.follow(id) }
    }

    /// 走到哪了：有变化才把整份再取一次（步骤另外跟着，不用整份取）
    private var stamp: String {
        let s = Jobs.shared.seen[id]
        return [s?.run ?? "", s?.state ?? "", s?.active == true ? "1" : "0", s?.files.joined(separator: "/") ?? "", s?.ask?.id ?? ""].joined(separator: " ")
    }

    private func load() async {
        if Jobs.shared.demo { try? await Task.sleep(for: .milliseconds(800)); data = Jobs.shared.sample(id, title); return }
        do { data = try await Backstage.call("list", ["since": Backstage.quiet]) as? [String: Any]; trouble = nil }
        catch { if !Task.isCancelled { trouble = Backstage.words(error) } }
    }
}

extension Home {
    /// 卡上有了新样子：跟着那句话存下
    func keepJob(_ a: Act, in b: Bubble, _ j: Job) {
        guard bubbles.contains(where: { $0 === b }), let i = b.acts.firstIndex(where: { $0.id == a.id && $0.job?.id == j.id }), b.acts[i].job != j else { return }
        b.acts[i].job = j
        Jobs.remember(j, chat: id)
        save()
    }

    /// 那段对话里摆着的这件事的卡，照这一眼记下（记过做完了的不动）
    func closeJob(_ job: String, _ s: Job.Seen, in chat: UUID) {
        guard chat == id else { storeJob(chat, job) { $0.over ? $0 : $0.now(s) }; return }
        for b in bubbles { for a in b.acts { if let j = a.job, j.id == job, !j.over { keepJob(a, in: b, j.now(s)) } } }
    }

    /// 在详情里又补了一句、另开了一回：最后那张卡接着等（眼前这段里有就改这张，没有就改当初交代它的那段里的）
    func redoJob(_ id: String, last: String?, chat: UUID?) {
        Jobs.shared.wake(id)
        for b in bubbles.reversed() {
            guard let a = b.acts.last(where: { $0.job?.id == id }), let j = a.job else { continue }
            keepJob(a, in: b, j.redone(after: last))
            return
        }
        if let chat, chat != self.id { storeJob(chat, id) { $0.redone(after: last) } }
    }

    /// App 不在前面时，系统给了机会就看一眼：做完了、等点头的，发条通知，结果也记进那段对话
    func checkJobs() async {
        let live = Jobs.live
        guard !live.isEmpty, UIApplication.shared.applicationState != .active, await Jobs.shared.look(Array(live.keys)) else { return }
        for (task, o) in live {
            guard !Task.isCancelled, let s = Jobs.shared.seen[task] else { continue }
            let j = Job(id: task, title: o.title, phone: o.phone, after: o.after).now(s)
            var now = o
            now.due = s.next
            if let m = Job.mark(j, s), m != o.told, await Notify.job(j, chat: o.chat) { now.told = m }      // 系统收下了才算说过
            guard Jobs.open[task] == o else { continue }      // 等的时候那段对话删了、又开了一回：不拿旧的盖
            if j.over {
                if let c = UUID(uuidString: o.chat) { closeJob(task, s, in: c) }
                Jobs.open[task] = nil
            } else { Jobs.open[task] = now }
        }
    }
}

extension Jobs {
    /// 还没做完的，记在手机上：后台醒来时知道该看哪几件
    nonisolated struct Open: Codable, Equatable, Sendable {
        var chat: String
        var title: String
        var phone: String
        var after: String?
        var told: String?      // 通知过、或者对方在卡上看到过的那一步（见 Job.mark）
        var due: Double?       // 每天、每周的：下一次什么时候
    }
    nonisolated static var open: [String: Open] {
        get { UserDefaults.standard.data(forKey: "jobs.open").flatMap { try? JSONDecoder().decode([String: Open].self, from: $0) } ?? [:] }
        set { UserDefaults.standard.set(newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue), forKey: "jobs.open") }
    }
    /// 现在连着的这台电脑上的：换了电脑、断开了，以前那台的不再问
    nonisolated static var live: [String: Open] {
        guard let p = Backstage.link?.phone else { return [:] }
        return open.filter { $0.value.phone == p }
    }

    /// 后台下一次什么时候看：没做完的一刻钟后；每天每周的，到点以后十分钟
    nonisolated static var nextLook: Double? {
        let soon = Date.now.timeIntervalSince1970 + Scout.ahead
        return live.values.map { max(soon, ($0.due ?? 0) + ($0.due == nil ? 0 : 600)) }.min()
    }

    static func remember(_ j: Job, chat: UUID) {
        let s = shared.seen[j.id]
        let now = j.over ? nil : Open(chat: chat.uuidString, title: j.title, phone: j.phone, after: j.after, told: Job.mark(j, s) ?? open[j.id]?.told, due: s?.next)
        guard open[j.id] != now else { return }
        open[j.id] = now
        Scout.plan()
    }
}

extension Notify {
    static func job(_ j: Job, chat: String) async -> Bool {
        guard await allowed(), UIApplication.shared.applicationState != .active else { return false }
        let n = UNMutableNotificationContent()
        n.title = j.title
        n.body = switch j.state {
        case .asking: String(localized: "电脑上的任务需要你确认后才能继续。")
        case .done: j.words.map { String(Past.plain($0).prefix(120)) }?.nilIfEmpty ?? String(localized: "电脑上的任务已完成。")
        case .stopped: String(localized: "电脑上的任务已停止。")
        default: String(localized: "电脑上的任务未能完成，轻点以查看。")
        }
        n.sound = .default
        n.userInfo = ["chat": chat]
        do { try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "job.\(j.id)", content: n, trigger: nil)); return true } catch { return false }
    }
}

extension Home {
    /// 测试截图用：几张任务卡各摆一种样子，再摆一张手机上办好的
    func seatJobs() {
        let en = !Locale.chinese, now = Date.now
        func l(_ zh: String, _ e: String) -> String { en ? e : zh }
        func job(_ id: String, _ title: String, _ s: Job.Seen) -> Act {
            Act(id: "a" + id, name: "hand_off", input: JSON.write(["title": title]), result: "交给电脑了", job: Job(id: id, title: title, phone: "demo", by: "DeepSeek"))
        }
        var going = Job.Seen(), asking = Job.Seen(), done = Job.Seen()
        (going.run, going.state, going.by) = ("g.1", "running", "DeepSeek")
        going.steps = (1...14).map { Job.Step(act: "read", arg: "\($0).pdf") } + [Job.Step(act: "note", arg: l("按主题归类", "Grouping by topic")), Job.Step(act: "write", arg: l("本周资料.docx", "This Week.docx"))]
        (asking.run, asking.state, asking.by) = ("b.1", "waiting", "DeepSeek")
        asking.steps = [Job.Step(act: "find", arg: "*.old")]
        asking.ask = Job.Ask(id: "x", question: "允许在电脑上执行这条命令吗？\nRemove-Item .\\old\\* -Recurse")
        (done.run, done.state, done.by, done.took, done.active) = ("c.1", "done", "DeepSeek", 184, false)
        (done.files, done.words) = ([l("本周资料.docx", "This Week.docx")], l("整理好了。", "All set."))
        Jobs.shared.put(["g": going, "b": asking, "c": done])
        let day = Calendar.current.date(byAdding: .day, value: 3, to: now).map { Calendar.current.date(bySettingHour: 15, minute: 0, second: 0, of: $0) ?? $0 } ?? now
        let f = DateFormatter()
        (f.locale, f.dateFormat) = (Locale(identifier: "en_US_POSIX"), "yyyy-MM-dd HH:mm")
        let place = l("城西口腔医院", "Westside Dental")
        var bell = Act(id: "r", name: "remind_at", input: JSON.write(["text": l("该出门去看牙了", "Time to leave for the dentist"), "at": f.string(from: day.addingTimeInterval(-3600))]), result: "定好了")
        (bell.ticket, bell.at) = ("later.demo", day.addingTimeInterval(-3600).timeIntervalSince1970)
        let set = [Act(id: "k", name: "calendar_add", input: JSON.write(["title": l("看牙", "Dentist"), "start": f.string(from: day)]), result: "加好了"), bell,
                   Act(id: "m", name: "maps", input: JSON.write(["action": "time", "place": place]), result: "路程：18 分钟，6.2 公里")]
        func say(_ mine: Bool, _ text: String, _ acts: [Act] = []) -> Page.Line { var x = Page.Line(id: UUID(), mine: mine, text: text, at: now); x.acts = acts.isEmpty ? nil : acts; return x }
        seat(l("任务卡", "Task Cards"), [say(true, l("把这周的资料整理成一份文档", "Turn this week’s files into one document")), say(false, l("好，交给电脑了。", "On it. Your computer is working on this."), [job("g", l("整理本周资料", "Organize This Week"), going)]),
                     say(true, l("顺便把旧的那些删掉", "Delete the old ones too")), say(false, "", [job("b", l("删除旧资料", "Delete Old Files"), asking)]),
                     say(true, l("做好了吗", "Is it done?")), say(false, "", [job("c", l("整理本周资料", "Organize This Week"), done)]),
                     say(true, l("周五三点去看牙，别让我忘了", "Dentist at 3 on Friday. Don’t let me forget.")), say(false, "", set), say(false, l("都安排好了，两点提醒你出门。", "All set. I’ll remind you at 2 to head out."))])
    }

    /// 录像用：从摆出来到做完走一遍，再一件件办好手机上的事，看过程里跳不跳
    func playJobs() {
        let now = Date.now, made = Bubble(mine: false), set = Bubble(mine: false)
        seat("任务卡动起来", [Page.Line(id: UUID(), mine: true, text: "把这周的资料整理成一份文档", at: now)])
        (made.text, made.at, made.who) = ("好，交给电脑了。", now, mind?.id ?? "")
        (set.text, set.at, set.who) = ("都安排好了。", now.addingTimeInterval(400), mind?.id ?? "")
        func rest(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func show(_ b: Bubble, _ a: Act) { withAnimation(Motion.pick(Motion.settle)) { b.acts.append(a) } }
        Task {
            var s = Job.Seen()
            s.by = "DeepSeek"
            Jobs.shared.put(["v": s])
            await rest(1.5)
            bubbles.append(made)
            await rest(1.5)
            show(made, Act(id: "v", name: "hand_off", input: "{}", result: "交给电脑了", job: Job(id: "v", title: "整理本周资料", phone: "demo", by: "DeepSeek")))
            await rest(1.8)
            (s.run, s.state) = ("v.1", "running")
            for step in [("read", "1.pdf"), ("read", "2.pdf"), ("read", "3.pdf"), ("note", "按主题归类"), ("search", "行业数据"), ("find", ""), ("write", "本周资料.docx")] {
                s.steps.append(Job.Step(act: step.0, arg: step.1))
                Jobs.shared.put(["v": s])
                await rest(0.9)
            }
            (s.state, s.ask) = ("waiting", Job.Ask(id: "x", question: "允许在电脑上执行这条命令吗？\nRemove-Item .\\old\\* -Recurse"))
            Jobs.shared.put(["v": s])
            await rest(2)
            (s.state, s.ask) = ("running", nil)
            Jobs.shared.put(["v": s])
            await rest(1.5)
            (s.state, s.files, s.took, s.active) = ("done", ["本周资料.docx"], 184, false)
            Jobs.shared.put(["v": s])
            await rest(2)
            bubbles.append(set)
            await rest(1.2)
            var bell = Act(id: "r", name: "remind_at", input: JSON.write(["text": "该出门去看牙了"]), result: "定好了")
            (bell.ticket, bell.at) = ("later.demo", now.addingTimeInterval(86_400).timeIntervalSince1970)
            show(set, bell)      // 头一件先是它自己的回执，第二件来了才并成一张
            await rest(1.5)
            show(set, Act(id: "k", name: "calendar_add", input: JSON.write(["title": "看牙", "start": "2027-01-08 15:00"]), result: "加好了"))
            await rest(1.5)
            show(set, Act(id: "m", name: "maps", input: JSON.write(["action": "time", "place": "城西口腔医院"]), result: "路程：18 分钟，6.2 公里"))
        }
    }
}
