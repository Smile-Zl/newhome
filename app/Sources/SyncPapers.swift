import SwiftUI

/// 「资料」（发给 AI 的文件、自己放进来的文件）在几台设备间对上：写好就不变的东西，一份一条记录，只有加和删；原件单独传。
/// 走记忆那个区、那本账。规矩见 design/同步方案.md「第八步：发送的文件」
nonisolated extension Sync {
    struct Paper: Codable, Identifiable, Equatable, Sendable {
        var id: UUID
        var name: String, about: String, from: String
        var size: Int
        var at: Date
        var words: String? = nil      // 录音、视频里说的话：那台转好了，别的设备不用再转一遍
    }
    /// 原件在 iCloud 上叫什么
    static func blob(_ k: Kind, _ id: UUID) -> String { id.uuidString.lowercased() + (k == .film ? ".film" : ".paper") }
}

extension SyncBook {
    /// 原件：本机有的等着传；删了的不再传，iCloud 上的也拿掉
    func lift(_ k: Sync.Kind, _ ids: [UUID], gone: Set<UUID> = []) throws {
        try tx {
            for id in ids { try db.run("INSERT OR IGNORE INTO files(name, chat) SELECT ?1, ?2 WHERE EXISTS(SELECT 1 FROM nodes WHERE kind=?3 AND id=?2 AND dead=0)", .text(Sync.blob(k, id)), .text(id.uuidString), .text(k.rawValue)) }
            for id in gone {
                try db.run("DELETE FROM files WHERE name=?", .text(Sync.blob(k, id)))
                try db.run("INSERT OR IGNORE INTO trash VALUES(?,?,?,?)", .text("F" + Sync.blob(k, id)), .text(k.rawValue), .text(id.uuidString), .text(id.uuidString))
            }
        }
    }
    /// 这份的原件本机没有：等着取
    func want(_ k: Sync.Kind, _ id: UUID) throws { try db.run("INSERT INTO files(name, chat, up, want) VALUES(?,?,1,1) ON CONFLICT(name, chat) DO UPDATE SET want=1", .text(Sync.blob(k, id)), .text(id.uuidString)) }
}

extension Bubble {
    func fileID(_ name: String) -> String? { files.firstIndex(of: name).flatMap { fileIDs.indices.contains($0) ? fileIDs[$0] : nil } }
}

extension Home {
    /// 聊天里说的那份文件是「资料」里的哪一份。有编号的只认编号；以前发的没有编号：在这台上发的认名字，在别的设备上发的认收来的那几份里原来叫这个名字的
    nonisolated static func paper(_ name: String, id: String?, far: Bool, in all: [Carried]) -> Carried? {
        if let id, !id.isEmpty { return all.last { $0.id == id } }
        let some = all.filter { far ? $0.called == name : $0.name == name }
        return far && some.count > 1 ? nil : some.last      // 两台各发过一份同名的：说不准是哪台的，不猜
    }

    /// 告诉 AI 这句附了什么：在这台上叫什么；还没传过来的是哪几份
    func attached(_ b: Bubble) -> (here: [String], lost: [String]) {
        guard b.far, !b.files.isEmpty else { return (b.files, []) }
        let all = hold.all()
        var here: [String] = [], lost: [String] = []
        for n in b.files { if let c = Home.paper(n, id: b.fileID(n), far: true, in: all) { here.append(c.name) } else { lost.append(n) } }
        return (here, lost)
    }

    /// 本机有哪几份、删了哪几份，记进账
    func notePapers(_ desk: SyncDesk, _ off: () -> Bool) async throws {
        let deck = SyncDeck.shared, bin = binned(.paper)
        guard !off(), let all = hold.sure, deck.papers != all || !bin.isEmpty else { return }
        let stuck = try await desk.notePapers(hold, all, gone: bin)
        deck.papers = all
        emptied(.paper, bin.subtracting(stuck))
    }

    func placePapers(_ desk: SyncDesk) async throws {
        let deck = SyncDeck.shared, turn = deck.turn
        if try await desk.placePapers(hold, { await MainActor.run { turn == deck.turn && !Task.isCancelled ? Sync.binned(.paper) : nil } }) {
            markCarried()
            filesVersion += 1
        }
    }

