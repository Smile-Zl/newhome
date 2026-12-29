import SwiftUI

/// 设置 → 外部连接 → 新家后台：粘贴或扫电脑给的邀请，配好以后看它能用哪几种方式干活
struct BackstagePage: View {
    @Environment(Home.self) private var home
    @State private var link = Backstage.link
    @State private var chats = Ferry.on
    @State private var adding = false
    @State private var status: [String: Any]?
    @State private var trouble: String?
    @State private var forgetting = false

    var body: some View {
        Form {
          Group {
            if let l = link {
                Section {
                    LabeledContent("电脑", value: l.name)
                    LabeledContent("状态") {
                        if status != nil { Label("已连接", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                        else if trouble != nil { Text("无法连接").foregroundStyle(.secondary) }
                        else { ProgressView() }
                    }
                    if let p = status?["providers"] as? [[String: Any]] {
                        LabeledContent("执行服务", value: p.isEmpty ? String(localized: "未设置") : p.compactMap { Backstage.styleName($0["style"] as? String) }.joined(separator: String(localized: "、")))
                    }
                } footer: { Text(trouble ?? String(localized: "此电脑保持开启时，即可在后台为你执行任务：定时执行、监测网页、运行 Claude Code 或 Codex。进度、结果和需要你批准的事项会显示在对话中，也可在「作品 → 项目」中查看。")).foot() }
                if chats || status?["chats"] as? Bool == true {
                    Section {
                        Toggle("在电脑上显示对话", isOn: $chats).onChange(of: chats) { Ferry.on = chats; home.ferrying(true) }
                    } footer: { Text("最近的对话将加密传送到此电脑，可在电脑上继续聊。在电脑上发送消息时，对话内容将发送给电脑上设置的 AI 服务。关闭后，电脑上的对话将被删除。").foot() }
                }
                Section {
                    Button("断开此电脑", role: .destructive) { forgetting = true }
                        .confirmationDialog("断开此电脑？", isPresented: $forgetting, titleVisibility: .visible) {
                            Button("断开", role: .destructive) {
                                if Ferry.on || Ferry.clearing { Task { [l] in _ = try? await Backstage.call("chats_sync", ["on": false, "have": [], "got": []], to: l) } }      // 走之前让它把对话清掉
                                (Backstage.link, link, status, chats) = (nil, nil, nil, false)
                                Ferry.reset()
                            }
                        } message: { Text("此设备将不再连接该电脑；已交给电脑的任务会继续运行。可在电脑的 Yowo 后台页面中移除此设备。") }
                }
            } else {
                Section {
                    Button("连接电脑") { adding = true }
                } footer: { Group {
                    Text("在电脑上打开 Yowo 后台，扫描页面中的二维码即可连接。任务在你自己的电脑上运行，内容全程加密。") }.foot() }
            }
          }
          .themedRow()      // 行底跟着「表面」走
        }
        .modifier(Floor())
        .navigationTitle("Yowo 后台").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $adding, onDismiss: { link = Backstage.link; Task { await check() } }) { NavigationStack { BackstagePair() }.modifier(Follow()) }
        .task { await check() }
    }

    private func check() async {
        guard Backstage.paired else { return }
        trouble = nil
        do { status = try await Backstage.call("status") as? [String: Any] }
        catch { status = nil; trouble = Backstage.words(error) }
    }
}

/// 配对：粘贴邀请或扫码，可以再补一个地址（比如电脑的 Tailscale 地址）
struct BackstagePair: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var extra = ""
    @State private var scanning = false
    @State private var busy = false
    @State private var trouble: String?

    let invite: String      // 扫码带来的
    init(invite: String = "") { self.invite = invite; _text = State(initialValue: invite) }

