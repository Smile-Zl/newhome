import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

/// 通话里的摄像头：开着的时候，她说完一句，就把那一刻的画面跟话一起发给 AI（「这是什么」「这道题怎么做」）。
/// 只拍她说完的那一下，不录像、不连续上传。前置摄像头默认美颜（磨皮留边、提亮、偏暖），全在本机算
nonisolated final class Eye: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let lock = NSLock()
    private var last: CIImage?
    private var lastAt = Date.distantPast
    private let queue = DispatchQueue(label: "call-eye")
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var _front = false
    private var _beauty = true
    private var shown = Date.distantPast
    private var gen = 0                              // 第几次开：关了、切镜了，旧的那次作废
    private weak var current: AVCaptureVideoDataOutput?      // 现在用的输出：别的输出来的帧不要
    private var rotator: AVCaptureDevice.RotationCoordinator?      // iPad：跟着怎么拿转正画面（只在 queue 上动）
    private var turning: NSKeyValueObservation?
    private var _onFrame: (@Sendable (CGImage, Int) -> Void)?
    /// 每一帧处理好的画面送给谁（带着是第几次开的：切了镜头，旧的那次的帧不显示）
    var onFrame: (@Sendable (CGImage, Int) -> Void)? { get { lock.withLock { _onFrame } } set { lock.withLock { _onFrame = newValue } } }

    var front: Bool { lock.withLock { _front } }
    var beauty: Bool { get { lock.withLock { _beauty } } set { lock.withLock { _beauty = newValue } } }

    /// 美颜的三档（0 到 1），调好记住
    nonisolated struct Look: Sendable, Equatable {
        var smooth: Double, bright: Double, warm: Double
        static var saved: Look {
            get {
                let d = UserDefaults.standard
                return Look(smooth: d.object(forKey: "beauty.smooth") as? Double ?? 0.5, bright: d.object(forKey: "beauty.bright") as? Double ?? 0.4, warm: d.object(forKey: "beauty.warm") as? Double ?? 0.4)
            }
            set {
                let d = UserDefaults.standard
                d.set(newValue.smooth, forKey: "beauty.smooth"); d.set(newValue.bright, forKey: "beauty.bright"); d.set(newValue.warm, forKey: "beauty.warm")
            }
        }
    }
    private var _look = Look.saved
    var look: Look { get { lock.withLock { _look } } set { lock.withLock { _look = newValue }; Look.saved = newValue } }

    /// 现在的号：开、关都换号
    func ticket() -> Int { lock.withLock { gen } }

    /// 开相机（第一次会问权限）。回：开成没有、这次领的号（号变了说明中途被关了，结果作废）
    func open(front: Bool) async -> (ok: Bool, ticket: Int) {
        let mine = lock.withLock { () -> Int in gen += 1; _front = front; last = nil; current = nil; return gen }      // 先领号再等权限
        guard await AVCaptureDevice.requestAccess(for: .video), lock.withLock({ gen == mine }) else { return (false, mine) }
        let pad = await MainActor.run { UIDevice.current.userInterfaceIdiom == .pad }      // iPad 能横着用；iPhone 界面只竖着
        // 配置和开关都在同一个队列里排着做，不会一边配一边停
        let ok = await withCheckedContinuation { c in
            queue.async { [self] in
                guard lock.withLock({ gen == mine }) else { c.resume(returning: false); return }      // 等权限的时候已经关了
                c.resume(returning: configure(front: front, gen: mine, pad: pad))
            }
        }
        return (ok, mine)
    }

    /// 在 queue 上：配好输入输出、开始采集
    private func configure(front: Bool, gen mine: Int, pad: Bool) -> Bool {
        session.beginConfiguration()
        session.automaticallyConfiguresApplicationAudioSession = false      // 别动通话的声音
        session.sessionPreset = .hd1280x720
        session.inputs.forEach { session.removeInput($0) }
        session.outputs.forEach { session.removeOutput($0) }
        guard let cam = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: front ? .front : .back),
              let input = try? AVCaptureDeviceInput(device: cam), session.canAddInput(input) else { session.commitConfiguration(); return false }
        session.addInput(input)
        let out = AVCaptureVideoDataOutput()
        out.alwaysDiscardsLateVideoFrames = true
        out.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        out.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(out) else { session.commitConfiguration(); return false }
        session.addOutput(out)
        if let c = out.connection(with: .video) {
            turning = nil; rotator = nil
            if pad {
                let r = AVCaptureDevice.RotationCoordinator(device: cam, previewLayer: nil)
                nonisolated(unsafe) let conn = c
                let turn: @Sendable (CGFloat) -> Void = { a in if conn.isVideoRotationAngleSupported(a) { conn.videoRotationAngle = a } }
                turn(r.videoRotationAngleForHorizonLevelCapture)
                turning = r.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.new]) { [queue] r, _ in
                    let a = r.videoRotationAngleForHorizonLevelCapture
                    queue.async { turn(a) }
                }
                rotator = r
            } else if c.isVideoRotationAngleSupported(90) { c.videoRotationAngle = 90 }      // 竖着拿
            if front, c.isVideoMirroringSupported { c.isVideoMirrored = true }      // 前置像照镜子
        }
        session.commitConfiguration()
        guard lock.withLock({ () -> Bool in guard gen == mine else { return false }; current = out; return true }) else { return false }
        session.startRunning()
        if !lock.withLock({ gen == mine }) || !session.isRunning { session.stopRunning(); lock.withLock { if gen == mine { current = nil; last = nil } }; return false }      // 刚开就被关了、没开起来
        return true
    }

    func close() {
        lock.withLock { gen += 1; last = nil; current = nil }
        queue.async { [self] in session.stopRunning(); turning = nil; rotator = nil }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let px = CMSampleBufferGetImageBuffer(sample) else { return }
        let (pretty, send, how) = lock.withLock { (_front && _beauty, _onFrame, _look) }
        var img = CIImage(cvPixelBuffer: px)
        if pretty { img = Eye.beautify(img, how) }
        guard let mine = lock.withLock({ () -> Int? in guard output === current else { return nil }; last = img; lastAt = .now; return gen }) else { return }      // 旧输出迟到的帧：不要
        // 画面一秒最多 30 帧送去显示
        guard let send, Date.now.timeIntervalSince(shown) > 1.0 / 30 else { return }
        shown = .now
        if let cg = context.createCGImage(img, from: img.extent) { send(cg, mine) }
    }

    /// 美颜：平的地方（皮肤）磨一下，有边的地方（眼睛、眉毛、头发、轮廓）不动；再提亮一点、偏暖一点
    static func beautify(_ src: CIImage, _ how: Look) -> CIImage {
        let ext = src.extent
        let soft = src.clampedToExtent().applyingGaussianBlur(sigma: 1 + 7 * how.smooth).cropped(to: ext)
        let edges = CIFilter.edges()
        edges.inputImage = src
        edges.intensity = 6
        let keep = (edges.outputImage ?? src).clampedToExtent().applyingGaussianBlur(sigma: 2).cropped(to: ext)      // 有边的地方亮
        let mask = keep.applyingFilter("CIColorInvert").applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
        let smooth = CIFilter.blendWithMask()
        smooth.inputImage = soft
        smooth.backgroundImage = src
        smooth.maskImage = mask
        let mix = CIFilter.dissolveTransition()      // 磨多少：原图和磨过的按比例混
        mix.inputImage = src
        mix.targetImage = (smooth.outputImage ?? src).cropped(to: ext)
        mix.time = Float(how.smooth)
        var out = (mix.outputImage ?? src).cropped(to: ext)
        let tone = CIFilter.colorControls()
        tone.inputImage = out
        tone.brightness = Float(0.08 * how.bright)
        tone.saturation = Float(1 + 0.08 * how.warm)
        tone.contrast = 1.02
        out = tone.outputImage ?? out
        let warm = CIFilter.temperatureAndTint()
        warm.inputImage = out
        warm.neutral = CIVector(x: 6500, y: 0)
        warm.targetNeutral = CIVector(x: 6500 - 700 * how.warm, y: 18 * how.warm)      // 暖一点、带一点粉
        return (warm.outputImage ?? out).cropped(to: ext)
    }

    /// 这一刻的画面（跟她屏幕上看到的一样）：长边缩到 1280，JPEG
    func snapshot() -> Data? {
        guard var img = lock.withLock({ Date.now.timeIntervalSince(lastAt) < 1.5 ? last : nil }) else { return nil }      // 旧画面不发
        let side = max(img.extent.width, img.extent.height)
        if side > 1280 { img = img.transformed(by: CGAffineTransform(scaleX: 1280 / side, y: 1280 / side)) }
        guard let cg = context.createCGImage(img, from: img.extent) else { return nil }
        return UIImage(cgImage: cg).jpegData(compressionQuality: 0.8)
    }
}

