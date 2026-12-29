import CryptoKit
import Foundation

/// 手机上的对话，在电脑上接着聊（电脑那头见 host/chats.go）。
/// 手机这份说了算：送过去的是抄本；电脑上新说的几句收进原来那段，存稳了才告诉电脑「收下了」，它才放手。
/// 只在两台设备之间传，跟交任务走同一条加密的路。对方让忘掉的字，送之前就换成「…」。
nonisolated enum Ferry {
    /// 在电脑上显示对话。换一台电脑、断开了，都从头问
    static var on: Bool {
        get { UserDefaults.standard.bool(forKey: "host.chats") }
        set { UserDefaults.standard.set(newValue, forKey: "host.chats"); if !newValue { clearing = true } }
    }
    /// 关掉了，电脑上那份还没清：连上了先让它清
    static var clearing: Bool {
        get { UserDefaults.standard.bool(forKey: "host.chats.clear") }
        set { UserDefaults.standard.set(newValue ? true : nil, forKey: "host.chats.clear") }
    }
    /// 存稳了、还没告诉电脑的
    static var got: [String] {
        get { UserDefaults.standard.stringArray(forKey: "host.chats.got") ?? [] }
        set { UserDefaults.standard.set(newValue.isEmpty ? nil : newValue, forKey: "host.chats.got") }
    }
    static func reset() { for k in ["host.chats", "host.chats.clear", "host.chats.got"] { UserDefaults.standard.removeObject(forKey: k) } }

    static let most = 60           // 最近多少段
    static let lines = 300         // 一段最多带多少句
    static let batch = 400_000     // 一趟最多送多少字节

    /// 电脑上新说的一句
    struct Fresh: Equatable, Sendable {
        var chat: UUID, id: UUID, mine: Bool, text: String, at: Date
        var by = "", task = "", run = "", files: [String] = [], trouble = ""

        init?(_ d: [String: Any]) {
            guard let c = (d["chat"] as? String).flatMap(UUID.init(uuidString:)), let i = (d["id"] as? String).flatMap(UUID.init(uuidString:)), let t = (d["at"] as? String).flatMap(Ferry.date) else { return nil }
            (chat, id, at) = (c, i, t)
            (mine, text) = (d["mine"] as? Bool ?? false, d["text"] as? String ?? "")
            (by, task, run) = (d["by"] as? String ?? "", d["task"] as? String ?? "", d["run"] as? String ?? "")
            (files, trouble) = (d["files"] as? [String] ?? [], d["trouble"] as? String ?? "")
        }

        /// 收进对话里是什么样。交了文件的带一张做完的卡，手机上点得开
        func line(title: String, phone: String) -> Page.Line {
            var l = Page.Line(id: id, mine: mine, text: text)
            (l.at, l.when) = (at, Home.stamp(at))
            guard !mine else { return l }
            l.model = by.nilIfEmpty
            if !trouble.isEmpty { l.trouble = String(localized: "电脑上的回复未完成") }
            if !files.isEmpty {
                l.acts = [Act(id: "pc-" + run, name: "hand_off", input: JSON.write(["title": title]), result: "这几句是在电脑上聊的，电脑交了 \(files.count) 个文件：" + files.joined(separator: "、"),
                              job: Job(id: task, title: title, phone: phone, state: .done, run: run, files: files, by: by.nilIfEmpty))]
            }
            return l
        }
    }

    static func date(_ s: String) -> Date? { (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(s)) ?? (try? Date.ISO8601FormatStyle().parse(s)) }
    static func stamp(_ d: Date) -> String { d.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }

    /// 把电脑上说的几句插进原来那段：照时间排，一来一回不拆开，也不插进人家一问一答的中间。
    /// 前情提要压过的那截（floor 以前）不往里插：插进去 AI 就看不到了。已经在的不再放
    static func weave(_ fresh: [Page.Line], into old: [Page.Line], floor: Int = 0) -> [Page.Line] {
        let have = Set(old.map(\.id))
        var turns: [[Page.Line]] = []
        for l in fresh where !have.contains(l.id) {
            if turns.isEmpty || l.mine && turns.last?.last?.mine == false { turns.append([l]) } else { turns[turns.count - 1].append(l) }
        }
        var out = old
        for t in turns {
            let at = t[0].at ?? .now
            var i = out.count
            while i > floor, let was = out[i - 1].at, was > at { i -= 1 }
            while i < out.count, i > 0, !out[i].mine { i += 1 }      // 前面那句还没答完：放到它答完以后
            out.insert(contentsOf: t, at: i)
        }
        return out
    }

    /// 送过去的一段
    struct Sheet: Sendable, Equatable {
        struct Row: Sendable, Equatable { var id: String, mine: Bool, text: String, at: String }
        var id: UUID, title: String, who: String, at: Date, rows: [Row]

        var hash: String {
            var h = SHA256()
            for s in [title, who] + rows.flatMap({ [$0.id, $0.mine ? "1" : "0", $0.text] }) { h.update(data: Data(s.utf8)); h.update(data: Data([0])) }
            return h.finalize().prefix(16).map { String(format: "%02x", $0) }.joined()
        }
        var body: [String: Any] {
            ["id": id.uuidString, "title": title, "who": who, "at": Ferry.stamp(at), "hash": hash,
             "lines": rows.map { ["id": $0.id, "mine": $0.mine, "text": $0.text, "at": $0.at] as [String: Any] }]
        }
        var size: Int { rows.reduce(200) { $0 + $1.text.utf8.count + 120 } }
    }

    /// 一段聊天抄成给电脑的样子：图、语音、文件写成一个词，盖住的字换掉，手机自己起的头、通话记录不带
    static func sheet(_ p: Page, title: String, who: String, at: Date, masks: [String: [Range<Int>]]) -> Sheet {
        var rows: [Sheet.Row] = [], bytes = 0, last = at
        for l in p.lines.reversed() {
            guard rows.count < lines, bytes < batch else { break }
            guard !l.blank, l.cue != true, (l.log ?? "").isEmpty else { continue }
            var said = Vault.cover(l.text, masks[l.id.uuidString] ?? [])
            var with: [String] = []
            if !(l.pictures ?? []).isEmpty { with.append("〔图片〕") }
            if !(l.voice ?? "").isEmpty { with.append("〔语音〕") }
            if !(l.meme ?? "").isEmpty { with.append("〔表情〕") }
            if let f = l.files, !f.isEmpty { with.append("〔文件：" + f.joined(separator: "、") + "〕") }
            if !with.isEmpty { said = ([with.joined(separator: " ")] + (said.isEmpty ? [] : [said])).joined(separator: "\n") }
            guard !said.isEmpty else { continue }
            if let t = l.at { last = min(last, t) }
            rows.append(.init(id: l.id.uuidString, mine: l.mine, text: said, at: stamp(l.at ?? last)))
            bytes += said.utf8.count
        }
        return Sheet(id: p.id, title: title, who: who, at: at, rows: rows.reversed())
    }

    /// 上回算过的：文件没动过就不用再读一遍
    @MainActor static var known: [UUID: (key: String, hash: String)] = [:]
    @MainActor static var busy = false
    @MainActor static var loop: Task<Void, Never>?
}

