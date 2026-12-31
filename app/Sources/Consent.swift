import SwiftUI
import CryptoKit

/// 头一次接某一家 AI（或换了地址）：说清楚内容会发给谁，点了「允许」才连。苹果要求（审核指南 5.1.2）
extension Home {
    /// 内容实际会发到的地方，给人看：api.deepseek.com、1.2.3.4:8080
    nonisolated static func place(_ base: String) -> String? {
        guard let u = URL(string: base), let h = u.host()?.lowercased(), !h.isEmpty else { return nil }
        return u.port.map { "\(h):\($0)" } ?? h
    }

    /// 自己家里电脑上的模型不算发给别人；填的是外面的地址，本地模型也照问
    nonisolated static func athome(_ p: Provider, _ base: String) -> Bool { p.local && Provider.inside(base) }

    /// 真要往 base 发东西之前问。同一个地方同意过就不再问；填的东西两头都说得通、要换一条路试时，换一处问一处
    func agree(_ p: Provider, base: String) async -> Bool {
        guard let to = Home.place(base), !Home.athome(p, base) else { return true }      // 地址不成样的：后面自己会报，没东西发出去
        let mark = p.id + "|" + Home.mark(base)
        guard UserDefaults.standard.stringArray(forKey: "aiAgreed")?.contains(mark) != true else { return true }
        asking = true
        defer { asking = false }
        guard let top = await Share.settled(), !Task.isCancelled else { return false }
        let a = UIAlertController(title: String(localized: "允许将内容发送给「\(p.name)」？"),
                                  message: String(localized: "你发送的消息、照片和文件，以及你允许 AI 读取的内容，将发送至 \(to) 处理，并适用该服务的隐私政策。"), preferredStyle: .alert)
        let yes = await withTaskCancellationHandler {
          await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            let answer = Answer(c)
            a.addAction(UIAlertAction(title: String(localized: "取消"), style: .cancel) { _ in answer.say(false) })
            let ok = UIAlertAction(title: String(localized: "允许"), style: .default) { _ in answer.say(true) }
            a.addAction(ok)
            a.preferredAction = ok
            top.present(a, animated: true)
            Task {      // 没弹出来、或者被连着底下那页一起收掉：当没同意，别一直等着
                repeat { try? await Task.sleep(for: .seconds(1)) } while a.presentingViewController != nil
                try? await Task.sleep(for: .seconds(1))
                answer.say(false)
            }
          }
        } onCancel: { Task { @MainActor in a.dismiss(animated: true) } }      // 这边不接了（小帮手接到一半、退到后台）：框也收掉，上面那个等着的会答「没同意」
        guard yes, !Task.isCancelled else { return false }
        UserDefaults.standard.set((UserDefaults.standard.stringArray(forKey: "aiAgreed") ?? []) + [mark], forKey: "aiAgreed")
        return true
    }

    /// 只答一次
    private final class Answer {
        private var c: CheckedContinuation<Bool, Never>?
        init(_ c: CheckedContinuation<Bool, Never>) { self.c = c }
        func say(_ yes: Bool) { c?.resume(returning: yes); c = nil }
    }
}

/// 私人资料给 AI 看之前问一句；点过「允许」就记住，只对「这份东西 × 这个 AI」。随时能在工具页撤回
nonisolated struct Grant: Codable, Hashable, Sendable {
    var kind: String        // carried（导入的资料）/ data（小程序里的数据）
    var id: String          // 资料编号，或小程序的 root
    var ai: String          // 哪个 AI（接的那一家）
    var name: String        // 给人看的名字
}