/// 摄像头的画面（处理过的每一帧）
struct EyeView: View {
    let eye: Eye
    @State private var feed = Feed()
    @State private var beauty = true
    @State private var tuning = false
    @State private var look = Eye.Look.saved

    @MainActor @Observable final class Feed { var frame: CGImage? }

    var body: some View {
        ZStack {
            Color.black
            if let f = feed.frame { Image(decorative: f, scale: 1).resizable().scaledToFill() }
        }
        .clipped()
        .overlay(alignment: .topLeading) {
            if eye.front {
                VStack(alignment: .leading, spacing: 8) {
                    Button { withAnimation(Motion.pick(Motion.layout)) { tuning.toggle() } } label: {
                        Label("美颜", systemImage: beauty ? "sparkles" : "sparkles.slash").font(.ui(.footnote).weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 12).frame(height: 36).glassEffect(in: .capsule)
                    }
                    .buttonStyle(.plain)
                    if tuning {
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle("美颜", isOn: $beauty).onChange(of: beauty) { _, v in eye.beauty = v }
                            if beauty {
                                slider(String(localized: "磨皮"), \.smooth)
                                slider(String(localized: "提亮"), \.bright)
                                slider(String(localized: "红润"), \.warm)
                            }
                        }
                        .font(.ui(.footnote)).foregroundStyle(.white).tint(.white)
                        .padding(12).frame(width: 220).glassEffect(in: .rect(cornerRadius: 18))
                        .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .topLeading)))
                    }
                }
                .padding(12)
            }
        }
        .onAppear {
            beauty = eye.beauty
            eye.onFrame = { [feed, eye] cg, g in Task { @MainActor in if eye.ticket() == g { feed.frame = cg } } }      // 显示前再看一眼：还是现在这次开的才显示
        }
        .onDisappear { eye.onFrame = nil }
    }

    private func slider(_ name: String, _ k: WritableKeyPath<Eye.Look, Double>) -> some View {
        HStack {
            Text(name).frame(width: 36, alignment: .leading)
            Slider(value: Binding { look[keyPath: k] } set: { look[keyPath: k] = $0; eye.look = look }, in: 0...1)
                .accessibilityLabel(name)
        }
    }
}
