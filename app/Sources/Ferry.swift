import CryptoKit
import Foundation

/// 手机上的对话，在电脑上接着聊（电脑那头见 host/chats.go）。
/// 手机这份说了算：送过去的是抄本；电脑上新说的几句收进原来那段，存稳了才告诉电脑「收下了」，它才放手。
/// 只在两台设备之间传，跟交任务走同一条加密的路。对方让忘掉的字，送之前就换成「…」；群里说过的不送。
nonisolated enum Ferry {
    private static var kept: UserDefaults { .standard }
    /// 收回来的文件卡，编号这么开头：它不是一件任务，没有详情页（见 JobCard）
    static let card = "pc-"

    /// 在电脑上显示对话。换一台电脑、断开了，都从头问
    static var on: Bool { kept.bool(forKey: "host.chats") }
    /// 开关过几次（用当时的钟点，只会变大）：电脑照它认出关掉以后才到的旧请求
    static var epoch: Int { get { kept.integer(forKey: "host.chats.epoch") } set { kept.set(newValue, forKey: "host.chats.epoch") } }
    /// 存稳了、还没告诉电脑的几句
    static var got: [String] { get { kept.stringArray(forKey: "host.chats.got") ?? [] } set { kept.set(newValue.isEmpty ? nil : newValue, forKey: "host.chats.got") } }

    /// 关掉、断开时那台电脑上还没清的：连上了接着清，直到它说清好了
    struct Debt: Codable, Equatable, Sendable { var link: Backstage.Link; var epoch: Int }
    static var debts: [Debt] {
        get { kept.data(forKey: "host.chats.debts").flatMap { try? JSONDecoder().decode([Debt].self, from: $0) } ?? [] }
        set { kept.set(newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue), forKey: "host.chats.debts") }
    }

    private static func tick() -> Int { max(epoch + 1, Int(Date.now.timeIntervalSince1970 * 1000)) }

    @MainActor static func open() {
        guard Backstage.link != nil else { return }
        turn += 1
        (epoch, got) = (tick(), [])
        kept.set(true, forKey: "host.chats")
    }

    /// 关掉（断开、换电脑也走这儿，link 是原来那台）
    @MainActor static func close(_ link: Backstage.Link?) {
        turn += 1
        guard on else { return }
        (epoch, got) = (tick(), [])
        kept.removeObject(forKey: "host.chats")
        if let link { debts = Array((debts.filter { $0.link.phone != link.phone } + [Debt(link: link, epoch: epoch)]).suffix(20)) }
    }

    /// 换回了旧备份：以前说过「收下了」的几句，换回来的这份里不一定有。换个号，让电脑再给一遍（已经有的不会再放）
    static func renew() { (epoch, got) = (tick(), []) }

    static let most = 60           // 最近多少段
    static let lines = 300         // 一段最多带多少句
    static let batch = 400_000     // 一趟最多送多少字节

    /// 上回算过的：文件没动过就不用再读一遍
    @MainActor static var known: [UUID: (key: String, hash: String)] = [:]
    @MainActor static var busy = false
    @MainActor static var loop: Task<Void, Never>?
    @MainActor static var turn = 0      // 开关、换电脑一次就变：正在路上的那一趟回来时对不上，就不接着做

    // MARK: 收回来

    /// 电脑上新说的一句。after：说它的时候，前面最后一句是哪句
    struct Fresh: Equatable, Sendable {
        var chat: UUID, id: UUID, after: UUID?, mine: Bool, text: String, at: Date
        var by = "", task = "", run = "", files: [String] = [], trouble = ""

        init?(_ d: [String: Any]) {
            guard let c = (d["chat"] as? String).flatMap(UUID.init(uuidString:)), let i = (d["id"] as? String).flatMap(UUID.init(uuidString:)), let t = (d["at"] as? String).flatMap(Ferry.date) else { return nil }
            (chat, id, at) = (c, i, min(t, .now))      // 电脑的钟快了：不写成以后的
            after = (d["after"] as? String).flatMap(UUID.init(uuidString:))
            (mine, text) = (d["mine"] as? Bool ?? false, d["text"] as? String ?? "")
            (by, task, run) = (d["by"] as? String ?? "", d["task"] as? String ?? "", d["run"] as? String ?? "")
            (files, trouble) = (d["files"] as? [String] ?? [], d["trouble"] as? String ?? "")
        }

        /// 收进对话里是什么样。交了文件的带一张做完的卡，手机上点得开
        /// who：这段是跟哪个 AI 聊的
        func line(title: String, phone: String, who: String? = nil) -> Page.Line {
            var l = Page.Line(id: id, mine: mine, text: text)
            (l.at, l.when) = (at, Home.stamp(at))
            guard !mine else { return l }
            (l.model, l.who) = (by.nilIfEmpty, who)
            if !trouble.isEmpty { l.trouble = String(localized: "电脑上的回复未完成") }
            if !files.isEmpty {
                l.acts = [Act(id: Ferry.card + run, name: "hand_off", input: JSON.write(["title": title]), result: "这几句是在电脑上聊的，电脑交了 \(files.count) 个文件：" + files.joined(separator: "、"),
                              job: Job(id: task, title: title, phone: phone, state: .done, run: run, files: files, by: by.nilIfEmpty))]
            }
            return l
        }
    }

    /// 电脑上的一来一回：一起插，不拆开。连着问的两句，中间手机上又说过话的，各归各的位置
    struct Round: Equatable, Sendable { var after: UUID?; var lines: [Page.Line] }

    static func rounds(_ fresh: [Fresh], title: String, phone: String, who: String? = nil) -> [Round] {
        var out: [Round] = []
        for f in fresh {
            let l = f.line(title: title, phone: phone, who: who)
            if out.isEmpty || f.mine && (out.last?.lines.last?.mine == false || f.after != out.last?.lines.last?.id) { out.append(Round(after: f.after, lines: [l])) } else { out[out.count - 1].lines.append(l) }
        }
        return out
    }

    static func date(_ s: String) -> Date? { (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(s)) ?? (try? Date.ISO8601FormatStyle().parse(s)) }
    static func stamp(_ d: Date) -> String { d.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }

    /// 把电脑上的几个来回插进原来那段。照「当时前面是哪一句」找地方，不靠两边的钟；那句不在眼前了，才照时间。
    /// early：那句在早收起来的几截里，放到眼前这截的最前面。人家一问一答的中间不插；前情提要压过的那截（floor 以前）不插：插进去 AI 就看不到了。已经在的不再放
    static func weave(_ rounds: [Round], into old: [Page.Line], floor: Int = 0, early: Set<UUID> = []) -> [Page.Line] {
        var out = old, have = Set(old.map(\.id)), done = 0      // done：前一个来回放到了哪儿，后说的不会跑到它前面去
        for r in rounds {
            let was = r.lines.last { have.contains($0.id) }?.id      // 上回只收进来一半的：接在那一半后面
            let new = r.lines.filter { have.insert($0.id).inserted }
            if let was, let k = out.firstIndex(where: { $0.id == was }) { done = max(done, k + 1) }
            guard let first = new.first else { continue }
            var i = out.count
            if let a = was ?? r.after, let k = out.firstIndex(where: { $0.id == a }) { i = k + 1 }
            else if let a = r.after, early.contains(a) { i = 0 }
            else { let at = first.at ?? .now; while i > 0, let t = out[i - 1].at, t > at { i -= 1 } }
            i = max(i, floor, done)
            while i < out.count, !out[i].mine { i += 1 }      // 前面那句还没答完：放到它答完以后
            out.insert(contentsOf: new, at: i)
            done = i + new.count
        }
        return out
    }

    // MARK: 送过去

    struct Sheet: Sendable, Equatable {
        struct Row: Sendable, Equatable { var id: String, mine: Bool, text: String, at: String }
        var id: UUID, title: String, who: String, at: Date, rows: [Row]
        var more = false      // 太长，前面还有没带的
        var hid = ""          // 这段里盖住了哪些字（没带过去的那些也算）的指纹：一变，电脑上那个还记得原话的就不接着用

        var hash: String { Ferry.print([title, who, hid] + rows.flatMap { [$0.id, $0.mine ? "1" : "0", $0.text] }) }
        var body: [String: Any] {
            ["id": id.uuidString, "title": title, "who": who, "at": Ferry.stamp(at), "hash": hash, "more": more, "hid": hid,
             "lines": rows.map { ["id": $0.id, "mine": $0.mine, "text": $0.text, "at": $0.at] as [String: Any] }]
        }
        var size: Int { rows.reduce(200) { $0 + $1.text.utf8.count + 120 } }
    }

    static func print(_ all: [String]) -> String {
        var h = SHA256()
        for s in all { h.update(data: Data(s.utf8)); h.update(data: Data([0])) }
        return h.finalize().prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// 能给看的是哪几句：手机替 AI 起的头、通话记录、空的不带；还在群里时说的也不带（那时候别的 AI 在场）
    static func own(_ all: [Page.Line]) -> [Page.Line] {
        var out: [Page.Line] = [], crowd = false
        for l in all {
            if l.mine { crowd = (l.ears ?? []).count > 1 }
            if crowd || l.blank || l.cue == true || !(l.log ?? "").isEmpty { continue }
            out.append(l)
        }
        return out
    }

    /// 抄成给电脑的样子：太长的只带后面；图、语音、文件写成一个词，盖住的字换掉。
    /// name 是自己起的名字；没起过，标题照能给看的头一句来（也盖过），不拿列表上那个：那个可能是群里问的、忘掉以前存的
    static func sheet(_ page: Page, name: String?, who: String, at: Date, masks: [String: [Range<Int>]]) -> Sheet {
        let all = own(page.lines)
        var bytes = 0, n = 0, last = at
        for l in all.reversed() { if n == lines || bytes > batch { break }; n += 1; bytes += l.text.utf8.count }
        let rows = all.suffix(n).reversed().compactMap { l -> Sheet.Row? in
            var said = Vault.cover(l.text, masks[l.id.uuidString] ?? []), with: [String] = []
            if !(l.pictures ?? []).isEmpty { with.append("〔图片〕") }
            if !(l.voice ?? "").isEmpty { with.append("〔语音〕") }
            if !(l.meme ?? "").isEmpty { with.append("〔表情〕") }
            if let f = l.files, !f.isEmpty { with.append("〔文件：" + f.joined(separator: "、") + "〕") }
            if !with.isEmpty { said = ([with.joined(separator: " ")] + (said.isEmpty ? [] : [said])).joined(separator: "\n") }
            if let t = l.at { last = min(last, t) }
            guard !said.isEmpty else { return nil }
            return Sheet.Row(id: l.id.uuidString, mine: l.mine, text: said, at: stamp(l.at ?? last))
        }
        let first = all.first(where: \.mine).map { String(Vault.cover($0.text, masks[$0.id.uuidString] ?? []).prefix(40)).replacing("\n", with: " ") } ?? ""
        return Sheet(id: page.id, title: name ?? (first.isEmpty ? String(localized: "对话") : first), who: who, at: at, rows: rows.reversed(), more: n < all.count,
                     hid: masks.isEmpty ? "" : print(masks.sorted { $0.key < $1.key }.map { k, v in k + v.map { "\($0.lowerBound)-\($0.upperBound)" }.sorted().joined(separator: ",") }))
    }
}

