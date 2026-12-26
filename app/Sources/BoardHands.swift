import Foundation

/// AI 摆首页（工具 home_board）：看摆了什么、加一块、改一块、拿掉一块。跟自己长按「编辑首页」摆的是同一块板子
extension Home {
    func boardAct(_ d: [String: Any]) async -> String {
        var slabs = Slabs.load()
        let act = (d["act"] as? String ?? "list").lowercased()
        switch act {
        case "list":
            return Home.boardList(slabs, bare: UserDefaults.standard.bool(forKey: "home.bare"))
        case "add":
            guard let k = (d["kind"] as? String).flatMap(Home.boardKind) else { return "kind 只能是：note、countdown、sticker、photo、app、widget、timeline" }
            if k == .timeline, slabs.contains(where: { $0.kind == .timeline }) { return "今天的日程已经在首页上了" }
            var new = Slab(kind: k)
            (new.w, new.h) = Home.boardDefault(k)
            new.ai = true
            if let no = boardFill(&new, d, adding: true) { return no }
            if slabs.isEmpty, !UserDefaults.standard.bool(forKey: "home.bare"), k != .timeline {      // 头一回摆：今天的日程先占在最上面（跟自己点「编辑首页」一样），不然加一块，原来的日程就没了
                slabs = [Slab(kind: .timeline, w: 4, h: 2)]
            }
            if UserDefaults.standard.bool(forKey: "home.board.free") {      // 手账排法：先给每块定下位置（不然按第几个算的会跟着跳），新的放在最下面，不压着别的
                slabs = Slabs.pinned(slabs)
                let low = slabs.map { ($0.y ?? 0) + Double($0.h) }.max() ?? 0
                (new.x, new.y) = (Double(4 - new.w) / 2, slabs.isEmpty ? 0 : low + 0.12)
            }
            slabs.append(new)
            boardKeep(slabs)
            return "加好了：#\(new.id.prefix(8)) \(Home.boardLine(new))"
        case "change":
            guard let i = Home.boardFind(slabs, d["id"]) else { return "没找到这块：id 写 list 里 # 后面那几个字" }
            var one = slabs[i]
            if let no = boardFill(&one, d, adding: false) { return no }
            guard one != slabs[i] else { return "没写要改什么：text、date、size、style、paper、tape 至少写一样" }
            let was = slabs[i]
            if Home.boardOwn(was), one.text != was.text || one.when != was.when || one.photo != was.photo,
               !(await sure(String(localized: "AI 请求修改首页上你的\(Home.boardName(was.kind))"))) { boardToss(one.photo, slabs); return "对方没让改" }
            slabs[i] = one
            boardKeep(slabs)
            boardToss(was.photo, slabs)
            return "改好了：#\(one.id.prefix(8)) \(Home.boardLine(one))"
        case "remove":
            guard let i = Home.boardFind(slabs, d["id"]) else { return "没找到这块：id 写 list 里 # 后面那几个字" }
            if Home.boardOwn(slabs[i]), !(await sure(String(localized: "AI 请求从首页移除你的\(Home.boardName(slabs[i].kind))"))) { return "对方没让拿掉" }
            let gone = slabs.remove(at: i)
            boardKeep(slabs)
            boardToss(gone.photo, slabs)
            return "拿掉了：\(Home.boardLine(gone))" + (slabs.isEmpty ? "。首页现在只显示日期" : "")
        default:
            return "act 只能是 list、add、change、remove"
        }
    }

    /// 首页上没有哪块用着的照片：删掉
    private func boardToss(_ name: String?, _ slabs: [Slab]) { if let name, !slabs.contains(where: { $0.photo == name }) { dropPicture(name) } }

    /// 小组件删了：首页上摆着它的那块一起拿掉
    func boardDrop(card id: String) {
        let all = Slabs.load(), left = all.filter { $0.kind != .card || $0.card != id }
        if left.count != all.count { boardKeep(left) }
    }

    /// 小应用删了：首页上它的入口一起拿掉
    func boardDrop(app root: Int) {
        let all = Slabs.load(), left = all.filter { $0.kind != .app || $0.app != root }
        if left.count != all.count { boardKeep(left) }
    }

    /// 存上，首页跟着换；一块不剩就只留日期（跟自己移走最后一块一样）
    private func boardKeep(_ slabs: [Slab]) {
        Slabs.save(slabs)
        UserDefaults.standard.set(slabs.isEmpty, forKey: "home.bare")
        boardRev += 1
    }

