import Foundation

/// 从别的 App 分享进来的：写了话的直接发，没写的放进输入框等着
extension Home {
    struct Drop { var chat: UUID; var text: String; var pictures: [Data]; var files: [String] }

    func takeShared(from box: URL = Inbox.home) async {
        guard !unpacking else { return }
        unpacking = true
        defer { unpacking = false }
        for p in Inbox.waiting(in: box) {
            let dir = Inbox.folder(p.id, in: box)
            let urls = p.files.filter { $0 == URL(filePath: $0).lastPathComponent }.map { dir.appending(path: $0) }      // 只认这个文件夹里的
            let got: (pictures: [Data], took: [String], missed: [String]) = urls.isEmpty ? ([], [], []) : await sortPicked(urls)
            defer { Inbox.clear(p.id, in: box) }      // 放进去了、发出去了才清：半路断了下回还在
            if !got.missed.isEmpty { flash("未添加：" + got.missed.joined(separator: "、")) }
            let words = [p.note, p.text].filter { !$0.isEmpty }.joined(separator: "\n\n")
            guard !words.isEmpty || !got.pictures.isEmpty || !got.took.isEmpty else { continue }
            if p.fresh {
                if !bubbles.isEmpty { fresh() }
                if let m = minds.first(where: { $0.id == p.ai }), m.id != mind?.id { use(m, m.model) }
            }
            goChat += 1
            if !p.note.isEmpty, mind != nil, say(words, pictures: got.pictures, files: got.took) { continue }
            lay(Drop(chat: id, text: words, pictures: got.pictures, files: got.took))
        }
    }

    /// 放进输入框：聊天页开着就接在打了一半的后面；没开着，等它出来再放
    private func lay(_ d: Drop) {
        if let had = drop {
            if had.chat == d.chat { drop = Drop(chat: d.chat, text: [had.text, d.text].filter { !$0.isEmpty }.joined(separator: "\n"), pictures: had.pictures + d.pictures, files: had.files + d.files); dropTurn += 1; return }
            Home.setDraft(had.chat, [Home.draft(had.chat), had.text].filter { !$0.isEmpty }.joined(separator: "\n"))      // 上一份是给另一段的：存到那段的草稿里
            typedPictures[had.chat] = Array(((typedPictures[had.chat] ?? []) + had.pictures).prefix(9))
            typedFiles[had.chat] = Array(((typedFiles[had.chat] ?? []) + had.files).prefix(9))
        }
        drop = d
        dropTurn += 1
    }
}
