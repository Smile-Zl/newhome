import CloudKit
import Foundation

/// 反馈区：自带小应用「反馈」连的地方。帖子存在开发者的 iCloud 公共库里（CloudKit 公共数据库，容器 iCloud.app.newhome），
/// 不用服务器，也不占对方自己的 iCloud。用手机上登着的 iCloud 认人（不要密码），别人只看得到昵称。
/// 库里四种记录：Post 公开的帖子；Note 仅开发者可见；Flag 举报；Ban 禁止发帖（记录名 ban_<用户编号>）。
/// 谁能读写在 CloudKit 后台的「安全角色」里定（design/上架/反馈区设置.md）：开发者是 Staff 角色，能看全部、回复、删帖、禁止发帖。
/// 叫 Forum 不叫 Board：Board 是小组件那边存卡片的（Shared/Card.swift）。
/// 只认原样没改过的「反馈」（genuine）：改过的、AI 做的应用都连不上，免得它们替对方发帖。
final class Forum {
    static let shared = Forum()
    nonisolated static let app = "反馈"      // 自带小应用的名字（Presets 里的文件名）
    nonisolated static let limit = 1000      // 一帖最多几个字

    nonisolated struct Refusal: Error { let text: String }

    private lazy var container = CKContainer(identifier: "iCloud.app.newhome")
    private var db: CKDatabase { container.publicCloudDatabase }
    private var me: CKRecord.ID?
    private var staff: Bool?
    private var pages: [String: CKQueryOperation.Cursor] = [:]      // 「加载更多」接着往下拿的位置
    private var posted = Date.distantPast      // 上一帖发出去的时候
    private var posting = false                 // 正在发：连点、两个页面同时发，后来的都挡住
    private var era = 0      // 第几回换 iCloud 账号：换之前发出去的请求回来了，不往缓存里写