extension Home {
    var grants: [Grant] {
        get { (UserDefaults.standard.data(forKey: "grants")).flatMap { try? JSONDecoder().decode([Grant].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "grants") }
    }

    /// 给谁看：哪一家 + 实际发到的地址。换了中转地址就算换了人，要重新问
    var whoAsks: String { speaker.map { $0.id + "|" + Home.mark($0.base) } ?? Recall.ai }      // 群里：正在说话的那一家，不借别家的授权

    /// 卡片上还能点「允许」吗：问的那家还接着（地址没换），而且是现在说话的那家，或者就在这个群里
    func canGrant(_ ai: String) -> Bool {
        guard minds.contains(where: { $0.id + "|" + Home.mark($0.base) == ai }) else { return false }
        let id = ai.split(separator: "|", maxSplits: 1).first.map(String.init) ?? ai
        return ai == whoAsks || isGroup && members.contains(id)
    }

    /// 地址的短记号：认得出换没换，地址本身（可能带令牌）不写进记录、不发给 AI
    static func mark(_ s: String) -> String { SHA256.hash(data: Data(s.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined() }

    /// 授权记录里那个 AI 给人看的名字
    func aiName(_ ai: String) -> String {
        let id = ai.split(separator: "|", maxSplits: 1).first.map(String.init) ?? ai
        return minds.first { $0.id == id }?.name ?? id
    }

    func granted(_ kind: String, _ id: String) -> Bool { grants.contains { $0.kind == kind && $0.id == id && $0.ai == whoAsks } }

    func grant(_ kind: String, _ id: String, name: String, to ai: String) {
        guard !grants.contains(where: { $0.kind == kind && $0.id == id && $0.ai == ai }) else { return }
        grants.append(Grant(kind: kind, id: id, ai: ai, name: name))
        consentVersion += 1
    }

    /// 问过一次就记住的：帮忙看图、画图、拿照片去改。断开了的不列
    struct Aid: Identifiable { let key: String, eye: String, what: String, who: String; var id: String { key + eye } }
    var aids: [Aid] {
        let all = minds + Studio.all
        return [("lookers", String(localized: "识别图片")), ("painters", String(localized: "生成图片")), ("painters.photo", String(localized: "修改图片"))].flatMap { key, what in
            (UserDefaults.standard.stringArray(forKey: key) ?? []).sorted().compactMap { eye in
                all.first { Home.eye($0) == eye }.map { Aid(key: key, eye: eye, what: what, who: $0.name) }
            }
        }
    }
    func revoke(_ h: Aid) {
        UserDefaults.standard.set((UserDefaults.standard.stringArray(forKey: h.key) ?? []).filter { $0 != h.eye }, forKey: h.key)
        consentVersion += 1
    }

    func revoke(_ g: Grant) {
        grants.removeAll { $0 == g }
        consentVersion += 1
    }

    /// 会把私人原文带回来的工具
    static let privateReads: Set<String> = ["read_data", "read_carried"]

    /// 读到私人原文的那一下，按哪条消息、哪次调用、写的什么认（供应商给的编号可能是空的、会撞）
    static func seenKey(_ a: Act, in b: Bubble) -> String { b.id.uuidString + "#" + a.id + "#" + a.input }

    /// 这一下读到了私人原文吗（翻记忆时带出了资料的也算）
    func readPrivate(_ a: Act, in b: Bubble) -> Bool { Home.privateReads.contains(a.name) || a.name == "recall" && seen[Home.seenKey(a, in: b)]?.isEmpty == false }

    /// 没读到：没这份、空的、还没同意。这几句不是私人原文，得原样给它看——写成「看过了」，它会当真读过、接着编
    static func unread(_ a: Act) -> Bool {
        privateReads.contains(a.name) && (a.refused || a.result == Stash.notMoved || a.result.hasPrefix("应用「"))
    }

    /// 「读取导入资料」开着
    var canReadCarried: Bool { !off.contains(.make) && !gripsOff.contains(.readCarried) }

    /// 这一回合里读到的，现在还在授权里吗。按读的那一下记下的那一份认（不按名字重找），也得还是同一个 AI
    func stillGranted(_ a: Act, in b: Bubble) -> Bool {
        guard readPrivate(a, in: b) else { return true }
        guard let all = seen[Home.seenKey(a, in: b)], !all.isEmpty else { return false }
        return all.allSatisfy { $0.ai == whoAsks && granted($0.kind, $0.id) && ($0.kind != "carried" || canReadCarried) }
    }

    /// 工具回给 AI 的那句：还没同意。最后带上是哪一份（卡片照这个认，不按名字重找）
    func asking(_ name: String, kind: String, id: String) -> String { "对方还没同意把「\(name)」给你看。聊天里已经问了，等对方点「允许」后再读一次〔\(kind):\(id):\(whoAsks)〕" }

    /// 从「还没同意」那句里认出是哪一份、是哪个 AI 问的
    nonisolated static func asked(_ result: String) -> (kind: String, id: String, ai: String)? {
        guard let a = result.lastIndex(of: "〔"), let b = result.lastIndex(of: "〕"), a < b else { return nil }
        let parts = result[result.index(after: a)..<b].split(separator: ":", maxSplits: 2).map(String.init)
        return parts.count == 3 ? (parts[0], parts[1], parts[2]) : nil
    }

    /// 点了「不允许」的卡片
    var declined: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "declined") ?? []) }
        set { UserDefaults.standard.set(Array(newValue.suffix(200)), forKey: "declined"); consentVersion += 1 }
    }

    /// AI 改小程序数据那一下撤回：用改之前留的那份整个换回去（按快照里的编号认小程序，不按名字）
    func undoData(_ a: Act, in b: Bubble) async {
        guard let r = a.result.range(of: "trash/"), let end = a.result[r.upperBound...].firstIndex(of: "，") else { undoNote = String(localized: "找不到修改前的数据，无法撤销"); return }
        let name = String(a.result[r.upperBound..<end])
        let parts = name.split(separator: "-")
        guard parts.count >= 2, parts[0] == "data", let root = Int(parts[1]) else { undoNote = String(localized: "找不到修改前的数据，无法撤销"); return }
        let file = shelf.home.appending(path: "trash").appending(path: name)
        guard let d = try? Data(contentsOf: file), let before = try? JSONDecoder().decode([String: String].self, from: d) else { undoNote = String(localized: "找不到修改前的数据，无法撤销"); return }
        guard let d = try? Data(contentsOf: Stash.after(file)), let after = try? JSONDecoder().decode([String: String].self, from: d) else { undoNote = String(localized: "当前数据与修改完成时不一致，为避免覆盖之后的更改，未执行撤销"); return }
        guard await stash.prepare(root, first: first(root)) || !stash.state(root).isEmpty else { undoNote = String(localized: "此应用的数据暂时无法读取，请稍后重试"); return }
        guard stash.state(root) == after else { undoNote = String(localized: "此后数据又被修改过（在应用中使用过或再次修改），撤销会覆盖之后的更改，因此未执行撤销"); return }
        var back = before
        if let t = things.last(where: { $0.root == root }), let p = preset(t), let key = p.key, back[key] == nil, after[key] != nil { back[key] = p.blank }      // 原来一条都没有：写成空的，不是没有这个键（见 SyncApps）
        guard stash.restore(root, back) else { undoNote = String(localized: "无法写入本机存储，撤销失败"); return }
        reshoot(root)
        if let i = b.acts.firstIndex(where: { $0.id == a.id }) { b.acts[i].result += "（对方撤销了，已经换回改之前的）" }
        save()
    }
}

