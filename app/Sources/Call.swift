import AVFoundation
import os
import Speech
import NaturalLanguage
import SwiftUI

/// 语音通话（第二版，和 GPT 讨论过两轮；思路参考 pai-voice，没用它的代码）：
/// - 一个音频引擎、开着苹果的语音处理（回声消除），AI 的声音也从这个引擎放出来：外放时它听得出哪是自己的声音，你一开口它就停
/// - 判断你说完没有：完整的句子停半秒就发，「因为……」这种多等等，「让我想想」再多等
/// - 说完直接发（不等打字的那一下），AI 写出第一句就开始念
/// 话都照常留在这段对话里
@MainActor @Observable final class Call {
    enum Phase { case starting, listening, thinking, speaking, ended }
    private(set) var phase = Phase.starting { didSet { if phase == .ended, over == nil { over = .now } } }
    @ObservationIgnored private var over: Date?      // 断开的那一刻：弹着「连接已断开」没点的那段不算通话
    private(set) var heard = ""           // 你这一句，认到现在的
    private(set) var said = ""            // AI 这一回说到现在的
    private(set) var talker: String?      // 群里：正在念的是哪一家的话
    private(set) var level: Float = 0     // 现在的音量（0 到 1），画动画用
    var trouble: String?
    var denied = false      // 打不了是因为没给权限：弹窗里给去开的按钮
    @ObservationIgnored let wire = Wire()
    @ObservationIgnored private var recognizer: SFSpeechRecognizer?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private var round = 0
    @ObservationIgnored private var cut = false
    @ObservationIgnored private var ended = false      // 认字那边自己停了（太久、出错）
    @ObservationIgnored private var restarts = 0
    @ObservationIgnored private var tone: Tone?          // 这一句的语速、停顿、音高（说完才有）
    @ObservationIgnored private(set) var chat: UUID?          // 这通电话是哪段对话的
    @ObservationIgnored private var since: Date?              // 接通（麦克风开好）的时刻
    @ObservationIgnored private var talked = false            // 真的说上话了
    @ObservationIgnored private var quit = false              // 是她自己挂的
    /// 睡眠定时器：到点声音慢慢变小，然后挂断
    private(set) var sleepAt: Date?
    private(set) var sleepMinutes = 0
    @ObservationIgnored private var sleeper: Task<Void, Never>?
    @ObservationIgnored private(set) var closing = false      // 到点了，正在淡出：不再听、不再发
    /// 陪睡：听出她在打鼾（睡着了）就不再说话，梦话记下来。不出声不算睡着（可能在发呆、看东西）
    private(set) var asleep = false
    @ObservationIgnored private var night = Night()
    var nightNote: String? { night.note() }

    private func fallAsleep(_ home: Home) {
        guard !asleep, phase != .ended else { return }
        asleep = true
        if night.asleepAt == nil { night.asleepAt = .now }
        if phase == .speaking || phase == .thinking || home.writing || home.holding { interrupt(home) }
        realtime?.deaf = true      // 实时语音：睡着以后的声音不再送给 AI，它正说着的也停下
        realtime?.hush()
    }
    func setSleep(_ minutes: Int, _ home: Home) {
        guard !closing, phase != .ended else { return }
        sleepMinutes = minutes
        sleepAt = minutes > 0 ? .now.addingTimeInterval(Double(minutes) * 60) : nil
        home.sleepy = minutes > 0      // AI 那边：说话轻、短、慢
        wire.soft = minutes > 0
        sleeper?.cancel()
        guard minutes > 0 else { sleeper = nil; hearing = nil; wire.ears(nil); realtime?.ears(nil); realtime?.deaf = false; asleep = false; night.sleeping = false; night.snoreRun = 0; return }
        night.active = .now
        let hear: @Sendable (String, Double) -> Void = { [weak self, weak home] label, confidence in
            Task { @MainActor in
                guard let self, let home, !self.closing, self.sleepAt != nil, self.phase != .ended else { return }
                if self.night.hear(label, confidence) { self.fallAsleep(home) }
            }
        }
        hearing = hear
        wire.ears(hear)
        realtime?.ears(hear)      // 实时语音的麦克风在它那条线上：那边也接上

        sleeper = Task { [weak self, weak home] in      // 单独一个计时：通话卡在哪一步都按时结束
            try? await Task.sleep(for: .seconds(Double(minutes) * 60), clock: .continuous)
            guard !Task.isCancelled, let self, let home else { return }
            await self.windDown(home)
        }
    }

    /// 到点了：不再听、不再发，AI 停下，声音几秒内慢慢变小，挂断
    private func windDown(_ home: Home) async {
        guard phase != .ended, !closing else { return }
        closing = true
        realtime?.close()
        stopListening()
        if home.writing || home.holding { home.stop() }
        await wire.fade(seconds: 8)
        phase = .ended
    }

    /// 挂了以后那条小气泡写什么
    var summary: String {
        guard let since else { return quit ? "已取消" : "未接通" }
        let secs = Int((over ?? .now).timeIntervalSince(since).rounded())
        if !talked, secs < 5 { return "已取消" }
        return String(format: "通话时长 %02d:%02d", secs / 60, secs % 60)
    }

    /// 那条小气泡存的是中文（上面这几种）：显示时换成当前界面的语言，存的不动
    static func shownLog(_ log: String) -> String {
        if log.hasPrefix("通话时长 ") { return String(localized: "通话时长 \(String(log.dropFirst(5)))") }
        return String(localized: String.LocalizationValue(log))
    }
    /// 摄像头开着：她说完一句，把那一刻的画面一起发
    private(set) var seeing = false
    @ObservationIgnored let eye = Eye()
    enum Dark { case barred, broken }
    var dark: Dark?      // 相机没开成：没允许，还是这会儿用不了

    func closeEye() { eye.close(); seeing = false }

    func toggleEye(front: Bool? = nil) async {
        if seeing, front == nil { eye.close(); seeing = false; return }
        eye.close()
        let r = await eye.open(front: front ?? false)
        guard eye.ticket() == r.ticket else { return }      // 等权限时关了、退后台了：这次的结果作废
        seeing = r.ok
        if seeing, phase == .ended { eye.close(); seeing = false; return }      // 开的时候已经挂了
        if !seeing { dark = AVCaptureDevice.authorizationStatus(for: .video) == .authorized ? .broken : .barred }      // 只是没画面：通话接着打
    }

    /// 实时语音那一通（Realtime.swift 里跑）用的
    @ObservationIgnored var cutLive: (() -> Void)?      // 实时语音正说着，按了「打断」
    @ObservationIgnored var realtime: RealtimeLink? {
        didSet { realtime?.ears(hearing); realtime?.deaf = asleep }      // 陪睡先开、实时语音后接上的：这时候补上
    }
    @ObservationIgnored private var hearing: (@Sendable (String, Double) -> Void)?      // 陪睡时听到声音往哪报

    /// 它现在嘴张多大（0 到 1）：画头像时每一帧来取，不放进会刷新整页的状态里
    func mouth() -> Float { realtime?.mouthLevel ?? wire.mouthLevel }
    private(set) var live = false      // 这一通是实时语音
    func began() { since = .now }
    func setPhase(_ p: Phase) { phase = p }
    func setLevel(_ l: Float) { level = l }
    func setSaid(_ s: String) { said = s }
    func markTalked() { talked = true }

