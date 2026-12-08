import AVFoundation
import Speech

/// 苹果新的语音识别（SpeechAnalyzer）：全在手机上认，更快，长录音也稳。
/// 这台手机、这种语言用不了，或者语言模型还没下好，就退回原来的识别（模型在后台装，下次就能用）
nonisolated enum Analyze {
    /// 现在能不能用新的：设置里没选「Apple 服务器」、这种语言支持、模型已经装好
    static func locale() async -> Locale? {
        guard Ability.hear != .cloud, SpeechTranscriber.isAvailable else { return nil }
        var found = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current)
        if found == nil { found = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "zh-CN")) }
        guard let l = found else { return nil }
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

/// 输入框说话转字用的：一边说一边出字
nonisolated final class LiveAnalyze: @unchecked Sendable {
    private let transcriber: SpeechTranscriber
    private let analyzer: SpeechAnalyzer
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let stream: AsyncStream<AnalyzerInput>
    private let lock = NSLock()
    private var converter: AVAudioConverter?
    private var target: AVAudioFormat?
    private var results: Task<Void, Never>?

    init(_ l: Locale) {
        transcriber = SpeechTranscriber(locale: l, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
        analyzer = SpeechAnalyzer(modules: [transcriber])
        (stream, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
    }

    /// 开始：认出来的（已定的 + 正在变的）每次都整句送回来；done 表示认完了
    func start(_ heard: @escaping @Sendable (String, Bool) -> Void) async throws {
        guard let f = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw CocoaError(.featureUnsupported) }
        try await analyzer.prepareToAnalyze(in: f)
        lock.withLock { target = f }
        try await analyzer.start(inputSequence: stream)
        let t = transcriber
        results = Task {
            var fixed = "", moving = ""
            do {
                for try await r in t.results {
                    let s = String(r.text.characters)
                    if r.isFinal { fixed += s; moving = "" } else { moving = s }
                    heard(fixed + moving, false)
                }
            } catch {}
            heard(fixed + moving, true)
        }
    }

    /// 音频线程送来的一块：换成它要的格式再送进去
    func feed(_ buf: AVAudioPCMBuffer) {
        let (target, conv) = lock.withLock { () -> (AVAudioFormat?, AVAudioConverter?) in
            guard let target else { return (nil, nil) }
            if buf.format == target { return (target, nil) }
            if converter == nil || converter?.inputFormat != buf.format { converter = AVAudioConverter(from: buf.format, to: target) }
            return (target, converter)
        }
        guard let target else { return }
        guard let conv else { if buf.format == target { input.yield(AnalyzerInput(buffer: buf)) }; return }
        let ratio = target.sampleRate / buf.format.sampleRate
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(Double(buf.frameLength) * ratio) + 16) else { return }
        nonisolated(unsafe) var given = false
        var err: NSError?
        conv.convert(to: out, error: &err) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return buf
        }
        if err == nil, out.frameLength > 0 { input.yield(AnalyzerInput(buffer: out)) }
    }

    /// 说完了：把已经说的认完
    func finish() async {
        input.finish()
        try? await analyzer.finalizeAndFinishThroughEndOfInput()
    }

    func cancel() {
        input.finish()
        results?.cancel()
        Task { await analyzer.cancelAndFinishNow() }
    }
}