    var body: some View {
        Form {
          Group {
            Section {
                HStack {
                    TextField("配对邀请", text: $text, axis: .vertical).lineLimit(1...4)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if text.isEmpty {
                        PasteButton(payloadType: String.self) { got in Task { @MainActor in text = got.first ?? "" } }
                            .buttonBorderShape(.capsule).labelStyle(.iconOnly)
                    }
                    Button { scanning = true } label: { Image(systemName: "qrcode.viewfinder") }.buttonStyle(.borderless).accessibilityLabel("扫描二维码")
                }
                TextField("其他地址（可选，如 Tailscale 地址）", text: $extra)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            } footer: { Group {
                if let trouble { Text(trouble).foregroundStyle(.red) }
                else { Text("二维码和邀请显示在电脑的 Yowo 后台页面中，5 分钟内有效。如需在外出时连接家中的电脑，可在两端安装 Tailscale，并将电脑的 Tailscale 地址填入第二栏。") } }.foot() }
          }
          .themedRow()      // 行底跟着「表面」走
        }
        .modifier(Floor())
        .navigationTitle("连接电脑").navigationBarTitleDisplayMode(.inline)
        .onChange(of: invite) { _, now in if !now.isEmpty { (text, trouble) = (now, nil) } }      // 开着时又扫了一个新的
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { work?.cancel(); dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                if busy { ProgressView() } else { Button("连接") { go() }.disabled(Backstage.invite(text) == nil) }
            }
        }
        .sheet(isPresented: $scanning) { Scan { text = $0 } }
        .onDisappear { if !scanning { work?.cancel() } }      // 收起来了就不算：晚回来的不存
    }

    @State private var work: Task<Void, Never>?

    private func go() {
        busy = true
        trouble = nil
        work = Task {
            do { _ = try await Backstage.pair(text, extra: extra, name: UIDevice.current.name); dismiss() }
            catch { trouble = Backstage.words(error) }
            busy = false
        }
    }
}

extension Backstage {
    static func styleName(_ s: String?) -> String? {
        switch s {
        case "openai", "anthropic": String(localized: "API 密钥")
        case "claude-code": "Claude Code"
        case "codex": "Codex"
        default: nil
        }
    }
}

extension Dictionary where Key == String, Value == Any {
    /// 后台给的一条记录（任务、运行、待批准）的编号：列表按它认行，刷新重排也不串
    var rowID: String { self["id"] as? String ?? "" }
}

/// 作品 → 项目：电脑那边的任务。等你批准的放最上面
struct Projects: View {
    @State private var data: [String: Any]?
    @State private var trouble: String?
    @State private var linking = false
    @State private var adding = false
    @State private var loading = false
    @State private var again = false      // 正在取的时候又要刷新（刚批准、刚停止）：取完再取一次，不丢

    private var tasks: [[String: Any]] { data?["tasks"] as? [[String: Any]] ?? [] }
    private var runs: [[String: Any]] { data?["runs"] as? [[String: Any]] ?? [] }
    private var asks: [[String: Any]] { data?["approvals"] as? [[String: Any]] ?? [] }

