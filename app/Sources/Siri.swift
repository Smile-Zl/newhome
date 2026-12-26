import AppIntents
import SwiftUI
import UniformTypeIdentifiers

/// Siri 和快捷指令：「问新家」——在现在这段对话里问正在用的 AI，把它的回答念出来、交给快捷指令接着用。
/// 记忆、工具、对话记录都照常；要她确认的操作不在后台做，请她打开 App 看
struct AskIntent: AppIntent {
    static let title: LocalizedStringResource = "询问 AI"
    static let description = IntentDescription("在当前对话中向正在使用的 AI 提问，并返回回答。")
    /// 回答可能带着聊天和记忆里的事：锁着屏不念
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "问题", requestValueDialog: "想问什么？")
    var question: String

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard let home = Home.shared else { throw NotAnswered(why: String(localized: "请先打开 Yowo")) }
        let said = await home.askAside(question), answer = said.text      // 没答完的那半截留在聊天里，不跟着原因一起念
        guard said.ok else { throw NotAnswered(why: answer) }      // 没网、密钥不对：到这里停下，别让下一步把原因当成回答存起来
        let words = Call.plain(home.look.act == "hide" ? Call.mute(answer) : answer)      // 念的那份：星号、网址、代码不念；交给快捷指令的还是原样
        let spoken = words.count > 600 ? String(words.prefix(600)) + "…" : words
        return .result(value: answer, dialog: IntentDialog(stringLiteral: spoken.isEmpty ? home.oneLine(answer) : spoken))
    }
}

/// 没答成：快捷指令停在这一步，显示原因
nonisolated struct NotAnswered: Error, CustomLocalizedStringResourceConvertible {
    let why: String
    var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: why) }
}

/// 打开 App，开一段新的对话
struct NewChatIntent: AppIntent {
    static let title: LocalizedStringResource = "新建对话"
    static let description = IntentDescription("打开 Yowo 并开始一段新的对话。")
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        Home.shared?.whenFree {
            Home.shared?.begin()      // 空的群聊也换成新的单聊
            Home.shared?.goChat += 1
        }
        return .result()
    }
}

/// 拿图来问：快捷指令里先「截屏」再接这一步，设到操作按钮或「轻点背面」，按一下就能问眼前的屏幕。
/// 图放进新对话的输入框，看一眼、写上要问的再自己发——截到什么不一定想发出去
struct AskPictureIntent: AppIntent {
    static let title: LocalizedStringResource = "询问图片"
    static let description = IntentDescription("打开 Yowo，将图片放入新对话的输入框。可与「截屏」组合，通过操作按钮或轻点背面使用。")
    static let openAppWhenRun = true

    @Parameter(title: "图片", supportedContentTypes: [.image], inputConnectionBehavior: .connectToPreviousIntentResult)
    var pictures: [IntentFile]

    @Parameter(title: "问题")
    var question: String?

    @MainActor func perform() async throws -> some IntentResult {
        guard let home = Home.shared else { return .result() }
        try AskPictureIntent.post(pictures.prefix(9).map { ($0.filename, $0.data) }, question ?? "", ai: home.mind?.id)
        await home.takeShared()      // 跟从别的 App 分享进来走同一条路
        return .result()
    }

    /// 写成一份分享来的东西。没写「说明」：只放进输入框，不替人发
    nonisolated static func post(_ all: [(name: String, data: Data)], _ words: String, ai: String?, in box: URL = Inbox.home) throws {
        guard !all.isEmpty else { return }
        let id = Inbox.number(), dir = Inbox.files(id, in: box)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var names: [String] = []
        for f in all {
            let ext = (f.name as NSString).pathExtension.lowercased(), n = Inbox.name(String(localized: "图片"), ext.isEmpty ? "png" : ext, taken: names)
            try f.data.write(to: dir.appending(path: n), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            names.append(n)
        }
        try Inbox.post(Parcel(id: id, text: words.trimmingCharacters(in: .whitespacesAndNewlines), files: names, ai: ai), in: box)
    }
}

struct NewhomeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AskIntent(), phrases: ["问\(.applicationName)", "在\(.applicationName)中提问"], shortTitle: "询问 AI", systemImageName: "bubble.left.and.text.bubble.right")
        AppShortcut(intent: NewChatIntent(), phrases: ["在\(.applicationName)中新建对话"], shortTitle: "新建对话", systemImageName: "square.and.pencil")
        AppShortcut(intent: AddTodoIntent(), phrases: ["用\(.applicationName)添加待办", "\(.applicationName)记个待办"], shortTitle: "添加待办", systemImageName: "checklist")
        AppShortcut(intent: RemindLaterIntent(), phrases: ["用\(.applicationName)定时提醒", "让\(.applicationName)提醒我"], shortTitle: "定时提醒", systemImageName: "bell")
    }
}

