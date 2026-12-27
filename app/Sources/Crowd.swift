import SwiftUI

/// 群聊：同一段聊天里拉几家 AI 进来。对方说一句，被点名的先回，没点名就正在聊的那家先回；
/// 别家有不同意见、要补充才开口（第一行写 SAY 或 PASS），一轮最多补一家；说「你们」「大家」就每家都说
nonisolated enum Crowd {
    /// 这一回谁说、按什么顺序；gate 是补话的（没话说可以不说）
    static func plan(said: String, members: [String], minds: [Mind], using: String, recent: [String]) -> [(who: String, gate: Bool)] {
        let here = members.filter { id in minds.contains { $0.id == id } }
        guard here.count > 1 else { return [] }
        let t = said.lowercased()
        func name(_ id: String) -> String { minds.first { $0.id == id }?.name.lowercased() ?? "" }
        /// 话里提到了哪几家，按出现的先后。名字长的先认：「旅行助手」「Kimi Pro」不算提到「助手」「Kimi」；两家叫一样的名字，就都算
        /// 英文名字要是整个词：说到 JavaScript 不算叫了 Java（后面跟着数字的算：叫 GPT 的，说「gpt5」也是它）
        func whole(_ r: Range<String.Index>) -> Bool {
            func inside(_ a: Character?, _ b: Character?) -> Bool {
                guard let a, let b, a.isASCII, b.isASCII else { return false }
                return a.isLetter && b.isLetter || a.isNumber && b.isNumber
            }
            return !inside(r.lowerBound > t.startIndex ? t[t.index(before: r.lowerBound)] : nil, t[r.lowerBound]) && !inside(t[t.index(before: r.upperBound)], r.upperBound < t.endIndex ? t[r.upperBound] : nil)
        }
        func named(_ mark: String) -> [String] {
            var taken: [Range<String.Index>] = [], hits: [(String.Index, String)] = []
            for id in here.sorted(by: { name($0).count > name($1).count }) where !name(id).isEmpty {
                var from = t.startIndex, met = false
                while let r = t.range(of: mark + name(id), range: from..<t.endIndex) {
                    if whole(r), !taken.contains(where: { $0.overlaps(r) && $0 != r }) {
                        taken.append(r)
                        if !met { hits.append((r.lowerBound, id)); met = true }
                    }
                    from = r.upperBound
                }
            }
            return hits.sorted { $0.0 < $1.0 }.map(\.1)
        }
        let called = named(""), tagged = named("@")      // 用 @ 点了名的：只有被点到的说，别家不插话
        if !tagged.isEmpty {
            if talking(said), tagged.count > 1 { return (0..<4).map { (who: tagged[$0 % tagged.count], gate: false) } }
            return tagged.map { (who: $0, gate: false) }
        }
        let everyone = ["你们", "大家", "各位", "都说说", "每个人", "所有人", "@所有人", "everyone", "everybody", "all of you", "you all", "you guys", "each of you", "@everyone"].contains { t.contains($0) }      // 英文的对小写后的 t 比
        let first = called.first ?? recent.last(where: { here.contains($0) }) ?? (here.contains(using) ? using : here[0])
        // 让他们自己聊：轮着说，最多 4 句（她一发话就停）
        if talking(said) {
            let order = [first] + here.filter { $0 != first }
            return (0..<4).map { (who: order[$0 % order.count], gate: false) }
        }
        if everyone { return [(who: first, gate: false)] + here.filter { $0 != first }.map { (who: $0, gate: false) } }
        if called.count > 1 { return called.map { (who: $0, gate: false) } }      // 点了好几个名：都说
        // 别家里挑最近说得最少的那个，有话才补
        let others = here.filter { $0 != first }
        let quiet = others.min { (recent.lastIndex(of: $0) ?? -1) < (recent.lastIndex(of: $1) ?? -1) }
        return [(who: first, gate: false)] + (quiet.map { [(who: $0, gate: true)] } ?? [])
    }

    /// 补话的第一行 SAY / PASS 去掉；PASS 就是不说。还没写完那个词时先什么都不显示
    static func strip(_ text: String) -> String {
        let t = text.drop { $0.isWhitespace }
        let u = t.uppercased()
        // 只认单独一个词：Password、Saying 不算
        func word(_ w: String) -> Bool { u.hasPrefix(w) && !(u.dropFirst(w.count).first.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") } ?? false) }
        if word("PASS") { return "" }
        if word("SAY") { return String(t.dropFirst(3).drop { " :：\n\r".contains($0) }) }
        if !u.isEmpty, "SAY".hasPrefix(u) || "PASS".hasPrefix(u) { return "" }      // 还没写完那个词
        return u.isEmpty ? "" : text
    }

    /// 刚才这一下改到哪儿（从头数第几个字后面）：前后一样的都去掉，剩下那截的末尾
    static func caret(_ old: String, _ now: String) -> Int {
        let a = Array(old), b = Array(now), most = min(a.count, b.count)
        var head = 0, tail = 0
        while head < most, a[head] == b[head] { head += 1 }
        while tail < most - head, a[a.count - 1 - tail] == b[b.count - 1 - tail] { tail += 1 }
        return b.count - tail
    }

    /// 正在打的「@谁」：改到的那儿往前找最近的 @，中间没有空格、不太长才算。回 @ 后面那几个字
    static func calling(_ text: String, _ caret: Int) -> String? {
        let head = text.prefix(caret)
        guard let at = head.lastIndex(of: "@") else { return nil }
        let q = head[head.index(after: at)...]
        return q.count <= 12 && !q.contains(where: \.isWhitespace) ? String(q) : nil
    }

    /// 开头那段里的群聊说明
    /// 她让它们自己聊：「你们聊聊」「你们俩商量一下」「你们讨论」……
    static func talking(_ said: String) -> Bool {
        ["你们聊", "你们俩聊", "你们自己聊", "你们商量", "你们俩商量", "你们讨论", "你们辩论", "你们互相", "你们吵", "你们俩吵", "talk to each other", "talk among yourselves", "discuss among yourselves", "debate each other", "argue with each other", "you two discuss", "you two talk", "you two debate"].contains { said.localizedCaseInsensitiveContains($0) }
    }

    static func brief(me: String, members: [String], minds: [Mind], gate: Bool, talking: Bool = false) -> String {
        let names = members.compactMap { id in minds.first { $0.id == id }?.name }
        let mine = minds.first { $0.id == me }?.name ?? ""
        return "\n\n这是群聊。在这儿的有对方，还有：" + names.joined(separator: "、") + "（你是「\(mine)」）。别家说的话前面写着〔谁 说〕，那是它们说的，不是对方说的；〔谁 用了〕是别家已经动过的手，别重复去做。只替自己说话，不替别家答，别重复别家说过的。对方用 @ 只点了别家的那句是说给那家的，你知道就行，不用接。你记得的、手记里写的、你跟对方单独聊过的，别家看不到，你说出来大家就都知道了。想说可以说，像朋友都在场时那样拿捏：平常的事随口提没关系；对方的身体、难过的事、家里的事、亲密的话、说过别告诉别人的，不在群里说，实在想说就先问对方一句「那件事能说吗」，别把事情本身说出来。"
            + (gate ? "\n\n" + gateNote : "")
            + (talking ? "\n\n对方让你们自己聊：接着前一位说的往下聊，回应它、补充或者反驳，别重复，也别总结大家说过的；一次说一小段，像群里聊天那样。聊出结果或者没话了，就简短收个尾。" : "")
    }

    /// 群里发生的、跟这一家有关的事（被拉进去、被请出来），记进它自己的经历：回到单聊它知道
    static func tell(_ id: String, _ text: String, at: Date = .now) {
        var all = UserDefaults.standard.array(forKey: "crowdNews." + id) as? [[String: Any]] ?? []
        all.append(["t": text, "at": at.timeIntervalSince1970])
        UserDefaults.standard.set(Array(all.suffix(10)), forKey: "crowdNews." + id)
    }

    /// 单聊时带上：最近两周群里跟它有关的事
    static func news(_ id: String?, now: Date = .now) -> String {
        guard let id else { return "" }
        let all = (UserDefaults.standard.array(forKey: "crowdNews." + id) as? [[String: Any]] ?? []).compactMap { d -> (Date, String)? in
            guard let t = d["t"] as? String, let at = d["at"] as? Double else { return nil }
            let when = Date(timeIntervalSince1970: at)
            return now.timeIntervalSince(when) < 14 * 86_400 ? (when, t) : nil
        }
        guard !all.isEmpty else { return "" }
        let lines = all.suffix(5).map { $0.0.formatted(.ai.month().day()) + " " + $0.1 }
        return "\n\n最近群聊里你自己经历的事：" + lines.joined(separator: "；") + "。这是你的经历，对方没提就不用急着说，聊到了可以说说你的感受。"
    }

    /// 补话的那一家看到的提醒
    static let gateNote = "〔群里：前面已经有人回过对方这句了。你有不同的看法、要补充的、或者被点了名，才开口。第一行只写 SAY 或 PASS；写 PASS 就别的都不写。〕"

    /// 这句是哪一家说的（以前没记的，算这段最早的那家）
    @MainActor static func author(_ b: Bubble, members: [String]) -> String { b.who.isEmpty ? (members.first ?? "") : b.who }

    static func name(_ id: String, minds: [Mind]) -> String { minds.first { $0.id == id }?.name ?? String(localized: "另一个 AI") }

    /// 群聊在列表里叫什么
    static func title(_ members: [String], minds: [Mind]) -> String {
        let names = members.map { name($0, minds: minds) }.joined(separator: String(localized: "、"))
        return String(localized: "群聊 · \(names)")
    }
}

extension Home {
    /// 引用的那句是谁说的，写在原话前面。群里、换过 AI 的对话里写名字：不然接话的那家会当成自己说的
    func cited(_ of: UUID, mine: Bool) -> String {
        if mine { return "我自己说的：" }
        guard let b = bubbles.first(where: { $0.id == of }) else { return "前面说过的：" }      // 太早了，没拿出来
        guard let m = said(b), isGroup || m.id != mind?.id else { return "你说的：" }
        return "「" + m.name.replacing("：", with: " ") + "」说的："
    }

    /// 单聊里这句是哪家说的：中途换过 AI、从群聊转回来的，照当时说话的那家
    func said(_ b: Bubble) -> Mind? {
        minds.first { $0.id == b.who } ?? parted(b.who) ?? (orphan ? entries.first { $0.id == id }?.who.flatMap(parted) : nil) ?? mind      // 早先的气泡没记是谁：跟它聊的那家断开了，看这段是跟谁聊的
    }

    /// 断开了的那家：名字、头像还留着，它以前说的话上照样写它，不写成现在这家
    func parted(_ who: String) -> Mind? {
        guard !who.isEmpty, let p = Home.partings[who] else { return nil }
        var m = Mind(id: who, name: p.name, base: p.base, style: .openai, models: [], model: "")
        m.avatar = p.avatar
        return m
    }

    /// 这一家在不在这段里（不是群时，就是正在聊的那家）
    func inChat(_ id: String) -> Bool { members.isEmpty ? id == mind?.id : members.contains(id) }

    /// 以前没记是谁的单聊：看最后一句 AI 的话是哪家的地址说的
    nonisolated static func guessOwner(_ lines: [Page.Line], minds: [Mind]) -> String? {
        guard let l = lines.last(where: { !$0.mine && ($0.who != nil || $0.base != nil) }) else { return nil }
        if let w = l.who { return w }
        return minds.first { $0.base == l.base }?.id
    }

    /// 新建一个群聊：马上出现在列表里（还没说话也在），回它的编号
    @discardableResult func newGroup(_ ids: [String]) -> UUID? {
        var seen = Set<String>()
        let ms = ids.filter { id in minds.contains { $0.id == id } && seen.insert(id).inserted }
        guard ms.count > 1 else { return nil }
        let g = UUID()
        keepGroup(g, ms)
        return g
    }

    /// AI 建群：把说的名字认成接着的那几家，加上它自己
    func startGroup(_ d: [String: Any]) -> String {
        let said: [String] = switch d["members"] {
        case let many as [String]: many
        case let one as String:      // 名字里可能带空格（「Claude Opus」）：先按逗号分，那一截对不上名字才按空格分
            one.split(whereSeparator: { "，,、".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { p in
                minds.contains { $0.name.caseInsensitiveCompare(p) == .orderedSame } ? [p] : p.split(separator: " ").map(String.init)
            }
        default: []
        }
        var ids = [speaker?.id].compactMap { $0 }
        var unknown: [String] = []
        for n in said.map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }) where !n.isEmpty {
            if let m = minds.first(where: { $0.id == n || $0.name.lowercased() == n }) { ids.append(m.id) } else { unknown.append(n) }
        }
        if !unknown.isEmpty { return "没接着叫这个的：" + unknown.joined(separator: "、") + "。能拉的：" + minds.map(\.name).joined(separator: "、") }
        guard let g = newGroup(ids) else { return minds.count < 2 ? "只接着一家，建不了群聊。先在设置里多接一家" : "至少要两家才是群聊，写上要拉谁" }
        return "建好了〔群聊:\(g.uuidString)〕" + Crowd.title(ids.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }, minds: minds) + "，在聊天列表的群聊里，对方点一下就进去"
    }

    /// 结果里写着建好的是哪个群
    nonisolated static func groupMade(_ result: String) -> UUID? {
        guard result.hasPrefix("建好了〔群聊:"), let end = result.firstIndex(of: "〕") else { return nil }
        return UUID(uuidString: String(result[result.index(result.startIndex, offsetBy: 7)..<end]))
    }

    /// 群里拉进来、请出去。剩一家就回到普通聊天
    /// 改群名（她改，或者 AI 改）；空的就回到用成员名字
    func nameGroup(_ s: String) {
        let n = String(s.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30))
        groupName = n.isEmpty ? nil : n
        if blank, isGroup { keepGroup(id, members, name: groupName) } else { save() }
    }

    /// 群成员和群名一次定下（成员页点「保存」）：只认还连着的 AI；剩一个就转回单聊
    func setMembers(_ ids: [String], name: String) {
        let final = ids.filter { id in minds.contains { $0.id == id } }
        guard !final.isEmpty else { return }
        let before = members.isEmpty ? [mind?.id].compactMap { $0 } : members
        let title = groupName ?? Crowd.title(before, minds: minds)
        if final.count > 1 { for id in final where !before.contains(id) { Crowd.tell(id, "被对方拉进了群聊「\(title)」") } }
        if before.count > 1 { for id in before where !final.contains(id) { Crowd.tell(id, "被对方请出了群聊「\(title)」") } }
        if writing, before.count > 1, let s = speaking, !final.contains(s) { stop() }      // 正说着的那家被请出去了：到此为止，不再说、不再动手
        members = final.count > 1 ? final : []
        crowdChanged(from: before)
        if final.count == 1, let only = minds.first(where: { $0.id == final[0] }) { use(only, only.model) }      // 只剩它了：就跟它聊
        let n = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30))
        groupName = members.count > 1 && !n.isEmpty ? n : nil
        if blank {
            if members.count > 1 { keepGroup(self.id, members, name: groupName) }      // 还没说话的群：直接改存着的那份
            else { forgetEmpty(self.id) }      // 没说过话的群转成单聊：列表里那条空群不留
        }
        save()
    }

    /// 在场的人变了：以前贴的记忆不再发（里面可能有只在群里用的）；新拉进来的翻得到群里以前的话，那些记忆也算它听见了
    private func crowdChanged(from before: [String]) {
        guard Set(before) != Set(members) || before.count > 1 && members.isEmpty else { return }
        memoEdits += 1
        let new = members.filter { !before.contains($0) }, room = id.uuidString
        if let vault, !new.isEmpty, before.count > 1 { Task { try? await vault.welcome(room, new) } }
    }

    func toggleMember(_ id: String) {
        var m = members.isEmpty ? [mind?.id].compactMap { $0 } : members
        let before = m
        let title = groupName ?? Crowd.title(m, minds: minds)
        if m.contains(id) {
            if writing, members.count > 1, speaking == id { stop() }
            m.removeAll { $0 == id }
            if members.count > 1 { Crowd.tell(id, "被对方请出了群聊「\(title)」") }
        } else {
            m.append(id)
            if m.count > 1 { Crowd.tell(id, "被对方拉进了群聊「\(title)」") }
        }
        members = m.count > 1 ? m : []
        crowdChanged(from: before)
        if m.count == 1, let only = minds.first(where: { $0.id == m[0] }) { use(only, only.model) }      // 只剩它了：就跟它聊
        if members.count < 2 { groupName = nil }
        if blank, members.count > 1 { keepGroup(self.id, members, name: groupName) }      // 还没说话的群：直接改存着的那份（平常的存要等有人说话）
        save()
    }
}

