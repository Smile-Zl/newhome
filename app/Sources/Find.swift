import SwiftUI

/// 找以前说过的：搜几个字，或者在日历上点某一天
struct Finder: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    @State private var words = ""
    @State private var hits: [Hit] = []
    @State private var days: [DateComponents: Hit] = [:]
    @State private var day = Date.now
    @State private var looking = false
    @AppStorage("myName") private var myName = ""

    /// 找到的一句：在哪段聊天、哪一句、原话一小段
    nonisolated struct Hit: Identifiable, Hashable, Sendable { let id = UUID(); let chat: UUID; let line: UUID; let title: String; let text: String; let mine: Bool; let at: Date? }

    var body: some View {
        NavigationStack {
            List {
                if !words.trimmingCharacters(in: .whitespaces).isEmpty {      // 搜栏里有字：出搜到的；没字：日历
                    if looking { ProgressView().frame(maxWidth: .infinity) }
                    Section {
                        ForEach(hits) { h in
                            Button { go(h) } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(spacing: 8) {
                                        let who = h.mine ? myName.trimmingCharacters(in: .whitespaces) : (home.mind?.name ?? "AI")
                                        if !who.isEmpty { Text(who).font(.subheadline.weight(.semibold)) }
                                        if let at = h.at { Text(at.formatted(.dateTime.locale(Locale(identifier: "zh_CN")).month().day().hour().minute())).font(.caption).foregroundStyle(.secondary) }
                                        Spacer()
                                    }
                                    Text(Finder.mark(h.text, words)).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                                    Text(h.title).font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    } header: { if !looking { Text(hits.isEmpty ? "没找到" : "找到 \(hits.count) 条\(hits.count >= 60 ? "（只列最近的 60 条）" : "")") } }
                } else {
                    Section {
                        DatePicker("哪天", selection: $day, in: ...Date.now, displayedComponents: .date)
                            .datePickerStyle(.graphical)
                            .environment(\.locale, Locale(identifier: "zh_CN"))
                    } footer: { Text(days.isEmpty ? "从这一版开始的聊天才记了日期，更早的用上面搜索。" : "点一天，跳到那天的第一句。") }
                    if let h = days[Calendar.current.dateComponents([.year, .month, .day], from: day)] {
                        Button { go(h) } label: { Label("看这天：" + h.title, systemImage: "arrow.right.circle") }
                    } else if !days.isEmpty {
                        Text("这天没聊").foregroundStyle(.secondary)
                    }
                }
            }
            .modifier(Floor())
            .navigationTitle("查找").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $words, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索聊天记录")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
            .task(id: words) {
                try? await Task.sleep(for: .milliseconds(250))      // 停一下再搜，打字时不一直扫
                if Task.isCancelled { return }
                looking = true
                hits = await home.findLines(words)
                looking = false
            }
            .task { days = await home.chatDays() }
            .onChange(of: day) { _, d in      // 点了哪天就直接跳过去
                if let h = days[Calendar.current.dateComponents([.year, .month, .day], from: d)] { go(h) }
            }
        }
    }

    private func go(_ h: Hit) {
        dismiss()
        if h.chat != home.id { home.open(h.chat) }
        home.goChat += 1
        Task { try? await Task.sleep(for: .milliseconds(350)); home.jumpTo = h.line }
    }

    /// 搜到的字加粗
    static func mark(_ text: String, _ w: String) -> AttributedString {
        var a = AttributedString(text)
        let k = w.trimmingCharacters(in: .whitespaces)
        var from = a.startIndex
        while !k.isEmpty, let r = a[from...].range(of: k, options: .caseInsensitive) {      // 每处都标：按钮色、加粗
            a[r].font = .subheadline.bold()
            a[r].foregroundColor = .accentColor
            from = r.upperBound
        }
        return a
    }
}

extension Home {
    /// 所有聊天里搜这几个字（在后台读，最多回 60 句，新的在前）
    func findLines(_ words: String) async -> [Finder.Hit] {
        let k = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return [] }
        let shelf = shelf, list = entries
        return await Task.detached { () -> [Finder.Hit] in
            var out: [Finder.Hit] = []
            for e in list {
                guard let p = shelf.page(e.id) else { continue }
                for l in p.lines.reversed() where l.text.localizedCaseInsensitiveContains(k) {
                    out.append(Finder.Hit(chat: e.id, line: l.id, title: e.title, text: Finder.around(l.text, k), mine: l.mine, at: l.at))
                    if out.count >= 60 { return out }
                }
            }
            return out
        }.value
    }

    /// 每天的第一句（有日子的才算）
    func chatDays() async -> [DateComponents: Finder.Hit] {
        let shelf = shelf, list = entries
        return await Task.detached { () -> [DateComponents: Finder.Hit] in
            var out: [DateComponents: Finder.Hit] = [:]
            let cal = Calendar.current
            for e in list {
                guard let p = shelf.page(e.id) else { continue }
                for l in p.lines {
                    guard let at = l.at else { continue }
                    let k = cal.dateComponents([.year, .month, .day], from: at)
                    if let had = out[k], let t = had.at, t <= at { continue }
                    out[k] = Finder.Hit(chat: e.id, line: l.id, title: e.title, text: l.text, mine: l.mine, at: at)
                }
            }
            return out
        }.value
    }
}

extension Finder {
    /// 原话里搜到的那几个字前后各留一点
    nonisolated static func around(_ text: String, _ k: String) -> String {
        guard let r = text.range(of: k, options: .caseInsensitive) else { return String(text.prefix(80)) }
        let a = text.index(r.lowerBound, offsetBy: -20, limitedBy: text.startIndex) ?? text.startIndex
        let b = text.index(r.upperBound, offsetBy: 50, limitedBy: text.endIndex) ?? text.endIndex
        return (a > text.startIndex ? "…" : "") + text[a..<b].replacingOccurrences(of: "\n", with: " ") + (b < text.endIndex ? "…" : "")
    }
}
