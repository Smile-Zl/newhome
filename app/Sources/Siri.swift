import AppIntents
import SwiftUI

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
        guard let home = Home.shared else { return .result(value: "", dialog: "请先打开 Yowo") }
        let answer = await home.askAside(question)
        let spoken = answer.count > 600 ? String(answer.prefix(600)) + "…" : answer
        return .result(value: answer, dialog: IntentDialog(stringLiteral: spoken))
    }
}

/// 打开 App，开一段新的对话
struct NewChatIntent: AppIntent {
    static let title: LocalizedStringResource = "新建对话"
    static let description = IntentDescription("打开 Yowo 并开始一段新的对话。")
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        Home.shared?.fresh()      // 空的群聊也换成新的单聊
        Home.shared?.goChat += 1
        return .result()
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
    /// 从 Siri、快捷指令来的一句：照常发进现在这段对话，等它答完，把它说的话交回去（最多等两分钟）
    func askAside(_ q: String) async -> String {
        let text = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return String(localized: "未收到问题") }
        guard mind != nil else { return String(localized: "尚未连接 AI 服务，请先打开 Yowo 完成连接") }
        guard !Home.asking else { return String(localized: "上一个问题仍在回复中，请稍后再问") }      // 一次只问一个，免得两个问题拿到同一个回答
        Home.asking = true
        defer { Home.asking = false }
        if isGroup { fresh() }      // 群里不插话：开一段新的单聊问
        let chat = id
        guard say(text), let mine = bubbles.last(where: \.mine) else { return String(localized: "未能发送，请打开 Yowo 重试") }
        let until = Date.now.addingTimeInterval(100)
        var started = false, quiet = 0
        while Date.now < until {
            try? await Task.sleep(for: .milliseconds(300))
            if Task.isCancelled { return String(localized: "已取消") }
            guard id == chat else { return String(localized: "对话已切换，请打开 Yowo 查看回答") }
            // 要她点确认的（开门锁、借图、找帮手）后台点不了：这一回停下，不留着等
            if sureAsk != nil || lookAsk != nil || helpAsk != nil { stop(); return String(localized: "这一步需要你在 Yowo 中确认，已暂停。请打开 Yowo 重新发送") }
            if writing || holding { started = true; quiet = 0; continue }
            let after = bubbles.firstIndex { $0 === mine }.map { bubbles[($0 + 1)...] } ?? []
            let said = after.filter { !$0.mine }.map(\.text).filter { !$0.isEmpty }
            if !said.isEmpty { return said.joined(separator: "\n\n") }
            quiet += 1
            if started, quiet > 3 { return String(localized: "AI 未能回复，请打开 Yowo 查看") }      // 回完了却没有字：多半出错了
            if !started, quiet > 30 { return String(localized: "AI 未能开始回复，请打开 Yowo 查看") }
        }
        return String(localized: "AI 仍在回复，请打开 Yowo 查看")
    }
}