    /// 一直打到挂断
    func run(_ home: Home) async {
        home.quiet()      // 正在朗读的停掉，迟到的也不会再放
        Player.shared.stop(release: false)      // 正在放的语音消息也停
        let openFor = home.id
        chat = openFor
        // 打开了实时语音、接的是 OpenAI、不是群聊、不是约好的回聊：走实时语音
        if Ability.hear != .device, let m = home.mind, Realtime.fits(m), Realtime.on(m), !home.isGroup, home.callOpener == nil {
            live = true
            await runRealtime(home, m)
            return
        }
        let openAI = home.callOpener?.ai
        var opener = home.callOpener.flatMap { $0.chat == openFor ? $0.text : nil }      // 约好的回聊：接通后先让 AI 开口；一开始就取走，失败了也不留给下次
        home.callOpener = nil
        guard await Listener.allowed() else { denied = true; trouble = Listener.lacks; phase = .ended; return }
        guard let rec = SFSpeechRecognizer(locale: Ability.tongue), rec.isAvailable else { trouble = String(localized: "当前无法使用语音识别"); phase = .ended; return }
        guard Ability.onDevice(rec) != nil else { trouble = Ability.noDevice; phase = .ended; return }
        guard !Task.isCancelled, phase != .ended, home.id == openFor else { phase = .ended; return }      // 等权限的时候挂了、换了对话：不开麦克风
        recognizer = rec
        do { try wire.open() } catch { trouble = String(localized: "麦克风暂时无法使用"); phase = .ended; return }
        since = .now
        defer { wire.close() }
        let meter = Task { [weak self] in      // 音量给动画用，一秒十几次够了
            while let self, !Task.isCancelled, self.phase != .ended {
                self.level = self.wire.level
                try? await Task.sleep(for: .milliseconds(66))
            }
        }
        defer { meter.cancel() }

        let bound = home.id      // 通话绑在开始时那段对话上：中途换了对话就结束，免得话和照片发错地方
        defer { sleeper?.cancel() }
        if opener != nil, bound != openFor || home.isGroup || home.mind?.id != openAI {      // 等权限的时候换了对话、换了 AI：这次预约不接通
            trouble = String(localized: "对话或 AI 已更换，预约的语音通话未接通"); phase = .ended; return
        }
        while !Task.isCancelled, phase != .ended {
            if closing { try? await Task.sleep(for: .milliseconds(100)); continue }      // 正在淡出：等它挂断
            let text: String
            if let o = opener { opener = nil; text = o } else {
            // 听
            phase = .listening
            said = ""
            listen()
            while !Task.isCancelled, phase != .ended {
                try? await Task.sleep(for: .milliseconds(25))      // 25 毫秒看一次：别让她白等
                if closing { continue }
                if wire.broken { await recover(); if closing || phase == .ended { continue }; listen() }
                let text = heard.trimmingCharacters(in: .whitespacesAndNewlines)
                if ended, text.isEmpty {      // 认字那边自己停了、什么也没认到：歇一下重新开一轮，一直出错就结束
                    restarts += 1
                    guard restarts <= 5 else { trouble = String(localized: "语音识别连续出错，通话已结束"); phase = .ended; return }
                    try? await Task.sleep(for: .milliseconds(300 * restarts))
                    if closing || phase == .ended { continue }
                    listen()
                    continue
                }
                if !text.isEmpty { restarts = 0 }
                guard !text.isEmpty, wire.quietFor >= Call.wait(after: text) * Voice.patience else { continue }
                // 判完了再给最后几个字 60 毫秒；这时候她又开口（「但是……」），就不交，接着听
                try? await Task.sleep(for: .milliseconds(60))
                if wire.quietFor < 0.06 { continue }
                break
            }
            guard phase != .ended, !Task.isCancelled else { return }
            stopListening()
            for _ in 0..<16 where !ended { try? await Task.sleep(for: .milliseconds(25)) }      // 等最后的结果（句尾几个字、语气）最多 0.4 秒
            guard phase != .ended, !Task.isCancelled else { return }      // 等的时候挂了：这句不发
            if closing { continue }
            text = heard.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !text.isEmpty else { continue }
            if asleep {      // 睡着以后听到的话：叫它、说醒了、一分钟里接连说了两句，都当醒了；单独一句当梦话记下来
                let again = night.talks.last.map { Date.now.timeIntervalSince($0.at) < 60 } ?? false
                if Night.wakes(text, name: home.mind?.name ?? "") || again {
                    asleep = false
                    night.sleeping = false
                    if again, !Night.wakes(text, name: home.mind?.name ?? "") { night.talks.removeLast() }      // 刚才那句也不是梦话
                } else { night.talks.append((at: .now, text: String(text.prefix(80)))); continue }
            }
            night.active = .now
            // 只是在说「说慢点」「大声点」这种：手机当场改了、回一句就行，不用麻烦 AI
            // 只认短短一句就是要求的（「视频太快了怎么办」这种长句交给 AI，它会用 set_voice）
            guard home.id == bound else { trouble = String(localized: "对话已切换，通话已结束"); phase = .ended; return }
            if text.count <= (text.contains { $0.isASCII && $0.isLetter } ? 45 : 12), let ok = Voice.heard(text) {      // 英文的同一句要长得多
                talked = true
                phase = .speaking
                wire.say(ok)
                while wire.playing, phase != .ended { try? await Task.sleep(for: .milliseconds(80)) }
                continue
            }
            guard home.id == bound else { trouble = String(localized: "对话已切换，通话已结束"); phase = .ended; return }
            // 想、说：发出去，边写边念；这时候你一开口就打断
            phase = .thinking
            cut = false
            let cue = text.hasPrefix("〔预约回聊〕")      // 替 AI 起的头：不是她说的，不带画面
            let frame = seeing && !cue ? eye.snapshot() : nil      // 摄像头开着：她说完的这一刻的画面
            guard !closing else { continue }
            guard home.say(text, pictures: frame.map { [$0] } ?? [], quick: true, cue: cue), let mine = home.bubbles.last(where: \.mine) else { trouble = String(localized: "未能发送，请先连接 AI"); phase = .ended; return }
            if !cue { talked = true }      // 她说了话才算
            mine.called = true      // 发出去就记上是通话里说的
            if !mine.cue, let t = tone { mine.tone = Tone.note(t, text: text) }      // 跟她平时比，听出的语气附在这一句
            home.save()
            wire.barge = 0
            wire.speaking = true
            var spoken = 0
            var voices: [String] = []      // 群里：送去念的每一截是谁的
            let until = Date.now.addingTimeInterval(180)
            while !Task.isCancelled, phase != .ended, !cut, Date.now < until {
                if closing { break }      // 正在淡出：不打断、不重接
                if wire.broken { interrupt(home); await recover(); break }      // 来电了、换耳机了：这一句先停
                if wire.barge >= wire.bargeNeed { interrupt(home); break }      // 你开口了
                let reply = Call.reply(home, after: mine)
                said = reply
                home.markCall(from: mine)      // 回的话一边写一边记上，写完存的时候就带着
                let busy = home.writing || home.holding
                if let n = Call.next(reply, from: spoken, first: spoken == 0, done: !busy) {
                    let who = home.isGroup ? Call.voice(home, after: mine, at: spoken) ?? voices.last ?? "" : ""
                    spoken = n.1
                    let t = Call.plain(Call.mute(n.0))
                    if !t.isEmpty { phase = .speaking; wire.say(t); talked = true; if home.isGroup { voices.append(who) } }
                }
                let at = voices.count - wire.left      // 正放到第几截：名字、头像等真放到了才换
                if voices.indices.contains(at), talker != voices[at] { talker = voices[at] }
                if !busy, spoken >= reply.count, !wire.playing { break }
                try? await Task.sleep(for: .milliseconds(20))      // 打断要快
            }
            // 没接上、出错了：说一声，不让人对着一片安静等
            if phase != .ended, !cut, !closing, spoken == 0, let bad = home.bubbles.last(where: { !$0.mine })?.trouble, home.bubbles.last(where: \.mine) === mine {
                phase = .speaking
                said = bad.words
                wire.say(bad.words)
                while wire.playing, phase != .ended, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(80)) }
            }
            wire.speaking = false
            night.active = .now
            home.markCall(from: mine); home.save()
        }
    }

    /// 来电打断、换耳机以后：等音频能用了再接上（最多试一分钟）
    private func recover() async {
        stopListening()
        for _ in 0..<60 {
            if phase == .ended || Task.isCancelled { return }
            if wire.wasReset { trouble = String(localized: "系统音频服务已重置，请重新发起通话"); phase = .ended; return }      // 苹果要求这种情况由用户自己重新开始
            try? await Task.sleep(for: .seconds(1))
            if phase == .ended || Task.isCancelled { return }      // 等的这一秒里挂了
            if wire.wasReset { trouble = String(localized: "系统音频服务已重置，请重新发起通话"); phase = .ended; return }
            if (try? wire.reopen()) != nil { return }
        }
        trouble = String(localized: "通话已中断，音频未能恢复")
        phase = .ended
    }

    /// 开一轮识别（上一轮的收掉）。打断时，开口前那一小段也一起送进去，第一个字不丢
    private func listen() {
        round += 1
        let mine = round
        heard = ""
        guard let rec = recognizer else { return }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.addsPunctuation = true
        guard let local = Ability.onDevice(rec) else { trouble = Ability.noDevice; phase = .ended; return }      // 每一轮都看：通话中改了设置也照办
        req.requiresOnDeviceRecognition = local
        wire.feed(req)
        ended = false
        tone = nil
        task = Listener.listen(rec, req, tone: { [weak self] text, done, tone in
            Task { @MainActor in
                guard let self, self.round == mine else { return }
                if let text { self.heard = text }
                if let tone { self.tone = tone }
                if done { self.ended = true }
            }
        })
    }

    private func stopListening() {
        wire.feed(nil)
        task?.finish()
        task = nil
    }

    /// 打断：不念了、这一回也停下，马上接着听
    func interrupt(_ home: Home) {
        if let cutLive { cutLive(); return }      // 实时语音：声音在另一条线上
        cut = true
        wire.hush()
        if home.writing || home.holding { home.stop() }
    }

    func hangUp() {
        if phase != .ended { quit = true }
        phase = .ended
        realtime?.close()
        stopListening()
        wire.close()
        eye.close()
        seeing = false
    }

    /// 她说完停多久才发（秒）：完整句子快一点，话没说完、在想的多等等
    nonisolated static func wait(after text: String) -> Double {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let tail = String(t.reversed().drop { "。.，,、…".contains($0) }.prefix(8).reversed())      // 认字的会自己补句号：「让我想想。」也还是在想
        if t.hasSuffix("嗯……") || ["让我想想", "我想想", "等一下", "等等", "我组织一下", "怎么说呢", "呃", " um", " uh", " hmm"].contains(where: { tail.hasSuffix($0) }) { return 2.2 }
        if ["因为", "然后", "但是", "所以", "而且", "就是", "还有", "我想说", "如果", "可是", "不过", "比如", " because", " and", " but", " so", " then", " if", " like", " or"].contains(where: { tail.hasSuffix($0) }) { return 1.1 }
        if let last = t.last, "。？！?!.".contains(last) || ["吗", "呢", "吧", "啊", "呀", "了", "哦", "嘛"].contains(String(last)) { return 0.5 }
        return t.count <= 2 ? 0.65 : 0.7
    }

    /// 她这句后面 AI 说的
    static func reply(_ home: Home, after mine: Bubble) -> String {
        guard let i = home.bubbles.firstIndex(where: { $0 === mine }) else { return "" }
        return home.bubbles[(i + 1)...].filter { !$0.mine }.map(\.shown).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// 群里：reply 里第几个字是谁说的
    static func voice(_ home: Home, after mine: Bubble, at spot: Int) -> String? {
        guard home.isGroup, let i = home.bubbles.firstIndex(where: { $0 === mine }) else { return nil }
        var left = spot
        for b in home.bubbles[(i + 1)...] where !b.mine && !b.shown.isEmpty {
            if left < b.shown.count { return b.who }
            left -= b.shown.count + 1
        }
        return nil
    }

    private nonisolated static let closers: Set<Character> = ["\"", "”", "'", "’", ")"]
    private nonisolated static let titles: Set<String> = ["mr", "mrs", "ms", "dr", "prof", "st", "vs", "no", "e.g", "i.e", "approx", "dept"]      // 后面一定还有话
    private nonisolated static let shorts: Set<String> = ["etc", "jr", "sr", "a.m", "p.m", "inc", "ltd"]      // 可能正好收尾：后面大写开头才算完

    /// 英文句号是不是一句完了：后面（隔着收尾的引号也算）要跟空格，前面不能是 Dr. 这种缩写或单个字母（U. S.）
    private nonisolated static func closes(_ all: [Character], _ k: Int) -> Bool {
        var n = k + 1
        while n < all.count, closers.contains(all[n]) { n += 1 }
        guard n < all.count, all[n].isWhitespace else { return false }
        let word = String(all[..<k].reversed().prefix { $0.isLetter || $0 == "." }.reversed()).lowercased()
        if titles.contains(word) || word.count == 1 && word != "i" { return false }
        return !shorts.contains(word) || all[n...].first { !$0.isWhitespace && !closers.contains($0) && $0 != "“" }?.isUppercase == true
    }

    /// 下一段念什么：到句号、问号、叹号、分号、省略号、换行为止；第一段十几个字就从逗号先念出去（快点出声）；写完了剩下的全念
    nonisolated static func next(_ text: String, from: Int, first: Bool, done: Bool) -> (String, Int)? {
        let all = Array(text)
        guard from < all.count else { return nil }
        let rest = all[from...]
        // 代码一整块一起拿：一行一行拿的话，认不出是代码，会全念出来。还没写完就等它写完
        if let s = rest.firstIndex(where: { !$0.isWhitespace }), all[s...].starts(with: "```") {
            var k = s + 3
            while k + 2 < all.count, !(all[k] == "`" && all[k + 1] == "`" && all[k + 2] == "`") { k += 1 }
            if k + 2 < all.count { return (String(all[from..<(k + 3)]), k + 3) }
            return done ? (String(rest), all.count) : nil
        }
        let ends: Set<Character> = ["。", "！", "？", "；", "…", "!", "?", ";", "\n", Home.split]
        let sums = Call.sums(all, from, done: done)      // 公式里的感叹号（n!）、换行不算说完：断在中间的话，剩下的认不出是公式，会把 \frac 念出来
        func stop(_ k: Int) -> Bool { (ends.contains(all[k]) || all[k] == "." && Call.closes(all, k)) && !sums.contains { $0.contains(k) } }
        if let i = rest.indices.first(where: stop) {
            var j = i
            while j + 1 < all.count, ends.contains(all[j + 1]) || all[j + 1] == "." || all[i] == "." && Call.closers.contains(all[j + 1]) { j += 1 }      // ……、？！ 连着的一起
            return (String(all[from...j]), j + 1)
        }
        if first, rest.count >= 14, let c = rest.indices.last(where: { k in "，,、".contains(all[k]) && !sums.contains { $0.contains(k) } }), c - from >= 8 {
            return (String(all[from...c]), c + 1)
        }
        return done ? (String(rest), all.count) : nil
    }

    /// 从 from 往后，哪几截是公式。还在写、没收尾的那段一直算到最后
    nonisolated static func sums(_ c: [Character], _ from: Int, done: Bool) -> [Range<Int>] {
        var out: [Range<Int>] = [], k = from
        while k < c.count {
            guard c[k] == "$" || c[k] == "\\" else { k += 1; continue }
            if let m = Inline.math(c, k) { out.append(k..<m.end); k = m.end; continue }
            // 一个 $ 开头、还没写到收尾的（「$n!」）：短短一截、像公式的才等；「$5！」「$AAPL!」不等
            if !done, c[k] == "$", k + 1 < c.count, c[k + 1] != "$", c[k + 1].isASCII, c[k + 1].isLetter || "\\(-|".contains(c[k + 1]),
               !(2...5).contains(c[(k + 1)...].prefix { $0.isASCII && $0.isUppercase }.count),
               c.count - k < 60, !c[(k + 1)...].contains(where: { $0 == "$" || $0.isNewline || $0 >= "\u{2E80}" }) { out.append(k..<c.count); break }
            if !done, k + 1 < c.count, let close = ["$$": "$$", "\\[": "\\]", "\\(": "\\)"][String(c[k...(k + 1)])], !String(c[(k + 2)...]).contains(close) { out.append(k..<c.count); break }
            k += 1
        }
        return out
    }

    /// 单独一行的动作、神态（（低头笑））不念
    nonisolated static func mute(_ s: String) -> String { s.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).filter { !Piece.isAct($0) }.joined(separator: "\n") }

    /// 两个数中间的 * 是乘，「9点~18点」「周一~周五」的 ~ 是到（「好呀~」的不算）：换成念得出来的，不当成记号去掉（100*3 会念成 1003）
    nonisolated static func between(_ s: String) -> String {
        guard s.contains("*") || s.contains("~") else { return s }
        let c = Array(s), zh = s.contains { $0 >= "\u{4E00}" && $0 <= "\u{9FFF}" }
        var out = ""
        for (i, x) in c.enumerated() {
            guard x == "*" || x == "~", i > 0, i + 1 < c.count, c[i - 1] != x, c[i + 1] != x else { out.append(x); continue }
            let a = c[..<i].last { $0 != " " } ?? " ", b = c[(i + 1)...].first { $0 != " " } ?? " "
            if x == "*", c[i - 1].isWhitespace == c[i + 1].isWhitespace, a.isNumber || a == ")", b.isNumber || b == "(" { out += "×" }      // 一边空一边不空的是「*3* (含税)」那种记号
            else if x == "~", b.isNumber && (a.isNumber || "点时分日号月年度元岁%℃".contains(a)) || "周星礼".contains(b) && "一二三四五六日天".contains(a) { out += zh ? "到" : "-" }
            else { out.append(x) }
        }
        return out
    }

    /// 一行开头的引用、列表记号去掉；表格一格一顿；分隔线不念
    nonisolated static func lines(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            var l = line.drop { $0 == " " || $0 == "\t" }
            while l.first == ">" { l = l.dropFirst().drop { $0 == " " } }
            if l.first == "|" {
                let cells = l.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                return cells.allSatisfy { $0.allSatisfy { "-: ".contains($0) } } ? "" : cells.joined(separator: ", ")
            }
            if l.count >= 3, l.allSatisfy({ "-* ".contains($0) }) { return "" }
            if let m = l.prefixMatch(of: /[-+*•] +(?:\[[ xX]\] +)?/) { l = l[m.range.upperBound...] }
            return String(l)
        }.joined(separator: "\n")
    }

    /// 念之前去掉 markdown 的符号、网址、代码
    nonisolated static func plain(_ s: String) -> String {
        var t = s.replacing(/```[\s\S]*?(```|$)/, with: String(localized: "（代码略）"))
        if t.contains("$") || t.contains("\\") { t = Inline.spoken(t) }      // 公式：念排好的那样，不念 \frac
        t = t.replacing(/\[([^\]\n]+)\]\([^)\n]+\)/) { $0.1 }      // [字](网址)：只念字
        t = Inline.unlinked(t, String(localized: "（链接）"))
        t = between(lines(Inline.tags(Inline.uncited(t))))
        t = t.replacing(/\b([CFcf])#/) { String($0.1) + " sharp" }      // C# 不能念成 C
        t = t.replacing(/([A-Za-z0-9])_(?=[A-Za-z0-9])/) { String($0.1) + " " }
        t = t.replacing(/[*#`|~_\[\]]/, with: "")      // 大于号留着：x > 0 要念出来
        t = String(String.UnicodeScalarView(t.unicodeScalars.filter { !$0.properties.isEmojiPresentation && !(0x2600...0x27BF).contains($0.value) && $0.value != 0xFE0F && $0.value != 0x200D }))      // 表情不念（会念成「笑脸」）
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// 通话里她的要求：说慢点、大声点、等我说完……当场改，记住，下次还这样
nonisolated enum Voice {
    private static var d: UserDefaults { .standard }
    static var pace: Double { get { d.object(forKey: "voice.pace") as? Double ?? 1 } set { d.set(min(max(newValue, 0.6), 1.5), forKey: "voice.pace") } }
    static var loud: Double { get { d.object(forKey: "voice.loud") as? Double ?? 1 } set { d.set(min(max(newValue, 0.3), 1), forKey: "voice.loud") } }
    static var patience: Double { get { d.object(forKey: "voice.patience") as? Double ?? 1 } set { d.set(min(max(newValue, 0.7), 2.5), forKey: "voice.patience") } }

    /// 她这句里有没有对说话方式的要求：有就当场改，回一句；没有回 nil
    static func heard(_ text: String) -> String? {
        // 整句就是这个要求才算：去掉标点、语气词和「你、请、能不能」这类开头，剩下的要正好是那句话
        var t = String(text.filter { !$0.isPunctuation && !$0.isWhitespace && !"吧呀啊呢嘛哦啦".contains($0) }).lowercased()
        for p in ["能不能", "可不可以", "可以", "麻烦", "请", "你", "再", "please", "canyou", "couldyou"] where t.hasPrefix(p) { t.removeFirst(p.count) }
        func has(_ w: [String]) -> Bool { w.contains(t) }
        if has(["恢复正常", "恢复默认", "还是原来那样", "backtonormal", "resettodefault"]) { (pace, loud, patience) = (1, 1, 1); return String(localized: "好，都恢复原样了。") }
        if has(["说慢点", "慢一点", "慢点说", "太快了", "说慢些", "讲慢点", "slowdown", "slower", "speakslower", "talkslower", "toofast", "speakmoreslowly", "slowdownalittle", "slowdownabit", "speakalittleslower", "speakabitslower", "talkalittleslower", "talkabitslower"]) { pace -= 0.15; return String(localized: "好，我说慢一点。") }
        if has(["说快点", "快一点", "快点说", "太慢了", "讲快点", "speedup", "faster", "speakfaster", "talkfaster", "tooslow", "speakmorequickly", "speakalittlefaster", "speakabitfaster", "talkalittlefaster", "talkabitfaster"]) { pace += 0.15; return String(localized: "好，我说快一点。") }
        if has(["大声点", "大点声", "声音大点", "听不清", "speakup", "louder", "speaklouder", "canthearyou", "icanthearyou"]) {
            if loud >= 1 { return String(localized: "我已经是最大声了，你可以用音量键调大。") }
            loud += 0.25
            return String(localized: "好，我大声一点。")
        }
        if has(["小声点", "小点声", "声音小点", "轻一点", "太吵了", "quieter", "softer", "speakquieter", "speaksofter", "tooloud"]) { loud -= 0.25; return String(localized: "好，我小声一点。") }
        if has(["等我说完", "别打断我", "别抢话", "我还没说完", "让我说完", "letmefinish", "dontinterrupt", "dontinterruptme", "imnotdone", "imnotfinished"]) { patience += 0.4; return String(localized: "好，我等你说完再说。") }
        return nil
    }

    /// 给 AI 的工具 set_voice：它从她的话里听出来的要求
    static func set(_ d: [String: Any]) -> String {
        var did: [String] = [], full: [String] = [], stuck = false      // full：没变的；stuck：想再快、再大声，可已经到头了
        let was = (pace: pace, loud: loud, patience: patience)
        switch d["pace"] as? String {
        case "slower": pace -= 0.15; if pace < was.pace { did.append("说慢了") } else { full.append("已经是最慢的了"); stuck = true }
        case "faster": pace += 0.15; if pace > was.pace { did.append("说快了") } else { full.append("已经是最快的了"); stuck = true }
        case "normal": pace = 1; if was.pace != 1 { did.append("语速回到平常") } else { full.append("语速本来就是平常的") }
        default: break
        }
        switch d["volume"] as? String {
        case "louder": loud += 0.25; if loud > was.loud { did.append("大声了") } else { full.append("已经是最大声了，再大要对方自己按音量键"); stuck = true }
        case "softer": loud -= 0.25; if loud < was.loud { did.append("小声了") } else { full.append("已经是最小声了"); stuck = true }
        case "normal": loud = 1; if was.loud != 1 { did.append("音量回到平常") } else { full.append("音量本来就是平常的") }
        default: break
        }
        switch d["patience"] as? String {
        case "more": patience += 0.4; if patience > was.patience { did.append("等对方说完再接") } else { full.append("已经等得最久了"); stuck = true }
        case "normal": patience = 1; if was.patience != 1 { did.append("等待回到平常") } else { full.append("等待本来就是平常的") }
        default: break
        }
        if did.isEmpty { return full.isEmpty ? "没改什么" : (stuck ? "没改：" : "没有变化：") + full.joined(separator: "，") }
        return "改好了：" + did.joined(separator: "，") + "。下次通话也这样" + (full.isEmpty ? "" : "。没变的：" + full.joined(separator: "，"))
    }
}

/// 通话的音频：一个引擎，进来的声音做回声消除、判断有没有人在说话，出去的声音（AI 念的）也走它。
/// 麦克风那边在音频线程里跑，所以这里自己上锁，不绑主线程
nonisolated final class Wire: @unchecked Sendable {
    private let lock = NSLock()
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let synth = AVSpeechSynthesizer()
    private let out = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 22050, channels: 1, interleaved: false)!
    let mouth = Mouth(rate: 22050)      // 它放出来的声音多大：头像动嘴用
    private var converters: [String: AVAudioConverter] = [:]
    private var req: SFSpeechAudioBufferRecognitionRequest?
    private var ring: [AVAudioPCMBuffer] = []      // 最近 0.3 秒，打断时补给下一句
    private var floor: Float = -50                 // 环境底噪（dB）
    private var lastVoice = Date.distantPast
    private var run: Double = 0                    // 连着说了多久（秒）
    private var queued = 0                         // 排着还没放完的声音块
    private var _level: Float = 0
    private var _barge: Double = 0
    private var _speaking = false
    private var opened = false
    private var _broken = false
    private var reset = false                      // 系统的媒体服务重置过：这通电话结束，她重新打
    private var gen = 0                            // 第几轮声音：挂断、打断、重接以后，旧的回来一律不放
    private var watchers: [NSObjectProtocol] = []
    private var tapFormat: AVAudioFormat?
    private var _ears: SleepEars?
    private var earsHeard: (@Sendable (String, Double) -> Void)?

    /// 陪睡：开着就把麦克风的声音也送去认（nil 是关）
    func ears(_ heard: (@Sendable (String, Double) -> Void)?) {
        let f = lock.withLock { tapFormat }
        let new = heard.flatMap { h in f.flatMap { SleepEars(format: $0, heard: h) } }
        let old = lock.withLock { () -> SleepEars? in
            let o = _ears
            earsHeard = heard
            _ears = new
            return o
        }
        old?.stop()
    }

    /// 被来电打断、换了耳机：引擎停了，要重新接
    var broken: Bool { lock.withLock { _broken } }
    /// 睡眠定时器开着：声音小一点
    var soft: Bool { get { lock.withLock { _soft } } set { lock.withLock { _soft = newValue }; player.volume = loudness } }
    private var _soft = false
    private var _fade: Float = 1                   // 淡出到哪了（1 是没淡）
    private var loudness: Float { lock.withLock { Float(Voice.loud) * (_soft ? 0.6 : 1) * _fade } }

    /// 慢慢变小到没声（到点挂断前）；之后再来的声音也是没声
    func fade(seconds: Double) async {
        for i in 1...20 {
            if Task.isCancelled || !lock.withLock({ opened }) { return }
            lock.withLock { _fade = Float(20 - i) / 20 }
            player.volume = loudness
            try? await Task.sleep(for: .seconds(seconds / 20))
        }
    }
    var wasReset: Bool { lock.withLock { reset } }

    var level: Float { lock.withLock { _level } }
    var quietFor: Double { lock.withLock { Date.now.timeIntervalSince(lastVoice) } }
    /// 还有几截没放完（正放着的也算）
    var left: Int { lock.withLock { queued } }
    var playing: Bool { lock.withLock { queued > 0 } || synth.isSpeaking }
    /// AI 在出声时，她连着开口说了多久
    var barge: Double { get { lock.withLock { _barge } } set { lock.withLock { _barge = newValue } } }
    var speaking: Bool { get { lock.withLock { _speaking } } set { lock.withLock { _speaking = newValue; _barge = 0; run = 0 } } }
    /// 开口多久算打断：戴耳机短一点，外放长一点（外放有残余回声）
    var bargeNeed: Double { Wire.headphones ? 0.18 : 0.3 }

    static var headphones: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .airPlay, .carAudio].contains($0.portType) }
    }

    func open() throws {
        let s = AVAudioSession.sharedInstance()
        let before = (s.category, s.mode, s.categoryOptions)      // 失败了还原成进来前的样子
        let input = engine.inputNode
        do {
            try s.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try s.setActive(true)
            try input.setVoiceProcessingEnabled(true)      // 回声消除：放出去的 AI 声音不会被当成她在说话
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw CocoaError(.featureUnsupported) }
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: out)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buf, _ in self?.heard(buf) }
            let h = lock.withLock { () -> (@Sendable (String, Double) -> Void)? in tapFormat = format; return earsHeard }
            let fresh = h.flatMap { SleepEars(format: format, heard: $0) }      // 重接以后格式可能变了：陪睡的耳朵跟着换
            let old = lock.withLock { () -> SleepEars? in let o = _ears; _ears = fresh; return o }
            old?.stop()
            engine.prepare()
            try engine.start()
        } catch {      // 半路失败：装上的都拆掉、会话让出来，不留半开的麦克风
            input.removeTap(onBus: 0)
            engine.stop()
            if engine.attachedNodes.contains(player) { engine.detach(player) }
            try? s.setActive(false, options: .notifyOthersOnDeactivation)
            try? s.setCategory(before.0, mode: before.1, options: before.2)
            throw error
        }
        player.play()
        lock.withLock { opened = true; _broken = false }
        if watchers.isEmpty {
            let c = NotificationCenter.default
            let mark: @Sendable (Notification) -> Void = { [weak self] _ in self?.lock.withLock { self?._broken = true } }
            watchers.append(c.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil, using: mark))
            watchers.append(c.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil) { [weak self] n in
                guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
                self?.lock.withLock { self?._broken = true }
            })
            watchers.append(c.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: nil) { [weak self] _ in
                self?.lock.withLock { self?._broken = true; self?.reset = true; self?.gen += 1 }
            })
        }
    }

    /// 断了重新接：引擎从头来一遍（来电挂了、耳机插拔以后）
    func reopen() throws {
        lock.withLock {
            opened = false; req?.endAudio(); req = nil; ring = []; queued = 0; gen += 1
            jobs.values.forEach { $0.cancel() }; jobs = [:]
        }
        synth.stopSpeaking(at: .immediate)
        player.stop()
        mouth.reset()      // 播放器从头算了：嘴的时间线也从头
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        if engine.attachedNodes.contains(player) { engine.detach(player) }
        try open()
    }

    func close() {
        ears(nil)
        let was = lock.withLock { let o = opened; opened = false; req?.endAudio(); req = nil; jobs.values.forEach { $0.cancel() }; jobs = [:]; gen += 1; return o }
        guard was else { return }
        synth.stopSpeaking(at: .immediate)
        player.stop()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        for w in watchers { NotificationCenter.default.removeObserver(w) }
        watchers = []
        let session = AVAudioSession.sharedInstance()      // 还给别人用：换回放声音的样子再让出来
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// 认字的换一个（nil 是先不认）；新的先补上最近那一小段
    func feed(_ r: SFSpeechAudioBufferRecognitionRequest?) {
        lock.withLock {
            req?.endAudio()
            req = r
            if let r { for b in ring { r.append(b) } }
        }
    }

    /// 麦克风来的一块（音频线程）：算音量、更新底噪、判断是不是有人在说话、送去认字
    private func heard(_ buf: AVAudioPCMBuffer) {
        guard let ch = buf.floatChannelData?[0], buf.frameLength > 0 else { return }
        let n = Int(buf.frameLength)
        var sum: Float = 0
        for i in 0..<n { sum += ch[i] * ch[i] }
        let db = 10 * log10(max(sum / Float(n), 1e-10))
        let secs = Double(n) / buf.format.sampleRate
        lock.withLock {
            // 外放 AI 正在说：要比底噪高出更多才算她在说（残余回声）
            let margin: Float = _speaking ? (Wire.headphones ? 9 : 13) : 8
            let voice = db > floor + margin
            if voice {
                lastVoice = .now
                run += secs
                if _speaking { _barge = run }
            } else {
                run = max(0, run - secs * 0.5)      // 清辅音那点空隙不清零
                if _speaking { _barge = max(0, _barge - secs) }
                floor = floor * 0.95 + db * 0.05     // 只在没人说话时跟着环境走
            }
            _level = max(0, min(1, (db + 55) / 45))
            _ears?.feed(buf)
            req?.append(buf)
            ring.append(buf)
            let keep = Int(0.3 / max(secs, 0.005)) + 1
            if ring.count > keep { ring.removeFirst(ring.count - keep) }
        }
    }

    private var jobs: [Int: Task<Void, Never>] = [:], jobNo = 0      // 接了声音服务：排着取声音的（第几个 → 还没取完的）

    /// 念一段：接了声音服务就用它（同时去取、按顺序放；出错退回 iPhone 自带的）
    func say(_ text: String) {
        player.volume = loudness
        guard Tts.ready else { system(text); return }
        let pace = Voice.pace * (soft ? 0.9 : 1)      // 睡眠定时器开着：接的声音服务也慢一点
        lock.withLock {      // 占位、起任务、记下来在一把锁里：挂断、打断时一个都漏不掉
            queued += 1
            jobNo += 1
            let prev = jobs.keys.max().flatMap { jobs[$0] }, mine = gen, no = jobNo
            jobs[no] = Task { [weak self] in
                defer { if let self { self.lock.withLock { self.jobs[no] = nil } } }
                let pcm = try? await Tts.pcm(text, pace: pace)
                await prev?.value
                guard let self, !Task.isCancelled else { return }
                if let pcm, let b = Tts.buffer(pcm), let c = self.convert(b) {
                    self.put(c, gen: mine, last: true)
                } else {
                    let over = OSAllocatedUnfairLock(initialState: false)
                    self.system(text, gen: mine, counted: true, over: over)      // 取不到：用自带的声音念，占原来那个位
                    for _ in 0..<600 where !Task.isCancelled && !over.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(50)) }      // 等它全排进去：不然后面那段会抢在前头念
                }
            }
        }
    }

    /// iPhone 自带的声音：先变成声音块，从同一个引擎放出来（这样回声消除认得它）
    private func system(_ text: String, gen given: Int? = nil, counted: Bool = false, over: OSAllocatedUnfairLock<Bool>? = nil) {
        let u = AVSpeechUtterance(string: text)
        u.voice = Wire.voice(for: text)
        u.rate = Float(min(max(Double(AVSpeechUtteranceDefaultSpeechRate) * Voice.pace * (soft ? 0.9 : 1), Double(AVSpeechUtteranceMinimumSpeechRate)), Double(AVSpeechUtteranceMaximumSpeechRate)))
        player.volume = loudness
        let mine = lock.withLock { () -> Int in if !counted { queued += 1 }; return given ?? gen }      // 一段先占一个位：合成还没出声也算在放
        nonisolated(unsafe) var first = true
        synth.write(u) { [weak self] b in
            guard let self, let pcm = b as? AVAudioPCMBuffer else { return }
            if pcm.frameLength == 0 {      // 这一段合成完了
                if first { self.lock.withLock { if self.gen == mine { self.queued = max(0, self.queued - 1) } } }
                else if let end = AVAudioPCMBuffer(pcmFormat: self.out, frameCapacity: 1) { self.put(end, gen: mine, last: true) }
                over?.withLock { $0 = true }
                return
            }
            first = false
            if let c = self.convert(pcm) { self.put(c, gen: mine, last: false) }
        }
    }

    /// 排一块声音：在锁里核对还是不是这一轮、通话还开着；last＝这一段的最后一块，放完让出占的位
    private func put(_ b: AVAudioPCMBuffer, gen mine: Int, last: Bool) {
        let env = mouth.envelope(b)      // 多大声在锁外面算
        lock.withLock {
            guard gen == mine, opened else { return }      // 挂断、打断、重接以后回来的：不放
            // 从哪个采样开始放：排的时候定死，跟嘴记下的一样
            let at = mouth.commit(env, frames: Int(b.frameLength), now: player.nowSample).map { AVAudioTime(sampleTime: $0, atRate: 22050) }
            if last {
                player.scheduleBuffer(b, at: at, options: []) { [weak self] in      // 回调换个线程再结账：停播时它可能同步回来，不能跟锁撞上
                    guard let self else { return }
                    DispatchQueue.global().async { self.lock.withLock { if self.gen == mine { self.queued = max(0, self.queued - 1) } } }
                }
            } else {
                player.scheduleBuffer(b, at: at, options: [], completionHandler: nil)
            }
        }
    }

    private func convert(_ pcm: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if pcm.format == out { return pcm }
        let key = "\(pcm.format.commonFormat.rawValue)-\(pcm.format.sampleRate)-\(pcm.format.channelCount)"
        guard let c = lock.withLock({ () -> AVAudioConverter? in
            if let c = converters[key] { return c }
            let c = AVAudioConverter(from: pcm.format, to: out)
            converters[key] = c
            return c
        }) else { return nil }
        let cap = AVAudioFrameCount(Double(pcm.frameLength) * out.sampleRate / pcm.format.sampleRate) + 64
        guard let dst = AVAudioPCMBuffer(pcmFormat: out, frameCapacity: cap) else { return nil }
        nonisolated(unsafe) var given = false
        nonisolated(unsafe) let src = pcm
        var err: NSError?
        c.convert(to: dst, error: &err) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return src
        }
        return err == nil ? dst : nil
    }

    /// 不念了：排着的都清掉
    func hush() {
        lock.withLock { jobs.values.forEach { $0.cancel() }; jobs = [:]; gen += 1 }
        synth.stopSpeaking(at: .immediate)
        player.stop()
        mouth.reset()      // 停了就闭嘴，迟到的也不会再张开（时间线从头算）
        if engine.isRunning { player.play() }
        lock.withLock { queued = 0; _barge = 0 }
    }

    /// 它现在嘴张多大（0 到 1）
    var mouthLevel: Float { mouth.level(at: player.nowSample, lag: outputLag()) }

    /// 挑声音：装了高质量的就用高质量的，一样好就用手机上设的那种口音（英式、澳式……）
    static func voice(for text: String) -> AVSpeechSynthesisVoice? {
        let lang = tongue(text)
        if lang == "zh" {
            let all = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "zh-CN" }
            return all.first { $0.quality == .premium } ?? all.first { $0.quality == .enhanced } ?? AVSpeechSynthesisVoice(language: "zh-CN")
        }
        let mine = Locale.preferredLanguages.map { Locale(identifier: $0) }.first { $0.language.languageCode?.identifier == lang }.flatMap { l in l.region.map { lang + "-" + $0.identifier } }
        let all = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(lang + "-") }.sorted { $0.language == mine && $1.language != mine }
        return all.first { $0.quality == .premium } ?? all.first { $0.quality == .enhanced } ?? mine.flatMap { AVSpeechSynthesisVoice(language: $0) }
            ?? AVSpeechSynthesisVoice(language: lang == "en" ? "en-US" : lang) ?? all.first ?? AVSpeechSynthesisVoice(language: "en-US")
    }

    /// 这段字用哪种语言念。有假名是日文、有谚文是韩文、有汉字是中文；别的字母文字让系统认
    static func tongue(_ text: String) -> String {
        let u = text.unicodeScalars
        if u.contains(where: { (0x3040...0x30FF).contains($0.value) }) { return "ja" }
        if u.contains(where: { (0xAC00...0xD7AF).contains($0.value) }) { return "ko" }
        if u.contains(where: { (0x3400...0x9FFF).contains($0.value) }) { return "zh" }
        let r = NLLanguageRecognizer()
        // 几个字的短句认不准：只在英文和手机上设的那几种里挑
        if text.filter(\.isLetter).count < 16 {
            let mine = Locale.preferredLanguages.compactMap { Locale(identifier: $0).language.languageCode?.identifier }.filter { !["zh", "ja", "ko", "yue"].contains($0) }
            r.languageConstraints = [.english] + mine.map { NLLanguage(rawValue: $0) }
        }
        r.processString(text)
        guard let l = r.dominantLanguage else { return "en" }
        return String(l.rawValue.prefix { $0 != "-" })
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
    @Environment(\.scenePhase) private var phase
    @AppStorage("call.eye.ok") private var eyeOK = false
    @State private var askEye = false
    @State private var realtimeNote = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            if call.seeing {
                EyeView(eye: call.eye)
                    .frame(maxWidth: .infinity).frame(minHeight: 160, maxHeight: 360).layoutPriority(1)      // 窗口矮（iPad 分屏）就缩一点
                    .clipShape(.rect(cornerRadius: 28))
                    .overlay(alignment: .topTrailing) {
                        Button { Task { await call.toggleEye(front: !call.eye.front) } } label: {
                            Image(systemName: "arrow.triangle.2.circlepath.camera").font(.ui(.body).weight(.semibold)).foregroundStyle(.white)
                                .frame(width: 44, height: 44).glassEffect(in: .circle)
                        }
                        .buttonStyle(.plain).padding(12).accessibilityLabel("切换前后相机")
                    }
                    .overlay(alignment: .bottom) {
                        Text("发送语音转写文本时，将附上当前画面，发送给当前 AI 服务").font(.ui(.caption)).foregroundStyle(.white).padding(.horizontal, 12).padding(.vertical, 6).glassEffect(in: .capsule).padding(12)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else if paint.callStyle == "avatar", let m = face {
                LiveAvatar(mind: m, call: call, side: 230).id(m.id)      // 跟着它真正放出来的声音动嘴
                    .overlay {      // 圈：你说话时跟着你（减弱动态效果时只按在不在听变）
                        let lv = still ? 0 : CGFloat(call.level)
                        Circle().strokeBorder(paint.accent.color.opacity(call.phase == .listening ? 0.3 + lv * 0.45 : 0.15), lineWidth: 3 + (call.phase == .listening ? lv * 5 : 0))
                    }
                    .animation(still ? nil : .easeOut(duration: 0.08), value: call.level)
                    .accessibilityHidden(true)
            } else if paint.callStyle == "minimal" {
                HStack(spacing: 5) {      // 一排随声音起伏的小竖条
                    ForEach(0..<7, id: \.self) { i in
                        let wave = [0.5, 0.75, 0.9, 1, 0.9, 0.75, 0.5][i]
                        Capsule().fill(paint.accent.color)
                            .frame(width: 6, height: 12 + (still ? 0.3 : CGFloat(call.level)) * 60 * wave)
                    }
                }
                .frame(height: 80)
                .animation(still ? nil : .easeOut(duration: 0.08), value: call.level)
                .accessibilityHidden(true)
            } else {
            ZStack {
                Circle().fill(paint.accent.color.opacity(0.18)).frame(width: 220, height: 220)
                    .scaleEffect(pulse && !still ? 1.08 : 0.94)
                    .animation(still ? nil : .easeInOut(duration: call.phase == .speaking ? 0.45 : 1.2).repeatForever(autoreverses: true), value: pulse)
                Circle().fill(paint.accent.color).frame(width: 140, height: 140)
                    .scaleEffect(call.phase == .listening && !still ? 1 + CGFloat(call.level) * 0.12 : 1)
                    .animation(.easeOut(duration: 0.08), value: call.level)
                    .overlay { Text(mark).font(.system(size: 56, weight: .semibold)).foregroundStyle(.white) }
            }
            .onAppear { pulse = true }
            .accessibilityHidden(true)
            }
            VStack(spacing: 8) {
                Text(face?.name ?? "").font(.ui(.title2).weight(.semibold))
                Text(status).font(.ui(.subheadline)).foregroundStyle(.secondary).contentTransition(.opacity).animation(Motion.pick(Motion.layout), value: call.phase)
                if let s = call.sleepAt {
                    Label("将于 \(s.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: Locale.shown))) 结束通话", systemImage: "moon.fill").font(.ui(.footnote)).foregroundStyle(.secondary)
                }
            }
            if paint.callWords {
                Text(words).font(.ui(.body)).multilineTextAlignment(.center).lineLimit(4).foregroundStyle(.secondary)
                    .frame(maxWidth: 320, minHeight: 90, alignment: .top)
                    .animation(Motion.pick(Motion.layout), value: words)
            }
            Spacer()
            HStack(spacing: 36) {
                if !call.live || call.seeing {      // 实时语音那条线路发不了画面：不摆相机按钮
                    round(call.seeing ? "video.slash.fill" : "video.fill", call.seeing ? String(localized: "关闭相机") : String(localized: "相机"), tint: Color(.secondarySystemFill), on: true) {
                        if call.seeing || eyeOK { Task { await call.toggleEye() } } else { askEye = true }
                    }
                }
                round("hand.raised.fill", String(localized: "打断"), tint: Color(.secondarySystemFill), on: call.phase == .speaking || call.phase == .thinking) { call.interrupt(home) }
                round("phone.down.fill", String(localized: "挂断"), tint: .red, on: true) {
                    if home.sureAsk != nil { home.answerSure(false) }      // 等她确认的，挂了就算不同意
                    if home.lookAsk != nil { home.answerLook(false) }
                    if home.helpAsk != nil { home.answerHelp(false) }
                    call.hangUp(); dismiss()
                }
            }
            .padding(.bottom, 40)
        }
        .animation(Motion.pick(Motion.layout), value: call.seeing)      // 开关相机：画面和头像换着淡入淡出，底下的不跳
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            ZStack {
                if let d = paint.decor["call"], d.ground { PageGround(look: d) }
                else {
                    switch paint.callGround {
                    case "dark": Color.black.ignoresSafeArea()
                    case "plain": Color(.systemBackground).ignoresSafeArea()
                    default: Ground().ignoresSafeArea()
                    }
                }
                if let s = paint.decor["call"]?.stickers, !s.isEmpty { Stickers(stickers: s) }
            }
        }

        .environment(\.colorScheme, paint.callGround == "dark" ? .dark : paint.callGround == "theme" ? (paint.dark ? .dark : .light) : scheme)
        .foregroundStyle(paint.callGround == "theme" && paint.decor["call"]?.ground != true ? paint.ink.color : Color.primary)
        .overlay(alignment: .topTrailing) {
            Menu {
                Section(header: Text("界面").head()) {
                    Picker("样式", selection: Binding { paint.callStyle } set: { v in home.restyle { $0.call_style = v == "orb" ? nil : v } }) {
                        Text("圆形").tag("orb")
                        Text("动态头像").tag("avatar")
                        Text("极简").tag("minimal")
                    }
                    Picker("背景", selection: Binding { paint.callGround } set: { v in home.restyle { $0.call_ground = v == "theme" ? nil : v } }) {
                        Text("跟随聊天").tag("theme")
                        Text("深色").tag("dark")
                        Text("系统").tag("plain")
                    }
                    Toggle("显示字幕", isOn: Binding { paint.callWords } set: { v in home.restyle { $0.call_words = v ? nil : false } })
                }
                if let m = home.mind, Realtime.fits(m), !home.isGroup {
                    Section {
                        Toggle("实时语音", isOn: Binding { Realtime.on(m) } set: { Realtime.set($0, for: m); realtimeNote.toggle() })
                    } footer: { Text("通话声音、近期聊天和「\(m.name)」的性格与相处方式将直接发送给它的实时语音模型；通话中不能使用工具、不能翻看以前的记录。延迟更低、可随时插话，费用高于普通通话；「仅在本机」识别时不可用。下次接通时生效。").foot() }
                }
                Picker("睡眠定时器", selection: Binding { call.sleepMinutes } set: { call.setSleep($0, home) }) {
                    Text("关闭").tag(0)
                    Text("30 分钟").tag(30)
                    Text("1 小时").tag(60)
                    Text("2 小时").tag(120)
                    Text("8 小时").tag(480)
                }
            } label: {
                Image(systemName: call.sleepAt == nil ? "moon" : "moon.fill").font(.ui(.title3)).foregroundStyle(.primary)
                    .frame(width: 44, height: 44).glassEffect(in: .circle)
            }
            .accessibilityLabel("睡眠定时器")
            .padding(.top, 8).padding(.trailing, 20)
        }
        .background { Ground().ignoresSafeArea() }
        .task { await call.run(home); if call.trouble == nil { dismiss() } }      // 到点挂断、正常结束：关掉通话页
        .modifier(Asks())      // 通话里要她确认的，在这里问
        .onDisappear {      // 挂了：对话里留一条通话记录；陪睡听到的也留一条，AI 下次看得到
            home.logCall(call.summary, chat: call.chat ?? home.id)
            if let n = call.nightNote { home.sleepNote(n, chat: call.chat ?? home.id) }
        }
        .onChange(of: home.id) { call.hangUp(); dismiss() }      // 换了对话：通话跟着结束
        .alert("向 AI 发送相机画面？", isPresented: $askEye) {
            Button("不允许", role: .cancel) {}
            Button("允许") { eyeOK = true; Task { await call.toggleEye() } }
        } message: { Text("开启后，每次发送语音转写文本时，将附上当前画面，发送给\(eyeTarget)。") }
        .onChange(of: phase) { _, p in if p != .active { call.closeEye() } }      // 锁屏、切走：相机关掉（正在开的也作废）
        .onDisappear { call.hangUp(); home.sleepy = false }
        .alert("无法打开摄像头", isPresented: Binding { call.dark != nil } set: { if !$0 { call.dark = nil } }, presenting: call.dark) { d in
            if d == .barred { Button("前往设置") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } } }
            Button(d == .barred ? "取消" : "确定", role: .cancel) {}
        } message: { d in Text(d == .barred ? "请在「设置 → Yowo」中允许使用相机。" : "相机暂时无法使用。") }
        .alert("无法通话", isPresented: Binding { call.trouble != nil } set: { if !$0 { call.trouble = nil; dismiss() } }) {
            if call.denied { Button("前往设置") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } } }
            Button(call.denied ? "取消" : "确定", role: .cancel) {}
        } message: { Text(call.trouble ?? "") }
    }

    /// 开相机时说画面会发给谁
    private var eyeTarget: String {
        let name = home.mind?.name ?? "AI"
        return home.isGroup ? String(localized: "这个群聊中各个 AI 使用的服务") : String(localized: "「\(name)」使用的 AI 服务")
    }

    /// 屏幕上是谁：群里跟着正在念的那一家换
    private var face: Mind? { call.talker.flatMap { t in home.minds.first { $0.id == t } } ?? home.mind }

    private var mark: String {
        guard let m = face else { return "AI" }
        return m.avatar.flatMap { $0.hasPrefix("pic:") || $0.hasPrefix("#") ? nil : $0 } ?? String(m.name.prefix(1))
    }

    private var status: String {
        if call.asleep, call.phase != .ended { return String(localized: "已入睡 · 安静陪伴中") }
        if call.live, call.phase == .listening { return String(localized: "实时语音 · 正在聆听") }
        return switch call.phase {
        case .starting: String(localized: "正在接通…")
        case .listening: String(localized: "正在聆听")
        case .thinking: String(localized: "正在思考")
        case .speaking: String(localized: "正在讲话 · 开口即可打断")
        case .ended: String(localized: "已挂断")
        }
    }

    private var words: String {
        switch call.phase {
        case .listening: call.heard.isEmpty ? String(localized: "请说话，停顿后将自动发送") : call.heard
        case .speaking, .thinking: String(Call.plain(call.said).suffix(120))
        default: ""
        }
    }

    private func round(_ icon: String, _ label: String, tint: Color, on: Bool, _ act: @escaping () -> Void) -> some View {
        VStack(spacing: 8) {
            Button(action: act) {
                Image(systemName: icon).font(.ui(.title2)).foregroundStyle(tint == .red ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))      // 灰底的那几个：浅色里白图标看不见
                    .frame(width: 72, height: 72).background(tint, in: .circle)
            }
            .buttonStyle(.plain)
            .disabled(!on)
            .opacity(on ? 1 : 0.4)
            .accessibilityLabel(label)
            Text(label).font(.ui(.footnote)).foregroundStyle(.secondary)
        }
    }
}
