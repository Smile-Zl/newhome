import AVFoundation
import SwiftUI

/// 实时语音：声音直接给服务商的实时模型，它直接用声音回（不经过「认字 → 写 → 念」），快、能插话、语气自然。
/// 三家：OpenAI（Realtime）、Google Gemini（Live）、阿里通义（Qwen-Omni 实时版）。比普通通话贵，要她自己在通话里打开
nonisolated enum Realtime {
    enum Kind: Sendable { case openai, gemini, qwen }

    /// 一家一家开：通话的声音直接发给那一家，开了这家不等于答应了别家
    static func on(_ m: Mind) -> Bool { (UserDefaults.standard.dictionary(forKey: "call.realtime.each") as? [String: Bool])?[m.keyID] ?? false }
    /// 早先只有一个总开关：打开 App 时记到当时接着的那几家头上，以后新接的不跟着开
    static func settle(_ minds: [Mind]) {
        let d = UserDefaults.standard
        if d.bool(forKey: "call.realtime") { for m in minds + minds.flatMap(\.stored) where fits(m) && (d.dictionary(forKey: "call.realtime.each") as? [String: Bool])?[m.keyID] == nil { set(true, for: m) } }
        d.removeObject(forKey: "call.realtime")
    }
    static func set(_ v: Bool, for m: Mind) {
        var all = UserDefaults.standard.dictionary(forKey: "call.realtime.each") as? [String: Bool] ?? [:]
        all[m.keyID] = v
        UserDefaults.standard.set(all, forKey: "call.realtime.each")
    }
    static let outRate: Double = 24_000      // 三家回来的都是 24k 单声道 16 位

    /// 这家是哪一种（不支持就是 nil）
    static func kind(_ m: Mind) -> Kind? {
        guard m.style == .openai, let host = URL(string: m.base)?.host?.lowercased() else { return nil }
        if host.hasSuffix("api.openai.com") { return .openai }
        if host.hasSuffix("generativelanguage.googleapis.com") { return .gemini }
        if host.hasSuffix("dashscope.aliyuncs.com") || host.hasSuffix("dashscope-intl.aliyuncs.com") || host.hasSuffix("maas.aliyuncs.com") { return .qwen }
        return nil
    }

    static func fits(_ m: Mind) -> Bool { kind(m) != nil }

    /// 用哪个模型：它那边列出来的实时模型里挑（没列就用各家默认的）
    static func model(_ m: Mind) -> String {
        let all = (m.live ?? []) + m.models
        switch kind(m) {
        case .gemini:
            let live = all.filter { ($0.contains("live") || $0.contains("native-audio")) && !["translate", "transcribe", "duplex", "thinking"].contains(where: $0.contains) }      // duplex 走另一套接口
            let best = live.first { !$0.contains("preview") } ?? live.first ?? "gemini-4-live"
            return best.hasPrefix("models/") ? String(best.dropFirst(7)) : best      // 它的名单里都带着 models/，发的时候再统一加
        case .qwen:
            // 3.8 只能在自己业务空间的地址（maas）上用，老地址连不上
            let own = URL(string: m.base)?.host()?.lowercased().hasSuffix("maas.aliyuncs.com") == true
            let rt = all.filter { $0.contains("omni") && $0.contains("realtime") && (own || !$0.contains("qwen3.8")) }
            return rt.first ?? (own ? "qwen3.8-omni-flash-realtime" : "qwen3.5-omni-plus-realtime")
        default:
            let rt = all.filter { $0.contains("realtime") && !["transcribe", "translate", "whisper"].contains(where: $0.contains) }
            return rt.first { !$0.contains("preview") && !$0.contains("mini") } ?? rt.first { !$0.contains("preview") } ?? rt.first ?? "gpt-realtime-2.1"
        }
    }

    /// 她说话送上去的采样率
    static func inRate(_ k: Kind) -> Double { k == .openai ? 24_000 : 16_000 }

    /// 连哪、怎么带密钥
    static func request(_ m: Mind, key: String) -> URLRequest? {
        guard let k = kind(m) else { return nil }
        var c: URLComponents?
        switch k {
        case .openai:
            c = URLComponents(string: "wss://api.openai.com/v1/realtime")
            c?.queryItems = [URLQueryItem(name: "model", value: model(m))]
        case .gemini:
            c = URLComponents(string: "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent")
            c?.queryItems = [URLQueryItem(name: "key", value: key)]      // 她自己的密钥，只在她手机上连
        case .qwen:
            let host = URL(string: m.base)?.host ?? "dashscope.aliyuncs.com"
            c = URLComponents(string: "wss://\(host)/api-ws/v1/realtime")
            c?.queryItems = [URLQueryItem(name: "model", value: model(m))]
        }
        guard let url = c?.url else { return nil }
        var r = URLRequest(url: url)
        if k != .gemini { r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        return r
    }

    /// 开场的设置：人设、记忆、最近聊的，用什么格式、怎么判断她说完
    static func setup(_ k: Kind, model: String, instructions: String) -> [String: Any] {
        switch k {
        case .openai:
            return ["type": "session.update", "session": [
                "type": "realtime",
                "instructions": instructions,
                "audio": [
                    "input": [
                        "format": ["type": "audio/pcm", "rate": 24_000],
                        "turn_detection": ["type": "server_vad", "silence_duration_ms": 600],
                        "transcription": ["model": "gpt-transcribe"],
                    ],
                    "output": ["format": ["type": "audio/pcm", "rate": 24_000], "voice": "marin"],
                ],
            ] as [String: Any]]
        case .qwen:
            return ["type": "session.update", "session": [
                "modalities": ["text", "audio"],
                "instructions": instructions,
                "turn_detection": ["type": "server_vad", "silence_duration_ms": 700],
                "input_audio_transcription": ["model": "qwen3-asr-flash-realtime"],
            ] as [String: Any]]
        case .gemini:
            return ["setup": [
                "model": "models/" + model,
                "generationConfig": ["responseModalities": ["AUDIO"]],
                "systemInstruction": ["parts": [["text": instructions]]],
                "inputAudioTranscription": [String: Any](),
                "outputAudioTranscription": [String: Any](),
                "contextWindowCompression": ["slidingWindow": [String: Any]()],      // 不写的话十五分钟就掐断
            ] as [String: Any]]
        }
    }

    /// 送一小段她的声音
    static func append(_ k: Kind, _ b64: String) -> [String: Any] {
        k == .gemini
            ? ["realtimeInput": ["audio": ["data": b64, "mimeType": "audio/pcm;rate=16000"]]]
            : ["type": "input_audio_buffer.append", "audio": b64]
    }

    /// 服务器来的，换成同一种说法
    enum Event: Sendable {
        case ready                         // 设置好了，可以开始说
        case herStarted                    // 她开口了（它要停下来听）
        case herCommitted(String)          // 她说完一句（编号）
        case herText(String?, String)      // 认出她说的（编号，可能没有；字）
        case herPiece(String)              // 认出她说的一小段（要接起来）
        case audio(String, String?, String?)   // 它说的一小段声音（base64；第几回回复；哪一条）
        case itsPiece(String, String?)         // 它说的字，一小段（第几回回复）
        case itsDone(String?, String?)         // 它这一句说完（有的家给整句；第几回回复）
        case turnDone                      // 这一回合结束
        case failed(String)
        case other
    }

    /// 这一回合用了多少（记进「用量」）。OpenAI、千问在 response.done 里；Gemini 单独带一份
    static func usage(_ k: Kind, _ e: [String: Any]) -> Usage? {
        var u = Usage()
        if k == .gemini {
            guard let d = e["usageMetadata"] as? [String: Any] else { return nil }
            u.cacheRead = d["cachedContentTokenCount"] as? Int ?? 0
            u.input = max(0, (d["promptTokenCount"] as? Int ?? 0) - u.cacheRead)
            u.output = (d["responseTokenCount"] as? Int ?? 0) + (d["thoughtsTokenCount"] as? Int ?? 0)
        } else {
            guard e["type"] as? String == "response.done", let d = (e["response"] as? [String: Any])?["usage"] as? [String: Any] else { return nil }
            u.cacheRead = (d["input_token_details"] as? [String: Any])?["cached_tokens"] as? Int ?? 0
            u.input = max(0, (d["input_tokens"] as? Int ?? 0) - u.cacheRead)
            u.output = d["output_tokens"] as? Int ?? 0
        }
        return u.isEmpty ? nil : u
    }

    static func parse(_ k: Kind, _ e: [String: Any]) -> [Event] {
        if k == .gemini {
            if e["setupComplete"] != nil { return [.ready] }
            if let err = e["error"] as? [String: Any] { return [.failed(err["message"] as? String ?? "")] }
            guard let sc = e["serverContent"] as? [String: Any] else { return [.other] }
            var out: [Event] = []
            if sc["interrupted"] as? Bool == true { out.append(.herStarted) }
            if let t = (sc["inputTranscription"] as? [String: Any])?["text"] as? String { out.append(.herPiece(t)) }
            if let parts = (sc["modelTurn"] as? [String: Any])?["parts"] as? [[String: Any]] {
                for p in parts { if let d = (p["inlineData"] as? [String: Any])?["data"] as? String { out.append(.audio(d, nil, nil)) } }
            }
            if let t = (sc["outputTranscription"] as? [String: Any])?["text"] as? String { out.append(.itsPiece(t, nil)) }
            if sc["turnComplete"] as? Bool == true { out.append(.itsDone(nil, nil)); out.append(.turnDone) }
            return out
        }
        let audio = k == .openai ? "response.output_audio.delta" : "response.audio.delta"
        let piece = k == .openai ? "response.output_audio_transcript.delta" : "response.audio_transcript.delta"
        let done = k == .openai ? "response.output_audio_transcript.done" : "response.audio_transcript.done"
        switch e["type"] as? String ?? "" {
        case "session.updated": return [.ready]
        case "input_audio_buffer.speech_started": return [.herStarted]
        case "input_audio_buffer.committed": return [.herCommitted(e["item_id"] as? String ?? "")]
        case "conversation.item.input_audio_transcription.completed": return [.herText(e["item_id"] as? String, e["transcript"] as? String ?? "")]
        case audio: return [.audio(e["delta"] as? String ?? "", e["response_id"] as? String, e["item_id"] as? String)]
        case piece: return [.itsPiece(e["delta"] as? String ?? "", e["response_id"] as? String)]
        case done: return [.itsDone(e["transcript"] as? String, e["response_id"] as? String)]
        case "response.done": return [.turnDone]
        case "error":
            let bad = e["error"] as? [String: Any], msg = bad?["message"] as? String ?? ""
            if bad?["code"] as? String == "session_expired" { return [.failed("session_expired")] }      // 一通打满了那边的上限
            return msg.localizedCaseInsensitiveContains("cancel") || msg.localizedCaseInsensitiveContains("already shorter") ? [.other] : [.failed(msg)]      // 打断时取消回复的那种不算
        default: return [.other]
        }
    }

    /// 浮点声音 → 16 位整数
    static func pcm16(_ buf: AVAudioPCMBuffer) -> Data? {
        guard let ch = buf.floatChannelData?[0], buf.frameLength > 0 else { return nil }
        var out = Data(count: Int(buf.frameLength) * 2)
        out.withUnsafeMutableBytes { raw in
            let p = raw.bindMemory(to: Int16.self)
            for i in 0..<Int(buf.frameLength) { p[i] = Int16(max(-1, min(1, ch[i])) * 32_767).littleEndian }
        }
        return out
    }

    /// base64 的 16 位整数 → 可以放的浮点声音
    static func floats(_ b64: String, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let d = Data(base64Encoded: b64), d.count >= 2,
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(d.count / 2)), let ch = buf.floatChannelData?[0] else { return nil }
        buf.frameLength = AVAudioFrameCount(d.count / 2)
        d.withUnsafeBytes { raw in
            let p = raw.bindMemory(to: Int16.self)
            for i in 0..<Int(buf.frameLength) { ch[i] = Float(Int16(littleEndian: p[i])) / 32_768 }
        }
        return buf
    }
}

