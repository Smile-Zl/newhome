import SwiftUI

/// 同步里记忆的那一趟：记忆库、手记、知识库。规矩在 SyncUnits.swift，方案见 design/同步方案.md「第二步：记忆」
nonisolated extension SyncDesk {
    /// 收到没有新的为止，合进账里
    @concurrent func pullUnits() async throws {
        var again = false
        while true {
            do {
                let r = try await wire.changes(since: try await book.token())
                try await book.takeUnits(r.ops, token: r.token)
                if !r.more { return }
            } catch Sync.Snag.stale where !again {      // 记号过期了：从头收一遍，账上已经有的不变
                again = true
                try await book.forgetToken()
            }
        }
    }

    /// 记忆库里变了的那几条，读出来合进账里
    @concurrent func noteMemos(_ vault: Vault) async throws {
        let now = try await vault.sketch(), had = try await book.sigs(.memo)
        var fresh: [(key: UUID, id: String, sig: String)] = []
        for (id, sig) in now { if let k = UUID(uuidString: id), had[k] != sig { fresh.append((k, id, sig)) } }
        fresh.sort { $0.id < $1.id }
        for at in stride(from: 0, to: fresh.count, by: 200) {
            let some = fresh[at..<min(at + 200, fresh.count)], ids = some.map(\.id)
            try await seal(vault, ids)
            let slips = try await vault.slips(ids)
            try await book.note(some.map { SyncBook.Sight(kind: .memo, id: $0.key, body: slips[$0.id].map { Sync.write($0) }, sig: $0.sig) })
        }
        try await book.missing(.memo, here: Set(now.keys.compactMap(UUID.init(uuidString:))))
    }

    /// 原话那几个字的指纹：第一次要传的时候照着聊天算。这会儿找不到那句的先空着
    private func seal(_ vault: Vault, _ ids: [String]) async throws {
        var texts = Texts(), out: [(row: Int, mark: String)] = []
        for q in try await vault.unmarked(ids).sorted(by: { ($0.chat ?? "") < ($1.chat ?? "") }) {
            guard let t = q.chat.flatMap({ texts.line($0, q.line, shelf) }) else { continue }
            let b = Array(t.utf8)
            if q.span.upperBound <= b.count, !q.span.isEmpty { out.append((q.row, Sync.mark(b[q.span]))) }
        }
        if !out.isEmpty { try await vault.mark(out) }
    }

    /// 刚读过的几段对话，每句的原文。同一段里的几条挨着来，不用一条读一遍
    struct Texts: Sendable {
        private var all: [String: [String: String]] = [:]
        mutating func line(_ chat: String, _ line: String, _ shelf: Shelf) -> String? {
            if let t = all[chat] { return t[line] }
            guard let c = UUID(uuidString: chat), !shelf.gone(c), let p = shelf.whole(c) else { return nil }
            if all.count > 7 { all = [:] }
            let t = Dictionary(p.lines.map { ($0.id.uuidString, $0.text) }, uniquingKeysWith: { a, _ in a })
            all[chat] = t
            return t[line]
        }
    }
    /// 这几处原话在这台上的哪儿。对话还没收到的、盖过字的找不到
    @concurrent func spots(_ cites: [Sync.Slip.Cite], _ texts: Texts) async -> (found: [Sync.Slip.Cite: [Range<Int>]], texts: Texts) {
        var texts = texts, out: [Sync.Slip.Cite: [Range<Int>]] = [:]
        for c in cites { if let t = texts.line(c.chat, c.line, shelf) { let r = Sync.spots(c, in: t); if !r.isEmpty { out[c] = r } } }
        return (out, texts)
    }
}

