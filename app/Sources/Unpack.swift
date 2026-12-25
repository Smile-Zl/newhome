import UIKit

/// 从别的 App 分享进来的：写了话的发到分享页上写明的那段，没写的、那段找不到了的，放进输入框等着
extension Home {
    struct Drop { var chat: UUID; var text: String; var pictures: [Data]; var files: [String] }

    func takeShared(from box: URL = Inbox.home) async {
        guard !unpacking, !Inbox.waiting(in: box).isEmpty else { return }
        unpacking = true
        defer { unpacking = false }
        var seen: Set<String> = []
        while let p = Inbox.waiting(in: box).first(where: { !seen.contains($0.id) }) {      // 取着取着又分享进来的，也接着取
            seen.insert(p.id)
            for _ in 0..<20 where drop != nil && stage != nil { try? await Task.sleep(for: .milliseconds(50)) }      // 上一份等输入框拿走了再放下一份：换了对话它就来不及拿了
            for _ in 0..<600 where writing || holding || calling || unsaved > 0 { try? await Task.sleep(for: .seconds(1)) }      // 正在回话（上一份分享刚发出去的也算）、正在通话、正改着没存的：等它完，不打断
            guard !writing, !holding, !calling, unsaved == 0 else { return }      // 还没完：下次回到前台再取
            var done = UserDefaults.standard.stringArray(forKey: "shared.done") ?? []
            if done.contains(p.id) { Inbox.clear(p.id, in: box); continue }      // 取过、可是没清掉的：不发第二遍
            let urls = p.files.filter { $0 == URL(filePath: $0).lastPathComponent }.map { Inbox.files(p.id, in: box).appending(path: $0) }      // 只认这个文件夹里的
            let got: (pictures: [Data], took: [String], missed: [String]) = urls.isEmpty ? ([], [], []) : await sortPicked(urls)
            if !got.missed.isEmpty { let lost = got.missed.joined(separator: String(localized: "、")); flash(String(localized: "未添加：\(lost)")) }
            for _ in 0..<600 where UIApplication.shared.applicationState == .background { try? await Task.sleep(for: .seconds(1)) }      // 读着读着走开了：回来再放，这会儿放了没人接，被系统收走就没了
            let words = [p.note, p.text].filter { !$0.isEmpty }.joined(separator: "\n\n")
            if !words.isEmpty || !got.pictures.isEmpty || !got.took.isEmpty {
                let sure = aim(p)
                goChat += 1      // 少了几样的不替人发：放进输入框，看过再发
                if !(sure && got.missed.isEmpty && !p.note.isEmpty && send(words, got.pictures, got.took)) { lay(Drop(chat: id, text: words, pictures: got.pictures, files: got.took)) }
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

    /// 等着放进输入框的，先存到那段的草稿里：聊天页没开着、换了一段对话，都不会丢
    func settle() {
        guard let had = drop else { return }
        drop = nil
        Home.setDraft(had.chat, [Home.draft(had.chat), had.text].filter { !$0.isEmpty }.joined(separator: "\n"))
        let all = Home.join(typedPictures[had.chat] ?? [], typedFiles[had.chat] ?? [], had.pictures, had.files)
        (typedPictures[had.chat], typedFiles[had.chat]) = (all.pictures, all.files)
        if let s = all.over { flash(s) }
        noteUnsent(had.chat, new: true)      // 还没说话的那段列表里没有：记着，下次打开找得回来
    }

    /// 图、文件接在已经挑好的后面。各最多九个，多的说一声；同一个文件不挂两回
    static func join(_ pictures: [Data], _ files: [String], _ more: [Data], _ took: [String]) -> (pictures: [Data], files: [String], over: String?) {
        let p = pictures + more, f = took.reduce(into: files) { if !$0.contains($1) { $0.append($1) } }, over = max(p.count - 9, 0) + max(f.count - 9, 0)
        return (Array(p.prefix(9)), Array(f.prefix(9)), over > 0 ? String(localized: "图片和文件各最多 9 个，\(over) 个未添加") : nil)
    }

    /// 放进输入框：聊天页开着就接在打了一半的后面；没开着，先进草稿，等它出来自己拿
    func lay(_ d: Drop) {
        var d = d
        if let had = drop, had.chat == d.chat { d = Drop(chat: d.chat, text: [had.text, d.text].filter { !$0.isEmpty }.joined(separator: "\n"), pictures: had.pictures + d.pictures, files: had.files + d.files) }
        else { settle() }      // 上一份是给另一段的
        drop = d
        if stage == nil { settle() } else { dropTurn += 1 }
    }
}
