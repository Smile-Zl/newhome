import AVFoundation
import Speech
import SwiftUI

/// 语音条：点一下开始录，再点发送或者取消。先录在临时文件夹（不进备份），发出去才搬进聊天文件夹的 voices 里
@Observable final class Recorder {
    private(set) var on = false
    private(set) var started = Date.now
    /// 录满一分钟、或者被来电打断，录音已经停了：秒数停在 took
    private(set) var done = false
    @ObservationIgnored private(set) var took: Double = 0
    @ObservationIgnored private var round = 0
    /// 正在录：这时不放别的语音条，免得抢走录音
    static var busy = false
    static var drafts: URL { URL.temporaryDirectory.appending(path: "voice-drafts") }
    /// 最近的音量（0 到 1，一秒二十个），画那条往左滚的竖条用；lastAt 是最后一个的时候
    @ObservationIgnored private(set) var levels: [Float] = []
    @ObservationIgnored private(set) var lastAt = Date.now
    @ObservationIgnored private var rec: AVAudioRecorder?
    @ObservationIgnored private var file: URL?
    @ObservationIgnored private var meter: Task<Void, Never>?
    @ObservationIgnored private var wanted = false

    static let tick = 0.05      // 量一次音量隔多久

    func start(into dir: URL) async -> Bool {
        Player.shared.stop()
        Home.shared?.quiet()      // 正在朗读的也停：不然录进去的是它的声音
        guard !on, !wanted else { return false }
        wanted = true
        round += 1
        let mine = round
        let ok = await AVAudioApplication.requestRecordPermission()
        guard wanted, round == mine else { return false }      // 等权限的时候取消了（或者又点了一次）
        wanted = false
        guard ok else { Listener.release(); return false }
        let s = AVAudioSession.sharedInstance()
        do {
            try s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .duckOthers])
            try s.setActive(true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch { Listener.release(); return false }
        let u = dir.appending(path: UUID().uuidString + ".m4a")
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 22050, AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue]
        guard let r = try? AVAudioRecorder(url: u, settings: settings) else { Listener.release(); return false }
        r.isMeteringEnabled = true
        guard r.record(forDuration: 60) else { Listener.release(); return false }      // 一条最多一分钟
        (rec, file, started, on, levels, lastAt, done, took) = (r, u, .now, true, [], .now, false, 0)
        Recorder.busy = true
        meter = Task { [weak self] in
            while let self, let r = self.rec, !Task.isCancelled {
                if r.isRecording { self.took = r.currentTime; r.updateMeters() } else if !self.done { self.done = true }
                let db = r.isRecording ? r.averagePower(forChannel: 0) : -160      // 录满一分钟、被打断就停了：后面是平的
                self.levels.append(max(0, min(1, (db + 50) / 50)))
                if self.levels.count > 400 { self.levels.removeFirst(self.levels.count - 400) }
                self.lastAt = .now
                try? await Task.sleep(for: .seconds(Recorder.tick))
            }
        }
        return true
    }

    /// 录了多久（停了就停在实际录到的长度）
    var seconds: Double { done ? took : min(60, Date.now.timeIntervalSince(started)) }

    /// 停下：keep 是要发出去（太短的不算）；回临时文件和秒数
    func stop(keep: Bool) -> (file: URL, seconds: Double)? {
        wanted = false
        meter?.cancel()
        meter = nil
        guard on, let r = rec, let u = file else { return nil }
        let secs = done ? took : (r.currentTime > 0 ? r.currentTime : seconds)
        r.stop()
        (rec, file, on, done) = (nil, nil, false, false)
        Recorder.busy = false
        Listener.release()
        guard keep, secs >= 0.8 else { try? FileManager.default.removeItem(at: u); return nil }
        return (u, min(secs, 60))
    }
}

/// 放语音条：同时只放一条
@Observable final class Player {
    static let shared = Player()
    private(set) var playing: String?
    @ObservationIgnored private var p: AVAudioPlayer?
    @ObservationIgnored private var watch: Task<Void, Never>?

    func toggle(_ name: String, at url: URL) {
        if playing == name { stop(); return }
        guard !Recorder.busy else { return }
        stop(release: false)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        guard let p = try? AVAudioPlayer(contentsOf: url), p.play() else { Listener.rest(); return }
        (self.p, playing) = (p, name)
        watch = Task { [weak self] in
            while let self, let p = self.p, p.isPlaying, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
            if !Task.isCancelled { self?.playing = nil; Listener.rest() }      // 放完了：把音频让出来
        }
    }

    /// 放到一半停下也要把音频让出来，别的 App 的歌才会接着放
    func stop(release: Bool = true) {
        watch?.cancel()
        let was = p != nil
        p?.stop()
        (p, playing) = (nil, nil)
        if was, release { Listener.rest() }
    }
}

