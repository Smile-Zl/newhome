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
            guard await handsFree() else { return }
            var done = UserDefaults.standard.stringArray(forKey: "shared.done") ?? []
            if landed.contains(p.id), await keptUnsent() { landed.remove(p.id); done.append(p.id); UserDefaults.standard.set(Array(done.suffix(30)), forKey: "shared.done") }
            if landed.contains(p.id) { continue }      // 还是存不下：原件接着留
            if done.contains(p.id) { Inbox.clear(p.id, in: box); continue }      // 取过、可是没清掉的：不发第二遍
            let urls = p.files.filter { $0 == URL(filePath: $0).lastPathComponent }.map { Inbox.files(p.id, in: box).appending(path: $0) }      // 只认这个文件夹里的
            let got: (pictures: [Data], took: [String], missed: [String]) = urls.isEmpty ? ([], [], []) : await sortPicked(urls)
            guard await handsFree() else { return }      // 读着读着走开了、打起电话、改起东西来了：完了再放
            let words = [p.note, p.text].filter { !$0.isEmpty }.joined(separator: "\n\n")
            if !words.isEmpty || !got.pictures.isEmpty || !got.took.isEmpty {
                let sure = aim(p) && Date.now.timeIntervalSince(p.at) < 86_400
                goChat += 1      // 少了几样的、放了一天以上才取到的不替人发：放进输入框，看过再发
                if !(sure && got.missed.isEmpty && !p.note.isEmpty && send(words, got.pictures, got.took)) {
                    lay(Drop(chat: id, text: words, pictures: got.pictures, files: got.took))
                    if await !keptUnsent() { landed.insert(p.id) }      // 图写进手机了，分享来的那份才清
                }
            }
            if !got.missed.isEmpty {      // 到了那段、看得见了再说
                let lost = got.missed.joined(separator: String(localized: "、"))
                Task { try? await Task.sleep(for: .milliseconds(700)); flash(String(localized: "未添加：\(lost)")) }
            }
            if landed.contains(p.id) { continue }
            done.append(p.id)
            UserDefaults.standard.set(Array(done.suffix(30)), forKey: "shared.done")
            Inbox.clear(p.id, in: box)
        }
    }

    /// 等手上的事完：正在回话（上一份分享刚发出去的也算）、正在通话、正改着没存的，或者人不在 App 里
    private func handsFree() async -> Bool {
        while writing || holding || calling || unsaved > 0 || UIApplication.shared.applicationState == .background {
            do { try await Task.sleep(for: .seconds(1)) } catch { return false }
        }
        return true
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

    /// 图、文件先放进那段的草稿。放不下的说一声；都放下了回 true
    @discardableResult func hang(_ more: [Data], _ took: [String], on chat: UUID) -> Bool {
        let all = Home.join(typedPictures[chat] ?? [], typedFiles[chat] ?? [], more, took)
        (typedPictures[chat], typedFiles[chat]) = (all.pictures, all.files)
        if let s = all.over { flash(s) }
        return all.over == nil
    }

    /// 系统选文件那一页交回来的。读不了的说一声，别什么都不发生
    func picked(_ r: Result<[URL], any Error>) -> [URL] {
        if case .success(let all) = r { return all }
        flash(String(localized: "未能读取所选文件，请重试"))
        return []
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
