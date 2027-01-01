import SwiftUI

/// 文档（AI 写的计划、表格、网页……）在几台设备间对上。跟自己做的应用走同一套（SyncWorks：一份一条记录、各改了各的另存冲突副本），
/// 这里只管文档这一头：哪一份是哪一份、读出来、放进去。规矩见 design/同步方案.md「第七步：文档」
extension Home {
    /// 一份文档在几台设备上都认的编号。called：别的设备上叫什么（名字跟这台上的重了、这里改了名的才有）；based：上回是照收来的哪一条放的
    nonisolated struct DocTag: Codable, Equatable { var uid: String; var called: String? = nil; var based: String? = nil }

    private var tagFile: URL { fileDir.appending(path: ".sync.json") }      // 跟文档放一起：备份、恢复都跟着走。点开头的列表里看不见
    var tags: [String: DocTag] {
        if let t = docTags { return t }
        let t = (try? Data(contentsOf: tagFile)).flatMap { try? JSONDecoder().decode([String: DocTag].self, from: $0) } ?? [:]
        docTags = t
        return t
    }
    @discardableResult func tag(_ name: String, _ t: DocTag?) -> Bool {
        var all = tags
        all[name] = t
        try? FileManager.default.createDirectory(at: fileDir, withIntermediateDirectories: true)
        guard let d = try? JSONEncoder().encode(all), (try? d.write(to: tagFile, options: .atomic)) != nil else { return false }
        docTags = all
        return true
    }
    /// 要写一份新文档：先给个编号再写字。反过来的话，写到一半被关掉，这份会没有编号，当成以前写的又多传一份
    func tagNew(_ name: String) { tag(name, DocTag(uid: UUID().uuidString)) }