/// 说话转字：输入框里的麦克风。手机能在本机认的就只在本机认，不上传
@Observable final class Listener {
    static private(set) var busy = false      // 正在听写：朗读别来抢
    private(set) var on = false { didSet { Listener.busy = on } }
    private(set) var heard = ""          // 这一次说到现在认出来的
    var trouble: String?
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private var live: LiveAnalyze?      // 用苹果新识别的那一次
    @ObservationIgnored private var round = 0      // 第几次开：上一次晚到的结果不算
    @ObservationIgnored private var wanted = false // 还要不要开（等权限的时候被停了就不开）
    @ObservationIgnored private var watchers: [NSObjectProtocol] = []

    /// 开始听。先要两样权限：麦克风、语音识别
    func start() async {
        guard !on, !wanted else { return }
        Player.shared.stop()      // 在放的语音条先停：话筒和喇叭抢同一个音频
        Home.shared?.quiet()      // 正在朗读的也停
        defer { if !on { Listener.rest() } }      // 没开起来：声音让出去，原来放着的歌接着放
        trouble = nil
        round += 1
        let mine = round
        wanted = true
        let ok = await Listener.allowed()
        guard wanted, round == mine else { return }      // 等权限的时候停了、离开了、又点了一次
        guard ok else { wanted = false; trouble = Listener.lacks; return }
        // 先用苹果新的识别（全在手机上、更快）；用不了再用原来的
        let l = await Analyze.locale()
        guard wanted, round == mine else { return }
        if let l {
            if await startLive(l, mine) { return }
            guard wanted, round == mine else { return }
        }
        guard let rec = SFSpeechRecognizer(locale: Ability.tongue), rec.isAvailable else { wanted = false; trouble = String(localized: "当前无法使用语音识别"); return }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        guard let local = Ability.onDevice(rec) else { wanted = false; trouble = Ability.noDevice; return }
        req.requiresOnDeviceRecognition = local      // 在哪认：设置 → 能力，自动＝能在本机认就只在本机
        let session = AVAudioSession.sharedInstance()
        let engine = AVAudioEngine()
        do {
            try session.setCategory(.record, mode: .measurement)
            try session.setActive(true)
            try Listener.tap(engine, into: req)
        } catch {
            Listener.release()
            wanted = false
            trouble = String(localized: "麦克风暂时无法使用")
            return
        }
        heard = ""
        (self.engine, self.request, on) = (engine, req, true)
        watch(engine)
        task = Listener.listen(rec, req) { [weak self] text, done in
            Task { @MainActor in
                guard let self, self.round == mine else { return }
                if let text { self.heard = text }      // 停下以后最后那一句也收
                if done, self.on {
                    try? await Task.sleep(for: .milliseconds(150))      // 先让输入框收到最后一句
                    if self.round == mine { self.stop() }      // 等的时候又开了新的一轮：不去停它
                }
            }
        }
    }

    /// 新识别：接上麦克风，一边说一边出字。开不起来回 false（换原来的）
    private func startLive(_ l: Locale, _ mine: Int) async -> Bool {
        let live = LiveAnalyze(l)
        do {
            try await live.start { [weak self] text, done in
                Task { @MainActor in
                    guard let self, self.round == mine else { return }
                    self.heard = text
                    if done, self.on { self.stop() }
                }
            }
        } catch { live.cancel(); return false }
        guard wanted, round == mine else { live.cancel(); return true }
        let session = AVAudioSession.sharedInstance()
        let engine = AVAudioEngine()
        do {
            try session.setCategory(.record, mode: .measurement)
            try session.setActive(true)
            try Listener.tap(engine, into: live)
        } catch {
            live.cancel()
            Listener.release()
            wanted = false
            trouble = String(localized: "麦克风暂时无法使用")
            return true
        }
        heard = ""
        (self.engine, self.live, on) = (engine, live, true)
        watch(engine)
        return true
    }

