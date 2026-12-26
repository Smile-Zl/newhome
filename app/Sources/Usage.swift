import SwiftUI
import Charts

/// 一次（或几次加起来）用了多少 token。input 是没命中缓存的那部分
nonisolated struct Usage: Codable, Equatable, Sendable {
    var input = 0
    var output = 0
    var cacheRead = 0
    var cacheWrite = 0

    var isEmpty: Bool { self == Usage() }

    static func + (a: Usage, b: Usage) -> Usage {
        Usage(input: plus(a.input, b.input), output: plus(a.output, b.output), cacheRead: plus(a.cacheRead, b.cacheRead), cacheWrite: plus(a.cacheWrite, b.cacheWrite))
    }
    /// 以前的版本记过大得离谱的数（中转乱报的）：加起来封顶，不溢出
    private static func plus(_ a: Int, _ b: Int) -> Int { min(max(a, 0), Int.max / 16) + min(max(b, 0), Int.max / 16) }

    /// 对方报的一个数。中转报错了的（负的、大得离谱的）不要：拿去加减会溢出，闪退
    static func count(of v: Any?) -> Int { min(max(v as? Int ?? 0, 0), 1_000_000_000) }

    /// Claude 的：message_start 里的 usage、message_delta 里的 usage（输出是累计的）
    mutating func claude(_ u: [String: Any]) {
        if let n = u["input_tokens"] as? Int { input = Usage.count(of: n) }
        if let n = u["cache_read_input_tokens"] as? Int { cacheRead = Usage.count(of: n) }
        if let n = u["cache_creation_input_tokens"] as? Int { cacheWrite = Usage.count(of: n) }
        if let n = u["output_tokens"] as? Int { output = Usage.count(of: n) }
    }

    /// OpenAI 那种：最后一块里的 usage。prompt_tokens 里包含命中缓存的那部分，要减出来
    mutating func openai(_ u: [String: Any]) {
        let more = u["prompt_tokens_details"] as? [String: Any]
        let prompt = Usage.count(of: u["prompt_tokens"]), cached = Usage.count(of: more?["cached_tokens"] as? Int ?? u["prompt_cache_hit_tokens"] as? Int)
        let wrote = Usage.count(of: more?["cache_write_tokens"])      // Kimi 单报写缓存的那部分
        input = max(0, prompt - cached - wrote)
        cacheRead = cached
        cacheWrite = wrote
        output = Usage.count(of: u["completion_tokens"])
    }

    /// 380、3.2k、128k、1.2M 这样：中英文界面一样，模型上下文也都这么写
    static func count(_ n: Int) -> String {
        func short(_ v: Double, _ u: String) -> String { (String(format: "%.1f", v).replacing(".0", with: "")) + u }
        if n < 1000 { return "\(n)" }
        if n < 999_950 { return short(Double(n) / 1000, "k") }
        return short(Double(n) / 1_000_000, "M")
    }

    /// 「token 12.3k」：输入、输出、缓存都算上的总数
    var words: String { "token \(Usage.count(total))" }

    var total: Int { Usage.plus(Usage.plus(input, output), Usage.plus(cacheRead, cacheWrite)) }
}

