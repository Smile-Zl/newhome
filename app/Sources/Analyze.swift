import AVFoundation
import Speech

/// 苹果新的语音识别（SpeechAnalyzer）：全在手机上认，更快，长录音也稳。
/// 这台手机、这种语言用不了，或者语言模型还没下好，就退回原来的识别（模型在后台装，下次就能用）
nonisolated enum Analyze {
    /// 现在能不能用新的：设置里没选「Apple 服务器」、这种语言支持、模型已经装好
    static func locale() async -> Locale? {
        guard Ability.hear != .cloud, SpeechTranscriber.isAvailable else { return nil }
        guard let l = await SpeechTranscriber.supportedLocale(equivalentTo: Ability.tongue) else { return nil }
        let installed = await SpeechTranscriber.installedLocales
        guard installed.contains(where: { $0.identifier(.bcp47) == l.identifier(.bcp47) }) else {
            install(l)      // 没装：后台装上，这次先用原来的
            return nil
        }
        return l
    }

    /// 让系统在后台装这种语言的识别模型（系统自己下载，只装一次）
    private static func install(_ l: Locale) {
        Task.detached(priority: .background) {
            let t = SpeechTranscriber(locale: l, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
            if let r = try? await AssetInventory.assetInstallationRequest(supporting: [t]) { try? await r.downloadAndInstall() }
        }
    }

    /// 一段录好的语音转成字
    static func file(_ url: URL, _ l: Locale) async -> String? {
        guard let audio = try? AVAudioFile(forReading: url) else { return nil }
        let t = SpeechTranscriber(locale: l, preset: .transcription)
        let analyzer = SpeechAnalyzer(modules: [t])
        let collect = Task { () -> String in
            var all = ""
            for try await r in t.results where r.isFinal { all += String(r.text.characters) }
            return all
        }
        do {
            if let last = try await analyzer.analyzeSequence(from: audio) { try await analyzer.finalizeAndFinish(through: last) }
            else { await analyzer.cancelAndFinishNow() }
        } catch { collect.cancel(); return nil }
        return try? await collect.value
    }
}