extension Home {
    /// 记忆的一趟：看本机改了什么、收、放、发
    /// landed：刚收到的是哪几段对话（刚打开时是全部）。回：这几段里的原话找过了
    func syncMemory(_ me: String, landed: Set<String>, _ off: () -> Bool) async throws -> Bool {
        guard let vault, UIApplication.shared.isProtectedDataAvailable else { return false }      // 锁着屏：记忆库和它的账都读不了，下一趟再来
        let deck = SyncDeck.shared, turn = deck.turn, desk = try deck.memoryDesk(shelf), book = desk.book
        let was = try await book.meta("me"), now = try await desk.wire.ready(fresh: was == nil)      // 对话那一趟过后可能刚换了账户：再问一遍
        guard !off() else { return false }
        guard now == me, was == nil || was == me else { throw Sync.Snag.account }
        if was == nil { try await book.set("me", me) }
        if try await book.meta("primed") == nil {      // 头一回先收：早就忘掉、删掉的，才不会从旧备份里又传回去
            try await desk.pullUnits()
            try await book.set("primed", "1")
        }
        guard !off() else { return false }
        try await book.relook(landed)

        let forgot = forgets, bin = Set(Sync.tossed), pulse = try await vault.pulse()
        if pulse != deck.pulse {
            try await desk.noteMemos(vault)
            guard !off() else { return true }
            deck.pulse = pulse
        }
        try await noteJots(book, off)
        try await noteLore(book, off)
        try await notePapers(desk, off)
        try await noteTerms(book, off)
        try await noteFaces(book, off)
        try await noteApps(book, off)
        guard !off() else { return true }

        try await desk.pullUnits()
        guard !off() else { return true }
        var mine = 0      // 放的时候替别的设备忘掉了几回
        if !writing { try await placeUnits(vault, desk, off, &mine) }      // 正在回话：手上带着的记忆先不动
        if !writing { try await placeApps(book, off) }
        guard !off(), forgets == forgot + mine else { return true }      // 这一趟里对方又忘掉了什么：账上还是忘掉以前的，不能传
        guard bin.isSuperset(of: Sync.tossed) else { return true }      // 记账的时候又删了哪页：先记下来再传
        let hid = forgets
        try await desk.push { [weak self] in      // 这会儿又忘掉、删掉了什么：手上这批不作数
            guard let self else { return false }
            return await MainActor.run { turn == deck.turn && !Task.isCancelled && self.forgets == hid && bin.isSuperset(of: Sync.tossed) }
        }
        return true
    }

    /// 点过删除、还没记进账的。记稳了才划掉
    func binned(_ k: Sync.Kind) -> Set<UUID> { Set(Sync.tossed.filter { $0.hasPrefix(k.rawValue) }.compactMap { UUID(uuidString: String($0.dropFirst())) }) }
    func emptied(_ k: Sync.Kind, _ ids: Set<UUID>) { if !ids.isEmpty { let done = Set(ids.map { k.rawValue + $0.uuidString }); Sync.tossed = Sync.tossed.filter { !done.contains($0) } } }

    private func noteJots(_ book: SyncBook, _ off: () -> Bool) async throws {
        let deck = SyncDeck.shared
        if jots.isEmpty { loadJots() }      // 打开的时候锁着屏、没读出来的，再读一回
        let bin = binned(.jot)
        guard !off(), !jotStuck, deck.jots != jots || !bin.isEmpty else { return }
        let all = jots, again = try await book.note(.jot, all, gone: bin) { $0.at }
        deck.jots = all
        emptied(.jot, bin)
        guard !again.isEmpty else { return }
        keepJots(jots.map { var j = $0; j.id = again[j.id] ?? j.id; return j }, told: true)
    }

    private func noteLore(_ book: SyncBook, _ off: () -> Bool) async throws {
        let deck = SyncDeck.shared, trace = loreTrace, bin = binned(.lore)
        guard !off(), deck.lore != trace || !bin.isEmpty, let all = loreSure else { return }
        let again = try await book.note(.lore, all, gone: bin) { $0.at }
        deck.lore = trace
        emptied(.lore, bin)
        guard !again.isEmpty, let now = loreSure else { return }
        _ = keepLore(now.map { var l = $0; l.id = again[l.id] ?? l.id; return l }, told: true)
    }