/// 账本：每天、每个模型用了多少。存在 chats/usage.json，跟着备份走
nonisolated struct Ledger: Codable, Sendable {
    struct Row: Codable, Sendable { var day: String; var model: String; var base: String; var usage: Usage }
    var rows: [Row] = []

    static let queue = DispatchQueue(label: "ledger")      // 排着队在后台写
    static func file(_ chats: URL) -> URL { chats.appending(path: "usage.json") }
    static func load(_ chats: URL) -> Ledger { (try? JSONDecoder().decode(Ledger.self, from: Data(contentsOf: file(chats)))) ?? Ledger() }
    func save(_ chats: URL) { try? JSONEncoder().encode(self).write(to: Ledger.file(chats), options: .atomic) }

    /// 按手机这边的日子算（不是 UTC），跟图上的日子对得上
    static var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = .current; return c }      // 公历（手机设成别的历法也不乱），时区跟手机

    static func day(_ d: Date = .now) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    mutating func add(_ u: Usage, model: String, base: String, on day: String = Ledger.day()) {
        guard !u.isEmpty else { return }
        if let i = rows.firstIndex(where: { $0.day == day && $0.model == model && $0.base == base }) { rows[i].usage = rows[i].usage + u }
        else { rows.append(Row(day: day, model: model, base: base, usage: u)) }
        if rows.count > 4000 { rows.removeFirst(rows.count - 4000) }
    }

    /// 某段日子（前缀：「2026-12-06」是一天，「2026-12」是一个月）按模型合计
    func total(_ prefix: String) -> [(model: String, base: String, usage: Usage)] {
        var out: [String: (String, String, Usage)] = [:]
        for r in rows where r.day.hasPrefix(prefix) {
            let k = r.model + "|" + r.base
            out[k] = (r.model, r.base, (out[k]?.2 ?? Usage()) + r.usage)
        }
        return out.values.map { (model: $0.0, base: $0.1, usage: $0.2) }.sorted { $0.usage.output + $0.usage.input > $1.usage.output + $1.usage.input }
    }
}

extension Home {
    /// 记一笔：这句话的、今天的
    func spend(_ u: Usage, on b: Bubble?, model: String, base: String) {
        guard !u.isEmpty else { return }
        if let b {
            b.usage = (b.usage ?? Usage()) + u
            b.model = model
            b.base = base
        }
        var l = ledger
        l.add(u, model: model, base: base)
        ledgerKept = l
        Ledger.queue.async { [l, home = shelf.home] in l.save(home) }
        spent += 1
    }

    /// 用量账本：读一次就留在手上，几千行不每说一句都重读一遍
    var ledger: Ledger {
        if let l = ledgerKept { return l }
        let l = Ledger.load(shelf.home)
        ledgerKept = l
        return l
    }
}

extension Home {
    /// 自己在后头问的一句（整理记忆、主动消息、压提要、问帮手）：等它说完，记上用量。
    /// 断在半路、被叫停的，它已经读进去的那些照样算钱，也记上。没说完是 nil
    func hear(_ stream: AsyncThrowingStream<News, any Error>, model: String, base: String) async throws -> Said? {
        var said: Said?, used = Usage()
        defer { spend(said?.usage ?? used, on: nil, model: model, base: base) }
        for try await n in stream {
            switch n {
            case .used(let u): used = u
            case .end(let s): said = s
            default: break
            }
        }
        return said
    }
}

/// 开关页里那一行：这个月用了多少
struct UsageRow: View {
    @Environment(Home.self) private var home
    @Environment(\.scenePhase) private var phase
    @State private var month = Usage()

    var body: some View {
        HStack {
            Label("用量", systemImage: "chart.bar")
            Spacer()
            if !month.isEmpty { Text(String(localized: "本月 \(month.words)")).foregroundStyle(.secondary) }
        }
        .task(id: "\(home.spent)|\(Ledger.day().prefix(7))|\(phase == .active)") { month = home.ledger.total(String(Ledger.day().prefix(7))).reduce(Usage()) { $0 + $1.usage } }
    }
}

/// 用量页：最近两周每天一根柱子，分输入、缓存、输出；下面按模型分
struct UsagePage: View {
    @Environment(Home.self) private var home
    @State private var ledger = Ledger()
    @State private var span = Span.week

    enum Span: String, CaseIterable {
        case week = "一周", month = "一个月", year = "一年"
        var title: String { String(localized: String.LocalizationValue(rawValue)) }
    }
    private struct Point: Identifiable { let id = UUID(); let at: Date; let kind: String; let n: Int }

