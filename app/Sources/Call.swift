import AVFoundation
import SwiftUI

/// 语音通话：说完停一下就发出去，AI 边写边念（写出第一句就开始念），念完接着听。
/// 话都照常留在这段对话里。思路参考 pai-voice（只借做法，没用它的代码）
@MainActor @Observable final class Call: NSObject, AVSpeechSynthesizerDelegate {
    enum Phase { case starting, listening, thinking, speaking, ended }
    private(set) var phase = Phase.starting
    private(set) var said = ""            // AI 这一回说到现在的
    var trouble: String?
    let ears = Listener()
    @ObservationIgnored private let mouth = AVSpeechSynthesizer()
    @ObservationIgnored private var queued = 0           // 排着还没念完的句子
    @ObservationIgnored private var cut = false          // 她点了打断

    /// 说完停多久算说完了（秒）
    static let quiet = 0.7

    override init() {
        super.init()
        mouth.delegate = self
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { Task { @MainActor in self.queued = max(0, self.queued - 1) } }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { Task { @MainActor in self.queued = 0 } }

    /// 一直打到挂断
    func run(_ home: Home) async {
        while !Task.isCancelled, phase != .ended {
            // 听：她说完停 0.7 秒就算一句
            phase = .listening
            said = ""
            await ears.start()
            if let t = ears.trouble { trouble = t; phase = .ended; return }
            var last = "", still = Date.now
            while ears.on, !Task.isCancelled, phase != .ended {
                try? await Task.sleep(for: .milliseconds(100))
                if ears.heard != last { last = ears.heard; still = .now }
                else if !last.trimmingCharacters(in: .whitespaces).isEmpty, Date.now.timeIntervalSince(still) > Call.quiet { ears.stop() }
            }
            ears.stop()
            try? await Task.sleep(for: .milliseconds(250))      // 最后那几个字认完
            guard phase != .ended, !Task.isCancelled else { return }
            let text = ears.heard.trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.count >= 1 else { continue }      // 没听到：接着听
            // 想、说：发出去，边写边念
            phase = .thinking
            cut = false
            guard home.say(text), let mine = home.bubbles.last(where: \.mine) else { trouble = "没发出去，请先连接 AI"; phase = .ended; return }
            var spoken = 0
            let until = Date.now.addingTimeInterval(180)
            while !Task.isCancelled, phase != .ended, !cut, Date.now < until {
                let reply = Call.reply(home, after: mine)
                said = reply
                let busy = home.writing || home.holding
                if let n = Call.next(reply, from: spoken, first: spoken == 0, done: !busy) {
                    spoken = n.1
                    speak(n.0)
                }
                if !busy, spoken >= reply.count { break }
                try? await Task.sleep(for: .milliseconds(150))
            }
            // 念完再听（打断了就马上听）
            while queued > 0, !cut, phase != .ended, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(120)) }
        }
    }

    private func speak(_ s: String) {
        let t = Call.plain(s)
        guard !t.isEmpty else { return }
        phase = .speaking
        let u = AVSpeechUtterance(string: t)
        u.voice = AVSpeechSynthesisVoice(language: t.unicodeScalars.contains { $0.value > 0x4E00 } ? "zh-CN" : "en-US")
        u.rate = min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * 1.08)
        queued += 1
        mouth.speak(u)
    }

    /// 打断：不念了、这一回也停下，马上接着听
    func interrupt(_ home: Home) {
        cut = true
        mouth.stopSpeaking(at: .immediate)
        queued = 0
        if home.writing { home.stop() }
    }

    func hangUp() {
        phase = .ended
        ears.stop()
        mouth.stopSpeaking(at: .immediate)
        Listener.release()
    }

    /// 她这句后面 AI 说的
    static func reply(_ home: Home, after mine: Bubble) -> String {
        guard let i = home.bubbles.firstIndex(where: { $0 === mine }) else { return "" }
        return home.bubbles[(i + 1)...].filter { !$0.mine }.map(\.shown).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// 下一段念什么：到句号、问号、叹号、分号、省略号、换行为止；第一段十几个字就从逗号先念出去（快点出声）；写完了剩下的全念
    nonisolated static func next(_ text: String, from: Int, first: Bool, done: Bool) -> (String, Int)? {
        let all = Array(text)
        guard from < all.count else { return nil }
        let rest = all[from...]
        let ends: Set<Character> = ["。", "！", "？", "；", "…", "!", "?", ";", "\n"]
        if let i = rest.firstIndex(where: { ends.contains($0) }) {
            var j = i
            while j + 1 < all.count, ends.contains(all[j + 1]) { j += 1 }      // ……、？！ 连着的一起
            return (String(all[from...j]), j + 1)
        }
        if first, rest.count >= 14, let c = rest.lastIndex(where: { "，,、".contains($0) }), c - from >= 8 {
            return (String(all[from...c]), c + 1)
        }
        return done ? (String(rest), all.count) : nil
    }

    /// 念之前去掉 markdown 的符号、网址、代码
    nonisolated static func plain(_ s: String) -> String {
        var t = s.replacing(/```[\s\S]*?```/, with: "（代码略）")
        t = t.replacing(/https?:\/\/\S+/, with: "（链接）")
        t = t.replacing(/[*#>`|~_\[\]]/, with: "")
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// 通话的样子：中间一个大头像，跟着状态动；下面是听到的、它在说的；打断、挂断
struct CallView: View {
    @Environment(Home.self) private var home
    @Environment(\.paint) private var paint
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var call = Call()
    @State private var pulse = false

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            ZStack {
                Circle().fill(paint.accent.color.opacity(0.18)).frame(width: 220, height: 220)
                    .scaleEffect(pulse && !still ? 1.08 : 0.94)
                    .animation(still ? nil : .easeInOut(duration: call.phase == .speaking ? 0.45 : 1.2).repeatForever(autoreverses: true), value: pulse)
                Circle().fill(paint.accent.color).frame(width: 140, height: 140)
                    .overlay { Text(mark).font(.system(size: 56, weight: .semibold)).foregroundStyle(.white) }
            }
            .onAppear { pulse = true }
            .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text(home.mind?.name ?? "").font(.title2.weight(.semibold))
                Text(status).font(.subheadline).foregroundStyle(.secondary).contentTransition(.opacity).animation(.smooth, value: call.phase)
            }
            Text(words).font(.body).multilineTextAlignment(.center).lineLimit(4).foregroundStyle(.secondary)
                .frame(maxWidth: 320, minHeight: 90, alignment: .top)
                .animation(.smooth, value: words)
            Spacer()
            HStack(spacing: 56) {
                round("hand.raised.fill", "打断", tint: Color(.secondarySystemFill), on: call.phase == .speaking || call.phase == .thinking) { call.interrupt(home) }
                round("phone.down.fill", "挂断", tint: .red, on: true) { call.hangUp(); dismiss() }
            }
            .padding(.bottom, 40)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Ground().ignoresSafeArea() }
        .task { await call.run(home) }
        .onDisappear { call.hangUp() }
        .alert("无法通话", isPresented: Binding { call.trouble != nil } set: { if !$0 { call.trouble = nil; dismiss() } }) {
            Button("确定", role: .cancel) {}
        } message: { Text(call.trouble ?? "") }
        .sensoryFeedback(.selection, trigger: call.phase)
    }

    private var mark: String {
        guard let m = home.mind else { return "AI" }
        return m.avatar.flatMap { $0.hasPrefix("pic:") || $0.hasPrefix("#") ? nil : $0 } ?? String(m.name.prefix(1))
    }

    private var status: String {
        switch call.phase {
        case .starting: "正在接通…"
        case .listening: "在听"
        case .thinking: "在想"
        case .speaking: "在说 · 可以点打断"
        case .ended: "已挂断"
        }
    }

    private var words: String {
        switch call.phase {
        case .listening: call.ears.heard.isEmpty ? "说吧，说完停一下就会发出去" : call.ears.heard
        case .speaking, .thinking: String(Call.plain(call.said).suffix(120))
        default: ""
        }
    }

    private func round(_ icon: String, _ label: String, tint: Color, on: Bool, _ act: @escaping () -> Void) -> some View {
        VStack(spacing: 8) {
            Button(action: act) {
                Image(systemName: icon).font(.title2).foregroundStyle(.white)
                    .frame(width: 72, height: 72).background(tint, in: .circle)
            }
            .buttonStyle(.plain)
            .disabled(!on)
            .opacity(on ? 1 : 0.4)
            .accessibilityLabel(label)
            Text(label).font(.footnote).foregroundStyle(.secondary)
        }
    }
}