    private init() {
        NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.forget() }
        }
    }

    /// 换了 iCloud 账号：认的人、是不是开发者、翻到哪一页都重来
    private func forget() {
        era += 1
        me = nil
        staff = nil
        pages.removeAll()
    }

    private static let store = UserDefaults.standard
    static var nick: String { store.string(forKey: "board.nick") ?? "" }
    static var agreed: Bool { store.bool(forKey: "board.agreed") }
    static var blocked: [String] { store.stringArray(forKey: "board.blocked") ?? [] }      // 屏蔽的人：只在这台手机上不看他
    static var hidden: [String] { store.stringArray(forKey: "board.hidden") ?? [] }        // 举报过的帖子：举报完就不再给他看

    /// 这一页是不是原样的「反馈」
    nonisolated static func genuine(_ page: URL) -> Bool {
        guard let u = Bundle.main.url(forResource: app, withExtension: "html", subdirectory: "Presets"),
              let ship = try? Data(contentsOf: u), let mine = try? Data(contentsOf: page) else { return false }
        return ship == mine
    }

    /// 试跑、模拟器里：不连 iCloud，像没登录一样（能看、是空的）
    static func idle(_ act: String) -> [String: Any] {
        switch act {
        case "me": ["state": "signin", "limit": limit]      // 不给真昵称：试跑的可能是别的应用
        case "list": ["posts": [Any]()]
        default: ["error": String(localized: "反馈区暂不可用")]
        }
    }

    func handle(_ act: String, _ o: [String: Any]) async -> [String: Any] {
        #if targetEnvironment(simulator)
        return Forum.idle(act)      // 模拟器里没有 iCloud（测试机也是）：不碰 CloudKit，没这项权限一碰就闪退
        #else
        do {
            switch act {
            case "me": return try await who()
            case "list": return try await list(o["tab"] as? String ?? "all", more: o["more"] as? String)
            case "post": return try await post(o["text"] as? String ?? "", only: o["only"] as? Bool ?? false)
            case "nick": return try await name(o["nick"] as? String ?? "")
            case "agree": Forum.store.set(true, forKey: "board.agreed"); return [:]
            case "remove", "done": try await drop(o); return [:]
            case "flag": return try await flag(o)
            case "block": return block(o["who"] as? String ?? "")
            case "reply": return try await answer(o)
            case "ban": return try await ban(o)
            default: return ["error": String(localized: "操作失败，请稍后重试")]
            }
        } catch let e as Refusal { return ["error": e.text] }
        catch let e as CKError where act == "list" && e.code == .unknownItem { return ["error": String(localized: "反馈区暂不可用")] }      // 库里还没建好这几种记录
        catch { return ["error": Forum.say(error)] }
        #endif
    }

    // MARK: 认人

    private func who() async throws -> [String: Any] {
        var out: [String: Any] = ["nick": Forum.nick, "agreed": Forum.agreed, "limit": Forum.limit]
        switch try await container.accountStatus() {
        case .available: break
        case .noAccount: out["state"] = "signin"; return out
        default: out["state"] = "off"; return out      // 受限（家长控制、单位管的机）、暂时用不了
        }
        let me = try await mine()
        out["state"] = "ok"
        out["id"] = me.recordName
        out["staff"] = await isStaff()
        out["banned"] = (try? await banned(me)) ?? false
        return out
    }

    private func mine() async throws -> CKRecord.ID {
        if let me { return me }
        let e = era
        let id = try await container.userRecordID()
        if e == era { me = id }
        return id
    }

    /// 是不是开发者：只有 Staff 角色读得到举报，别人读会被拒。
    /// 是了就记着；不是的每回再问（后台刚把她设成 Staff，重开页面就认得，不用退出 App）
    private func isStaff() async -> Bool {
        if staff == true { return true }
        let e = era
        guard (try? await db.records(matching: Forum.query("Flag"), resultsLimit: 1)) != nil else { return false }
        if e == era { staff = true }
        return true
    }

    /// 被禁止发帖了没有。没有这条记录才算没有；查不清（没网这类）的时候，strict 就报错、不放过去
    private func banned(_ me: CKRecord.ID, strict: Bool = false) async throws -> Bool {
        do {
            _ = try await db.record(for: CKRecord.ID(recordName: "ban_" + me.recordName))
            return true
        } catch let e as CKError where e.code == .unknownItem {
            return false
        } catch {
            if strict { throw error }
            return false
        }
    }

    private func name(_ raw: String) async throws -> [String: Any] {
        let n = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).filter { !$0.isNewline })
        guard !n.isEmpty, n.count <= 16 else { throw Refusal(text: String(localized: "昵称需为 1 至 16 个字")) }
        let mod = await isStaff()
        guard Forum.clean(n), mod || !Forum.reserved(n) else { throw Refusal(text: String(localized: "此昵称不可用")) }
        Forum.store.set(n, forKey: "board.nick")
        return ["nick": n]
    }

    // MARK: 看帖

    private static func query(_ type: String, _ p: NSPredicate = NSPredicate(value: true)) -> CKQuery {
        let q = CKQuery(recordType: type, predicate: p)
        q.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        return q
    }

    /// all 公开的帖子；mine 自己发的（公开的和仅开发者可见的）；notes 全部仅开发者可见的、flags 举报（这两样只有开发者能看）
    private func list(_ tab: String, more: String?) async throws -> [String: Any] {
        var records: [CKRecord] = []
        var next: CKQueryOperation.Cursor?
        if let more {
            guard let c = pages[more] else { return ["posts": [Any]()] }
            let got = try await db.records(continuingMatchFrom: c, resultsLimit: 30)
            records = got.matchResults.compactMap { try? $0.1.get() }
            next = got.queryCursor
        } else if tab == "mine" {
            let me = try await mine()
            let by = NSPredicate(format: "creatorUserRecordID == %@", CKRecord.Reference(recordID: me, action: .none))
            for type in ["Post", "Note"] {
                var got = try await db.records(matching: Forum.query(type, by), resultsLimit: 100)
                records += got.matchResults.compactMap { try? $0.1.get() }
                for _ in 0..<9 {      // 两种帖子要合在一起按时间排，不好一页页翻：一口气拿完（一千条封顶）
                    guard let c = got.queryCursor else { break }
                    got = try await db.records(continuingMatchFrom: c, resultsLimit: 100)
                    records += got.matchResults.compactMap { try? $0.1.get() }
                }
            }
            records.sort { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
        } else {
            if tab == "notes" || tab == "flags" { guard await isStaff() else { throw Refusal(text: String(localized: "没有权限执行此操作")) } }
            let got = try await db.records(matching: Forum.query(tab == "notes" ? "Note" : tab == "flags" ? "Flag" : "Post"), resultsLimit: 30)
            records = got.matchResults.compactMap { try? $0.1.get() }
            next = got.queryCursor
        }
        if tab == "all" {
            let gone = Set(Forum.blocked), seen = Set(Forum.hidden)
            records.removeAll { gone.contains($0.creatorUserRecordID?.recordName ?? "") || seen.contains($0.recordID.recordName) }
        }
        var real: [String: CKRecord] = [:]      // 举报：照库里那一帖现在的样子给开发者看，不信举报里记的
        if tab == "flags" {
            let ids = Set(records.compactMap { $0["post"] as? String }.filter { !$0.isEmpty && $0.count <= 255 }).map { CKRecord.ID(recordName: $0) }
            if !ids.isEmpty {
                for (k, v) in try await db.records(for: ids) {
                    switch v {
                    case .success(let p): if p.recordType == "Post" { real[k.recordName] = p }      // 不是一帖的当没有
                    case .failure(let e as CKError) where e.code == .unknownItem: break
                    case .failure(let e): throw e      // 一时读不到（没网）：整页报错重试，不说成帖子没了
                    }
                }
            }
        }
        if let more { pages[more] = nil }      // 都拿到了才扔：中途没网失败了，再点「加载更多」还能接着拿
        var out: [String: Any] = ["posts": records.map { card($0, real: real) }]
        if let next {
            if pages.count > 20 { pages.removeAll() }
            let k = UUID().uuidString
            pages[k] = next
            out["more"] = k
        }
        return out
    }

    /// 一条记录交给网页的样子
    private func card(_ r: CKRecord, real: [String: CKRecord] = [:]) -> [String: Any] {
        let by = r.creatorUserRecordID?.recordName ?? ""
        let mine = by == CKCurrentUserDefaultName || (!by.isEmpty && by == me?.recordName)      // 自己发的，库里回来写的是 __defaultOwner__
        var o: [String: Any] = ["id": r.recordID.recordName, "kind": r.recordType, "mine": mine,
                                "who": mine ? (me?.recordName ?? "") : by,
                                "nick": r["nick"] as? String ?? "", "text": r["text"] as? String ?? "",
                                "at": (r.creationDate ?? .now).timeIntervalSince1970 * 1000]
        let fixer = r.lastModifiedUserRecordID?.recordName ?? ""
        if let s = r["reply"] as? String, !s.isEmpty, fixer != by {      // 回复只认别人（开发者）写上去的：发帖的人自己改的不算
            o["reply"] = s
            o["replied"] = ((r["replied"] as? Date) ?? r.modificationDate ?? .now).timeIntervalSince1970 * 1000
        }
        if r.recordType == "Flag" {      // 举报：被举报的那一帖、那个人、为什么。字和人照那一帖现在的样子；帖子已经没了就只能忽略
            let post = r["post"] as? String ?? ""
            o["post"] = post
            o["about"] = r["about"] as? String ?? "Post"
            o["why"] = r["why"] as? String ?? ""
            if let p = real[post] {
                (o["text"], o["nick"]) = (p["text"] as? String ?? "", p["nick"] as? String ?? "")
                o["whom"] = p.creatorUserRecordID?.recordName ?? ""
            } else {
                o["gone"] = true
                (o["text"], o["nick"], o["whom"]) = ("", "", "")      // 举报里记的字不给看：可能是乱写的
            }
        }
        return o
    }

    // MARK: 发帖、删帖、举报、屏蔽

    private func post(_ raw: String, only: Bool) async throws -> [String: Any] {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Refusal(text: String(localized: "请输入内容")) }
        guard text.count <= Forum.limit else { throw Refusal(text: String(localized: "内容过长，请删减后再发布")) }
        guard Forum.agreed, !Forum.nick.isEmpty else { throw Refusal(text: String(localized: "请先设置昵称")) }
        guard Forum.clean(text) else { throw Refusal(text: String(localized: "内容包含不当用语，请修改后再发布")) }
        guard !posting, Date.now.timeIntervalSince(posted) > 30 else { throw Refusal(text: String(localized: "发布太频繁，请稍后再试")) }
        posting = true
        defer { posting = false }
        let me = try await mine()
        let barred = try await banned(me, strict: true)
        guard !barred else { throw Refusal(text: String(localized: "你已被禁止在反馈区发帖")) }
        let r = CKRecord(recordType: only ? "Note" : "Post")
        r["text"] = text
        r["nick"] = Forum.nick
        let saved = try await db.save(r)
        posted = .now
        return card(saved)
    }

    /// 删帖（自己的；开发者能删别人的）、处理完的举报。已经没了的就当删好了
    private func drop(_ o: [String: Any]) async throws {
        let id = try Forum.id(o)
        do {
            if let type = o["type"] as? String {      // 照举报删的：先看一眼确实是一帖，举报里记的目标不全信
                guard try await db.record(for: id).recordType == type else { throw Refusal(text: String(localized: "操作失败，请稍后重试")) }
            }
            _ = try await db.deleteRecord(withID: id)
        } catch let e as CKError where e.code == .unknownItem {}
    }

    private func flag(_ o: [String: Any]) async throws -> [String: Any] {
        let id = try Forum.id(o)
        _ = try await mine()      // 举报也要登录 iCloud
        let p = try await db.record(for: id)      // 照库里那一帖记：字和发帖的人不信网页传来的，免得开发者照着封错人
        guard p.recordType == "Post" else { throw Refusal(text: String(localized: "操作失败，请稍后重试")) }
        let r = CKRecord(recordType: "Flag")
        r["post"] = id.recordName
        r["about"] = "Post"
        r["text"] = String((p["text"] as? String ?? "").prefix(Forum.limit))
        r["nick"] = String((p["nick"] as? String ?? "").prefix(16))
        r["whom"] = p.creatorUserRecordID?.recordName ?? ""
        r["why"] = String((o["why"] as? String ?? "").prefix(40))
        _ = try await db.save(r)
        Forum.store.set(Array((Forum.hidden + [id.recordName]).suffix(500)), forKey: "board.hidden")
        return [:]
    }

    private func block(_ who: String) -> [String: Any] {
        guard !who.isEmpty, who.count <= 255, who != me?.recordName else { return ["error": String(localized: "操作失败，请稍后重试")] }
        if !Forum.blocked.contains(who) { Forum.store.set(Array((Forum.blocked + [who]).suffix(500)), forKey: "board.blocked") }
        return [:]
    }

    // MARK: 开发者

    /// 回复一帖（写在那一帖上）；写空的就是撤回回复
    private func answer(_ o: [String: Any]) async throws -> [String: Any] {
        let r = try await db.record(for: try Forum.id(o))
        let text = (o["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= Forum.limit else { throw Refusal(text: String(localized: "内容过长，请删减后再发布")) }
        r["reply"] = text.isEmpty ? nil : text
        r["replied"] = text.isEmpty ? nil : Date.now
        return card(try await keep(r, .changedKeys))
    }

    /// 禁止发帖。从举报来的写 post：照那一帖现在的发帖人封，不信举报里记的人
    private func ban(_ o: [String: Any]) async throws -> [String: Any] {
        var who = o["who"] as? String ?? ""
        if let post = o["post"] as? String, !post.isEmpty, post.count <= 255 {
            do {
                let p = try await db.record(for: CKRecord.ID(recordName: post))
                guard p.recordType == "Post" else { throw Refusal(text: String(localized: "操作失败，请稍后重试")) }
                who = p.creatorUserRecordID?.recordName ?? ""
            }
            catch let e as CKError where e.code == .unknownItem { throw Refusal(text: String(localized: "帖子已删除，无法确认发帖人")) }
        }
        guard !who.isEmpty, who.count <= 255, who != CKCurrentUserDefaultName, who != me?.recordName else { throw Refusal(text: String(localized: "操作失败，请稍后重试")) }
        let r = CKRecord(recordType: "Ban", recordID: CKRecord.ID(recordName: "ban_" + who))
        r["who"] = who
        _ = try await keep(r, .allKeys)
        return [:]
    }

    private func keep(_ r: CKRecord, _ policy: CKModifyRecordsOperation.RecordSavePolicy) async throws -> CKRecord {
        let got = try await db.modifyRecords(saving: [r], deleting: [], savePolicy: policy)
        guard let one = got.saveResults[r.recordID] else { throw Refusal(text: String(localized: "操作失败，请稍后重试")) }
        return try one.get()
    }

    // MARK: 小帮手

    private static func id(_ o: [String: Any]) throws -> CKRecord.ID {
        guard let s = o["id"] as? String, !s.isEmpty, s.count <= 255 else { throw Refusal(text: String(localized: "操作失败，请稍后重试")) }
        return CKRecord.ID(recordName: s)
    }

    /// 发帖前挡一下明显不当的字（苹果要求有过滤）；漏掉的靠举报和开发者删
    nonisolated static let foul = ["傻逼", "煞笔", "沙比", "操你", "草泥马", "你妈的", "去死", "约炮", "裸聊", "色情", "赌博", "博彩", "代开发票", "fuck", "shit", "bitch", "porn", "nigger"]
    nonisolated static func clean(_ s: String) -> Bool {
        let l = s.lowercased().filter { !$0.isWhitespace }
        return !foul.contains { l.contains($0) }
    }

    /// 冒充开发者、官方的昵称不给用（开发者自己可以）
    nonisolated static func reserved(_ s: String) -> Bool {
        let l = s.lowercased().filter { !$0.isWhitespace }
        return ["开发者", "官方", "管理员", "客服", "yowo", "developer", "admin", "official"].contains { l.contains($0) }
    }

    static func say(_ e: Error) -> String {
        guard let e = e as? CKError else { return String(localized: "操作失败，请稍后重试") }
        switch e.code {
        case .notAuthenticated: return String(localized: "请先在“设置”中登录 iCloud")
        case .networkUnavailable, .networkFailure: return String(localized: "网络不可用，请稍后重试")
        case .unknownItem: return String(localized: "内容已被删除")
        case .permissionFailure: return String(localized: "没有权限执行此操作")
        case .requestRateLimited, .serviceUnavailable, .zoneBusy: return String(localized: "服务器繁忙，请稍后重试")
        case .badContainer, .missingEntitlement, .badDatabase: return String(localized: "反馈区暂不可用")
        default: return String(localized: "操作失败，请稍后重试")
        }
    }
}