    /// 这段时间里的每一个点：一周、一个月按天，一年按月
    private var slots: [(at: Date, prefix: String)] {
        let cal = Ledger.cal, today = cal.startOfDay(for: .now)
        switch span {
        case .week, .month:
            let n = span == .week ? 7 : 30
            return (0..<n).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: today) }.map { ($0, Ledger.day($0)) }
        case .year:
            let first = cal.date(from: cal.dateComponents([.year, .month], from: today)) ?? today
            return (0..<12).reversed().compactMap { cal.date(byAdding: .month, value: -$0, to: first) }.map { ($0, String(Ledger.day($0).prefix(7))) }
        }
    }

    private var points: [Point] {
        slots.flatMap { s -> [Point] in
            let u = ledger.total(s.prefix).reduce(Usage()) { $0 + $1.usage }
            return [Point(at: s.at, kind: String(localized: "输入"), n: u.input + u.cacheWrite), Point(at: s.at, kind: String(localized: "缓存"), n: u.cacheRead), Point(at: s.at, kind: String(localized: "输出"), n: u.output)]
        }
    }

    private var sum: Usage { slots.reduce(Usage()) { acc, s in acc + ledger.total(s.prefix).reduce(Usage()) { $0 + $1.usage } } }

    var body: some View {
        let _ = Daybreak.shared.key      // 开着过了零点：跟着换到今天
        List {
          Group {
            Section {      // 不垫底的这行单独一组（跟下面放一组，霓虹那圈灯顶边会不封口）
                Picker("时长", selection: $span) { ForEach(Span.allCases, id: \.self) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented).listRowBackground(Color.clear).listRowInsets(.init())
            }
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(String(localized: "\(span.title)一共")).font(.ui(.subheadline)).foregroundStyle(.secondary)
                    Text(sum.isEmpty ? String(localized: "暂无用量") : Usage.count(sum.total)).font(.ui(.largeTitle).weight(.semibold).monospacedDigit())
                }
                .padding(.top, 4)
                Chart(points) { p in
                    LineMark(x: .value("时间", p.at, unit: span == .year ? .month : .day), y: .value("token", p.n))
                        .foregroundStyle(by: .value("类型", p.kind))
                        .interpolationMethod(.monotone)
                    if span == .week { PointMark(x: .value("时间", p.at, unit: .day), y: .value("token", p.n)).foregroundStyle(by: .value("类型", p.kind)).symbolSize(20) }
                }
                .chartForegroundStyleScale([String(localized: "输入"): Color.accentColor, String(localized: "缓存"): Color.accentColor.opacity(0.4), String(localized: "输出"): Color.orange])
                .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { if let n = v.as(Int.self) { Text(Usage.count(n)) } } } }
                .chartXAxis {
                    switch span {
                    case .week: AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow)) }
                    case .month: AxisMarks(values: .stride(by: .day, count: 7)) { _ in AxisValueLabel(format: .dateTime.month(.defaultDigits).day()) }
                    case .year: AxisMarks(values: .stride(by: .month, count: 2)) { _ in AxisValueLabel(format: .dateTime.month(.defaultDigits)) }
                    }
                }
                .frame(height: 220)
                .padding(.vertical, 8)
            } footer: { Group {
                Text("输入为发送给 AI 的内容，缓存为重复发送的部分（费用较低），输出为 AI 回复的内容。") }.foot() }
            Section(String(localized: "按模型（\(span.title)）")) {
                let rows = byModel
                if rows.isEmpty { Text("暂无记录").foregroundStyle(.secondary) }
                ForEach(rows, id: \.model) { r in
                    HStack { Text(r.model).font(.ui(.subheadline)); Spacer(); Text(Usage.count(r.usage.total)).font(.ui(.subheadline).monospacedDigit()).foregroundStyle(.secondary) }
                }
            }
          }
          .themedRow()      // 行底跟着「表面」走
        }
        .modifier(Floor())
        .navigationTitle("用量").navigationBarTitleDisplayMode(.inline)
        .task(id: home.spent) { ledger = home.ledger }
    }

    /// 这段时间里按模型合计
    private var byModel: [(model: String, usage: Usage)] {
        var out: [String: Usage] = [:]
        for s in slots { for r in ledger.total(s.prefix) { out[r.model] = (out[r.model] ?? Usage()) + r.usage } }
        return out.map { (model: $0.key, usage: $0.value) }.sorted { $0.usage.total > $1.usage.total }
    }
}
