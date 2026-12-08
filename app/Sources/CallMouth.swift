import AVFoundation

/// AI 说话的嘴：每排进播放器一块声音，记下它在播放器时间线上从第几个采样开始、每 20 毫秒多大声。
/// 画面按播放器「现在放到哪」去取，嘴跟着真正放出来的声音动（不是跟着排进去的时候）
nonisolated final class Mouth: @unchecked Sendable {
    private let lock = NSLock()
    private var windows: [(start: Int64, rms: Float)] = []
    private var cursor: Int64 = 0          // 排着的声音放到哪为止
    private var shown: Float = 0           // 平滑以后的开合
    private let step: Int64
    let rate: Double

    init(rate: Double) {
        self.rate = rate
        step = max(1, Int64(rate * 0.02))
    }

    /// 停播、打断、挂断：播放器的时间线从头算，旧的都不要
    func reset() { lock.withLock { windows = []; cursor = 0; shown = 0 } }

    /// 排进去一块：now 是播放器现在放到的采样（还没开始放就是 nil）
    func add(_ b: AVAudioPCMBuffer, at now: Int64?) {
        guard let ch = b.floatChannelData?[0] else { return }
        let n = Int(b.frameLength)
        guard n > 0 else { return }
        lock.withLock {
            let start = max(cursor, now ?? 0)      // 前面没排着的：马上就放
            var i = 0
            while i < n {
                let m = min(Int(step), n - i)
                var sum: Float = 0
                for k in 0..<m { let v = ch[i + k]; sum += v * v }
                windows.append((start + Int64(i), (sum / Float(m)).squareRoot()))
                i += m
            }
            cursor = start + Int64(n)
            if let now, windows.count > 600 { windows.removeAll { $0.start + step < now - Int64(rate) } }      // 放过一秒以上的扔掉
        }
    }

    /// 现在嘴张多大（0 到 1）：起得快、收得慢一点，句子中间的小停顿不至于一张一合地抖
    func level(at now: Int64?) -> Float {
        lock.withLock {
            var raw: Float = 0
            if let now, now < cursor, let w = windows.last(where: { $0.start <= now }), now < w.start + step * 2 {
                let db = 20 * log10(max(w.rms, 1e-6))
                raw = db < -42 ? 0 : max(0, min(1, (db + 42) / 30))      // 底噪以下当闭嘴
            }
            shown += (raw - shown) * (raw > shown ? 0.65 : 0.3)
            return shown
        }
    }
}

extension AVAudioPlayerNode {
    /// 现在放到第几个采样（还没开始放就是 nil）
    nonisolated var nowSample: Int64? {
        guard let node = lastRenderTime, let t = playerTime(forNodeTime: node) else { return nil }
        return t.sampleTime
    }
}