/// 会话列表右上角 → 新建群聊：勾两家以上
struct NewGroup: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    @State private var picked: [String] = []
    let done: (UUID) -> Void

    var body: some View {
        NavigationStack {
            List {
              Group {
                Section {
                    ForEach(home.minds) { m in
                        Button { if picked.contains(m.id) { picked.removeAll { $0 == m.id } } else { picked.append(m.id) } } label: {
                            HStack {
                                Text(m.name)
                                Text(Home.short(m.model)).font(.ui(.footnote)).foregroundStyle(.secondary)
                                Spacer()
                                Image(systemName: picked.contains(m.id) ? "checkmark.circle.fill" : "circle").foregroundStyle(picked.contains(m.id) ? Color.accentColor : Color.secondary)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(picked.contains(m.id) ? .isSelected : [])
                    }
                } footer: { Group {
                    Text("至少选择两个 AI。发送消息后，被提及的 AI 优先回复；未提及时由最近发言的 AI 回复，其他成员有补充时再发言。消息中包含「你们」「大家」时，所有成员都会回复。也可以直接让 AI 创建群聊。") }.foot() }
              }
              .themedRow()      // 行底跟着「表面」走
            }
            .modifier(Floor())
            .navigationTitle("新建群聊").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") { if let g = home.newGroup(picked) { dismiss(); done(g) } }.disabled(picked.count < 2)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// 群聊右上角 ⋯ → 群成员：先改草稿，点「保存」才生效（拉人、请人、改名）
struct CrowdSheet: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    @State private var picked: [String] = []
    @State private var name = ""
    @State private var ready = false
    @State private var asking = false
    @State private var leaving = false

    private var before: [String] { home.members.isEmpty ? [home.mind?.id].compactMap { $0 } : home.members }
    private var valid: [String] { picked.filter { id in home.minds.contains { $0.id == id } } }      // 断开了的不算
    private var added: [String] { picked.filter { !before.contains($0) } }
    private var removed: [String] { before.filter { !picked.contains($0) } }
    private var changed: Bool { ready && (!added.isEmpty || !removed.isEmpty || name != (home.groupName ?? "")) }

    var body: some View {
        NavigationStack {
            List {
              Group {
                if home.isGroup {
                    Section {
                        TextField(Crowd.title(picked, minds: home.minds), text: $name)
                    } header: { Text("群名称").head() }
                }
                Section {
                    ForEach(home.minds) { m in
                        Button { if picked.contains(m.id) { picked.removeAll { $0 == m.id } } else { picked.append(m.id) } } label: {
                            HStack {
                                Text(m.name)
                                Text(Home.short(m.model)).font(.ui(.footnote)).foregroundStyle(.secondary)
                                Spacer()
                                if picked.contains(m.id) { Image(systemName: "checkmark").foregroundStyle(.tint) }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(picked.contains(m.id) ? .isSelected : [])
                    }
                } footer: { Group {
                    Text("新成员可以查看此前的群聊记录。成员只剩一个时，群聊将转为单聊。") }.foot() }
              }
              .themedRow()      // 行底跟着「表面」走
            }
            .modifier(Floor())
            .navigationTitle("成员").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { if changed { leaving = true } else { dismiss() } } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { if (!added.isEmpty && valid.count > 1) || (valid.count == 1 && home.isGroup) { asking = true } else { save() } }
                        .disabled(!changed || valid.isEmpty)
                }
            }
            .confirmationDialog(valid.count == 1 ? "转为单聊？" : "添加新成员？", isPresented: $asking, titleVisibility: .visible) {
                Button("保存") { save() }
            } message: {
                Text(valid.count == 1 ? "只剩一个成员时，群聊将转为与它的单聊。" : "新成员可以查看此前的群聊记录。")
            }
            .confirmationDialog("放弃更改？", isPresented: $leaving, titleVisibility: .visible) {
                Button("放弃更改", role: .destructive) { dismiss() }
                Button("继续编辑", role: .cancel) {}
            }
        }
        .interactiveDismissDisabled(changed)
        .onAppear {
            guard !ready else { return }
            picked = before; name = home.groupName ?? ""; ready = true
        }
        .presentationDetents([.medium, .large])
    }

    /// 按最后的名单和名字一次保存
    private func save() {
        home.setMembers(valid, name: name)
        dismiss()
    }
}