/// 一通实时语音：一条 WebSocket、一个音频引擎（回声消除），麦克风往上送，回来的声音放出去
nonisolated final class RealtimeLink: @unchecked Sendable {
    private let kind: Realtime.Kind
    private let lock = NSLock()
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let out = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Realtime.outRate, channels: 1, interleaved: false)!
    private let up: AVAudioFormat
    private var socket: URLSessionWebSocketTask?
    private var converter: AVAudioConverter?
    private var pending = Data()      // 攒够一小段再发，别一块一个包
    private var _level: Float = 0
    let mouth = Mouth(rate: Realtime.outRate)      // 它放出来的声音多大：头像动嘴用
    private var closed = false
    private var sending = false       // 设置好之前先不送声音
    private var _deaf = false         // 陪睡时听出睡着了：麦克风的声音不再送给 AI（鼾声、梦话不该引它说话）
    private var pong: (ws: URLSessionWebSocketTask, at: Date)?      // 哪条线、上一次应声是什么时候
    private var hushAt = Date.distantPast      // 睡着以后上一次送静音是什么时候
    private var _ears: SleepEars?     // 陪睡：麦克风的声音也送去认（打鼾、咳嗽、说话）
    private var earsHeard: (@Sendable (String, Double) -> Void)?
    private var watchers: [NSObjectProtocol] = []
    private var micFormat: AVAudioFormat?      // 麦克风送来的声音是什么格式（开了麦才知道）

    var deaf: Bool { get { lock.withLock { _deaf } } set { lock.withLock { _deaf = newValue } } }

    /// 陪睡：开着就把麦克风的声音也送去认（nil 是关）。跟普通通话那边一样，只在手机上认，不上传
    func ears(_ heard: (@Sendable (String, Double) -> Void)?) {
        let format = lock.withLock { micFormat }
        let new = heard.flatMap { h in format.flatMap { SleepEars(format: $0, heard: h) } }      // 麦克风还没开就先记着，开的时候再建（不在音频线程上建）
        let old = lock.withLock { () -> SleepEars? in
            let o = _ears
            earsHeard = heard
            _ears = new
            return o
        }
        old?.stop()
    }

    /// 麦克风开了：记下格式；陪睡已经开着就把耳朵接上
    private func noteMic(_ format: AVAudioFormat) {
        let waiting = lock.withLock { () -> (@Sendable (String, Double) -> Void)? in
            micFormat = format
            return _ears == nil ? earsHeard : nil
        }
        guard let waiting, let made = SleepEars(format: format, heard: waiting) else { return }
        lock.withLock { if _ears == nil, !closed { _ears = made } }
    }
    private var outbox: AsyncStream<Data>.Continuation?
    private var sender: Task<Void, Never>?
    private var _failed = false
    var failed: Bool { lock.withLock { _failed } }
    var shut: Bool { lock.withLock { closed } }      // 自己收的线（挂断、睡眠定时器到点）

    init(_ kind: Realtime.Kind) {
        self.kind = kind
        up = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Realtime.inRate(kind), channels: 1, interleaved: false)!
    }

    var level: Float { lock.withLock { _level } }

    /// 先连上、发设置（声音等服务器说设置好了再送）。断了再接也走这里：麦克风、喇叭一直开着，只换一条线
    func connect(_ req: URLRequest, setup: [String: Any]) async throws {
        let ws = URLSession.shared.webSocketTask(with: req)
        let (old, over) = lock.withLock { () -> (URLSessionWebSocketTask?, Bool) in
            guard !closed, !_failed else { return (nil, true) }      // 接的时候挂了、来电话了
            let o = socket
            socket = ws
            sending = false
            pending = Data()
            return (o, false)
        }
        if over { throw CancellationError() }
        old?.cancel(with: .goingAway, reason: nil)
        ws.resume()
        try await send(setup)
    }

    /// 又接上了：接着送声音
    func resume() { lock.withLock { if !closed, !_failed { sending = true } } }

    /// 等太久了：掐掉现在这条，收消息的那边会报断
    func giveUp() { if let ws = lock.withLock({ closed ? nil : socket }) { snap(ws) } }

    /// 隔一会儿问一声还在不在。网很差时线看着没断、其实两头都收不到：以前应过、现在二十五秒没应的，当断了
    func beat() {
        let (ws, last) = lock.withLock { (sending && !closed ? socket : nil, pong) }
        guard let ws else { return }
        if let last, last.ws === ws, Date.now.timeIntervalSince(last.at) > 25 { snap(ws); return }
        ws.sendPing { [weak self] err in
            guard let self, err == nil else { return }
            self.lock.withLock { self.pong = (ws, .now) }
        }
    }

    /// 这条线坏了（送不出去）：掐掉，收消息的那边会知道，换一条。已经换过线的不算
    private func snap(_ ws: URLSessionWebSocketTask) {
        let now = lock.withLock { () -> Bool in
            guard !closed, socket === ws else { return false }
            sending = false
            return true
        }
        if now { ws.cancel(with: .goingAway, reason: nil) }
    }

    /// 设置好了：开麦克风、开喇叭
    func start() throws {
        let s = AVAudioSession.sharedInstance()
        try s.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try s.setActive(true)
        let input = engine.inputNode
        try input.setVoiceProcessingEnabled(true)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw CocoaError(.featureUnsupported) }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: out)
        noteMic(format)
        RealtimeLink.tap(input, format, self)
        engine.prepare()
        try engine.start()
        player.play()
        let (stream, box) = AsyncStream.makeStream(of: Data.self, bufferingPolicy: .bufferingNewest(50))
        let k = kind
        let task = Task { [weak self] in
            for await chunk in stream {
                guard let self else { return }
                guard let ws = self.lock.withLock({ self.sending && !self.closed ? self.socket : nil }) else { continue }      // 正在换线：攒着的几小截不送（新线的头一条得是设置）
                do { try await ws.send(.string(JSON.write(Realtime.append(k, chunk.base64EncodedString())))) } catch { self.snap(ws) }      // 网断了、换了网：换一条线接着送
            }
        }
        lock.withLock { sending = true; outbox = box; sender = task }
        let c = NotificationCenter.default
        let seen = [
            // 来电话、Siri 把声音占走了：这一通结束，不然画面还写着在听、其实听不见
            c.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil) { [weak self] n in
                guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
                self?.fail()
            },
            c.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: nil) { [weak self] _ in self?.fail() },
            // 插拔耳机：系统会把引擎停掉，重新开起来接着说
            c.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in DispatchQueue.main.async { self?.revive() } }      // 不能在通知里直接重开，引擎自己的线程还等着,
        ]
        lock.withLock { watchers = seen }
    }

    /// 接不下去了：断开，等消息的那边收到就收场
    private func fail() {
        let ws: URLSessionWebSocketTask? = lock.withLock {
            guard !closed else { return nil }
            (_failed, sending) = (true, false)
            return socket
        }
        ws?.cancel(with: .normalClosure, reason: nil)
    }

    private func revive() {
        guard lock.withLock({ !closed && !_failed }), !engine.isRunning else { return }
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { fail(); return }
        let (had, hear) = lock.withLock { (micFormat, earsHeard) }
        lock.withLock { micFormat = format }
        if had != format, hear != nil { ears(hear) }      // 陪睡的耳朵照新的格式重建
        engine.connect(player, to: engine.mainMixerNode, format: out)
        RealtimeLink.tap(input, format, self)
        engine.prepare()
        do { try engine.start() } catch { fail(); return }
        mouth.reset()
        player.stop()
        player.play()
    }

    /// 装麦克风的回调（音频线程，不能绑主线程）
    private static func tap(_ input: AVAudioInputNode, _ format: AVAudioFormat, _ link: RealtimeLink) {
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buf, _ in link.heard(buf) }
    }

    /// 麦克风来的一块：算音量，换成那家要的采样率，攒到 100 毫秒发一次
    private func heard(_ buf: AVAudioPCMBuffer) {
        guard let ch = buf.floatChannelData?[0], buf.frameLength > 0 else { return }
        lock.withLock { _ears }?.feed(buf)      // 陪睡开着：也送去认
        var sum: Float = 0
        for i in 0..<Int(buf.frameLength) { sum += ch[i] * ch[i] }
        let db = 10 * log10(max(sum / Float(buf.frameLength), 1e-10))
        let conv: AVAudioConverter? = lock.withLock {
            _level = max(0, min(1, (db + 55) / 45))
            guard sending, !closed else { return nil }
            if _deaf {      // 睡着了不送声音：可是 Gemini 两分钟收不到东西就挂断，隔半分钟送一小截静音
                if kind == .gemini, Date.now.timeIntervalSince(hushAt) > 30 {
                    hushAt = .now
                    outbox?.yield(Data(count: Int(up.sampleRate * 0.1) * 2))
                }
                return nil
            }
            if converter == nil || converter?.inputFormat != buf.format { converter = AVAudioConverter(from: buf.format, to: up) }
            return converter
        }
        guard let conv, let dst = AVAudioPCMBuffer(pcmFormat: up, frameCapacity: AVAudioFrameCount(Double(buf.frameLength) * up.sampleRate / buf.format.sampleRate) + 32) else { return }
        nonisolated(unsafe) var given = false
        var err: NSError?
        conv.convert(to: dst, error: &err) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return buf
        }
        guard err == nil, let d = Realtime.pcm16(dst) else { return }
        lock.withLock {
            pending.append(d)
            guard pending.count >= Int(up.sampleRate * 0.1) * 2 else { return }
            outbox?.yield(pending)
            pending = Data()
        }
    }

    func send(_ event: [String: Any]) async throws {
        guard let ws = lock.withLock({ closed ? nil : socket }), let d = try? JSONSerialization.data(withJSONObject: event) else { return }
        try await ws.send(.string(String(decoding: d, as: UTF8.self)))
    }

    /// 收下一条服务器消息（断了抛错）
    func next() async throws -> [String: Any] {
        guard let ws = lock.withLock({ socket }) else { throw CancellationError() }
        switch try await ws.receive() {
        case .string(let s): return JSON.read(s) ?? [:]
        case .data(let d): return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
        @unknown default: return [:]
        }
    }

    /// 它说的一小段：排着放
    func play(_ b64: String) {
        guard let buf = Realtime.floats(b64, format: out) else { return }
        let at = mouth.commit(mouth.envelope(buf), frames: Int(buf.frameLength), now: player.nowSample).map { AVAudioTime(sampleTime: $0, atRate: Realtime.outRate) }
        player.scheduleBuffer(buf, at: at, options: [], completionHandler: nil)      // 从哪个采样开始放：跟嘴记下的一样
    }

    /// 她开口了：它正在放的立刻停。回这一条实际放了多少毫秒
    @discardableResult func hush() -> Int {
        let ms: Int = {
            guard let node = player.lastRenderTime, let t = player.playerTime(forNodeTime: node) else { return 0 }
            return max(0, Int(Double(t.sampleTime) / t.sampleRate * 1000))
        }()
        player.stop()
        mouth.reset()
        if engine.isRunning { player.play() }      // 引擎停着（来电、插拔耳机）时开播放器会闪退；重新开起来的那边会放
        return ms
    }

    /// 收到了、还没放完的有几秒
    var left: Double { mouth.left(player.nowSample) }

    /// 它现在嘴张多大（0 到 1）
    var mouthLevel: Float { mouth.level(at: player.nowSample, lag: outputLag()) }

    func close() {
        ears(nil)      // 陪睡的监听跟着停
        let ws: URLSessionWebSocketTask? = lock.withLock {
            guard !closed else { return nil }
            closed = true
            sending = false
            outbox?.finish()
            sender?.cancel()
            return socket
        }
        guard let ws else { return }
        let old = lock.withLock { () -> [NSObjectProtocol] in let o = watchers; watchers = []; return o }
        old.forEach { NotificationCenter.default.removeObserver($0) }
        ws.cancel(with: .normalClosure, reason: nil)
        player.stop()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default)
        try? s.setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// 接线的情况：第几次接、接上了没有、什么时候接上的（时限只管自己那一次）
