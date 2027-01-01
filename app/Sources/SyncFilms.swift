import SwiftUI

/// AI 做的视频在几台设备间对上：跟发送的文件走同一套（SyncPapers），写好就不变，只有加和删；原件单独传。
/// 视频就放在「文档」那个文件夹里，哪一段是哪个编号记在 .sync.json（SyncDocs 的 DocTag）。规矩见 design/同步方案.md「第九步：动态背景和视频」
nonisolated extension Sync {
    struct Film: Codable, Identifiable, Equatable, Sendable { var id: UUID, name: String, size: Int, at: Date }
}

nonisolated extension Reel {
    static let most = 50_000_000      // 再大的不同步（720p 十秒的一般十几兆）
    static func size(_ u: URL) -> Int? { (try? FileManager.default.attributesOfItem(atPath: u.path(percentEncoded: false)))?[.size] as? Int }
    static func syncs(_ u: URL) -> Bool { u.pathExtension.lowercased() == "mp4" && (1...most).contains(size(u) ?? 0) }
    /// 这一段的文件在哪。已经在「文档」里的给那一份；没有的，取来先搁在临时的地方，放的时候再挪进去
    static func spot(_ id: UUID, _ dir: URL) -> URL {
        let tags = (try? Data(contentsOf: dir.appending(path: ".sync.json"))).flatMap { try? JSONDecoder().decode([String: Home.DocTag].self, from: $0) } ?? [:]
        if let n = tags.first(where: { $0.value.uid == id.uuidString && Backup.exists(dir.appending(path: $0.key)) })?.key { return dir.appending(path: n) }
        return .temporaryDirectory.appending(path: "film-" + id.uuidString.lowercased())
    }
}

extension Home {
    /// 几台都认的编号。以前做的没有：照名字和大小算，从同一份备份来的两台算出来一样
    func filmID(_ u: URL) -> UUID {
        tags[u.lastPathComponent].flatMap { UUID(uuidString: $0.uid) } ?? Sync.derive(UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)), "film|\(u.lastPathComponent)|\(Reel.size(u) ?? 0)")
    }
    private func film(here id: UUID) -> URL? {
        for (n, t) in tags where t.uid == id.uuidString { if let u = fileURL(n) { return u } }
        return nil
    }

    /// 聊天里那张卡片说的是哪一段。在别的设备上做的：认编号；以前做的卡片上没有编号，认收来的那几段里原来叫这个名字的，有两段就不猜
    func filmURL(_ name: String, uid: String?, far: Bool) -> URL? {
        if let id = uid.flatMap(UUID.init(uuidString:)), let u = film(here: id) { return u }
        guard far else { return fileURL(name) }
        let some = uid == nil ? tags.filter { $0.value.called == name }.keys.compactMap(fileURL) : []
        return some.count == 1 ? some[0] : nil
    }

    /// 本机有哪几段、删了哪几段，记进账
    func noteFilms(_ book: SyncBook, _ off: () -> Bool) async throws {
        let deck = SyncDeck.shared, bin = binned(.film), all = files().filter(Reel.syncs)
        let trace = all.map { "\($0.lastPathComponent)|\(Reel.size($0) ?? 0)" }
        guard !off(), deck.films != trace || !bin.isEmpty else { return }
        let known = Dictionary(try await book.units(.film).map { ($0.op.id, $0.op) }, uniquingKeysWith: { a, _ in a })
        guard !off() else { return }
        var here: [Sync.Film] = []
        for u in all {
            let id = filmID(u), name = u.lastPathComponent, size = Reel.size(u) ?? 0
            if bin.contains(id) { tossDoc(u, told: true); continue }      // 删到一半被关掉的：接着删
            guard tags[name] != nil || tag(name, DocTag(uid: id.uuidString)) else { continue }
            if let o = known[id], !o.dead, let f = Sync.film(o.body) { if f.size == size { here.append(f) }; continue }      // 账上有的照账上的写；缺了一截的不算有，会重取一份
            let at = (try? FileManager.default.attributesOfItem(atPath: u.path(percentEncoded: false)))?[.modificationDate] as? Date ?? .now
            here.append(Sync.Film(id: id, name: tags[name]?.called ?? name, size: size, at: at))
        }
        let again = try await book.note(.film, here, gone: bin) { $0.at }
        try await book.lift(.film, here.map(\.id), gone: bin)
        for id in again.keys { if let u = film(here: id) { tossDoc(u, told: true) } }      // 别处删掉了、这台上还在的：照删
        deck.films = trace
        emptied(.film, bin)
    }

    /// 收来的放进「文档」。原件还没到的先去取，取到了再放
    func placeFilms(_ book: SyncBook, _ off: () -> Bool) async throws {
        for n in try await book.looseUnits() where n.op.kind == .film {
            guard !off() else { return }
            let id = n.op.id, there = film(here: id), from = Reel.spot(id, fileDir)
            if binned(.film).contains(id) { continue }
            if n.op.dead {
                if let there { guard tossDoc(there, told: true) else { continue } } else { try? FileManager.default.removeItem(at: from) }
                filesVersion += 1
                try await book.lift(.film, [], gone: [id])
                try await book.laid(.film, id, tag: n.op.tag, face: nil)
                continue
            }
            guard let f = Sync.film(n.op.body), f.id == id else { continue }
            guard Reel.size(from) == f.size else {      // 还没到，或者缺了一截的：取一份完整的
                try? FileManager.default.removeItem(at: from)
                try await book.want(.film, id)
                continue
            }
            guard there != nil || shelve(f, from) else { continue }
            filesVersion += 1
            try await book.laid(.film, id, tag: n.op.tag, face: Sync.write(f))
        }
    }

    /// 取来的那份挪进「文档」。跟这台上的重名了就排个号；原来就有、文件丢了的，还叫原来的名字
    private func shelve(_ f: Sync.Film, _ from: URL) -> Bool {
        let was = tags.first { $0.value.uid == f.id.uuidString }, stem = (f.name as NSString).deletingPathExtension
        var name = was?.key ?? f.name, k = 2
        let gone = Set(Home.goneFiles).union(Reel.used)
        while was == nil, gone.contains(name) || Backup.exists(fileDir.appending(path: name)) { name = "\(stem) (\(k)).mp4"; k += 1 }
        let to = fileDir.appending(path: name)
        guard was != nil || tag(name, DocTag(uid: f.id.uuidString, called: f.name)), (try? FileManager.default.moveItem(at: from, to: to)) != nil else { return false }
        try? FileManager.default.setAttributes([.modificationDate: f.at], ofItemAtPath: to.path(percentEncoded: false))      // 列表照什么时候做的排
        if !Reel.used.contains(name) { Reel.used.append(name) }
        return true
    }
}

nonisolated extension Sync {
    /// 名字是别处来的：出不了「文档」那个文件夹
    static func film(_ s: String) -> Film? {
        (try? JSONDecoder().decode(Film.self, from: Data(s.utf8))).flatMap { f in
            f.name.lowercased().hasSuffix(".mp4") && f.name.count < 200 && !f.name.contains("/") && !f.name.contains("\\") && !f.name.hasPrefix(".") ? f : nil
        }
    }
}
