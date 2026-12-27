import MetricKit
import SwiftUI

/// 意外退出、长时间无响应的记录：系统在之后打开时交过来（MetricKit），只存在本机，留最近十份。
/// 里面是系统写的版本、机型和出错的代码位置，没有聊天内容和密钥。对方在「反馈」里看过、自己点分享才会发出去。
nonisolated final class Diagnostics: NSObject, MXMetricManagerSubscriber, Sendable {
    static let shared = Diagnostics()
    static let most = 10
    static var folder: URL { .libraryDirectory.appending(path: "Diagnostics") }

    static func begin() { MXMetricManager.shared.add(shared) }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for p in payloads where !((p.crashDiagnostics ?? []).isEmpty && (p.hangDiagnostics ?? []).isEmpty) {
            Diagnostics.keep(p.jsonRepresentation(), at: p.timeStampEnd)
        }
    }

    struct Fault: Identifiable, Equatable {
        let file: URL
        let at: Date
        let crash: Bool      // false 是长时间无响应
        let note: String      // 系统给的原因，一行
        var id: String { file.lastPathComponent }
    }

    static func keep(_ d: Data, at: Date, in dir: URL = folder) {
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try? d.write(to: dir.appending(path: "\(Int(at.timeIntervalSince1970))-\(UUID().uuidString.prefix(4)).json"), options: .atomic)
        for old in files(dir).dropFirst(most) { try? fm.removeItem(at: old) }
    }

    /// 新的在前
    private static func files(_ dir: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    static func faults(in dir: URL = folder) -> [Fault] {
        files(dir).compactMap { f in
            guard let d = try? Data(contentsOf: f), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return nil }
            let crash = (o["crashDiagnostics"] as? [[String: Any]])?.first, hang = (o["hangDiagnostics"] as? [[String: Any]])?.first
            guard let one = crash ?? hang else { return nil }
            let m = one["diagnosticMetaData"] as? [String: Any] ?? [:]
            let why = ["terminationReason", "hangDuration"].compactMap { m[$0] as? String }.first ?? (m["signal"] as? NSNumber).map { "signal \($0)" } ?? ""
            let at = f.lastPathComponent.prefix { $0 != "-" }
            return Fault(file: f, at: Date(timeIntervalSince1970: Double(at) ?? 0), crash: crash != nil, note: why)
        }
    }
}

/// 反馈里带的那一份文字
nonisolated enum Report {
    static var version: String {
        let i = Bundle.main.infoDictionary ?? [:]
        return "\(i["CFBundleShortVersionString"] as? String ?? "?") (\(i["CFBundleVersion"] as? String ?? "?"))"
    }

    /// iPhone17,1 这样的型号
    static var device: String {
        if let sim = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return sim }
        var u = utsname()
        uname(&u)
        return withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    static var system: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "")
    }

    static var language: String { Bundle.main.preferredLocalizations.first ?? "?" }

    static func text(_ words: String, faults: [Diagnostics.Fault]?) -> String {
        var out = [words.trimmingCharacters(in: .whitespacesAndNewlines)].filter { !$0.isEmpty }
        if let faults {
            out.append("Yowo \(version)\niOS \(system)\n\(device)\n\(language)")
            let opened = Opening.all.map { "\($0.at.formatted(.iso8601)) \($0.back ? "back" : "home") \($0.code)" }
            if !opened.isEmpty { out.append("openings\n" + opened.joined(separator: "\n")) }
            for f in faults {
                let raw = (try? String(contentsOf: f.file, encoding: .utf8)) ?? ""
                out.append("—— \(f.crash ? "crash" : "hang") \(f.at.formatted(.iso8601)) \(f.note)\n\(raw)")
            }
        }
        return out.joined(separator: "\n\n")
    }

    /// 写成一个文件交给系统分享面板
    static func file(_ words: String, faults: [Diagnostics.Fault]?) -> URL? {
        let to = URL.temporaryDirectory.appending(path: String(localized: "Yowo 反馈") + ".txt")
        return (try? Data(text(words, faults: faults).utf8).write(to: to, options: .atomic)) == nil ? nil : to
    }
}

