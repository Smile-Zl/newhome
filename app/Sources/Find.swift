import SwiftUI

/// 找以前说过的：搜几个字，或者在日历上点某一天，看那天所有聊天按时间排在一起（总时间线）
struct Finder: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    @State private var words = ""
    @State private var hits: [Hit] = []
    @State private var days: Set<String>?      // 有话的日子。空的是还没查完
    @State private var counted = false      // 这天的查完了
    @State private var day = Date.now
    @State private var span = false            // 看一段时间
    @State private var until = Date.now
    @State private var line: [Hit] = []      // 那天的总时间线
    @State private var looking = false
    @AppStorage("myName") private var myName = ""

    /// 找到的一句：在哪段聊天、哪一句、原话一小段
    nonisolated struct Hit: Identifiable, Hashable, Sendable { let id = UUID(); let chat: UUID; let line: UUID; let title: String; let text: String; let mine: Bool; let at: Date?; var who: String? = nil; var spot: Double? = nil }      // who：AI 那句是哪一家说的；spot：搜到的字在那句的几分之几

    var body: some View {
        NavigationStack {
            List {
              Group {
                if !words.trimmingCharacters(in: .whitespaces).isEmpty {      // 搜栏里有字：出搜到的；没字：日历
                    if looking { ProgressView().frame(maxWidth: .infinity) }
                    Section {
                        ForEach(hits) { h in row(h, full: true, mark: words) }
                    } header: { Group { if !looking { Text(hits.isEmpty ? String(localized: "无结果") : String(localized: "\(hits.count) 条结果") + (hits.count >= 60 ? String(localized: "（仅显示最近 60 条）") : "")) } }.head() }
                } else {
                    Section {
                        Picker("范围", selection: $span) { Text("某一天").tag(false); Text("一段时间").tag(true) }
                            .pickerStyle(.segmented)
                        if span {
                            DatePicker("从", selection: $day, in: ...until, displayedComponents: .date)
                            DatePicker("到", selection: $until, in: day...Date.now, displayedComponents: .date)
                        } else {
                            DatePicker("日期", selection: $day, in: ...Date.now, displayedComponents: .date)
                                .datePickerStyle(.graphical)
                        }
                    }
                    .environment(\.locale, .shown)
                    Section {
                    } footer: { Group { if let days, !home.entries.isEmpty { Text(days.isEmpty ? "此版本之前的消息没有日期，请使用搜索。" : "选择日期，按时间顺序查看当天所有对话中的消息。") } }.foot() }
                    if !line.isEmpty {
                        Section {
                            ForEach(line) { h in row(h, full: span, mark: "") }
                        } header: { Group { Text(String(localized: "\(line.count) 条消息") + (line.count >= Home.dayCap ? String(localized: "（仅显示前 \(Home.dayCap) 条）") : "")) }.head() }
                    } else if counted, let days, !days.isEmpty || home.entries.isEmpty {
                        Text("当天没有消息").foregroundStyle(.secondary)
                    }
                }
              }
              .themedRow()      // 行底跟着「表面」走
            }
            .modifier(Floor())
            .navigationTitle("查找").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $words, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索消息")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
            .task(id: words) {
                if hits.isEmpty { looking = true }      // 还没搜先别说「无结果」
                try? await Task.sleep(for: .milliseconds(250))      // 停一下再搜，打字时不一直扫
                if Task.isCancelled { return }
                looking = true
                hits = []      // 上一个词搜到的不留着：点了会跳错地方
                let got = await home.findLines(words, here: home.id)
                if Task.isCancelled { return }      // 又换了词：慢回来的这次不算
                hits = got
                looking = false
            }
            .task { days = await home.chatDays() }
            .task(id: Recall.day(day) + (span ? "~" + Recall.day(until) : "")) {
                (line, counted) = ([], false)
                let got = span ? await home.rangeLines(Recall.day(day), Recall.day(max(day, until)), bare: true) : await home.dayLines(Recall.day(day))
                if !Task.isCancelled { (line, counted) = (got, true) }
            }
        }
    }

    /// 一句：谁、什么时候、原话一小段、在哪段聊天，点了跳过去
    private func row(_ h: Hit, full: Bool, mark: String) -> some View {
        Button { go(h) } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    let who = h.mine ? myName.trimmingCharacters(in: .whitespaces) : (h.who.flatMap { w in home.minds.first { $0.id == w }?.name ?? home.parted(w)?.name } ?? "AI")      // 写说这句的那一家，不是现在用着的
                    if !who.isEmpty { Text(who).font(.ui(.subheadline).weight(.semibold)) }
                    if let at = h.at { Text(full ? at.moment() : at.formatted(.dateTime.hour().minute().locale(.shown))).font(.ui(.caption)).foregroundStyle(.secondary) }
                    Spacer()
                }
                Text(Finder.mark(h, mark)).font(.ui(.subheadline)).foregroundStyle(.secondary).lineLimit(3)
                Text(home.entries.first { $0.id == h.chat }?.title ?? h.title).font(.ui(.caption)).foregroundStyle(.tertiary).lineLimit(1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func go(_ h: Hit) {
        dismiss()
        home.jump(chat: h.chat, line: h.line, at: h.spot)
    }

    /// 搜到的字加粗。AI 那句的星号、井号不露出来
    static func mark(_ h: Hit, _ w: String) -> AttributedString {
        let k = w.trimmingCharacters(in: .whitespaces), shown = h.mine ? h.text : Past.plain(Home.plain(h.text))
        var a = AttributedString(shown.localizedCaseInsensitiveContains(k) || !h.text.localizedCaseInsensitiveContains(k) ? shown : h.text)      // 搜到的在链接的网址里：原样显示，不然看不出哪儿对上了
        var from = a.startIndex
        while !k.isEmpty, let r = a[from...].range(of: k, options: .caseInsensitive) {      // 每处都标：按钮色、加粗
            a[r].font = .ui(.subheadline).bold()
            a[r].foregroundColor = .accentColor
            from = r.upperBound
        }
        return a
    }
}

