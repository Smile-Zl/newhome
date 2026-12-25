import Foundation

/// 从别的 App 分享进来的：写了话的发到分享页上写明的那段，没写的、那段找不到了的，放进输入框等着
extension Home {
    struct Drop { var chat: UUID; var text: String; var pictures: [Data]; var files: [String] }

    func takeShared(from box: URL = Inbox.home) async {
        guard !unpacking, !Inbox.waiting(in: box).isEmpty else { return }
        unpacking = true
        defer { unpacking = false }
        for p in Inbox.waiting(in: box) {
            for _ in 0..<600 where writing || holding || calling { try? await Task.sleep(for: .seconds(1)) }      // 正在回话（上一份分享刚发出去的也算）、正在通话：等它完，不打断
            guard !writing, !holding, !calling else { return }      // 还没完：下次回到前台再取
            var done = UserDefaults.standard.stringArray(forKey: "shared.done") ?? []
            if done.contains(p.id) { Inbox.clear(p.id, in: box); continue }      // 取过、可是没清掉的：不发第二遍
            let urls = p.files.filter { $0 == URL(filePath: $0).lastPathComponent }.map { Inbox.files(p.id, in: box).appending(path: $0) }      // 只认这个文件夹里的
            let got: (pictures: [Data], took: [String], missed: [String]) = urls.isEmpty ? ([], [], []) : await sortPicked(urls)
            if !got.missed.isEmpty { let lost = got.missed.joined(separator: String(localized: "、")); flash(String(localized: "未添加：\(lost)")) }
            let words = [p.note, p.text].filter { !$0.isEmpty }.joined(separator: "\n\n")
            if !words.isEmpty || !got.pictures.isEmpty || !got.took.isEmpty {
                let sure = aim(p)
                goChat += 1
                if !(sure && !p.note.isEmpty && send(words, got.pictures, got.took)) { lay(Drop(chat: id, text: words, pictures: got.pictures, files: got.took)) }
            }
            done.append(p.id)
            UserDefaults.standard.set(Array(done.suffix(30)), forKey: "shared.done")
            Inbox.clear(p.id, in: box)
        }
    }

    /// 带到说好的那段。找不到了（删了、那家断开了）回 false：不替人发
    private func aim(_ p: Parcel) -> Bool {
        if let a = p.ai {
            guard let m = minds.first(where: { $0.id == a }) else { return false }
            if !blank || isGroup || m.id != mind?.id { fresh() }      // 换一家也另起一段：眼前这段打了一半的是给原来那家的
            if m.id != mind?.id { use(m, m.model) }
            return true
        }
        guard let c = p.chat.flatMap({ UUID(uuidString: $0) }) else { return false }
        if c != id, entries.contains(where: { $0.id == c }) { open(c) }
        return c == id
    }

    /// 直接发。输入框上挂着的引用是给下一句的，不让它用掉
    private func send(_ words: String, _ pictures: [Data], _ files: [String]) -> Bool {
        guard mind != nil else { return false }
        let held = quoting
        quoting = nil
        let ok = say(words, pictures: pictures, files: files)
        quoting = held
        if ok { flush() }      // 存稳了，分享来的那份才清
        return ok
    }

    /// 等着放进输入框的，先存到那段的草稿里：换了一段对话、要退到后台了，都不会丢
    func settle() {
        guard let had = drop else { return }
        drop = nil
        Home.setDraft(had.chat, [Home.draft(had.chat), had.text].filter { !$0.isEmpty }.joined(separator: "\n"))
        typedPictures[had.chat] = Array(((typedPictures[had.chat] ?? []) + had.pictures).prefix(9))
        typedFiles[had.chat] = Array(((typedFiles[had.chat] ?? []) + had.files).prefix(9))
        noteUnsent(had.chat, new: true)      // 还没说话的那段列表里没有：记着，下次打开找得回来
    }

    /// 放进输入框：聊天页开着就接在打了一半的后面；没开着，等它出来再放
    func lay(_ d: Drop) {
        if let had = drop {
            if had.chat == d.chat { drop = Drop(chat: d.chat, text: [had.text, d.text].filter { !$0.isEmpty }.joined(separator: "\n"), pictures: had.pictures + d.pictures, files: had.files + d.files); dropTurn += 1; return }
            settle()      // 上一份是给另一段的
        }
        drop = d
        dropTurn += 1
    }
}