extension Home {
    /// 开着的时候隔一会儿对一遍；离开时再对最后一遍（人走到电脑前，那边就是最新的）
    func ferrying(_ active: Bool) {
        Ferry.loop?.cancel()
        Ferry.loop = nil
        guard Ferry.on || Ferry.clearing, Backstage.paired else { return }
        if active {
            Ferry.loop = Task { while !Task.isCancelled { await ferry(); try? await Task.sleep(for: .seconds(Ferry.on ? 12 : 60)) } }
        } else {
            let lease = Lease("ferry")
            Task {
                for _ in 0..<20 where Ferry.busy { try? await Task.sleep(for: .milliseconds(200)) }
                if !lease.expired { await ferry() }
                lease.end()
            }
        }
    }

    /// 跟电脑对一遍：先收它那头新说的，再把变了的几段送过去
    func ferry() async {
        guard !Ferry.busy, let link = Backstage.link, !staged else { return }
        Ferry.busy = true
        defer { Ferry.busy = false }
        guard Ferry.on else {
            if Ferry.clearing, (try? await Backstage.call("chats_sync", ["on": false, "have": [], "got": []])) != nil { Ferry.clearing = false }
            return
        }
        guard let have = await ferryMarks(), Ferry.on, Backstage.link?.phone == link.phone else { return }
        let told = Ferry.got
        guard let back = try? await Backstage.call("chats_sync", ["on": true, "have": have.map { [$0.id.uuidString, $0.hash] }, "got": told]) as? [String: Any],
              Ferry.on, Backstage.link?.phone == link.phone else { return }      // 等的时候关了开关、换了电脑：不接着做
        Ferry.got.removeAll { told.contains($0) }
        var want = Set((back["want"] as? [String] ?? []).compactMap(UUID.init(uuidString:)))
        let fresh = (back["lines"] as? [[String: Any]] ?? []).compactMap(Ferry.Fresh.init)
        for (chat, some) in Dictionary(grouping: fresh, by: \.chat) {
            guard let e = entries.first(where: { $0.id == chat }), await bring(some.map { $0.line(title: e.title, phone: link.phone) }, to: chat) else { continue }      // 正写着的那段下回再放
            Ferry.got += some.map(\.id.uuidString)
            want.insert(chat)
        }
        guard !want.isEmpty else { return }
        var out: [[String: Any]] = [], size = 0
        func send() async -> Bool {
            guard !out.isEmpty else { return true }
            let some = out
            (out, size) = ([], 0)
            guard Ferry.on, Backstage.link?.phone == link.phone else { return false }
            return (try? await Backstage.call("chats_put", ["chats": some])) != nil
        }
        for e in ferried where want.contains(e.id) {
            guard let s = await ferrySheet(e) else { continue }
            if size + s.size > Ferry.batch, !(await send()) { return }
            out.append(s.body)
            size += s.size
        }
        _ = await send()
    }