    /// 资料和用着它的应用，哪个先过来说不准：都齐了再记上「已导入」
    func markCarried() {
        let all = hold.all()
        for t in things { if let c = all.first(where: { $0.id == t.carry }), !c.used.contains(t.name) { hold.mark(c, used: t.name) } }
    }

    /// 原件来回传。一份最大 20 MB，放在最后、一批两份：不挡着对话和记忆。回：还剩几样没对完，其中这会儿动得了的有几样
    func ferryPapers(_ me: String, fresh: Bool, _ off: () -> Bool) async throws -> (left: Int, ready: Int) {
        guard UIApplication.shared.isProtectedDataAvailable else { return (0, 0) }
        let deck = SyncDeck.shared, turn = deck.turn, bin = Set(Sync.tossed), desk = try deck.memoryDesk(shelf), book = desk.book
        guard try await book.meta("me") == me, try await book.meta("primed") != nil, !off() else { return (0, 0) }
        if fresh { try await book.retry() }
        let got = try await desk.ferryFiles(by: 2) { await MainActor.run { turn == deck.turn && !Task.isCancelled && bin.isSuperset(of: Sync.tossed) } }
        if got > 0, !off() { try await placePapers(desk) }
        if got > 0 { try await placeFilms(book, off) }
        return (try await book.left(), try await book.rising(1).count + book.wanted(1).count)
    }
}

nonisolated extension SyncDesk {
    /// 回：对方删了、本机这会儿没清成的那几份，下一趟接着删
    @discardableResult @concurrent func notePapers(_ hold: Hold, _ all: [Carried], gone: Set<UUID>) async throws -> Set<UUID> {
        let here = all.compactMap(hold.paper).filter { !gone.contains($0.id) }, again = try await book.note(.paper, here, gone: gone) { $0.at }
        try await book.lift(.paper, here.map(\.id), gone: gone)
        var stuck = Set<UUID>()
        for c in all {      // 删到一半被关掉的、别处删掉了这台上还在的：照删
            guard let id = UUID(uuidString: c.id), gone.contains(id) || again[id] != nil else { continue }
            do { try hold.drop(c, told: true) } catch { stuck.insert(id) }
        }
        for id in gone { hold.clear(id) }      // 正取着原件的时候删的：取来的那份也扔掉
        return stuck
    }

    /// 收来的放进「资料」。原件还没到的先去取，取到了再放。gone：这会儿对方又删了哪几份（不再放回来）；nil 是这一趟不作数了。回：动过没有
    @concurrent func placePapers(_ hold: Hold, _ gone: @Sendable () async -> Set<UUID>?) async throws -> Bool {
        var moved = false
        for n in try await book.looseUnits() where n.op.kind == .paper {
            guard let bin = await gone(), let all = hold.sure else { return moved }
            let id = n.op.id, c = all.first { $0.id == id.uuidString.lowercased() }
            if bin.contains(id) { continue }
            if n.op.dead {
                if let c { guard (try? hold.drop(c, told: true)) != nil else { continue } } else { hold.clear(id) }
                try await book.lift(.paper, [], gone: [id])
                try await book.laid(.paper, id, tag: n.op.tag, face: nil)
                moved = true
                continue
            }
            guard let p = try? JSONDecoder().decode(Sync.Paper.self, from: Data(n.op.body.utf8)), p.id == id else { continue }
            guard hold.size(id) == p.size else {      // 还没到，或者缺了一截的：取一份完整的
                try? FileManager.default.removeItem(at: hold.spot(id))
                try await book.want(.paper, id)
                continue
            }
            if let c, !n.face.isEmpty, hold.paper(c).map({ Sync.write($0) }) != n.face { continue }      // 这台刚又转好了字：下一趟先记下来
            guard let now = (try? hold.adopt(p)).flatMap(hold.paper) else { continue }
            try await book.laid(.paper, id, tag: n.op.tag, face: Sync.write(now))
            moved = true
        }
        return moved
    }
}
