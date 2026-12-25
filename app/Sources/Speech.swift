import AVFoundation
import Speech
import SwiftUI

/// 语音条：点一下开始录，再点发送或者取消。先录在临时文件夹（不进备份），发出去才搬进聊天文件夹的 voices 里
@Observable final class Recorder {
    static let shared = Recorder()
    @ObservationIgnored var chat: UUID?      // 在哪段对话里录的
    @ObservationIgnored private var hosts: Set<UUID> = []      // 哪几个输入框在屏幕上
    /// 输入框出来了：别的对话里录着的不带过来
    func host(_ one: UUID, chat now: UUID) {
        hosts.insert(one)
        if on, chat != now { _ = stop(keep: false) }
    }
    /// 输入框没了：等一会儿没有新的接手（iPad 转屏会重建一个）就停，麦克风还回去
    func left(_ one: UUID) {
        hosts.remove(one)
        Task { try? await Task.sleep(for: .milliseconds(600)); if hosts.isEmpty { _ = stop(keep: false) } }
    }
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

/// 说话转字：通话、语音消息、带进来的录音都用它。手机能在本机认的就只在本机认，不上传
enum Listener {
    /// 没有别的还在用声音（录音、通话、朗读、语音条）才让出来
    static func rest() {
        guard !Recorder.busy, Player.shared.playing == nil, Home.shared.map({ !$0.calling && $0.reading == nil }) ?? true else { return }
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

    /// 语音识别没让用
    static var barred: Bool { SFSpeechRecognizer.authorizationStatus() != .authorized }

    /// 两样权限都要；问过拒绝的直接说不行
    static func allowed() async -> Bool {
        let speech: Bool = await withCheckedContinuation { c in
            let done: @Sendable (SFSpeechRecognizerAuthorizationStatus) -> Void = { c.resume(returning: $0 == .authorized) }
            SFSpeechRecognizer.requestAuthorization(done)
        }
        guard speech else { return false }
        return await AVAudioApplication.requestRecordPermission()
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
        let gate = Gate()
        nonisolated(unsafe) let task = rec.recognitionTask(with: req) { result, error in
            if let r = result, r.isFinal { if gate.pass() { got(r.bestTranscription.formattedString) } }
            else if error != nil, gate.pass() { got(result?.bestTranscription.formattedString ?? "") }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 90) { if gate.pass() { task.cancel(); got("") } }      // 系统一直不回话：不等了，不然后面的消息全堵着
    }

    /// 只放行头一个
    nonisolated private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var open = true
        func pass() -> Bool { lock.withLock { defer { open = false }; return open } }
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
