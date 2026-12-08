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
            case .auto: "自动"
            case .device: "仅在本机"
            case .cloud: "Apple 服务器"
            }
        }
    }
    nonisolated static var hear: Hear { Hear(rawValue: UserDefaults.standard.string(forKey: "ability.hear") ?? "") ?? .auto }

    /// 这次认字要不要只在本机：自动＝本机能认就本机。nil＝选了「仅在本机」但这台手机认不了，不能开始
    nonisolated static func onDevice(_ rec: SFSpeechRecognizer) -> Bool? {
        switch hear {
        case .auto: rec.supportsOnDeviceRecognition
        case .device: rec.supportsOnDeviceRecognition ? true : nil
        case .cloud: false
        }
    }
    static let noDevice = "此设备不支持本机语音识别，可在「设置 → 工具 → 能力」中更改识别位置"

    /// 看图：正在聊的 AI 看不了图时向谁借。空＝自动（第一家能看图的），none＝不借、只在手机上认字
    static var eyes: String { UserDefaults.standard.string(forKey: "ability.eyes") ?? "" }
}

/// 设置 → 工具 → 能力
struct AbilityPage: View {
    @Environment(Home.self) private var home
    @AppStorage("ability.hear") private var hear = Ability.Hear.auto.rawValue
    @AppStorage("ability.eyes") private var eyes = ""
    @AppStorage("search.kind") private var seek = "none"
    @AppStorage("tts.kind") private var tts = Tts.Kind.system.rawValue

    var body: some View {
        Form {
            Section {
                Picker("识别位置", selection: $hear) { ForEach(Ability.Hear.allCases) { Text($0.name).tag($0.rawValue) } }
            } header: { Text("语音识别") } footer: {
                Text(hearNote)
            }
            Section {
                Picker("备用服务", selection: $eyes) {
                    Text("自动").tag("")
                    ForEach(home.minds.filter { $0.blind != true }) { Text($0.name).tag($0.id) }
                    if !eyes.isEmpty, eyes != "none", !home.minds.contains(where: { $0.id == eyes && $0.blind != true }) { Text("不可用的服务").tag(eyes) }
                    Text("不使用备用服务").tag("none")
                }
            } header: { Text("图片识别") } footer: {
                Text("当前对话的 AI 支持图片时，原图直接发送给它。不支持时，会先询问你，再把原图发送给这里选择的备用服务识别，识别结果随消息发送给当前 AI。不使用备用服务、或所选服务不可用时，只在本机识别图片中的文字和画面内容，识别结果随消息发送给当前 AI。")
            }
            Section {
                NavigationLink { TtsPage() } label: {
                    HStack { Text("语音朗读"); Spacer(); Text((Tts.Kind(rawValue: tts) ?? .system).name).foregroundStyle(.secondary) }
                }
                NavigationLink { SeekPage() } label: {
                    HStack { Text("联网搜索"); Spacer(); Text(Seek.Kind(rawValue: seek).map(\.name) ?? "未配置").foregroundStyle(.secondary) }
                }
            } footer: {
                Text("当前对话的 AI 自带联网搜索时会优先使用；外部搜索服务供其他 AI 使用。")
            }
        }
        .modifier(Floor())
        .navigationTitle("能力").navigationBarTitleDisplayMode(.inline)
    }

    private var hearNote: String {
        let local = (SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")))?.supportsOnDeviceRecognition == true
        switch Ability.Hear(rawValue: hear) ?? .auto {
        case .auto: return "用于语音输入、语音消息和语音通话。设备支持时在本机识别，音频不会为识别发送给 Apple；不支持时发送至 Apple 服务器识别。"
        case .device: return local ? "语音识别在本机进行，音频不会为识别发送给 Apple。已发送的语音消息录音会随聊天记录保存和备份。" : "此设备暂不支持当前语言的本机识别，语音输入、语音消息转写和语音通话将无法使用。请改为「自动」。"
        case .cloud: return "优先使用 Apple 服务器识别，音频会发送给 Apple，需要联网；服务器不可用时，系统可能改用本机识别。"
        }
    }
}
