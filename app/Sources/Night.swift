import AVFoundation
import CoreMedia
import SoundAnalysis

/// 陪睡时听周围的声音：打鼾、咳嗽、说话。用苹果自带的声音识别，在手机上跑，声音不上传
nonisolated final class SleepEars: NSObject, SNResultsObserving, @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.newhome.ears")
    private var analyzer: SNAudioStreamAnalyzer?
    private var frame: AVAudioFramePosition = 0
    private let format: AVAudioFormat
    private let heard: @Sendable (String, Double) -> Void
    static let labels = ["snoring", "cough", "speech"]

    init?(format: AVAudioFormat, heard: @escaping @Sendable (String, Double) -> Void) {
        guard format.commonFormat == .pcmFormatFloat32, let r = try? SNClassifySoundRequest(classifierIdentifier: .version1) else { return nil }
        self.format = format
        self.heard = heard
        super.init()
        r.windowDuration = CMTime(seconds: 1.5, preferredTimescale: 1000)
        r.overlapFactor = 0.5
        let a = SNAudioStreamAnalyzer(format: format)
        guard (try? a.add(r, withObserver: self)) != nil else { return nil }
        analyzer = a
    }

    /// 音频线程送来的一块：拷一份，到自己的队列上去认（不卡音频线程）
    func feed(_ buf: AVAudioPCMBuffer) {
        guard buf.frameLength > 0, let src = buf.floatChannelData,
              let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buf.frameLength), let dst = copy.floatChannelData else { return }
        copy.frameLength = buf.frameLength
        for c in 0..<Int(min(format.channelCount, buf.format.channelCount)) { dst[c].update(from: src[c], count: Int(buf.frameLength)) }
        let chunk = Chunk(buf: copy)
        queue.async { [self] in
            guard let analyzer else { return }
            analyzer.analyze(chunk.buf, atAudioFramePosition: frame)
            frame += AVAudioFramePosition(chunk.buf.frameLength)
        }
    }

    func stop() { queue.async { [self] in analyzer?.completeAnalysis(); analyzer = nil } }

    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let c = result as? SNClassificationResult else { return }
        for l in SleepEars.labels { heard(l, c.classification(forIdentifier: l)?.confidence ?? 0) }
    }
}

/// 拷出来、只交给分析队列用的一块声音
nonisolated struct Chunk: @unchecked Sendable { let buf: AVAudioPCMBuffer }

/// 这一晚听到的
nonisolated struct Night: Sendable {
    var asleepAt: Date?        // 第一次睡着
    var sleeping = false       // 现在睡着没有（醒了还能再睡着）
    var snores: [Date] = []
    var lastSnore: Date?
    var snoreRun = 0
    var talks: [(at: Date, text: String)] = []
    var coughs = 0
    var lastCough: Date?
    var active = Date.now      // 最近一次她说话或者 AI 在说

    var empty: Bool { asleepAt == nil && snores.isEmpty && talks.isEmpty && coughs == 0 }

    /// 听到一个声音：打鼾连着两下才算，隔了一分半钟才算新的一回；咳嗽隔 5 秒才算一次
    mutating func hear(_ label: String, _ confidence: Double, at now: Date = .now) -> Bool {
        var fell = false
        switch label {
        case "snoring":
            guard confidence >= 0.6 else { snoreRun = 0; return false }
            snoreRun += 1
            guard snoreRun >= 2 else { return false }
            if lastSnore.map({ now.timeIntervalSince($0) > 90 }) ?? true { snores.append(now) }
            lastSnore = now
            if !sleeping { sleeping = true; fell = true; if asleepAt == nil { asleepAt = now } }
        case "cough":
            guard confidence >= 0.7, lastCough.map({ now.timeIntervalSince($0) > 5 }) ?? true else { return false }
            coughs += 1
            lastCough = now
        default: break
        }
        return fell
    }

    /// 睡着以后又听到话：是醒了在跟 AI 说，还是梦话
    static func wakes(_ text: String, name: String) -> Bool {
        let t = text.replacingOccurrences(of: " ", with: "")
        if !name.isEmpty, t.localizedCaseInsensitiveContains(name) { return true }
        return ["我醒了", "醒了", "在吗", "你还在吗", "睡不着", "还没睡", "我没睡", "awake", "wokeup", "youthere", "can'tsleep", "can’tsleep", "cannotsleep", "notasleep", "stillup"].contains { t.localizedCaseInsensitiveContains($0) }
    }

    /// 早上给 AI 看、给她看的那一条
    func note() -> String? {
        guard !empty else { return nil }
        let time = { (d: Date) in d.formatted(date: .omitted, time: .shortened) }
        var lines: [String] = []
        if let a = asleepAt { lines.append(String(localized: "约 \(time(a)) 睡着")) }
        if !snores.isEmpty { lines.append(String(localized: "打鼾 \(snores.count) 次")) }
        if !talks.isEmpty {
            lines.append(String(localized: "说了 \(talks.count) 次梦话：") + talks.prefix(5).map { "「\($0.text)」（\(time($0.at))）" }.joined(separator: "、"))
        }
        if coughs > 0 { lines.append(String(localized: "咳嗽 \(coughs) 次")) }
        return Night.mark + lines.joined(separator: "；")
    }

    static let mark = "〔陪睡记录〕"
}