extension Home {
    /// 所有聊天里搜这几个字（在后台读，最多回 60 句，新的在前）
    /// here：从这段对话里点的查找——它里面的至少留三十句，不被别的对话里更近的挤光
    func findLines(_ words: String, here: UUID? = nil) async -> [Finder.Hit] {
        let k = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return [] }
        let shelf = shelf, all = Home.recent(entries), list = all.filter { $0.id == here } + all.filter { $0.id != here }      // 按最近聊的先搜：列表可能自己排过、置顶过
        let work = Task.detached { () -> [Finder.Hit] in
            var out: [Finder.Hit] = []
            func newest(_ all: [Finder.Hit]) -> [Finder.Hit] {
                let l = all.enumerated().sorted { a, b in
                    let x = a.element.at ?? .distantPast, y = b.element.at ?? .distantPast
                    return x != y ? x > y : a.offset < b.offset
                }.map(\.element)
                guard l.count > 60 else { return l }
                let kept = Set(l.lazy.filter { $0.chat == here }.prefix(30).map(\.id))
                var room = 60 - kept.count
                return l.filter { h in
                    if kept.contains(h.id) { return true }
                    room -= 1
                    return room >= 0
                }
            }
            for e in list {
                // 够六十句了，而且剩下的对话最后一句都比这六十句早：不用再读
                if Task.isCancelled { return [] }      // 又换了搜的字、又来了新消息：这一趟不用了，别接着翻
                if here == nil, out.count >= 60, let last = out.last?.at, e.date <= last { break }
                guard let p = shelf.page(e.id) else { continue }
                var got = 0
                for l in p.lines.reversed() where got < 60 {
                    guard let s = Finder.found(l, k) else { continue }
                    got += 1
                    out.append(Finder.Hit(chat: e.id, line: l.id, title: e.title, text: Finder.around(s.text, k), mine: l.mine, at: l.at, who: l.mine ? nil : l.who ?? (e.group == nil ? e.who : nil), spot: s.said ? Finder.spot(s.text, k) : nil))
                }
                out = newest(out)      // 一段里命中再多，也不把别的对话里更近的挤掉
            }
            return out
        }
        return await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }

    /// 哪些日子有话（有日子的才算）
    func chatDays() async -> Set<String> {
        let shelf = shelf, list = entries
        return await Task.detached { () -> Set<String> in
            Set(list.flatMap { e in shelf.page(e.id)?.lines.compactMap { $0.at.map(Recall.day) } ?? [] })
        }.value
    }

    nonisolated static let dayCap = 3000

    /// 总时间线：那天（2026-12-07）所有聊天里的话，按时间排在一起
    func dayLines(_ key: String) async -> [Finder.Hit] { await rangeLines(key, key, bare: true) }

    /// 从哪天到哪天（都含），所有聊天按时间排。only：只看这几段
    /// words：只要正文里提到这个的，给整句——忘掉的字按整句的位置盖，得盖完再截（见 recall）
    /// bare：没有字的（只发了图、文件、表情）也要，写成一个词
    func rangeLines(_ from: String, _ to: String, only: Set<UUID>? = nil, words: String? = nil, cap: Int = Home.dayCap, bare: Bool = false) async -> [Finder.Hit] {
        let shelf = shelf, list = entries.filter { only?.contains($0.id) ?? true }
        return await Task.detached { () -> [Finder.Hit] in
            var out: [Finder.Hit] = [], order: [UUID: Int] = [:]      // 同一时间的，照原来的先后
            for e in list {
                guard let p = shelf.page(e.id) else { continue }
                var prev: Date?
                for l in p.lines {
                    let at = l.at ?? (l.mine ? nil : prev)      // 以前 AI 的回复没记时间：算在它回的那句的时候
                    prev = at ?? prev
                    let sign = l.text.isEmpty && bare ? Finder.sign(l) : nil
                    guard !l.text.isEmpty || sign != nil, l.cue != true, let at else { continue }
                    let d = Recall.day(at)
                    guard d >= from, d <= to else { continue }
                    if let words, Finder.seen(l.text, words) == nil { continue }
                    let part = sign ?? (words != nil ? l.text : String(l.text.prefix(200)).replacingOccurrences(of: "\n", with: " "))
                    order[l.id] = order.count
                    out.append(Finder.Hit(chat: e.id, line: l.id, title: e.title, text: part, mine: l.mine, at: at, who: l.mine ? nil : l.who ?? (e.group == nil ? e.who : nil)))
                }
            }
            return Array(out.sorted { ($0.at ?? .distantPast, order[$0.line] ?? 0) < ($1.at ?? .distantPast, order[$1.line] ?? 0) }.prefix(cap))
        }.value
    }
}

