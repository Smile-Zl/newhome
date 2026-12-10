import Foundation
import Security

/// 钥匙串：密钥只在这台手机里
nonisolated enum Keychain {
    private static func item(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "newhome", kSecAttrAccount: name]
    }

    static func read(_ name: String) -> String {
        var q = item(name)
        q[kSecReturnData] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return "" }
        return String(decoding: d, as: UTF8.self)
    }

    /// 有就改、没有才加：改不成时旧的还在
    @discardableResult static func write(_ name: String, _ value: String) -> Bool {
        if value.isEmpty {
            let r = SecItemDelete(item(name) as CFDictionary)
            return r == errSecSuccess || r == errSecItemNotFound
        }
        let set: [CFString: Any] = [kSecValueData: Data(value.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let r = SecItemUpdate(item(name) as CFDictionary, set as CFDictionary)
        if r == errSecSuccess { return true }
        guard r == errSecItemNotFound else { return false }
        var q = item(name)
        for (k, v) in set { q[k] = v }
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}

nonisolated struct Page: Codable, Identifiable, Equatable, Sendable {
    struct Line: Codable, Equatable, Sendable {
        var id: UUID
        var mine: Bool
        var text: String
        var acts: [Act]?
        var raw: String?
        var by: String?
        var trouble: String?      // 没说完，为什么
        var thought: String?
        var usage: Usage?         // 这句用了多少 token
        var model: String?
        var base: String?
        var memo: String?         // 这句发出去时贴的记忆（以后原样再贴，缓存才接得上）
        var memoAt: Int?          // 贴的时候忘掉过几次；之后又忘掉过就不再贴
        var pictures: [String]?   // 这句带的图（pictures/ 里的文件名）
        var sight: String?        // 手机从图里认出的字
        var at: Date?             // 什么时候说的
        var when: String?         // 当时写好的时间文字
        var quote: String?        // 她引用的那句
        var edited: Bool?         // AI 这句被她改过
        var versions: [String]?   // 重新说留下的几版
        var pick: Int?
        var who: String?          // 群聊里是哪一家说的（接着的那一家的编号）
        var voice: String?        // 语音条（voices/ 里的文件名）
        var seconds: Double?      // 语音条多长
        var call: Bool?           // 在语音通话里说的
        var cue: Bool?            // 新家替 AI 起的头，不是她说的
        var log: String?          // 通话记录小气泡
        var files: [String]?      // 这句带的文件（「资料」里的文件名）
        var meme: String?         // 这句是一张表情（表情包库里的编号）
    }
    var id: UUID
    var lines: [Line]
    var recap: Recap? = nil      // 前情提要：太长时把早的一段压成的
    var prompt: Int? = nil       // 上一次发过去一共多少 token（那一家报的）
    var promptModel: String? = nil      // 那是哪个模型数的
    var members: [String]? = nil        // 群聊：这段里有哪几家（两家以上才算群）
    var owner: String? = nil            // 单聊：是跟哪个 AI 聊的
    var name: String? = nil             // 自己起的名字：群名（没起就用成员名字）、单聊改的标题（没起就用头一句话）
}

/// 早的一段聊天压成的提要。upTo 之前（含）的原话不再发；那一段里有话被忘掉了，提要作废重压
nonisolated struct Recap: Codable, Equatable, Sendable {
    var text: String
    var upTo: UUID
    var masks: String      // 压的时候那一段盖住了哪些（变了就作废）
    var at = 0             // 压的时候忘掉过几次（之后又忘掉过就作废，提要里可能写着）
}

nonisolated struct Entry: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var title: String
    var date: Date
    var who: String? = nil         // 单聊：是跟哪个 AI 聊的（列表按它分栏）
    var group: [String]? = nil     // 群聊：有哪几家
    var last: String? = nil        // 最后一句（列表里标题下面那行灰字）
}

/// 聊天存在手机里：一段一个文件，另有一张目录，打开时只读目录
nonisolated struct Shelf: Sendable {
    let home: URL

    init(_ home: URL = .applicationSupportDirectory.appending(path: "chats")) {
        self.home = home
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    private func file(_ id: UUID) -> URL { home.appending(path: id.uuidString + ".json") }
    var memory: URL { home.appending(path: "memory.json") }
    private var index: URL { home.appending(path: "index.json") }

    func entries() -> [Entry] { (try? JSONDecoder().decode([Entry].self, from: Data(contentsOf: index))) ?? [] }
    func page(_ id: UUID) -> Page? { try? JSONDecoder().decode(Page.self, from: Data(contentsOf: file(id))) }

    func save(_ page: Page, _ entries: [Entry]) throws {
        try JSONEncoder().encode(page).write(to: file(page.id), options: .atomic)
        try JSONEncoder().encode(entries).write(to: index, options: .atomic)
    }

    /// 只存目录（聊天本身没动）
    func keep(_ entries: [Entry]) { try? JSONEncoder().encode(entries).write(to: index, options: .atomic) }

    func drop(_ id: UUID, _ entries: [Entry]) throws {
        try JSONEncoder().encode(entries).write(to: index, options: .atomic)
        try FileManager.default.removeItem(at: file(id))
    }
}
