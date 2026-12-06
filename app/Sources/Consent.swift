import SwiftUI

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

    var whoAsks: String { mind?.id ?? Recall.ai }

    func granted(_ kind: String, _ id: String) -> Bool { grants.contains { $0.kind == kind && $0.id == id && $0.ai == whoAsks } }

    func grant(_ kind: String, _ id: String, name: String) {
        guard !granted(kind, id) else { return }
        grants.append(Grant(kind: kind, id: id, ai: whoAsks, name: name))
        consentVersion += 1
    }

    func revoke(_ g: Grant) {
        grants.removeAll { $0 == g }
        consentVersion += 1
    }

    /// 会把私人原文带回来的工具
    static let privateReads: Set<String> = ["read_data", "read_carried"]

    /// 这一回合里读到的，现在还在授权里吗
    func stillGranted(_ a: Act) -> Bool {
        let d = JSON.read(a.input) ?? [:]
        if a.name == "read_data" { return made(a.thing).map { granted("data", "\($0.root)") } ?? false }
        if a.name == "read_carried" { return (d["name"] as? String).flatMap(hold.find).map { granted("carried", $0.id) } ?? false }
        return true
    }

    /// 工具回给 AI 的那句：还没同意。最后带上是哪一份（卡片照这个认，不按名字重找）
    static func asking(_ name: String, kind: String, id: String) -> String { "对方还没同意把「\(name)」给你看。聊天里已经问了，等对方点「允许」后再读一次〔\(kind):\(id)〕" }

    /// 从「还没同意」那句里认出是哪一份
    static func asked(_ result: String) -> (kind: String, id: String)? {
        guard let a = result.lastIndex(of: "〔"), let b = result.lastIndex(of: "〕"), a < b else { return nil }
        let parts = result[result.index(after: a)..<b].split(separator: ":", maxSplits: 1).map(String.init)
        return parts.count == 2 ? (parts[0], parts[1]) : nil
    }

    /// 点了「不了」的卡片
    var declined: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "declined") ?? []) }
        set { UserDefaults.standard.set(Array(newValue.suffix(200)), forKey: "declined"); consentVersion += 1 }
    }

    /// AI 改小程序数据那一下撤回：用改之前留的那份整个换回去（按快照里的编号认小程序，不按名字）
    func undoData(_ a: Act, in b: Bubble) {
        guard let r = a.result.range(of: "trash/"), let end = a.result[r.upperBound...].firstIndex(of: "，") else { undoNote = "找不到改之前那份了，撤不回"; return }
        let name = String(a.result[r.upperBound..<end])
        let parts = name.split(separator: "-")
        guard parts.count >= 2, parts[0] == "data", let root = Int(parts[1]) else { undoNote = "找不到改之前那份了，撤不回"; return }
        let file = shelf.home.appending(path: "trash").appending(path: name)
        guard let d = try? Data(contentsOf: file), let before = try? JSONDecoder().decode([String: String].self, from: d) else { undoNote = "改之前那份已经清掉了（放了一个月以上），撤不回"; return }
        guard stash.restore(root, before) else { undoNote = "手机没写进去，没撤成"; return }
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
    let name: String

    var body: some View {
        let _ = home.consentVersion
        if home.declined.contains(act.id) {
            Label("没让 AI 看「\(name)」", systemImage: "hand.raised").font(.subheadline).foregroundStyle(.secondary)
        } else if home.granted(kind, id) {
            Label("已允许看「\(name)」", systemImage: "checkmark.circle").font(.subheadline).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("让 AI 看「\(name)」吗？").font(.subheadline.weight(.medium))
                Text("内容会发给你接的这一家 AI。允许一次以后就记住，可以在 设置 → 工具 里撤回。").font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 18) {
                    Button("允许") { home.grant(kind, id, name: name) }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    Button("不了") { home.declined.insert(act.id) }.foregroundStyle(.secondary)
                }
                .font(.subheadline)
            }
        }
    }
}