extension Home {
    static var asking = false
    /// 交回去的话。ok：是它答的；不是的话是没答成的原因，快捷指令不能当成回答接着用
    /// half：断掉以前已经写出来的那半截
    struct Aside {
        var text: String, ok = false, half = ""
        init(_ text: String, ok: Bool = false, half: String = "") { (self.text, self.ok, self.half) = (text, ok, half) }
        var whole: String { half.isEmpty ? text : text + "\n\n" + half }      // 原因放前面：手表上先看到
    }

    /// 从 Siri、快捷指令来的一句：照常发进现在这段对话，等它答完，把它说的话交回去（最多等两分钟）
    func askAside(_ q: String) async -> Aside {
        let text = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return Aside(String(localized: "未收到问题")) }
        guard mind != nil else { return Aside(String(localized: "尚未连接 AI 服务，请先打开 Yowo 完成连接")) }
        guard !Home.asking else { return Aside(String(localized: "上一个问题仍在回复中，请稍后再问")) }      // 一次只问一个，免得两个问题拿到同一个回答
        Home.asking = true
        defer { Home.asking = false }
        if isGroup { fresh() }      // 群里不插话：开一段新的单聊问
        let chat = id
        guard say(text), let mine = bubbles.last(where: \.mine) else { return Aside(String(localized: "未能发送，请打开 Yowo 重试")) }
        let until = Date.now.addingTimeInterval(100)
        var started = false, quiet = 0
        while Date.now < until {
            try? await Task.sleep(for: .milliseconds(300))
            if Task.isCancelled { if id == chat, bubbles.last(where: \.mine) === mine { stop() }; return Aside(String(localized: "已取消")) }      // 说了取消，手上的事也停
            guard id == chat else { return Aside(String(localized: "对话已切换，请打开 Yowo 查看回答")) }
            // 要她点确认的（开门锁、借图、找帮手）后台点不了：这一回停下，不留着等
            if sureAsk != nil || lookAsk != nil || helpAsk != nil { stop(); return Aside(String(localized: "这一步需要你在 Yowo 中确认，已暂停。请打开 Yowo 重新发送")) }
            if writing || holding { started = true; quiet = 0; continue }
            let after = bubbles.firstIndex { $0 === mine }.map { bubbles[($0 + 1)...] } ?? []
            let mineOnly = after.prefix { !$0.mine }, said = mineOnly.map(\.text).filter { !$0.isEmpty }
            if let why = mineOnly.last?.trouble?.words { return Aside(String(localized: "AI 未能回复：\(why)"), half: said.joined(separator: "\n\n")) }
            if !said.isEmpty { return Aside(said.joined(separator: "\n\n"), ok: true) }
            quiet += 1
            let acts = mineOnly.flatMap(\.acts)
            if !acts.isEmpty { started = true }
            if started, quiet > 3, let did = Steps.told(acts) { return Aside(did, ok: acts.contains { $0.name != "load_tools" && !$0.refused }) }      // 只做了事、没说话：说做了什么。一样都没做成的不算
            if started, quiet > 3 { return Aside(String(localized: "AI 未能回复，请打开 Yowo 查看")) }      // 回完了却没有字：多半出错了
            if !started, quiet > 30 { return Aside(String(localized: "AI 未能开始回复，请打开 Yowo 查看")) }
        }
        return Aside(String(localized: "AI 仍在回复，请打开 Yowo 查看"))
    }
}