    /// 照 d 里写的填这一块：字、日子、大小、样式、纸色、胶带。哪样不对回一句话，都对回 nil
    private func boardFill(_ s: inout Slab, _ d: [String: Any], adding: Bool) -> String? {
        let text = (d["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        switch s.kind {
        case .note:
            if let text { guard !text.isEmpty else { return "便签的 text 是空的" }; s.text = String(text.prefix(300)) }
            else if adding { return "便签要写 text" }
        case .countdown:
            if let text, !text.isEmpty { s.text = String(text.prefix(30)) } else if adding { return "倒数日要写 text（名字）" }
            if let raw = d["date"] as? String {
                guard let day = Home.boardDay(raw) else { return "date 写成 2026-12-25 这样" }
                s.aim(day)
            } else if adding { return "倒数日要写 date，比如 2026-12-25" }
        case .sticker:
            if let text {
                guard Home.boardEmoji(text) else { return "贴纸的 text 写一个 emoji" }
                s.text = text
            } else if adding { return "贴纸要写 text（一个 emoji）" }
        case .photo:
            if let from = d["photo"] as? String { guard from == "drawn" || from == "last" else { return "photo 只能是 drawn（你刚画的）或 last（对方最近发的）" } }
            else if adding { return "照片要写 photo：drawn 或 last" }
            if let text { s.text = text.isEmpty ? nil : String(text.prefix(40)) }      // 拍立得下边写的一句
        case .app:
            if let name = d["app"] as? String {
                guard let t = apps.first(where: { $0.name == name }) else { return "没有叫「\(name)」的小应用。有：" + apps.map(\.name).joined(separator: "、") }
                s.app = t.root
            } else if adding { return "app 写小应用的名字" }
        case .card:
            if let name = d["widget"] as? String ?? d["card"] as? String {
                let cards = Board.cards
                guard let c = cards.first(where: { $0.name == name }) else { return cards.isEmpty ? "还没有小组件，先用 make_widget 拼一个" : "没有叫「\(name)」的小组件。有：" + cards.map(\.name).joined(separator: "、") }
                s.card = c.id
            } else if adding { return "widget 写小组件的名字" }
        case .timeline:
            break
        }
        if let size = d["size"] as? String, !size.isEmpty {
            guard let z = Home.boardSize(size, s.kind) else { return "size 只能是：" + Home.boardSizes(s.kind).map(\.name).joined(separator: "、") }
            (s.w, s.h) = z
        }
        if let style = d["style"] as? String, !style.isEmpty {
            switch s.kind {
            case .note:
                guard let st = NoteFace.styles.first(where: { $0.key == style || $0.name == style }) else { return "便签的 style 只能是：" + NoteFace.styles.map(\.key).joined(separator: "、") }
                s.style = st.key == "card" ? nil : st.key
            case .photo:
                guard let st = PhotoFace.styles.first(where: { $0.key == style || $0.name == style }) else { return "照片的 style 只能是：" + PhotoFace.styles.map(\.key).joined(separator: "、") }
                s.style = st.key == "fill" ? nil : st.key
            default: return "只有便签和照片能换 style"
            }
        }
        for key in ["paper", "tape"] {
            guard let c = d[key] as? String else { continue }
            guard s.kind == .note || s.kind == .photo else { return "只有便签和照片有 \(key)" }
            let v = c.trimmingCharacters(in: .whitespaces)
            guard v.isEmpty || v == "none" || v.wholeMatch(of: /#[0-9A-Fa-f]{6}/) != nil else { return "\(key) 写成 #RRGGBB" }
            let keep = v.isEmpty || v == "none" ? nil : v.uppercased()
            if key == "paper" { s.paper = keep } else { s.tape = keep }
        }
        if s.kind == .photo, let from = d["photo"] as? String {      // 别的都对了才拷图：拷一份归首页，那句删了，首页这张还在
            let name = (from == "drawn" ? lastDrawn().flatMap(picture) : lastPhoto().flatMap(flat)).flatMap { keepPicture($0) }
            guard let name else { return from == "drawn" ? "这段聊天里还没画过图" : "对方最近没发过图" }
            if name != s.photo { (s.photo, s.fx, s.fy, s.zoom) = (name, nil, nil, nil) }      // 换了图：取景从头来
        }
        return nil
    }

    /// 对方自己写的、放的（不是 AI 放的）：拿掉、改字之前先问
    nonisolated static func boardOwn(_ s: Slab) -> Bool { Slabs.holds(s) && s.ai != true }

    /// 一个 emoji（数字键帽、国旗、肤色、组合的都算）
    nonisolated static func boardEmoji(_ t: String) -> Bool {
        guard t.count == 1, let first = t.unicodeScalars.first else { return false }
        return first.properties.isEmojiPresentation || first.properties.isEmoji && t.unicodeScalars.count > 1
    }

    nonisolated static func boardKind(_ s: String) -> Slab.Kind? {
        switch s.lowercased() {
        case "widget", "card": .card
        default: Slab.Kind(rawValue: s.lowercased())
        }
    }

    /// 新加的一块默认多大：跟自己点「添加」一样
    nonisolated static func boardDefault(_ k: Slab.Kind) -> (Int, Int) {
        switch k {
        case .timeline, .card: (4, 2)
        default: (2, 2)
        }
    }

    /// 「小」「中」或 2x2 这种都认
    nonisolated static func boardSize(_ s: String, _ k: Slab.Kind) -> (Int, Int)? {
        let t = s.trimmingCharacters(in: .whitespaces)
        if let z = boardSizes(k).first(where: { $0.name == t }) ?? Slabs.sizes(k).first(where: { $0.name == t }) { return (z.w, z.h) }      // 中文的叫法（AI 看的说明是中文），界面是英文时的叫法也认
        let p = t.lowercased().split(separator: /\s*[x×*]\s*/, omittingEmptySubsequences: false).map { Int($0) }
        guard p.count == 2, let w = p[0], let h = p[1], boardSizes(k).contains(where: { $0.w == w && $0.h == h }) else { return nil }
        return (w, h)
    }

    /// 能有的大小，中文叫法（跟 Slabs.sizes 一一对应，不跟界面语言变）
    nonisolated static func boardSizes(_ k: Slab.Kind) -> [(w: Int, h: Int, name: String)] {
        k == .sticker ? [(1, 1, "小"), (2, 2, "中"), (3, 3, "大"), (4, 4, "特大")] : [(2, 1, "窄条"), (2, 2, "小"), (4, 1, "长条"), (4, 2, "中"), (4, 4, "大")]
    }

    /// 2026-12-25 这种写法，按手机所在的时区
    nonisolated static func boardDays() -> DateFormatter {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }
    nonisolated static func boardDay(_ s: String) -> Date? { boardDays().date(from: s.trimmingCharacters(in: .whitespaces)) }

    /// id 写全的、写前几个字的都认（list 里只给前 8 个）
    nonisolated static func boardFind(_ slabs: [Slab], _ raw: Any?) -> Int? {
        guard var id = (raw as? String)?.trimmingCharacters(in: .whitespaces), !id.isEmpty else { return nil }
        if id.hasPrefix("#") { id.removeFirst() }
        let hits = slabs.indices.filter { slabs[$0].id.lowercased().hasPrefix(id.lowercased()) }
        return hits.count == 1 ? hits[0] : nil
    }

    nonisolated static func boardList(_ slabs: [Slab], bare: Bool) -> String {
        if slabs.isEmpty { return bare ? "首页现在什么都没摆，只显示日期" : "首页还没摆过，现在显示日期和今天的日程（加第一块时日程会留在最上面）" }
        return "首页从上到下：\n" + slabs.map { "#\($0.id.prefix(8)) \(boardLine($0))" }.joined(separator: "\n")
    }

    /// 给人看的叫法（工具调用那一行）
    nonisolated static func boardName(_ k: Slab.Kind) -> String {
        switch k {
        case .timeline: String(localized: "今天的日程")
        case .photo: String(localized: "照片")
        case .note: String(localized: "便签")
        case .countdown: String(localized: "倒数日")
        case .app: String(localized: "小应用")
        case .card: String(localized: "小组件")
        case .sticker: String(localized: "贴纸")
        }
    }

    /// 一块说成一行：便签（小，便利贴）：今天也要好好吃饭
    nonisolated static func boardLine(_ s: Slab) -> String {
        let kind = switch s.kind {
        case .timeline: "今天的日程"
        case .photo: "照片"
        case .note: "便签"
        case .countdown: "倒数日"
        case .app: "小应用"
        case .card: "小组件"
        case .sticker: "贴纸"
        }
        var bits = [boardSizes(s.kind).first { $0.w == s.w && $0.h == s.h }?.name ?? "\(s.w)x\(s.h)"]
        if let st = s.style {
            bits.append((s.kind == .photo ? PhotoFace.styles : NoteFace.styles).first { $0.key == st }?.name ?? st)
        }
        var line = "\(kind)（\(bits.joined(separator: "，"))）"
        if let t = s.text, !t.isEmpty { line += "：" + String(t.replacingOccurrences(of: "\n", with: " ").prefix(60)) }
        if s.kind == .countdown, let d = s.when { line += "，到 " + boardDays().string(from: d) }
        return line
    }
}
