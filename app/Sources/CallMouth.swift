import AVFoundation

/// AI 说话的嘴：每排进播放器一块声音，记下它在播放器时间线上从第几个采样开始、每 20 毫秒多大声。
/// 排的时候就定好从哪个采样开始放（跟记下的一样），画面按「现在耳朵里听到的是哪个采样」去取：嘴跟着真正放出来的声音动
nonisolated final class Mouth: @unchecked Sendable {
    private let lock = NSLock()
    private var windows: [(start: Int64, rms: Float)] = []      // 按时间排好的
    private var cursor: Int64 = 0          // 排着的声音放到哪为止
    private var shown: Float = 0           // 平滑以后的开合
    private var lastRead: ContinuousClock.Instant?
    private let step: Int64
    let rate: Double

    init(rate: Double) {
        self.rate = rate
        step = max(1, Int64(rate * 0.02))
    }

    /// 停播、打断、重接、挂断：播放器的时间线从头算，旧的都不要
    func reset() { lock.withLock { windows = []; cursor = 0; shown = 0 } }

    /// 排着的还要放几秒
    func left(_ now: Int64?) -> Double { lock.withLock { max(0, Double(cursor - (now ?? cursor)) / rate) } }

    /// 一块声音每 20 毫秒多大声（在锁外面算，别耽误麦克风那边）
    func envelope(_ b: AVAudioPCMBuffer) -> [Float] {
        guard let ch = b.floatChannelData?[0] else { return [] }
        let n = Int(b.frameLength)
        var out: [Float] = []
        out.reserveCapacity(n / Int(step) + 1)
        var i = 0
        while i < n {
            let m = min(Int(step), n - i)
            var sum: Float = 0
            for k in 0..<m { let v = ch[i + k]; sum += v * v }
            out.append((sum / Float(max(m, 1))).squareRoot())
            i += m
        }
        return out
    }

    /// 记下这一块，回它该从播放器时间线的哪个采样开始放（nil：播放器还没开始走，就让它马上放）。
    /// now：播放器现在渲染到哪；前面排的放完了（断粮），就从现在稍后一点接着放
    func commit(_ env: [Float], frames: Int, now: Int64?) -> Int64? {
        guard frames > 0 else { return nil }
        return lock.withLock {
            // 前面的还没放完：紧接着排（at 为 nil，播放器自己接上），嘴也从前面的末尾接着记；
            // 放完了（断粮）才定一个明确的起点：现在稍后一点
            let drained = now.map { $0 >= cursor } ?? false
            let start = drained ? now! + Int64(rate * 0.03) : cursor
            for (i, r) in env.enumerated() { windows.append((start + Int64(i) * step, r)) }
            cursor = start + Int64(frames)
            if let now, windows.count > 400, let cut = windows.firstIndex(where: { $0.start + step >= now - Int64(rate) }), cut > 0 {
                windows.removeFirst(cut)      // 放过一秒以上的扔掉
            }
            return drained ? start : nil
        }
    }

    /// 现在嘴张多大（0 到 1）。lag：声音从播放器到耳朵还要多久（蓝牙会长一些）
    func level(at now: Int64?, lag: Double) -> Float {
        lock.withLock {
            var raw: Float = 0
            if let now {
                let heard = now - Int64(lag * rate)
                if heard < cursor, let i = index(heard), heard < windows[i].start + step * 2 {
                    let db = 20 * log10(max(windows[i].rms, 1e-6))
                    raw = db < -42 ? 0 : max(0, min(1, (db + 42) / 30))      // 底噪以下当闭嘴
                }
            }
            // 按真过了多久平滑：起得快、收得慢一点；好一阵没来取（相机挡着、切走了）就直接跳到现在的
            let clock = ContinuousClock.now
            let dt = lastRead.map { d in let x = (clock - d).components; return Double(x.seconds) + Double(x.attoseconds) / 1e18 } ?? 1
            lastRead = clock
            if dt > 0.25 || dt < 0 { shown = raw } else {
                let k = Float(1 - exp(-dt / (raw > shown ? 0.025 : 0.08)))
                shown += (raw - shown) * k
            }
            return shown
        }
    }

    /// 最后一个开始时刻不晚于 t 的窗口（二分）
    private func index(_ t: Int64) -> Int? {
        var lo = 0, hi = windows.count - 1, hit: Int?
        while lo <= hi {
            let mid = (lo + hi) / 2
            if windows[mid].start <= t { hit = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        return hit
    }
}

extension AVAudioPlayerNode {
    /// 现在放到第几个采样（还没开始放就是 nil）
    nonisolated var nowSample: Int64? {
        guard let node = lastRenderTime, node.isSampleTimeValid, let t = playerTime(forNodeTime: node) else { return nil }
        return t.sampleTime
    }
}

/// 声音从播放器到耳朵的时间（蓝牙、外放不一样）
nonisolated func outputLag() -> Double { AVAudioSession.sharedInstance().outputLatency + AVAudioSession.sharedInstance().ioBufferDuration }