struct FeedbackPage: View {
    @Environment(Home.self) private var home
    @AppStorage("feedbackDraft") private var words = ""      // 写到一半退出去，回来还在
    @State private var attach = true
    @State private var faults: [Diagnostics.Fault] = []
    @State private var out: Works.Shared?

    private var empty: Bool { words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        List {
            Group {
                Section { TextField("描述遇到的问题或建议", text: $words, axis: .vertical).lineLimit(6...14) }
                Section {
                    Toggle("附上诊断信息", isOn: $attach)
                    if attach { NavigationLink("查看诊断信息") { DiagnosticsPage(faults: $faults) } }
                }
            }
            .themedRow()
        }
        .modifier(Floor())
        .navigationTitle("报告问题").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("分享") {
                    out = Report.file(words, faults: attach ? faults : nil).map { Works.Shared(url: $0) }
                    if out == nil { home.flash(String(localized: "未能生成文件，请检查存储空间")) }
                }
                    .disabled(empty && (!attach || faults.isEmpty))
            }
        }
        .share($out)
        .onAppear { faults = Diagnostics.faults() }
    }
}

/// 附上的是什么，原样看得到
private struct DiagnosticsPage: View {
    @Binding var faults: [Diagnostics.Fault]

    var body: some View {
        List {
            Group {
                Section {
                    LabeledContent("版本", value: Report.version)
                    LabeledContent("系统", value: "iOS \(Report.system)")
                    LabeledContent("设备型号", value: Report.device)
                    LabeledContent("界面语言", value: Locale.current.localizedString(forIdentifier: Report.language) ?? Report.language)
                }
                let opened = Opening.all
                if !opened.isEmpty {
                    Section(header: Text("启动记录").head()) {
                        ForEach(opened) { o in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(o.back ? "恢复到上次页面" : "从首页开始")
                                Text(verbatim: o.at.formatted(Date.FormatStyle(date: .abbreviated, time: .standard, locale: Locale.shown)) + " · " + o.code).font(.ui(.footnote)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if !faults.isEmpty {
                    Section(header: Text("异常记录").head()) {
                        ForEach(faults) { f in
                            NavigationLink { FaultPage(fault: f) } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(f.crash ? "意外退出" : "长时间无响应")
                                    Text(f.at.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Locale.shown))).font(.ui(.footnote)).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .onDelete { at in
                            for i in at { try? FileManager.default.removeItem(at: faults[i].file) }
                            faults.remove(atOffsets: at)
                        }
                    }
                }
            }
            .themedRow()
        }
        .modifier(Floor())
        .navigationTitle("诊断信息").navigationBarTitleDisplayMode(.inline)
    }
}

private struct FaultPage: View {
    let fault: Diagnostics.Fault
    @State private var text = ""

    var body: some View {
        ScrollView {
            LongText(text: text).padding()
        }
        .navigationTitle(fault.crash ? "意外退出" : "长时间无响应").navigationBarTitleDisplayMode(.inline)
        .task { text = String(((try? String(contentsOf: fault.file, encoding: .utf8)) ?? "").prefix(40_000)) }      // 太长的一次排不动，看前面这些；分享出去的是整份
    }
}

/// 隐私政策。稿子在 design/上架/隐私政策.md，改完跑 tools/privacy.py 生成 App 里的中英两份
struct PolicyPage: View {
    static func text(_ lang: String) -> String {
        Bundle.main.url(forResource: "privacy-" + lang, withExtension: "md", subdirectory: "Manual").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }

    var body: some View {
        ScrollView {
            Words(text: Self.text(Locale.chinese ? "zh" : "en")).frame(maxWidth: 680, alignment: .leading).frame(maxWidth: .infinity).padding(20)
        }
        .modifier(Floor())
        .navigationTitle("隐私政策").navigationBarTitleDisplayMode(.inline)
    }
}
