import SwiftUI
import Speech

/// 能力分开选：每样能力用哪家，默认「自动」——正在聊的那家自己会的 → 手机本机 → 借别家
enum Ability {
    /// 听你说话：在哪认字
    nonisolated enum Hear: String, CaseIterable, Identifiable {
        case auto, device, cloud
        var id: String { rawValue }
        var name: String {
            switch self {
            case .auto: String(localized: "自动")
            case .device: String(localized: "仅在本机")
            case .cloud: String(localized: "Apple 服务器")
            }
        }
    }
    nonisolated static var hear: Hear { Hear(rawValue: UserDefaults.standard.string(forKey: "ability.hear") ?? "") ?? .auto }

    /// 说的是哪种语言：自己选过的；没选就照手机的语言（不是界面的：界面是英文的人，嘴上说的可能是日语）
    nonisolated static var tongue: Locale {
        let all = SFSpeechRecognizer.supportedLocales().map { $0.identifier(.bcp47) }
        if let mine = UserDefaults.standard.string(forKey: "ability.hear.lang"), all.contains(mine) { return Locale(identifier: mine) }
        return Locale(identifier: Locale.preferredLanguages.lazy.compactMap { match($0, in: all) }.first ?? "zh-CN")
    }
    /// 手机的语言对上能认的哪一种：先找同一个地区的，没有就用最常见的那种。中文分普通话、台湾、香港
    nonisolated static func match(_ want: String, in all: [String]) -> String? {
        let l = Locale(identifier: want), code = l.language.languageCode?.identifier, region = l.region?.identifier ?? ""
        let same = all.filter { Locale(identifier: $0).language.languageCode?.identifier == code }.sorted()
        func at(_ r: String) -> String? { same.first { Locale(identifier: $0).region?.identifier == r } }
        if code == "zh" {
            let old = l.language.script?.identifier == "Hant" || ["TW", "HK", "MO"].contains(region)
            return (old ? at(["HK", "MO"].contains(region) ? "HK" : "TW") : at("CN")) ?? same.first
        }
        return at(region) ?? ["en": "US", "es": "ES", "pt": "BR", "fr": "FR", "de": "DE", "it": "IT", "ar": "SA", "nl": "NL"][code ?? ""].flatMap(at) ?? same.first
    }
    /// 能选的语言，按界面上的叫法排
    static var tongues: [(id: String, name: String)] {
        SFSpeechRecognizer.supportedLocales().map { $0.identifier(.bcp47) }.map { (id: $0, name: Locale.shown.localizedString(forIdentifier: $0) ?? $0) }.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    /// 这次认字要不要只在本机：自动＝本机能认就本机。nil＝选了「仅在本机」但这台手机认不了，不能开始
    nonisolated static func onDevice(_ rec: SFSpeechRecognizer) -> Bool? {
        switch hear {
        case .auto: rec.supportsOnDeviceRecognition
        case .device: rec.supportsOnDeviceRecognition ? true : nil
        case .cloud: false
        }
    }
    static let noDevice = String(localized: "此设备不支持本机语音识别，可在「设置 → 服务配置」中更改识别位置")

    /// 看图：正在聊的 AI 看不了图时向谁借。空＝自动（第一家能看图的），none＝不借、只在手机上认字
    static var eyes: String { UserDefaults.standard.string(forKey: "ability.eyes") ?? "" }
}

/// 设置 → 服务配置
struct AbilityPage: View {
    @Environment(Home.self) private var home
    @AppStorage("ability.hear") private var hear = Ability.Hear.auto.rawValue
    @AppStorage("ability.hear.lang") private var lang = ""
    private let tongues = Ability.tongues
    @AppStorage("ability.eyes") private var eyes = ""
    @AppStorage("ability.tone") private var tone = true
    @AppStorage("search.kind") private var seek = "none"
    @AppStorage("tts.kind") private var tts = Tts.Kind.system.rawValue