extension Finder {
    /// 给 AI 看的一截：先按整句的位置盖掉忘了的，再看还提没提到，最后才截
    nonisolated static func veiled(_ text: String, _ cuts: [Range<Int>], _ words: String?) -> String? {
        let t = Vault.cover(text, cuts)
        guard let words else { return t }
        return seen(t, words).map { around($0, words) }
    }

    /// 没有字的一条发的是什么（跟对话列表里写的一样）。什么都没有的是空的
    nonisolated static func sign(_ l: Page.Line) -> String? {
        if l.voice != nil { return String(localized: "[语音]") }
        let acts = l.acts ?? []
        if l.files?.isEmpty == false || acts.contains(where: { $0.name == "make_file" && Home.madeFile($0.result) != nil }) { return String(localized: "[文件]") }
        if l.meme != nil || acts.contains(where: { $0.meme != nil }) { return String(localized: "[表情]") }
        return l.pictures?.isEmpty == false || acts.contains(where: { Home.showy($0) }) ? String(localized: "[图片]") : nil
    }

    /// 一段字里有没有：原样的有就给原样，隔着记号的给去掉记号的
    nonisolated static func seen(_ text: String, _ k: String) -> String? {
        if text.localizedCaseInsensitiveContains(k) { return text }
        let marks: Set<UInt8> = [0x2A, 0x60, 0x7E]      // * ` ~
        guard text.utf8.contains(where: { marks.contains($0) }) else { return nil }
        let t = String(decoding: text.utf8.filter { !marks.contains($0) }, as: UTF8.self)
        return t.localizedCaseInsensitiveContains(k) ? t : nil
    }

    /// 这句里哪儿提到了：正文、附件的名字、图里认出来的字。隔着星号、反引号的也认（屏幕上看不见它们）。said：是正文里的
    nonisolated static func found(_ l: Page.Line, _ k: String) -> (text: String, said: Bool)? {
        func has(_ s: String) -> Bool { s.localizedCaseInsensitiveContains(k) }
        if let t = seen(l.text, k) { return (t, true) }
        if let f = l.files?.first(where: has) { return (f, false) }
        if let s = l.sight, s != "（手机没看出什么）", has(s) { return (s, false) }
        return nil
    }

    /// 搜到的那几个字在这句的几分之几（按长短估）。短的不用
    nonisolated static func spot(_ text: String, _ k: String) -> Double? {
        guard text.count > 200, let r = text.range(of: k, options: .caseInsensitive) else { return nil }
        return Double(text.distance(from: text.startIndex, to: r.lowerBound)) / Double(text.count)
    }

    /// 原话里搜到的那几个字前后各留一点
    nonisolated static func around(_ text: String, _ k: String) -> String {
        guard let r = text.range(of: k, options: .caseInsensitive) else { return String(text.prefix(80)) }
        let a = text.index(r.lowerBound, offsetBy: -20, limitedBy: text.startIndex) ?? text.startIndex
        let b = text.index(r.upperBound, offsetBy: 50, limitedBy: text.endIndex) ?? text.endIndex
        return (a > text.startIndex ? "…" : "") + text[a..<b].replacingOccurrences(of: "\n", with: " ") + (b < text.endIndex ? "…" : "")
    }
}
