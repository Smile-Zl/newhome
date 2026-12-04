import SwiftUI

@Observable final class Bubble: Identifiable {
    let id: UUID
    let mine: Bool
    var text: String
    var trouble: Trouble?
    init(id: UUID = UUID(), mine: Bool, text: String = "") { self.id = id; self.mine = mine; self.text = text }
}

@Observable final class Home {
    private(set) var id = UUID()
    private(set) var bubbles: [Bubble] = []
    private(set) var entries: [Entry]
    private(set) var minds: [Mind]
    private(set) var using: String
    private(set) var writing = false
    var connecting: Provider?      // 正在接哪一家
    var choosing = false           // 正在挑接哪一家

    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private let shelf: Shelf

    init(shelf: Shelf = Shelf()) {
        self.shelf = shelf
        entries = shelf.entries()
        minds = UserDefaults.standard.data(forKey: "minds").flatMap { try? JSONDecoder().decode([Mind].self, from: $0) } ?? []
        using = UserDefaults.standard.string(forKey: "using") ?? ""
        if let last = entries.first { open(last.id) }
    }

    var mind: Mind? { minds.first { $0.id == using } ?? minds.first }

    // MARK: 聊天

    func fresh() { stop(); id = UUID(); bubbles = [] }

    func open(_ one: UUID) {
        guard one != id, let page = shelf.page(one) else { return }
        stop()
        id = one
        bubbles = page.lines.map { Bubble(id: $0.id, mine: $0.mine, text: $0.text) }
    }

    func drop(_ one: UUID) {
        if one == id { fresh() }
        entries.removeAll { $0.id == one }
        try? shelf.drop(one, entries)
    }

    /// 没接 AI 就先带去接，话留在输入框里
    func say(_ text: String) -> Bool {
        guard mind != nil else {
            if let p = Provider.named(in: text) { connecting = p } else { choosing = true }
            return false
        }
        stop()
        bubbles.append(Bubble(mine: true, text: text))
        answer()
        return true
    }

    func again() {
        stop()
        if let last = bubbles.last, !last.mine { bubbles.removeLast() }
        answer()
    }

    /// 停下：写了一半的留着，一个字没写的收走
    func stop() {
        guard writing else { return }
        work?.cancel()
        work = nil
        writing = false
        if let b = bubbles.last, !b.mine, b.text.isEmpty { bubbles.removeLast() }
        save()
    }

    private func answer() {
        guard let mind else { return }
        let turns = bubbles.filter { !$0.text.isEmpty }.map { Turn(mine: $0.mine, text: $0.text) }
        let b = Bubble(mine: false)
        bubbles.append(b)
        writing = true
        save()
        let client = Client(base: mind.base, style: mind.style, key: Keychain.read(mind.id), proxy: Keychain.read(mind.id + ".proxy"))
        work = Task {
            var trouble: Trouble?
            do { try await ink(client.reply(turns, model: mind.model, system: Home.system), into: b) } catch { trouble = Trouble(error) }
            if Task.isCancelled { return }
            b.trouble = trouble ?? (b.text.isEmpty ? .other("它没说话") : nil)
            writing = false
            work = nil
            save()
        }
    }

    /// 网上来的字一坨一坨的，匀开了写出来
    private func ink(_ stream: AsyncThrowingStream<String, any Error>, into b: Bubble) async throws {
        let pot = Pot()
        let pen = Task {
            while !Task.isCancelled, !(pot.done && pot.left.isEmpty) {
                if !pot.left.isEmpty {
                    let n = max(1, pot.left.count / 10)
                    b.text.append(contentsOf: pot.left.prefix(n))
                    pot.left.removeFirst(n)
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
        defer { pot.done = true }
        try await withTaskCancellationHandler {
            for try await s in stream { pot.left.append(contentsOf: s) }
            pot.done = true
            await pen.value
        } onCancel: { pen.cancel() }
    }

    private final class Pot { var left: [Character] = []; var done = false }

    static let system = "你在一个手机聊天 app 里。用对方说的语言，像平常聊天那样说话，先说答案，再说别的。"

    func save() {
        guard let first = bubbles.first(where: \.mine) else { return }
        let lines = bubbles.filter { !$0.text.isEmpty }.map { Page.Line(id: $0.id, mine: $0.mine, text: $0.text) }
        guard shelf.page(id)?.lines != lines else { return }      // 没变就不动，免得光看一眼也跑到最前面
        entries.removeAll { $0.id == id }
        entries.insert(Entry(id: id, title: String(first.text.prefix(40)).replacing("\n", with: " "), date: .now), at: 0)
        try? shelf.save(Page(id: id, lines: lines), entries)
    }

    // MARK: 接 AI

    func connect(_ p: Provider, key: String, address: String, proxy: String) async throws {
        let base = address.isEmpty ? p.base : Client.tidy(address)
        let models = Provider.talking(try await Client(base: base, style: p.style, key: key, proxy: proxy).models())
        guard let model = p.pick(models) else { throw Trouble.other("它没有能聊天的模型") }
        guard Keychain.write(p.id, key), Keychain.write(p.id + ".proxy", proxy) else { throw Trouble.other("密钥没存住，再试一次") }
        let name = p.own ? (URL(string: base)?.host() ?? p.name) : p.name
        minds.removeAll { $0.id == p.id }
        minds.append(Mind(id: p.id, name: name, base: base, style: p.style, models: models, model: model))
        using = p.id
        keep()
    }

    func use(_ mind: Mind, _ model: String) {
        guard let i = minds.firstIndex(where: { $0.id == mind.id }) else { return }
        minds[i].model = model
        using = mind.id
        keep()
    }

    func cut(_ mind: Mind) {
        Keychain.write(mind.id, "")
        Keychain.write(mind.id + ".proxy", "")
        minds.removeAll { $0.id == mind.id }
        keep()
    }

    private func keep() {
        UserDefaults.standard.set(try? JSONEncoder().encode(minds), forKey: "minds")
        UserDefaults.standard.set(using, forKey: "using")
    }
}
