import CloudKit
import Foundation

/// 同步连的那一头。真的是 iCloud（SyncCloud），测试里换成内存里的假的
nonisolated protocol SyncWire: Sendable {
    /// 现在登着谁（只拿来认换没换账户），顺便把自己的区建好
    func ready(fresh: Bool) async throws -> String
    /// 从上回那儿往后有什么新的。more：还没给完
    func changes(since token: Data?) async throws -> (ops: [Sync.Op], token: Data?, more: Bool)
    /// 传上去。回：哪几条已经在上面了（名字）
    func put(_ ops: [Sync.Op]) async throws -> Set<String>
    /// 删掉旧的。回：哪几条确实没了
    func drop(_ names: [String]) async throws -> Set<String>
    /// 传几个文件。回：哪几个已经在上面了
    func rise(_ files: [String: URL]) async throws -> Set<String>
    /// 取几个文件，放到临时的地方。上面还没有的不在里面
    func fetch(_ names: [String]) async throws -> [String: URL]
}

nonisolated extension Sync {
    /// 停在哪儿、为什么（设置里照着写）
    enum Snag: String, Error, Sendable, Equatable {
        case signedOut      // 没登录 iCloud
        case account        // 换了 Apple 账户
        case full           // iCloud 满了
        case offline        // 没网、苹果那边忙：等会儿自己再来
        case gone           // 对方在系统设置里把 iCloud 上的删了
        case restored       // 换回了备份
        case update         // 别的设备用的是更新的版本
        case stale          // 收到哪儿了那个记号过期了：从头收一遍
        case broken         // 别的
    }
}

