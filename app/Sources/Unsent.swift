import CryptoKit
import Foundation

/// 没发出去的图、文件、引用：退到后台、换对话时存一份，App 被系统关掉再开还在（字是边打边存的，见 Home.draft）。
/// 存在 chats/unsent/：一张清单，加上还没发的图。不进备份
nonisolated struct Unsent: Codable, Equatable, Sendable {
    struct Quote: Codable, Equatable, Sendable { var text: String; var mine: Bool; var of: UUID }
    struct One: Codable, Equatable, Sendable { var pictures: [String] = []; var files: [String] = []; var quote: Quote? = nil }
    var chats: [String: One] = [:]
    var blank: UUID? = nil      // 新建了、写了一半、还一句没发的那段

    static let queue = DispatchQueue(label: "unsent")

    static func load(_ dir: URL) -> Unsent {
        (try? Data(contentsOf: dir.appending(path: "list.json"))).flatMap { try? JSONDecoder().decode(Unsent.self, from: $0) } ?? Unsent()
    }

    static func picture(_ name: String, in dir: URL) -> Data? {
        guard name.hasSuffix(".jpg"), Hold.ok(String(name.dropLast(4))) else { return nil }
        return try? Data(contentsOf: dir.appending(path: name))
    }

    /// 先写图、再换清单、最后清掉没人用的图：写到一半断了，清单上的图也都在
    @discardableResult static func keep(_ list: Unsent, pictures: [String: [Data]], in dir: URL) -> Bool {
        let fm = FileManager.default
        var list = list
        let had = fm.fileExists(atPath: dir.path(percentEncoded: false))
        if pictures.allSatisfy(\.value.isEmpty), list == Unsent(), !had { return true }
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil else { return false }
        for (chat, all) in pictures {
            var names: [String] = []
            for d in all {
                let name = SHA256.hash(data: d).prefix(16).map { String(format: "%02x", $0) }.joined() + ".jpg", to = dir.appending(path: name)
                if fm.fileExists(atPath: to.path(percentEncoded: false)) || (try? d.write(to: to, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil { names.append(name) } else { return false }      // 有一张没写成（多半是满了）：清单不换，上回存好的还在
            }
            if !names.isEmpty { list.chats[chat, default: One()].pictures = names }
        }
        guard let d = try? JSONEncoder().encode(list), (try? d.write(to: dir.appending(path: "list.json"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil else { return false }
        let used = Set(list.chats.values.flatMap(\.pictures))
        for f in (try? fm.contentsOfDirectory(atPath: dir.path(percentEncoded: false))) ?? [] where f.hasSuffix(".jpg") && !used.contains(f) { try? fm.removeItem(at: dir.appending(path: f)) }
        return true
    }
}

extension Home {
    private var unsentDir: URL { shelf.home.appending(path: "unsent") }

    /// 眼前是新建了、还一句没说的那种（列表里还没有它）
    var newHere: Bool { blank && !isGroup && !entries.contains { $0.id == id } }

    /// 要离开眼前这段了（id 还没换）：是还没说话的新对话，记着它
    func leaveBlank() {
        leftBlank = newHere ? id : nil
        if newHere, unsent(id) || quoting != nil { blankDraft = id }
    }

    /// 那段的草稿刚存过（可能人已经走开了）
    /// new：开始导图、导文件那会儿它是段还没说话的新对话（导完可能已经换过好几段了）
    func noteUnsent(_ chat: UUID, new: Bool = false) {
        if chat != id, chat == leftBlank || new && !entries.contains(where: { $0.id == chat }), unsent(chat) { blankDraft = chat }
        keepUnsent()
    }

    /// 这段里有没有没发的东西
    func unsent(_ chat: UUID) -> Bool {
        !Home.draft(chat).isEmpty || !(typedPictures[chat] ?? []).isEmpty || !(typedFiles[chat] ?? []).isEmpty || typedQuotes[chat] != nil
    }

    /// 存一份（在后台写）。wait：要退到后台了，写完再走
    func keepUnsent(wait: Bool = false) {
        guard let job = unsentJob() else { return }
        Unsent.queue.async {
            guard !job() else { return }
            Task { @MainActor in      // 没写进去（手机满了）：现在看着在，关掉再开就没了
                guard Date.now.timeIntervalSince(self.unsavedAt) > 30 else { return }
                self.unsavedAt = .now
                self.flash(String(localized: "草稿未能保存，请检查存储空间"))
            }
        }
        if wait { Unsent.queue.sync {} }
    }

    /// 存一份，等写完：存进去了没有
    func keptUnsent() async -> Bool {
        guard let job = unsentJob() else { return true }
        return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in Unsent.queue.async { c.resume(returning: job()) } }
    }

    private func unsentJob() -> (@Sendable () -> Bool)? {
        guard !Slabs.demo, !staged else { return nil }
        var list = Unsent(blank: newHere && (unsent(id) || quoting != nil || drop?.chat == id) ? id : blankDraft)
        for (c, f) in typedFiles where !f.isEmpty { list.chats[c.uuidString, default: .init()].files = f }
        for (c, q) in typedQuotes { list.chats[c.uuidString, default: .init()].quote = .init(text: q.text, mine: q.mine, of: q.of) }
        if let q = quoting { list.chats[id.uuidString, default: .init()].quote = .init(text: q.text, mine: q.mine, of: q.of) }
        var pictures = Dictionary(uniqueKeysWithValues: typedPictures.filter { !$0.value.isEmpty }.map { ($0.key.uuidString, $0.value) })
        if let d = drop, !(d.pictures.isEmpty && d.files.isEmpty) {      // 等着输入框来拿的也算上
            let all = Home.join(typedPictures[d.chat] ?? [], typedFiles[d.chat] ?? [], d.pictures, d.files)
            if !all.pictures.isEmpty { pictures[d.chat.uuidString] = all.pictures }
            if !all.files.isEmpty { list.chats[d.chat.uuidString, default: .init()].files = all.files }
        }
        let dir = unsentDir
        return { [list, pictures] in Unsent.keep(list, pictures: pictures, in: dir) }
    }

    /// 打开 App 时拿回来。删掉了的对话的不要
    func loadUnsent() {
        let dir = unsentDir, list = Unsent.load(dir)
        blankDraft = list.blank
        for (c, one) in list.chats {
            guard let c = UUID(uuidString: c), c == list.blank || entries.contains(where: { $0.id == c }) else { continue }
            let pictures = one.pictures.compactMap { Unsent.picture($0, in: dir) }
            if !pictures.isEmpty { typedPictures[c] = Array(pictures.prefix(9)) }
            if !one.files.isEmpty { typedFiles[c] = Array(one.files.prefix(9)) }
            if let q = one.quote { typedQuotes[c] = (q.text, q.mine, q.of) }
        }
    }
}