extension Home {
    /// 开着的时候隔一会儿对一遍；离开时再对最后一遍（人走到电脑前，那边就是最新的）。最后这趟尽力而为：没赶上，下次打开接着对
    func ferrying(_ active: Bool) {
        Ferry.loop?.cancel()
        Ferry.loop = nil
        guard Ferry.on || !Ferry.debts.isEmpty else { return }
        func run() async {
            for _ in 0..<300 where Ferry.busy { try? await Task.sleep(for: .milliseconds(100)) }      // 上一趟还在收尾
            if !Task.isCancelled { await ferry() }
        }
        if active {
            Ferry.loop = Task { while !Task.isCancelled { await run(); try? await Task.sleep(for: .seconds(Ferry.on ? 12 : 60)) } }
        } else {
            let lease = Lease("ferry"), work = Task { await run() }
            Task { try? await Task.sleep(for: .seconds(20)); work.cancel() }
            Task { await work.value; lease.end() }
        }
    }

    /// 跟电脑对一遍：先收它那头新说的，再把变了的几段送过去
    func ferry() async {
        guard !Ferry.busy, !staged else { return }
        Ferry.busy = true
        defer { Ferry.busy = false }
        for d in Ferry.debts {      // 欠着没清的先清
            do { _ = try await Backstage.call("chats_sync", ["on": false, "epoch": d.epoch], to: d.link) } catch Backstage.Trouble.refused(let why) where ["这台手机没配对或者被撤销了", "请求已过期"].contains(why) {} catch { continue }      // 它说不认得这台手机了：移除的时候已经清过。别的都算没清成
            Ferry.debts.removeAll { $0 == d }
        }
        guard Ferry.on, let link = Backstage.link, !Ferry.debts.contains(where: { $0.link.phone == link.phone }) else { return }      // 关过又打开：上回的先清干净
        let turn = Ferry.turn, epoch = Ferry.epoch
        func off() -> Bool { turn != Ferry.turn || Task.isCancelled }      // 等的时候关了开关、换了电脑：不接着做
        let away = entries.filter { ($0.group ?? []).count > 1 }.map(\.id.uuidString)      // 拉了别的 AI 进来的：电脑上不再接着聊，话收完就撤
        /// 说一声哪几段不要了、哪几句收稳了。回它那头的样子
        func sync(gone: [UUID] = []) async -> [String: Any]? {
            guard !off() else { return nil }
            let told = Ferry.got
            do {
                let back = try await Backstage.call("chats_sync", ["on": true, "epoch": epoch, "gone": gone.map(\.uuidString), "away": away, "got": told]) as? [String: Any]
                guard !off(), let back else { return nil }
                Ferry.got.removeAll { told.contains($0) }
                return back
            } catch Backstage.Trouble.refused(let why) {
                if !off(), why == "请求已过期" { Ferry.renew() }      // 钟往回拨过：换个新的号，下一趟就认了
                return nil
            } catch { return nil }
        }
        guard let back = await sync() else { return }
        var held: [UUID: String] = [:]      // 电脑上现在有哪几段、各是哪一版
        for x in back["held"] as? [[String]] ?? [] where x.count == 2 { if let id = UUID(uuidString: x[0]) { held[id] = x[1] } }
        let fresh = (back["lines"] as? [[String: Any]] ?? []).compactMap(Ferry.Fresh.init)
        for (chat, some) in Dictionary(grouping: fresh, by: \.chat) {
            guard let e = entries.first(where: { $0.id == chat }), await bring(Ferry.rounds(some, title: e.title, phone: link.phone, who: e.who), to: chat) else { continue }      // 正写着的那段下回再放
            guard !off() else { return }
            Ferry.got += some.map(\.id.uuidString)
        }
        // 电脑上有、手机上没了的：确实删了才说（目录里没有、存着的文件也不在了；这会儿读不出来不算）
        let gone = held.keys.filter { id in !entries.contains { $0.id == id } && shelf.gone(id) }
        if !gone.isEmpty { guard await sync(gone: gone) != nil else { return } }
        // 变了的送过去
        save()
        await withCheckedContinuation { c in afterSave { c.resume() } }
        let forgot = forgets
        var out: [[String: Any]] = [], size = 0
        func send() async -> Bool {
            guard !out.isEmpty else { return true }
            let some = out
            (out, size) = ([], 0)
            guard !off(), forgot == forgets else { return false }      // 正抄着又忘掉了什么：手上这几份作废，下一趟重抄
            return (try? await Backstage.call("chats_put", ["epoch": epoch, "chats": some])) != nil
        }
        for e in ferried(held) {
            guard !off() else { return }
            let shelf = shelf, id = e.id, key = await Task.detached { shelf.units(id).map { $0.name + $0.sig }.joined(separator: "|") }.value + "|\(e.title)|\(whose(e))|\(forgets)"
            if let k = Ferry.known[id], k.key == key, k.hash == held[id] { continue }      // 文件没动过，电脑上就是这一版
            guard let s = await ferrySheet(e) else { continue }      // 这会儿读不出来：这趟不送
            Ferry.known[id] = (key, s.hash)
            if s.hash == held[id] { continue }
            if size + s.size > Ferry.batch, !(await send()) { return }
            out.append(s.body)
            size += s.size
        }
        _ = await send()
    }