    var body: some View {
        Form {
          Group {
            Section {
                Picker("识别位置", selection: $hear) { ForEach(Ability.Hear.allCases) { Text($0.name).tag($0.rawValue) } }
                Picker("识别语言", selection: $lang) {
                    Text("跟随系统").tag("")
                    ForEach(tongues, id: \.id) { Text($0.name).tag($0.id) }
                }
                .pickerStyle(.navigationLink)
            } header: { Text("语音识别").head() } footer: { Group {
                Text(hearNote) }.foot() }
            Section {
                Picker("识别方式", selection: $eyes) {
                    Text("自动").tag("")
                    ForEach(home.minds.filter { $0.blind != true }) { Text($0.name).tag($0.id) }
                    if !eyes.isEmpty, eyes != "none", !home.minds.contains(where: { $0.id == eyes && $0.blind != true }) { Text("不可用的服务").tag(eyes) }
                    Text("仅在本机识别").tag("none")
                }
            } header: { Text("图片识别").head() } footer: { Group {
                Text("当前对话的 AI 支持图片时，原图直接发送给它。不支持时，按此处的方式识别后再交给它：选择其他 AI 时会先询问你；仅在本机识别时，图片不会发送给其他服务，可识别文字、二维码、人脸数量、动物和常见物体。") }.foot() }
            DrawSection()
            SpotSection()
            Section {
                Toggle("语气识别", isOn: $tone)
            } footer: { Group {
                Text("语音通话时，在本机根据语速、停顿和音高与你平时的说话习惯进行比较，并将明显的变化作为参考提供给 AI。录音不会因此上传。") }.foot() }
            Section {
                NavigationLink { TtsPage() } label: {
                    HStack { Text("语音朗读"); Spacer(); Text((Tts.Kind(rawValue: tts) ?? .system).name).foregroundStyle(.secondary) }
                }
                NavigationLink { SitesPage() } label: { Text("网站数据") }
                NavigationLink { SeekPage() } label: {
                    HStack { Text("联网搜索"); Spacer(); Text(Seek.Kind(rawValue: seek).map(\.name) ?? String(localized: "未配置")).foregroundStyle(.secondary) }
                }
            } footer: { Group {
                Text("当前对话的 AI 自带联网搜索时会优先使用；外部搜索服务供其他 AI 使用。") }.foot() }
          }
          .themedRow()      // 行底跟着「表面」走
        }
        .modifier(Floor())
        .navigationTitle("服务配置").navigationBarTitleDisplayMode(.inline)
    }

    private var hearNote: String {
        let local = SFSpeechRecognizer(locale: Ability.tongue)?.supportsOnDeviceRecognition == true
        switch Ability.Hear(rawValue: hear) ?? .auto {
        case .auto: return String(localized: "用于语音消息转写和语音通话。设备支持时在本机识别，音频不会为识别发送给 Apple；不支持时发送至 Apple 服务器识别。")
        case .device: return local ? String(localized: "语音识别在本机进行，音频不会为识别发送给 Apple。已发送的语音消息录音会随聊天记录保存和备份。") : String(localized: "此设备暂不支持当前语言的本机识别，语音消息转写和语音通话将无法使用。请改为「自动」。")
        case .cloud: return String(localized: "优先使用 Apple 服务器识别，音频会发送给 Apple，需要联网；服务器不可用时，系统可能改用本机识别。")
        }
    }
}

/// 听语气：识别结果里带的语速、停顿、音高，跟她自己平时比。都在手机上算，不上传录音
nonisolated struct Tone: Sendable {
    var rate: Double        // 语速（每分钟词数，系统算的）
    var pause: Double       // 平均停顿（秒）
    var pitch: Double?      // 平均音高（系统给的对数值，只跟她自己比）
    var seconds: Double     // 这句说了多久

    init?(_ m: SFSpeechRecognitionMetadata?) {
        guard let m, m.speechDuration > 0 else { return nil }
        rate = m.speakingRate
        pause = m.averagePauseDuration
        seconds = m.speechDuration
        if let v = m.voiceAnalytics {
            let p = v.pitch.acousticFeatureValuePerFrame, on = v.voicing.acousticFeatureValuePerFrame
            let voiced = p.indices.filter { $0 < on.count ? on[$0] > 0.5 : true }.map { p[$0] }
            pitch = voiced.count >= 10 ? voiced.reduce(0, +) / Double(voiced.count) : nil
        } else { pitch = nil }
    }

    static var on: Bool { UserDefaults.standard.object(forKey: "ability.tone") as? Bool ?? true }

    /// 跟平时比，有明显不一样的写出来（最多两项）；顺便把这句算进「平时」。攒够 10 句以前不下结论
    static func note(_ t: Tone, text: String) -> String {
        guard on, t.seconds >= 2, text.count >= 6, t.rate > 0 else { return "" }
        let d = UserDefaults.standard
        var b = d.dictionary(forKey: "tone.base") as? [String: Double] ?? [:]
        let n = b["n"] ?? 0
        var out: [String] = []
        if n >= 10 {
            let rate = b["rate"] ?? t.rate, pause = b["pause"] ?? t.pause
            if t.rate > rate * 1.3 { out.append("比平时说得快") } else if t.rate < rate * 0.72 { out.append("比平时说得慢") }
            if t.pause > max(pause * 1.8, 0.35) { out.append("停顿比平时多") }
            if let p = t.pitch, let mean = b["pitch"], let dev = b["pitchDev"], dev > 0 {
                if p > mean + 2.2 * dev { out.append("声音比平时高") } else if p < mean - 2.2 * dev { out.append("声音比平时低") }
            }
        }
        // 平时：慢慢跟着走（新的一句占十分之一）
        let w = n < 10 ? 1 / (n + 1) : 0.1
        func mix(_ k: String, _ v: Double) { b[k] = (b[k] ?? v) * (1 - w) + v * w }
        if let p = t.pitch { b["pitchDev"] = (b["pitchDev"] ?? 0) * (1 - w) + abs(p - (b["pitch"] ?? p)) * w; mix("pitch", p) }
        mix("rate", t.rate); mix("pause", t.pause)
        b["n"] = n + 1
        d.set(b, forKey: "tone.base")
        return out.prefix(2).joined(separator: "、")
    }
}