    /// 送哪几段：最近的单聊。群聊里好几家各说各的，电脑上接不了
    private var ferried: [Entry] { Array(entries.filter { ($0.group ?? []).count < 2 }.sorted { $0.date > $1.date }.prefix(Ferry.most)) }
    private func whose(_ e: Entry) -> String { minds.first { $0.id == e.who }?.name ?? "AI" }

    /// 每一段现在的指纹。查不到哪些字盖着的时候（锁着屏、记忆库没打开）先不对：宁可晚一点，不能把忘掉的送出去
    private func ferryMarks() async -> [(id: UUID, hash: String)]? {
        save()
        await withCheckedContinuation { c in afterSave { c.resume() } }
        var out: [(id: UUID, hash: String)] = []
        let shelf = shelf
        for e in ferried {
            let id = e.id, key = await Task.detached { shelf.units(id).map { $0.name + $0.sig }.joined(separator: "|") }.value + "|\(e.title)|\(whose(e))|\(forgets)"
            if let k = Ferry.known[id], k.key == key { out.append((id, k.hash)); continue }
            guard (try? unveiled()) != nil else { return nil }
            guard let s = await ferrySheet(e) else { continue }
            Ferry.known[id] = (key, s.hash)
            out.append((id, s.hash))
        }
        return out
    }

    private func ferrySheet(_ e: Entry) async -> Ferry.Sheet? {
        let shelf = shelf, id = e.id, who = whose(e)
        guard let p = await Task.detached(operation: { shelf.page(id) }).value else { return nil }
        guard (try? unveiled()) != nil, let masks = try? await vault?.chatMasks(p.lines.suffix(Ferry.lines * 2).map(\.id.uuidString)) ?? [:] else { return nil }
        return await Task.detached { Ferry.sheet(p, title: e.title, who: who, at: e.date, masks: masks) }.value
    }
}
