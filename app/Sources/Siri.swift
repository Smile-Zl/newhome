import AppIntents
import SwiftUI

/// Siri 和快捷指令：「问新家」——在现在这段对话里问正在用的 AI，把它的回答念出来、交给快捷指令接着用。
/// 记忆、工具、对话记录都照常；要她确认的操作不在后台做，请她打开 App 看
nonisolated struct AskIntent: AppIntent {
    static let title: LocalizedStringResource = "询问 AI"
    static let description = IntentDescription("在当前对话中向正在使用的 AI 提问，并返回回答。")

    @Parameter(title: "问题", requestValueDialog: "想问什么？")
    var question: String

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard let home = Home.shared else { return .result(value: "", dialog: "请先打开新家") }
        let answer = await home.askAside(question)
        let spoken = answer.count > 600 ? String(answer.prefix(600)) + "…" : answer
        return .result(value: answer, dialog: IntentDialog(stringLiteral: spoken))
    }
}

/// 打开 App，开一段新的对话
nonisolated struct NewChatIntent: AppIntent {
    static let title: LocalizedStringResource = "新建对话"
    static let description = IntentDescription("打开新家并开始一段新的对话。")
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        if let home = Home.shared, !home.bubbles.isEmpty { home.fresh() }
        Home.shared?.goChat += 1
        return .result()
    }
}

nonisolated struct NewhomeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AskIntent(), phrases: ["问\(.applicationName)", "在\(.applicationName)中提问"], shortTitle: "询问 AI", systemImageName: "bubble.left.and.text.bubble.right")
        AppShortcut(intent: NewChatIntent(), phrases: ["在\(.applicationName)中新建对话"], shortTitle: "新建对话", systemImageName: "square.and.pencil")
    }
}

extension Home {
    /// 从 Siri、快捷指令来的一句：照常发进现在这段对话，等它答完，把它说的话交回去（最多等两分钟）
    func askAside(_ q: String) async -> String {
        let text = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "没有收到问题" }
        guard mind != nil else { return "尚未连接 AI 服务，请先打开新家完成连接" }
        let chat = id, before = bubbles.count
        guard say(text) else { return "未能发送，请打开新家重试" }
        let until = Date.now.addingTimeInterval(120)
        while Date.now < until {
            try? await Task.sleep(for: .milliseconds(300))
            guard id == chat else { return "对话已切换，请打开新家查看回答" }
            if sureAsk != nil || lookAsk != nil || helpAsk != nil { return "AI 需要你确认一项操作，请打开新家查看" }
            let said = bubbles.dropFirst(before).filter { !$0.mine }.map(\.text).filter { !$0.isEmpty }
            if !writing, !holding, !said.isEmpty { return said.joined(separator: "\n\n") }
            if !writing, !holding, Date.now > until.addingTimeInterval(-110), bubbles.count == before + 1 { break }      // 十秒还没开始回：多半没发出去
        }
        return "AI 仍在回复，请打开新家查看"
    }
}