    /// 送哪几段：最近的单聊；以前送过、现在排到后面去了的也算（改了、忘掉了什么，电脑上那份得跟着变）。群聊里好几家各说各的，电脑上接不了
    private func ferried(_ held: [UUID: String]) -> [Entry] {
        let all = entries.filter { ($0.group ?? []).count < 2 }.sorted { $0.date > $1.date }
        return all.enumerated().filter { $0.offset < Ferry.most || held[$0.element.id] != nil }.map(\.element)
    }
    private func whose(_ e: Entry) -> String { minds.first { $0.id == e.who }?.name ?? "AI" }

    /// 记忆库没打开（锁着屏、读坏了）就不知道哪些字该盖：宁可晚一点，不能把忘掉的送出去
    private func ferrySheet(_ e: Entry) async -> Ferry.Sheet? {
        let shelf = shelf, id = e.id, who = whose(e)
        guard let p = await Task.detached(operation: { shelf.whole(id) }).value else { return nil }
        await maskMoving?.value      // 刚改过的句子，盖住的字正往新的那句上搬
        if vault == nil { wakeVault() }
        guard vault != nil || UserDefaults.standard.object(forKey: "vault.masked") as? Bool == false else { return nil }
        guard let masks = try? await vault?.chatMasks(p.lines.map(\.id.uuidString)) ?? [:] else { return nil }
        return Ferry.sheet(p, name: p.name, who: who, at: e.date, masks: masks)
    }
}