    /// 以前写的没有编号：照名字算，从同一份备份来的两台算出来一样
    nonisolated static func oldDoc(_ name: String) -> UUID { Sync.derive(UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)), "doc|" + name) }
    func docID(_ name: String) -> UUID { tags[name].flatMap { UUID(uuidString: $0.uid) } ?? Home.oldDoc(name) }
    /// 这个编号的文档在这台上叫什么。hint：卡片上写的名字（以前写的、没编号的，照它对）
    func docName(_ uid: UUID, hint: String? = nil) -> String? {
        if let n = tags.first(where: { $0.value.uid == uid.uuidString })?.key { return fileURL(n) == nil ? nil : n }
        if let hint { return tags[hint] == nil && Home.oldDoc(hint) == uid && fileURL(hint) != nil ? hint : nil }
        return docs.map(\.lastPathComponent).first { docID($0) == uid }
    }
    /// 聊天里那张卡片说的是哪一份。在别的设备上写的，只认编号：这台上刚好同名的不是它
    func docURL(_ name: String, uid: String?, far: Bool) -> URL? {
        if let u = uid.flatMap(UUID.init(uuidString:)) { return docName(u, hint: name).flatMap(fileURL) }
        return far ? docName(Home.oldDoc(name), hint: name).flatMap(fileURL) : fileURL(name)
    }

    /// 删一份文档。told：别的设备上删的。回删成了没有
    @discardableResult func tossDoc(_ u: URL, told: Bool = false) -> Bool {
        let name = u.lastPathComponent, film = u.pathExtension.lowercased() == "mp4", id = film ? filmID(u) : docID(name)
        if film, !told, Reel.syncs(u) { Sync.toss(.film, [id]) }      // 先记下是对方删的再动手：做到一半被关掉，下一趟接着删，不会又从别处取回来
        try? FileManager.default.removeItem(at: u)
        if Backup.exists(u) {      // 没删成：上一版留着，也不记成删了
            if film, !told { Sync.tossed.removeAll { $0 == Sync.Kind.film.rawValue + id.uuidString } }
            return false
        }
        try? FileManager.default.removeItem(at: past(u))
        Home.goneFiles.append(name)
        if !told, Home.fileKinds.contains(u.pathExtension.lowercased()) { Sync.toss(.work, [id]) }
        if tags[name] != nil { tag(name, nil) }
        return true
    }

    // MARK: 跟 SyncWorks 接起来

    private var docs: [URL] { files().filter { Home.fileKinds.contains($0.pathExtension.lowercased()) } }
    /// 这台上有哪几份
    var docIDs: [UUID] { docs.map { docID($0.lastPathComponent) } }
    var docBases: [UUID: String] { Dictionary(tags.filter { fileURL($0.key) != nil }.compactMap { n, t in UUID(uuidString: t.uid).flatMap { u in t.based.map { (u, $0) } } }, uniquingKeysWith: { $1 }) }

    private func readDoc(_ u: URL) -> Sync.Work? {
        guard let d = try? Data(contentsOf: u) else { return nil }
        let name = u.lastPathComponent, at = ((try? FileManager.default.attributesOfItem(atPath: u.path(percentEncoded: false)))?[.modificationDate] as? Date ?? .now).timeIntervalSince1970
        return Sync.Work(name: tags[name]?.called ?? name, made: at, date: at, html: Home.unpack(d), doc: true)
    }

    /// 还是上回看见的那样
    func sameDoc(_ u: URL, _ face: String) -> Bool { readDoc(u)?.mark == face }

    /// 改过的记进账
    func noteDocs(_ book: SyncBook, _ off: () -> Bool) async throws {
        let deck = SyncDeck.shared
        for u in docs {
            guard !off() else { return }
            let a = try? FileManager.default.attributesOfItem(atPath: u.path(percentEncoded: false)), id = docID(u.lastPathComponent)
            let at = a?[.modificationDate] as? Date ?? .now, trace = "\(u.lastPathComponent)|\(at.timeIntervalSince1970)|\(a?[.size] ?? 0)"
            guard deck.works[id] != trace, (a?[.size] as? Int ?? 0) < 3_000_000, let w = readDoc(u) else { continue }
            try await book.noteWork(id, w, at: at)
            deck.works[id] = trace
        }
    }

    /// 收来的一份放进去。回：放好以后什么样；nil 是这回没放。正开着在看、在改的也放：看的那页自己会刷新，改的那页保存时会问要不要覆盖
    func putDoc(_ w: Sync.Work, _ uid: UUID, _ op: String, face: String) -> String? {
        let ext = (w.name as NSString).pathExtension, new = Home.pack(w.html, ext)
        guard Home.fileKinds.contains(ext.lowercased()), !w.name.contains("/"), !w.name.contains("\\"), !w.name.hasPrefix(".") else { return nil }      // 名字是别处来的：出不了这个文件夹
        let to: URL
        func mark(_ n: String) -> Bool { tag(n, DocTag(uid: uid.uuidString, called: n == w.name ? nil : w.name, based: op)) }
        if let n = docName(uid, hint: w.name), let u = fileURL(n) {
            guard let now = readDoc(u), now.mark == face, let was = try? Data(contentsOf: u) else { return nil }      // 刚又改了：下一趟先记下来
            to = u
            guard was == new || trade(u, to: new, keeping: was), mark(n) else { return nil }      // 换字的：先写字、后记照哪一条放的。新来的反过来，先有编号
        } else {
            let gone = Set(Home.goneFiles), stem = (w.name as NSString).deletingPathExtension
            var n = w.name, k = 2
            while gone.contains(n) || Backup.exists(fileDir.appending(path: n)) { n = "\(stem) (\(k)).\(ext)"; k += 1 }
            to = fileDir.appending(path: n)
            guard mark(n), (try? new.write(to: to, options: .atomic)) != nil else { return nil }
        }
        try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: w.date)], ofItemAtPath: to.path(percentEncoded: false))      // 列表照什么时候改的排
        filesVersion += 1
        return readDoc(to)?.mark
    }
}