/// 对方自己的 iCloud 私有库，对话一个区、记忆一个区。什么时候收、什么时候发由我们定，不用苹果的自动那套：进度要跟内容一起提交
nonisolated struct SyncCloud: SyncWire {
    let zone: CKRecordZone.ID
    private static let fields = ["v", "k", "i", "c", "g", "t", "n", "d", "p", "m", "h", "b", "a"]      // 不写 f：收的时候不把图和录音一起拖下来，要哪个再取
    static let heavy = 400_000      // 一条记录最多一兆，字太多的另放一个文件

    private let box: CKContainer
    private var db: CKDatabase { box.privateCloudDatabase }
    init(_ name: String = "Chats") {
        box = CKContainer(identifier: "iCloud.app.newhome")
        zone = CKRecordZone.ID(zoneName: name, ownerName: CKCurrentUserDefaultName)
    }

    func ready(fresh: Bool) async throws -> String {
        do {
            guard try await box.accountStatus() == .available else { throw Sync.Snag.signedOut }
            let me = try await box.userRecordID().recordName
            if fresh { _ = try await db.save(CKRecordZone(zoneID: zone)) }
            return me
        } catch { throw SyncCloud.why(error) }
    }

    func changes(since token: Data?) async throws -> (ops: [Sync.Op], token: Data?, more: Bool) {
        do {
            let from = try token.flatMap { try NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: $0) }
            let r = try await db.recordZoneChanges(inZoneWith: zone, since: from, desiredKeys: SyncCloud.fields)
            var ops: [Sync.Op] = []
            for (id, one) in r.modificationResultsByID {
                let rec: CKRecord
                switch one {
                case .success(let m): rec = m.record
                case .failure:      // 有一条没拿到：单独再要一回，还不行就这一批都不算，不跳过去
                    do { rec = try await db.record(for: id) } catch { if (error as? CKError)?.code == .unknownItem { continue }; throw error }
                }
                if rec.recordType == "Op" { ops.append(try SyncCloud.read(rec)) }
            }
            return (ops, try NSKeyedArchiver.archivedData(withRootObject: r.changeToken, requiringSecureCoding: true), r.moreComing)
        } catch { throw SyncCloud.why(error) }
    }

    func put(_ ops: [Sync.Op]) async throws -> Set<String> {
        guard !ops.isEmpty else { return [] }
        var spare: [URL] = []
        defer { for u in spare { try? FileManager.default.removeItem(at: u) } }
        let all = try ops.map { try SyncCloud.write($0, zone, &spare) }
        do {
            let r = try await db.modifyRecords(saving: all, deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: false)
            var kept = Set<String>(), worst: Error?
            for (id, one) in r.saveResults {
                switch one {
                case .success: kept.insert(id.recordName)
                case .failure(let e):
                    if (e as? CKError)?.code == .serverRecordChanged { kept.insert(id.recordName) } else { worst = e }      // 上面已经有这一条了：上回传成了，只是没听见回话。同名的一定同样
                }
            }
            if let worst, kept.isEmpty { throw worst }
            return kept
        } catch {
            if (error as? CKError)?.code == .limitExceeded, ops.count > 1 {      // 一批太大：对半分
                let half = ops.count / 2
                let a = try await put(Array(ops[..<half])), b = try await put(Array(ops[half...]))
                return a.union(b)
            }
            throw SyncCloud.why(error)
        }
    }

    func drop(_ names: [String]) async throws -> Set<String> {
        guard !names.isEmpty else { return [] }
        do {
            let r = try await db.modifyRecords(saving: [], deleting: names.map { CKRecord.ID(recordName: $0, zoneID: zone) }, savePolicy: .ifServerRecordUnchanged, atomically: false)
            return Set(r.deleteResults.compactMap { id, one in
                switch one {
                case .success: return id.recordName
                case .failure(let e): return (e as? CKError)?.code == .unknownItem ? id.recordName : nil      // 本来就没有
                }
            })
        } catch { throw SyncCloud.why(error) }
    }

    func rise(_ files: [String: URL]) async throws -> Set<String> {
        let all = files.map { name, file in
            let r = CKRecord(recordType: "Blob", recordID: CKRecord.ID(recordName: "F" + name, zoneID: zone))
            r["f"] = CKAsset(fileURL: file)
            return r
        }
        do {
            let r = try await db.modifyRecords(saving: all, deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: false)
            var kept = Set<String>()
            for (id, one) in r.saveResults {
                switch one {
                case .success: kept.insert(String(id.recordName.dropFirst()))
                case .failure(let e):
                    if (e as? CKError)?.code == .serverRecordChanged { kept.insert(String(id.recordName.dropFirst())) }      // 已经有了
                    else if [.full, .signedOut, .offline, .gone].contains(SyncCloud.why(e)) { throw e }      // 不是这一张的事：这一趟都停
                }
            }
            return kept
        } catch { throw SyncCloud.why(error) }
    }

    func fetch(_ names: [String]) async throws -> [String: URL] {
        do {
            let r = try await db.records(for: names.map { CKRecord.ID(recordName: "F" + $0, zoneID: zone) }, desiredKeys: ["f"])
            var out: [String: URL] = [:]
            for (id, one) in r { if case .success(let rec) = one, let u = (rec["f"] as? CKAsset)?.fileURL { out[String(id.recordName.dropFirst())] = u } }
            return out
        } catch { throw SyncCloud.why(error) }
    }

    // MARK: 一条记录

    /// 编号、时间戳明着写（里面没有内容），说了什么放在加密的那一格
    private static func write(_ o: Sync.Op, _ zone: CKRecordZone.ID, _ spare: inout [URL]) throws -> CKRecord {
        let r = CKRecord(recordType: "Op", recordID: CKRecord.ID(recordName: o.name, zoneID: zone))
        r["v"] = Sync.version
        (r["k"], r["i"], r["c"]) = (o.kind.rawValue, o.id.uuidString, o.chat.uuidString)
        r["g"] = o.tag
        (r["t"], r["n"], r["d"], r["m"]) = (o.stamp, o.born, o.dead ? 1 : 0, o.mid ? 1 : 0)
        (r["p"], r["h"]) = (o.parent?.uuidString, o.veil)
        if o.body.utf8.count > heavy {
            let u = FileManager.default.temporaryDirectory.appending(path: "sync-" + UUID().uuidString)
            try Data(o.body.utf8).write(to: u)
            spare.append(u)
            r["a"] = CKAsset(fileURL: u)
        } else if !o.body.isEmpty { r.encryptedValues["b"] = o.body }
        return r
    }

    private static func read(_ r: CKRecord) throws -> Sync.Op {
        guard let v = r["v"] as? Int, v <= Sync.version else { throw Sync.Snag.update }
        guard let k = (r["k"] as? String).flatMap(Sync.Kind.init), let i = (r["i"] as? String).flatMap(UUID.init(uuidString:)), let c = (r["c"] as? String).flatMap(UUID.init(uuidString:)),
              let g = r["g"] as? String, let t = r["t"] as? String, let n = r["n"] as? String else { throw Sync.Snag.broken }
        var o = Sync.Op(kind: k, chat: c, id: i, tag: g, stamp: t, born: n, dead: r["d"] as? Int == 1, veil: r["h"] as? Int ?? 0, parent: (r["p"] as? String).flatMap(UUID.init(uuidString:)), mid: r["m"] as? Int == 1)
        if let b = r.encryptedValues["b"] as? String { o.body = b }
        else if let u = (r["a"] as? CKAsset)?.fileURL { o.body = String(decoding: try Data(contentsOf: u), as: UTF8.self) }
        guard o.dead || !o.body.isEmpty else { throw Sync.Snag.broken }      // 该有内容却没有：不当成空的收下
        return o
    }

    // MARK: 出了什么事

    static func why(_ e: Error) -> Sync.Snag {
        if let s = e as? Sync.Snag { return s }
        guard let c = e as? CKError else { return e is URLError ? .offline : .broken }
        switch c.code {
        case .notAuthenticated, .accountTemporarilyUnavailable: return .signedOut
        case .quotaExceeded: return .full
        case .networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited, .zoneBusy, .operationCancelled, .serverResponseLost: return .offline
        case .userDeletedZone, .zoneNotFound: return .gone
        case .changeTokenExpired: return .stale
        case .partialFailure: return (c.partialErrorsByItemID?.values.first).map(why) ?? .broken
        default: return .broken
        }
    }
}