    /// 来电话、换了耳机，麦克风会自己停：这次就算说完，认出来的留着。不然看着还在听，后面说的全没了
    private func watch(_ engine: AVAudioEngine) {
        let c = NotificationCenter.default
        let changed: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor in
                guard let self, self.on, self.engine?.isRunning == false else { return }      // 还在跑的（刚开起来那一下也会报）：不管
                self.stop()
            }
        }
        let taken: @Sendable (Notification) -> Void = { [weak self] n in
            guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            Task { @MainActor in self?.stop() }
        }
        watchers = [c.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil, using: changed),
                    c.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil, using: taken)]
    }

    /// 停下：麦克风关掉，已经说的那点还会把最后一句认完送回来
    func stop() {
        wanted = false
        guard on else { return }
        on = false
        watchers.forEach { NotificationCenter.default.removeObserver($0) }
        watchers = []
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.finish()
        if let live { Task { await live.finish() } }
        (engine, request, live) = (nil, nil, nil)
        Listener.release()
    }

    /// 没有别的还在用声音（录音、听写、通话、朗读、语音条）才让出来
    static func rest() {
        guard !Recorder.busy, !Listener.busy, Player.shared.playing == nil, Home.shared.map({ !$0.calling && $0.reading == nil }) ?? true else { return }
        release()
    }

    /// 还给别人用：换回放声音的样子再让出来（「念出来」用的也是它）
    static func release() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default)
        try? s.setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// 少的是哪一样权限：直接说缺什么，在哪儿开
    static var lacks: String {
        SFSpeechRecognizer.authorizationStatus() != .authorized ? String(localized: "请在「设置」中允许 Yowo 使用语音识别和麦克风。") : String(localized: "请在「设置」中允许 Yowo 使用麦克风。")
    }

    /// 两样权限都要；问过拒绝的直接说不行
    static func allowed() async -> Bool {
        let speech: Bool = await withCheckedContinuation { c in
            let done: @Sendable (SFSpeechRecognizerAuthorizationStatus) -> Void = { c.resume(returning: $0 == .authorized) }
            SFSpeechRecognizer.requestAuthorization(done)
        }
        guard speech else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    /// 接上麦克风：声音一段段喂给识别。这段在音频线程里跑，不能绑在主线程上
    nonisolated static func tap(_ engine: AVAudioEngine, into req: SFSpeechAudioBufferRecognitionRequest) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw CocoaError(.featureUnsupported) }      // 没有能用的麦克风：别去接，不然会直接崩
        nonisolated(unsafe) let r = req      // 只在音频线程里往里塞，识别那边自己管线程
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buf, _ in r.append(buf) }
        engine.prepare()
        try engine.start()
    }

    /// 同上，喂给新识别
    nonisolated static func tap(_ engine: AVAudioEngine, into live: LiveAnalyze) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw CocoaError(.featureUnsupported) }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buf, _ in live.feed(buf) }
        engine.prepare()
        try engine.start()
    }

    /// 一段录好的语音转成字（能本机认就只在本机）。认不出回空
    static func transcribe(_ url: URL) async -> String {
        guard await Listener.allowed() else { return "" }
        if let l = await Analyze.locale(), let t = await Analyze.file(url, l) { return t }      // 新识别：全在手机上，长语音也稳
        guard
              let rec = SFSpeechRecognizer(locale: Ability.tongue), rec.isAvailable else { return "" }
        let req = SFSpeechURLRecognitionRequest(url: url)
        req.shouldReportPartialResults = false
        guard let local = Ability.onDevice(rec) else { return "" }      // 选了仅在本机、这台认不了：不转写，录音照样留着
        req.requiresOnDeviceRecognition = local
        return await withCheckedContinuation { c in Listener.once(rec, req) { c.resume(returning: $0) } }
    }

    nonisolated static func once(_ rec: SFSpeechRecognizer, _ req: SFSpeechURLRecognitionRequest, _ got: @escaping @Sendable (String) -> Void) {
        nonisolated(unsafe) var done = false
        _ = rec.recognitionTask(with: req) { result, error in
            guard !done else { return }
            if let r = result, r.isFinal { done = true; got(r.bestTranscription.formattedString) }
            else if error != nil { done = true; got(result?.bestTranscription.formattedString ?? "") }
        }
    }

    /// 识别结果从别的线程回来
    nonisolated static func listen(_ rec: SFSpeechRecognizer, _ req: SFSpeechAudioBufferRecognitionRequest, _ got: @escaping @Sendable (String?, Bool) -> Void) -> SFSpeechRecognitionTask {
        rec.recognitionTask(with: req) { result, error in
            got(result?.bestTranscription.formattedString, error != nil || result?.isFinal == true)
        }
    }

    /// 同上，说完那一下顺带给语速、停顿、音高（通话听语气用）
    nonisolated static func listen(_ rec: SFSpeechRecognizer, _ req: SFSpeechAudioBufferRecognitionRequest, tone got: @escaping @Sendable (String?, Bool, Tone?) -> Void) -> SFSpeechRecognitionTask {
        rec.recognitionTask(with: req) { result, error in
            got(result?.bestTranscription.formattedString, error != nil || result?.isFinal == true, result?.isFinal == true ? Tone(result?.speechRecognitionMetadata) : nil)
        }
    }
}