private final class Dial { var tries = 0, up = false, ready = Date.distantPast }

/// 那边说完了、手机还在放的那一小段
private final class Afterglow { var on = false, done = false }      // done：剩下的也放完了

extension Call {
    /// 实时语音这一通：一直收服务器的消息，到挂断
    func runRealtime(_ home: Home, _ m: Mind) async {
        let bound = home.id, who = m.id      // 一开始就定好是哪段对话、哪一家
        let key = Keychain.read(m.keyID)
        guard let k = Realtime.kind(m), !key.isEmpty, let req = Realtime.request(m, key: key) else { trouble = String(localized: "实时语音需要该服务商的 API 密钥"); setPhase(.ended); return }
        guard await AVAudioApplication.requestRecordPermission() else { denied = true; trouble = String(localized: "请在「设置」中允许 Yowo 使用麦克风。"); setPhase(.ended); return }
        func gone() -> Bool { Task.isCancelled || phase == .ended || home.id != bound || home.mind?.id != who }
        guard !gone() else { setPhase(.ended); return }      // 等权限的时候挂了、换了对话或 AI：不连
        let opening = await home.callBrief(m)      // 开场先备好（要翻记忆、查盖住的字），备好了再看一眼还要不要连
        guard !gone() else { setPhase(.ended); return }
        let link = RealtimeLink(k)
        realtime = link
        var mine: [String: Bubble] = [:]      // 她这一句的编号 → 对话里先占好位置的那句
        var hers: Bubble?                     // Gemini：她正在说的这句（一小段一小段接起来）
        var hersAt: Date?                     // 这句说完、它开口是什么时候
        var said = "", saidFor: String?       // 它这一回说到的字、是第几回回复
        var cut = Set<String>()               // 被她打断的那几回回复：迟到的声音和字都不要
        var playing: (item: String, rid: String)?
        var got = 0.0                         // 正放着的这条，收到了多少毫秒的声音
        var tally: Usage?                     // 这一回合用了多少：一回合里报好几次的只认最后一次
        func pay() {
            if let u = tally { home.spend(u, on: nil, model: Realtime.model(m), base: m.base) }
            tally = nil
        }
        var started = false
        let tail = Afterglow()                     // 那边已经说完、手机还在放剩下的
        var muted = false                     // 按了「打断」：这一回剩下的声音和字都不要，到它这回完、或者她开口为止
        func addMine(_ text: String) -> Bubble {
            let b = Bubble(mine: true, text: text)
            b.called = true
            b.at = .now; b.when = Home.stamp(.now)
            home.place(b)
            return b
        }
        /// 它没说完的（被打断、断线、挂断）：说到的留下，标上没说完
        func keepHalf() {
            if let rid = saidFor { cut.insert(rid) }
            let t = said.trimmingCharacters(in: .whitespacesAndNewlines)
            said = ""; saidFor = nil
            guard !t.isEmpty else { return }
            let b = Bubble(mine: false, text: t + "……")
            b.called = true; b.who = m.id; b.at = .now; b.when = Home.stamp(.now)
            home.place(b)
        }
        /// 它停下：不放了，说到哪留到哪
        func stopIts() {
            if tail.done { playing = nil }      // 整句都放完了：没什么可截的
            (tail.on, tail.done) = (false, false)
            let ms = min(link.hush(), Int(got))      // 播放器的钟把等它开口的那段也算进去了：不能超过这条声音本身的长度，不然那边报错、通话就断了
            if let p = playing {
                cut.insert(p.rid)
                if k == .openai { Task { try? await link.send(["type": "conversation.item.truncate", "item_id": p.item, "content_index": 0, "audio_end_ms": ms]) } }
            }
            keepHalf()
            playing = nil
            setPhase(.listening)
            setSaid("")
        }
        cutLive = {
            if !tail.on {      // 那边已经说完的：没什么可取消，下一回的声音也不能跟着不要
                muted = true
                if k != .gemini { Task { try? await link.send(["type": "response.cancel"]) } }
            }
            stopIts()
        }
        defer { cutLive = nil }
        defer {      // 不管怎么结束：认不出字的占位填上、存好
            link.close()
            realtime = nil
            pay()
            for b in mine.values where b.text.isEmpty { b.text = "（语音）" }
            if let b = hers { b.text = b.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            if home.id == bound { keepHalf(); home.save() }
        }
        let dial = Dial()
        var drops = 0      // 连着断了几回
        /// 十五秒还没等到「设置好了」：这一次不等了
        func deadline() {
            dial.tries += 1
            let mark = dial.tries
            Task { try? await Task.sleep(for: .seconds(15)); if mark == dial.tries, !dial.up { link.giveUp() } }
        }
        deadline()
        do { try await link.connect(req, setup: Realtime.setup(k, model: Realtime.model(m), instructions: opening)) }
        catch {
            if !gone(), !link.shut { trouble = String(localized: "实时语音未能接通，请稍后重试或关闭「实时语音」") }
            setPhase(.ended)
            return
        }
        let meter = Task { [weak self] in
            while !Task.isCancelled { self?.setLevel(link.level); try? await Task.sleep(for: .milliseconds(66)) }
        }
        defer { meter.cancel() }
        let pulse = Task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(8)); link.beat() } }
        defer { pulse.cancel() }
        /// 线断了（换了网、那边到点收线）：说到的留下，换一条接回来，前面聊的重新带过去。接不回来回 false
        func again() async -> Bool {
            guard started, !link.failed, !gone() else { return false }
            if dial.up, Date.now.timeIntervalSince(dial.ready) > 30 { drops = 0 }      // 好好说了一阵才断的：重新数
            dial.up = false
            link.hush()
            keepHalf()
            (tail.on, tail.done, muted, playing, got) = (false, false, false, nil, 0)
            for b in mine.values where b.text.isEmpty { b.text = "（语音）" }
            mine = [:]
            (hers, hersAt) = (nil, nil)
            pay()
            setSaid("")
            setPhase(.starting)
            while drops < 6 {
                drops += 1
                try? await Task.sleep(for: .seconds([0.3, 1, 2, 4, 8, 8][drops - 1]))
                guard !gone(), !link.failed, !link.shut else { return false }
                let brief = await home.callBrief(m)
                guard !gone(), !link.failed, !link.shut else { return false }
                deadline()
                if (try? await link.connect(req, setup: Realtime.setup(k, model: Realtime.model(m), instructions: brief))) != nil { return true }
            }
            return false
        }
        while !gone() {
            let raw: [String: Any]
            do { raw = try await link.next() } catch {
                if link.shut { setPhase(.ended); return }      // 自己收的：不是断线，不报错、不重接
                if await again() { continue }
                if phase != .ended, !link.shut { trouble = started ? String(localized: "实时语音连接已断开") : String(localized: "实时语音未能接通，请检查密钥或关闭「实时语音」") }
                setPhase(.ended)
                return
            }
            if gone() { break }      // 等消息的时候挂了、换了对话
            if link.failed { trouble = String(localized: "实时语音连接已断开"); setPhase(.ended); return }
            if let u = Realtime.usage(k, raw) { tally = u }
            for e in Realtime.parse(k, raw) {
                switch e {
                case .ready:
                    if started {      // 断了又接上的
                        guard phase == .starting else { break }
                        (dial.ready, dial.up) = (.now, true)
                        link.resume()
                        setPhase(.listening)
                        break
                    }
                    do { try link.start() } catch { trouble = String(localized: "麦克风暂时无法使用"); setPhase(.ended); return }
                    started = true
                    (dial.ready, dial.up) = (.now, true)
                    began()
                    setPhase(.listening)
                case .herStarted:      // 她开口了：它停下来听；这一回没说完的不再放
                    muted = false
                    stopIts()
                    if k == .gemini, let b = hers, !b.text.isEmpty { (hers, hersAt) = (nil, nil) }
                case .herCommitted(let id):      // 她说完一句：先在对话里占个位置，认出字再填
                    mine[id] = addMine("")
                    setPhase(.thinking)
                case .herText(let id, let text):
                    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let b = id.flatMap { mine.removeValue(forKey: $0) } ?? addMine("")
                    b.text = t.isEmpty ? "（语音）" : t
                    markTalked()
                    home.save()
                case .herPiece(let t):
                    if hersAt.map({ Date.now.timeIntervalSince($0) > 2 }) == true { (hers, hersAt) = (nil, nil) }      // 它都答了一阵了：这是新的一句
                    if let b = hers { b.text += t } else { hers = addMine(t) }
                    markTalked()
                case .audio(let d, let rid, let item):
                    if muted || rid.map(cut.contains) == true { break }
                    (tail.on, tail.done) = (false, false)
                    if k == .gemini, hersAt == nil, let b = hers { b.text = b.text.trimmingCharacters(in: .whitespacesAndNewlines); hersAt = .now; home.save() }      // 它开口了：她那句算说完。字常常晚一点才到，两秒里来的还接在那句后面
                    if let rid, let item {
                        if playing?.item != item { got = 0 }
                        playing = (item, rid)
                    }
                    got += Double(d.count) * 3 / 4 / 48      // base64 → 16 位单声道，一秒 24000 个
                    link.play(d)
                    setPhase(.speaking)
                case .itsPiece(let t, let rid):
                    if muted || rid.map(cut.contains) == true { break }
                    if let rid { saidFor = rid }
                    said += t
                    setSaid(said)
                case .itsDone(let whole, let rid):
                    if muted || rid.map(cut.contains) == true { break }      // 被打断的那回：前面已经按说到的存了
                    let t = (whole ?? said).trimmingCharacters(in: .whitespacesAndNewlines)
                    said = ""; saidFor = nil
                    guard !t.isEmpty else { break }
                    let b = Bubble(mine: false, text: t)
                    b.called = true
                    b.who = m.id
                    b.at = .now; b.when = Home.stamp(.now)
                    home.place(b)
                    markTalked()
                case .turnDone:
                    pay()
                    muted = false
                    guard phase == .speaking, link.left > 0.2 else {
                        playing = nil
                        if phase != .ended { setPhase(.listening) }
                        break
                    }
                    tail.on = true      // 手机里还排着几秒没放完：放完再算轮到对方，这会儿「打断」还按得了
                    let until = Date.now.addingTimeInterval(link.left + 2)      // 声音没走起来也不会一直等
                    Task {
                        while tail.on, link.left > 0.05, phase == .speaking, Date.now < until { try? await Task.sleep(for: .milliseconds(80)) }
                        try? await Task.sleep(for: .seconds(min(outputLag(), 0.5)))      // 蓝牙耳机里还晚一点才听完
                        guard tail.on else { return }
                        (tail.on, tail.done) = (false, true)
                        if phase == .speaking { setPhase(.listening) }
                    }
                case .failed(let msg) where started && ["maximum duration", "session_expired", "session expired"].contains(where: { msg.localizedCaseInsensitiveContains($0) }):      // 一通打满了那边的上限：换一条接着说
                    if await again() { break }
                    if !gone(), !link.shut { trouble = String(localized: "实时语音连接已断开") }
                    setPhase(.ended)
                    return
                case .failed(let msg):
                    trouble = String(localized: "实时语音出错：\(String(msg.prefix(80)))")
                    setPhase(.ended)
                    return
                case .other: break
                }
            }
        }
    }
}