    /// 每家的记忆跟别家分不分：改过的、不是默认的才记。这台没接的那家不算（断开时会清掉它的设置，不是对方改的）
    private func noteTerms(_ book: SyncBook, _ off: () -> Bool) async throws {
        let known = Set(try await book.units(.terms).map(\.op.id)), chosen = Companion.chosen
        let all = minds.compactMap { m -> SyncBook.Sight? in
            let t = Sync.Terms(ai: m.id, memory: Companion.of(m.id).memory), at = chosen[m.id].map { Date(timeIntervalSince1970: $0) }
            return t.memory == .own && at == nil && !known.contains(t.id) ? nil : .init(kind: .terms, id: t.id, body: Sync.write(t), at: at)
        }
        if !off() { try await book.note(all) }
    }

    /// 收来的放进本机。忘掉的走跟在记忆页上删除一样的路：盖住原话、挡住再导入、写着它的提要作废
    private func placeUnits(_ vault: Vault, _ desk: SyncDesk, _ off: () -> Bool, _ hid: inout Int) async throws {
        let book = desk.book, loose = try await book.looseUnits()
        guard !loose.isEmpty else { return }
        var added = false, changed = false, texts = SyncDesk.Texts()
        defer {
            if changed { memoEdits += 1; bump() } else if added { memoryVersion += 1 }
        }
        for n in loose where n.op.kind == .memo {
            guard !off(), !writing else { return }
            let id = n.op.id.uuidString.lowercased()
            if n.op.dead {
                if let m = try await vault.memo(id), m.status != .forgotten {
                    let was = await recollect(m)
                    forgets += 1
                    hid += 1
                    do { try await vault.forget(id, expect: m.rev, purge: true, by: "sync") } catch is VaultError { continue }      // 这一下刚又改了：下一趟再来
                    changed = true
                    forgets += 1
                    hid += 1
                    await spare(was)
                }
                try await book.laid(.memo, n.op.id, tag: n.op.tag, face: nil)
                continue
            }
            guard let far = Sync.slip(n.op.body) else { continue }
            let seen = Sync.slip(n.face), known = Set(seen?.cites ?? [])
            let look = await desk.spots(far.cites.filter { !known.contains($0) }, texts)
            texts = look.texts
            guard !off() else { return }      // 找的这会儿换了账户、关掉了
            let r = try await vault.graft(id, far, held: seen?.place, spots: look.found)
            if r.veiled { forgets += 1; hid += 1; changed = true }
            switch r.fate {
            case .gone: SyncDeck.shared.pulse = nil; continue      // 这台刚忘掉的：下一趟记进账、告诉别的设备
            case .same: break
            case .added: added = true
            case .changed: changed = true
            }
            try await book.laid(.memo, n.op.id, tag: n.op.tag, face: r.now.map { Sync.write($0) }, lack: max(0, far.cites.count - (r.now?.cites.count ?? 0)))
        }
        guard !off() else { return }

        for n in loose where n.op.kind == .terms {
            guard !off() else { return }
            guard let t = try? JSONDecoder().decode(Sync.Terms.self, from: Data(n.op.body.utf8)) else { continue }
            var c = Companion.of(t.ai)
            guard n.face.isEmpty || !minds.contains(where: { $0.id == t.ai }) || Sync.write(Sync.Terms(ai: t.ai, memory: c.memory)) == n.face else { continue }      // 这台刚又改了：下一趟先记下来
            if c.memory != t.memory {
                c.memory = t.memory
                Companion.save(t.ai, c, told: true)
                memorySharingChanged()
            }
            if var p = Home.partings[t.ai], p.me.memory != t.memory { p.me.memory = t.memory; Home.partings[t.ai] = p }      // 断开着的那家：接回来时照这个
            try await book.laid(.terms, n.op.id, tag: n.op.tag, face: Sync.write(t))
        }
        try await placeFaces(book, loose, off)
        try await placePapers(desk)
        guard !off() else { return }
        if !jotStuck {
            var all = jots
            let done = Sync.fold(.jot, loose, &all)
            if all == jots || keepJots(all, told: true) { for (n, face) in done { try await book.laid(.jot, n.op.id, tag: n.op.tag, face: face) } }
        }
        if !off(), loose.contains(where: { $0.op.kind == .lore }), let was = loreSure {
            var all = was
            let done = Sync.fold(.lore, loose, &all)
            if all == was || keepLore(all, told: true) { for (n, face) in done { try await book.laid(.lore, n.op.id, tag: n.op.tag, face: face) } }
        }
    }
}