    /// 放在作品页的 List 里：直接出几个 Section
    var body: some View {
        Group {
            if !Backstage.paired {
                Section {
                    ContentUnavailableView {
                        Label("连接 Yowo 后台", systemImage: "desktopcomputer")
                    } description: {
                        Text("连接一台持续运行的电脑或服务器，AI 可在其上为你执行长时间任务：定时执行、监测网页、运行 Claude Code 或 Codex。")
                    } actions: {
                        Button("连接") { linking = true }.buttonStyle(.borderedProminent)
                    }
                }
                .listRowBackground(Color.clear)
            } else if data == nil, let trouble {
                Section {
                    ContentUnavailableView {
                        Label("无法连接电脑", systemImage: "desktopcomputer.trianglebadge.exclamationmark")
                    } description: { Text(trouble) } actions: {
                        Button("重试") { Task { await load() } }
                    }
                }
                .listRowBackground(Color.clear)
            } else if data == nil {
                Section { ProgressView().frame(maxWidth: .infinity) }.listRowBackground(Color.clear)
            } else {
                if !asks.isEmpty {
                    Section(header: Text("等待你的批准").head()) { ForEach(asks, id: \.rowID) { a in AskRow(ask: a) { await load() } } }
                }
                if tasks.isEmpty {
                    Section {
                        ContentUnavailableView("暂无任务", systemImage: "checklist", description: Text("在对话中说「交给电脑去办」，或在下方新建。"))
                    }
                    .listRowBackground(Color.clear)
                } else {
                    Section(header: Text("任务").head()) {
                        ForEach(tasks, id: \.rowID) { t in
                            let mine = runs.filter { $0["task"] as? String == t.rowID }
                            NavigationLink { TaskDetail(taskID: t.rowID, data: $data) { await load() } } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(t["title"] as? String ?? "")
                                    Text(Projects.line(t, runs: mine, asks: asks)).font(.ui(.caption)).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                Section {
                    Button("新建任务", systemImage: "plus") { adding = true }
                    Button { Task { await load() } } label: {
                        HStack {
                            Label("刷新", systemImage: "arrow.clockwise")
                            Spacer()
                            if loading { ProgressView() }
                        }
                    }
                    .disabled(loading)
                }
            }
        }
        .task { await load() }
        .sheet(isPresented: $linking, onDismiss: { Task { await load() } }) { NavigationStack { BackstagePair() }.modifier(Follow()) }
        .sheet(isPresented: $adding, onDismiss: { Task { await load() } }) { NavigationStack { NewBackstageTask() }.modifier(Follow()) }
    }

    static func when(_ t: [String: Any]) -> String {
        if let w = t["watch"] as? [String: Any] {
            if let b = w["below"] as? Double, b > 0 { return String(localized: "监测网页：价格低于 \(b.formatted())") }
            let words = w["contains"] as? String ?? ""
            return String(localized: "监测网页：出现「\(words)」")
        }
        let s = t["schedule"] as? [String: Any] ?? [:]
        let hm = String(format: "%02d:%02d", s["hour"] as? Int ?? 0, s["minute"] as? Int ?? 0)
        switch s["kind"] as? String {
        case "daily": return String(localized: "每天 \(hm)")
        case "weekly":
            let day = Projects.weekday(min(6, max(0, s["weekday"] as? Int ?? 0)))
            return String(localized: "每\(day) \(hm)")
        default:
            if let at = (s["at"] as? String).flatMap(Projects.date), at > .now { return String(localized: "单次 · \(at.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Locale.shown)))") }
            return String(localized: "单次")
        }
    }

    /// 运行状态：跟执行时间分开说。看最近一次运行
    static func status(_ t: [String: Any], runs: [[String: Any]], asks: [[String: Any]]) -> String {
        if (t["state"] as? String) == "paused" { return String(localized: "已暂停") }
        guard let last = runs.first else { return (t["state"] as? String) == "ended" ? String(localized: "已结束") : String(localized: "等待执行") }      // 后台给的新的在前
        return TaskDetail.state(last, asks: asks)
    }

    /// 列表里那一行：执行时间 · 运行状态
    static func line(_ t: [String: Any], runs: [[String: Any]], asks: [[String: Any]]) -> String {
        when(t) + " · " + status(t, runs: runs, asks: asks)
    }

    /// 星期几的简称（0 是星期日）：中文界面是「周日」，英文是 Sun
    static func weekday(_ i: Int) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.locale = .shown
        let all = cal.shortStandaloneWeekdaySymbols
        return all.indices.contains(i) ? all[i] : ""
    }

    static func date(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    private func load() async {
        guard Backstage.paired else { return }
        if loading { again = true; return }
        loading = true
        defer { loading = false }
        repeat {
            again = false
            do { data = try await Backstage.call("list", ["since": Backstage.quiet]) as? [String: Any]; trouble = nil }
            catch { trouble = Backstage.words(error) }
        } while again
    }
}

/// 一项要她批准的：问题写清楚，允许或拒绝
private struct AskRow: View {
    let ask: [String: Any]
    let done: () async -> Void
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text((ask["detail"] as? [String: String])?["question"] ?? (ask["detail"] as? [String: String])?["title"] ?? "")
            HStack {
                Button("不允许") { answer(false) }.buttonStyle(.bordered)
                Button("允许") { answer(true) }.buttonStyle(.borderedProminent)
                if busy { ProgressView() }
            }
            .disabled(busy)
            if let trouble { Text(trouble).font(.ui(.footnote)).foregroundStyle(.red) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @State private var trouble: String?

    private func answer(_ yes: Bool) {
        busy = true
        trouble = nil
        Task {
            do { _ = try await Backstage.call("answer", ["approval": ask["id"] as? String ?? "", "yes": yes]) }
            catch { trouble = Backstage.words(error) }
            await done()
            busy = false
        }
    }
}

/// 一个任务：每次跑的结果、产出的文件，可以停止
struct TaskDetail: View {
    @Environment(\.dismiss) private var dismiss
    let taskID: String
    @Binding var data: [String: Any]?
    let done: () async -> Void
    private var task: [String: Any] { (data?["tasks"] as? [[String: Any]] ?? []).first { $0.rowID == taskID } ?? [:] }
    private var runs: [[String: Any]] {
        (data?["runs"] as? [[String: Any]] ?? []).filter { $0["task"] as? String == taskID }      // 后台给的新的在前
    }
    private var asks: [[String: Any]] { data?["approvals"] as? [[String: Any]] ?? [] }
    @State private var stopping = false
    @State private var stopTrouble: String?
    @State private var preview: URL?
    @State private var loading: String?      // 正在取哪个文件
    @State private var fileTrouble: String?
    @State private var more = ""             // 要补充的
    @State private var saying = false
    @State private var sayTrouble: String?

    /// 盯网页的、停掉的每日任务补不了
    private var open: Bool { !task.isEmpty && task["watch"] == nil && (task["state"] as? String == "active" || !["daily", "weekly"].contains((task["schedule"] as? [String: Any])?["kind"] as? String ?? "")) }

    private func say() {
        let text = more.trimmingCharacters(in: .whitespacesAndNewlines)
        saying = true
        sayTrouble = nil
        Task {
            do {
                let r = try await Backstage.call("say", ["task": taskID, "text": text]) as? [String: Any]
                more = ""
                if r?["fresh"] as? Bool == true, !["daily", "weekly"].contains((task["schedule"] as? [String: Any])?["kind"] as? String ?? "") {      // 每天每周的那张卡自己会跟上
                    Home.shared?.redoJob(taskID, last: r?["last"] as? String, chat: (task["chat"] as? String).flatMap(UUID.init(uuidString:)))
                }
                await Jobs.shared.look([taskID])
                await done()
            }
            catch { sayTrouble = Backstage.words(error) }
            saying = false
        }
    }

    var body: some View {
        List {
          Group {
            if let ask = Jobs.shared.seen[taskID]?.ask { Section { JobAsk(task: taskID, ask: ask).id(ask.id).padding(.vertical, 4) } }
            if open {
                Section {
                    HStack(alignment: .bottom, spacing: 10) {
                        TextField("补充要求", text: $more, axis: .vertical).lineLimit(1...6)
                        if saying { ProgressView() } else {
                            Button { say() } label: { Image(systemName: "arrow.up.circle.fill").font(.ui(.title2)) }.buttonStyle(.plain).foregroundStyle(.tint)
                                .disabled(more.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityLabel("发送")
                        }
                    }
                } footer: { Group { if let sayTrouble { Text(sayTrouble).foregroundStyle(.red) } }.foot() }
            }
            Section {
                if let p = task["prompt"] as? String, !p.isEmpty { Text(p) }
                if let w = task["watch"] as? [String: Any] { LabeledContent("网页", value: w["url"] as? String ?? "") }
                LabeledContent("执行时间", value: Projects.when(task))
                LabeledContent("运行状态", value: Projects.status(task, runs: runs, asks: asks))
                LabeledContent("权限模式", value: Backstage.modeName(task["mode"] as? String ?? "auto"))
            }
            let steps = Job.rows(Jobs.shared.seen[taskID]?.steps ?? []).suffix(40)
            if !steps.isEmpty {
                Section { ForEach(Array(steps.enumerated()), id: \.offset) { Text($0.element.text).font(.ui(.subheadline)).foregroundStyle(.secondary) } } header: { Text("步骤").head() }
            }
            if runs.isEmpty {
                Section { Text("暂无运行记录").foregroundStyle(.secondary) }
            }
            ForEach(runs.filter { $0.rowID != runs.first?.rowID || TaskDetail.telling($0) }, id: \.rowID) { r in      // 最近这次还没有结果：上面「运行状态」写着了，不再单摆一个空标题
                Section {
                    if let s = r["summary"] as? String, !s.isEmpty { Text(s).textSelection(.enabled) }
                    if let e = r["error"] as? String, !e.isEmpty { Text(e).foregroundStyle(.red) }
                    ForEach(r["files"] as? [String] ?? [], id: \.self) { f in
                        let key = r.rowID + "/" + f
                        Button {
                            loading = key
                            Task {
                                do { preview = try await Backstage.file(run: r["id"] as? String ?? "", name: f) } catch { fileTrouble = error is Backstage.Trouble ? Backstage.words(error) : String(localized: "未能保存到本机，请检查存储空间后重试。") }
                                loading = nil
                            }
                        } label: { HStack { Label(f, systemImage: "doc"); Spacer(); if loading == key { ProgressView() } } }
                        .disabled(loading != nil)
                    }
                } header: { Text(TaskDetail.state(r, asks: asks)).head() }
            }
            if (task["state"] as? String) == "active" {
                Section {
                    Button("停止此任务", role: .destructive) { stopping = true }
                        .confirmationDialog("停止此任务？", isPresented: $stopping, titleVisibility: .visible) {
                            Button("停止", role: .destructive) {
                                Task {
                                    do { _ = try await Backstage.call("cancel", ["task": task["id"] as? String ?? ""]); await done(); dismiss() }
                                    catch { stopTrouble = Backstage.words(error) }
                                }
                            }
                        }
                } footer: { Group { if let stopTrouble { Text(stopTrouble).foregroundStyle(.red) } }.foot() }
            }
          }
          .themedRow()      // 行底跟着「表面」走
        }
        .modifier(Floor())
        .navigationTitle(task["title"] as? String ?? "").navigationBarTitleDisplayMode(.inline)
        .refreshable { await done() }
        .task { await Jobs.shared.follow(taskID) }
        .doc($preview)
        .alert("未能打开文件", isPresented: Binding { fileTrouble != nil } set: { if !$0 { fileTrouble = nil } }) { Button("好") {} } message: { Text(fileTrouble ?? "") }
    }

    /// 这次运行有没有写下什么：结果、原因、文件
    static func telling(_ r: [String: Any]) -> Bool {
        (r["summary"] as? String)?.isEmpty == false || (r["error"] as? String)?.isEmpty == false || (r["files"] as? [String])?.isEmpty == false
    }

    /// 一次运行的状态：等着的要分清是等她批准，还是今天额度用完等明天
    static func state(_ r: [String: Any], asks: [[String: Any]]) -> String {
        if r["state"] as? String == "waiting" {
            switch r["wait"] as? String {      // 新版后台写明了等什么；旧版的按有没有待批准的猜
            case "approval": return String(localized: "等待批准")
            case "quota": return String(localized: "今日额度已用完，将于明天运行")
            default: return asks.contains { $0["run"] as? String == r.rowID } ? String(localized: "等待批准") : String(localized: "等待中")
            }
        }
        return state(r["state"] as? String)
    }

    static func state(_ s: String?) -> String {
        switch s {
        case "running": String(localized: "运行中")
        case "waiting": String(localized: "等待中")
        case "done": String(localized: "已完成")
        case "failed": String(localized: "失败")
        case "cancelled": String(localized: "已停止")
        case "interrupted": String(localized: "已中断")
        default: String(localized: "记录")
        }
    }
}

/// 新建任务：做什么、用哪种方式、什么时候
struct NewBackstageTask: View {
    @Environment(\.dismiss) private var dismiss
    enum Kind: String, CaseIterable { case now = "现在", daily = "每天", weekly = "每周", watch = "监测网页" }
    @State private var title = ""
    @State private var prompt = ""
    @State private var kind = Kind.now
    @State private var at = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: .now) ?? .now
    @State private var weekday = 1
    @State private var url = ""
    @State private var contains = ""
    @State private var below = ""
    @State private var providers: [[String: Any]] = []
    @State private var loading = true
    @State private var linked = true      // 电脑连上了没有
    @State private var provider = ""
    @State private var busy = false
    @State private var trouble: String?
    @State private var key = UUID().uuidString      // 同一次新建：重试也用同一个，电脑那边不会多出一个
    @State private var mode = "auto"
    @State private var byPrice = false
    @State private var near = ""
    @State private var bypassOK = false

    var body: some View {
        Form {
          Group {
            Section { TextField("名称", text: $title) }
            Section {
                Picker("时间", selection: $kind) { ForEach(Kind.allCases, id: \.self) { Text(String(localized: String.LocalizationValue($0.rawValue))).tag($0) } }.pickerStyle(.segmented)
                if kind == .daily || kind == .weekly { DatePicker("时刻", selection: $at, displayedComponents: .hourAndMinute) }
                if kind == .weekly {
                    Picker("星期", selection: $weekday) { ForEach(0..<7, id: \.self) { Text(Projects.weekday($0)).tag($0) } }
                }
            }
            if kind == .watch {
                Section {
                    TextField("网址", text: $url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Picker("条件", selection: $byPrice) { Text("出现文字").tag(false); Text("价格低于").tag(true) }.pickerStyle(.segmented)
                    if byPrice {
                        TextField("价格", text: $below).keyboardType(.decimalPad)
                        TextField("价格旁边的文字（可选，如「现价」）", text: $near)
                    } else {
                        TextField("出现这段文字时提醒我", text: $contains)
                    }
                } footer: { Text("每 15 分钟检查一次，最长持续 30 天。仅读取公开网页。").foot() }
            } else {
                Section {
                    TextField("任务说明", text: $prompt, axis: .vertical).lineLimit(3...10)
                    if providers.isEmpty {
                        LabeledContent("执行服务") { if loading { ProgressView() } else { Text(linked ? "未设置" : "未连接") } }
                    } else {
                        Picker("执行服务", selection: $provider) {
                            ForEach(providers.indices, id: \.self) { i in
                                Text(providers[i]["id"] as? String ?? "").tag(providers[i]["id"] as? String ?? "")
                            }
                        }
                    }
                    Picker("权限模式", selection: $mode) {
                        Text("自动").tag("auto")
                        if !codex {      // Codex 自己执行命令时没法先问
                            Text("手动").tag("manual")
                            Text("接受编辑").tag("edits")
                        }
                        Text("计划").tag("plan")
                        if bypassOK { Text("绕过权限").tag("bypass") }
                    }
                } footer: { Text(modeNote).foot() }
                .onChange(of: provider) { if codex, mode == "manual" || mode == "edits" { mode = "auto" } }
            }
            if let trouble { Section { Text(trouble).foregroundStyle(.red) } }
          }
          .themedRow()      // 行底跟着「表面」走
        }
        .modifier(Floor())
        .navigationTitle("新建任务").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                if busy { ProgressView() } else { Button("创建") { add() }.disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || kind != .watch && provider.isEmpty) }
            }
        }
        .task {
            defer { loading = false }
            do {
                guard let s = try await Backstage.call("status") as? [String: Any] else { return }
                providers = s["providers"] as? [[String: Any]] ?? []
                provider = providers.first?["id"] as? String ?? ""
                bypassOK = s["bypass"] as? Bool == true
            } catch { if !Task.isCancelled { (trouble, linked) = (Backstage.words(error), false) } }      // 连不上电脑：说清楚，不然只看到选不了执行服务
        }
    }

    private var codex: Bool { providers.first { $0["id"] as? String == provider }?["style"] as? String == "codex" }

    private var modeNote: String {
        switch mode {
        case "manual": String(localized: "修改文件和执行命令前都会先在手机上询问你。")
        case "edits": String(localized: "在任务文件夹中修改文件无需询问，执行命令前会先询问你。")
        case "plan": String(localized: "仅查看和分析并给出计划，不修改文件、不执行命令。")
        case "bypass": String(localized: "不进行任何询问，直接执行。请仅用于你信任的任务。")
        default: String(localized: "任务文件夹中的常规操作直接执行；涉及文件夹以外、看起来有风险或没有沙盒保护的命令，会先询问你。任务内容会发送到你的电脑，由电脑上配置的 AI 服务处理。")
        }
    }

    private func add() {
        var t: [String: Any] = ["title": title, "key": key, "mode": mode]
        let c = Calendar.current.dateComponents([.hour, .minute], from: at)
        switch kind {
        case .now: t["schedule"] = ["kind": "once"]
        case .daily: t["schedule"] = ["kind": "daily", "hour": c.hour ?? 9, "minute": c.minute ?? 0, "tz": TimeZone.current.identifier]
        case .weekly: t["schedule"] = ["kind": "weekly", "hour": c.hour ?? 9, "minute": c.minute ?? 0, "weekday": weekday, "tz": TimeZone.current.identifier]
        case .watch:
            var w: [String: Any] = ["url": url.trimmingCharacters(in: .whitespaces), "every": 15]
            if byPrice {
                guard let b = Home.amount(below), b > 0 else { trouble = String(localized: "请填写有效的价格"); return }
                w["below"] = b
                if !near.isEmpty { w["near"] = near }
            } else {
                guard !contains.isEmpty else { trouble = String(localized: "请填写要出现的文字"); return }
                w["contains"] = contains
            }
            t["watch"] = w
            t["schedule"] = ["kind": "once"]
        }
        if kind != .watch { t["prompt"] = prompt; t["provider"] = provider }
        busy = true
        trouble = nil
        Task {
            do { _ = try await Backstage.call("add_task", t); dismiss() }
            catch { trouble = Backstage.words(error) }
            busy = false
        }
    }
}
