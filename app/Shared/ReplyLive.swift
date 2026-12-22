import ActivityKit
import Foundation

/// 灵动岛、锁屏上的「谁在回复」：方案 A（灵动岛紧凑，只显示谁在回复；锁屏是进度条 + 最后一句）
nonisolated struct ReplyLive: ActivityAttributes {
    nonisolated struct ContentState: Codable, Hashable, Sendable {
        var doing: String        // 在干什么：在写代码、在搜索……空的就是在说话
        var line: String         // 最后一句（太长只留尾巴）
        var done: Bool
        var started: Date
    }
    var name: String             // 哪个 AI
    var mark: String?            // 头像 emoji，没有用名字头一个字
    var tint: String             // #RRGGBB
    var chat: String? = nil      // 哪段对话：点了回到那段
    var link: URL? { URL(string: "newhome://chat" + (chat.map { "/" + $0 } ?? "")) }
}