/// 聊天里那张「允许吗」的卡片
struct AskCard: View {
    @Environment(Home.self) private var home
    let act: Act
    let kind: String
    let id: String
    let ai: String          // 是哪个 AI 问的：允许只给它
    let name: String

    private var mcpNote: String {
        let host = Mcp.servers.first { $0.id == id }.flatMap { URL(string: $0.url)?.host() } ?? String(localized: "该服务")
        return String(localized: "AI 填写的内容（可能包含对话）将发送到 \(host)，返回的内容将发送给当前 AI 服务。服务标为只读的工具直接使用，其他工具每次使用前都会询问你。可在「设置 → 工具权限」中撤销。")
    }

    var body: some View {
        let _ = home.consentVersion
        if home.declined.contains(act.id) {
            Label(kind == "mcp" ? "未允许使用「\(name)」" : "未允许读取「\(name)」", systemImage: "hand.raised").font(.ui(.subheadline)).foregroundStyle(.secondary)
        } else if home.grants.contains(where: { $0.kind == kind && $0.id == id && $0.ai == ai }) {
            Label(kind == "mcp" ? "已允许使用「\(name)」" : "已允许读取「\(name)」", systemImage: "checkmark.circle").font(.ui(.subheadline)).foregroundStyle(.secondary)
        } else if !home.canGrant(ai) {
            Label("此请求来自「\(home.aiName(ai))」，当前对话已切换到其他 AI。如需继续，请让它重新读取", systemImage: "arrow.triangle.swap").font(.ui(.subheadline)).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text(kind == "mcp" ? "允许 AI 使用 MCP 服务「\(name)」？" : "允许 AI 读取「\(name)」？").font(.ui(.subheadline).weight(.medium))
                Text(kind == "mcp" ? mcpNote : String(localized: "内容将发送给当前连接的 AI 服务。可在「设置 → 工具权限」中撤销。")).font(.ui(.caption)).foregroundStyle(.secondary)
                HStack(spacing: 18) {
                    Button("不允许") { home.declined.insert(act.id) }.buttonStyle(.bordered).buttonBorderShape(.capsule)
                    Button("允许") { home.grant(kind, id, name: name, to: ai) }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                }
                .font(.ui(.subheadline))
            }
        }
    }
}
