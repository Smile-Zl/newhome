import Foundation
import os
import UIKit
import WatchConnectivity

/// 手表那头的新家：手表上说的话、要的东西都从这里进来，回复和今天的事从这里回去。
/// 手机没开着 App 也行：手表发消息来，系统会在后台把 App 叫起来。
/// 消息都是字典——
///   ["ask": 话, "id": 这一问的编号]   → 马上回 ["got": true]；回复好了另发 ["answer": 回复, "for": 编号]（AI 回得慢，等不起一来一回）
///   ["result": 编号]              → ["answer": 回复] 好了 / ["wait": true] 还在回 / [:] 不认识
///   ["today": true]              → ["title": 日期, "items": [[id, kind, time, title, done, late]], "events": 日历给没给, "todos": 提醒事项给没给]
///   ["done": 待办编号, "on": 勾没勾]  → ["ok": 成没成]
///   ["hr": 心率]                  不用回（实时心率，手表上开着才发；0 是关了）
final class Wrist: NSObject, WCSessionDelegate {
    static let shared = Wrist()

    func start() {
        guard WCSession.isSupported() else { return }      // iPad 没有配对手表这回事
        for k in ["wrist.hr", "wrist.hr.at"] { UserDefaults.standard.removeObject(forKey: k) }      // 早先存过盘的：清掉
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    // MARK: 实时心率

    /// 手表刚发来的一个数。只放在内存里：不存盘、不进备份，App 一关就没了
    nonisolated struct Beat: Sendable, Equatable {
        var bpm: Int
        var at: Date      // 手机收到的时候（不用手表报的时间：两边的钟可能差着）
    }

    nonisolated private static let beat = OSAllocatedUnfairLock<Beat?>(initialState: nil)
    nonisolated static var heart: Beat? { beat.withLock { $0 } }

    /// 给 AI 看的一句：手表正在实时测的话，现在多少。一分半没来新的就不算「现在」
    nonisolated static func heartNow(_ now: Date = .now) -> String? {
        guard let h = heart else { return nil }
        let ago = now.timeIntervalSince(h.at)
        guard ago > -5, ago < 90 else { return nil }
        return "手表实时心率：\(h.bpm) 次/分（\(ago < 10 ? "刚刚" : "\(Int(ago)) 秒前")）"
    }

    /// 记一个数。0：手表上关了，马上清掉；不像心率的数不记
    nonisolated static func keep(heart bpm: Int, at: Date = .now) {
        if bpm == 0 { beat.withLock { $0 = nil }; return }
        guard (25...250).contains(bpm) else { return }
        beat.withLock { $0 = Beat(bpm: bpm, at: at) }
    }

    // MARK: 手表上问的话

    private var working: Set<String> = []
    private var answers: [(id: String, text: String, ok: Bool)] = []      // 最近几问的回复：手表没收到可以再来要

    /// 接一问：马上说收到，回复好了再发过去。同一个编号再来一次不会问第二遍
    func take(_ ask: String, id: String) -> [String: Any] {
        if let a = answers.first(where: { $0.id == id && $0.ok }) { return ["answer": a.text] }
        answers.removeAll { $0.id == id }      // 上回没答成的（没网、密钥不对）：再来就是要重问
        guard !working.contains(id) else { return ["got": true] }
        working.insert(id)
        let lease = Lease("wrist.ask")      // 后台被叫起来的：多要一点时间把这一问回完。时间到了马上还（不还系统会把 App 关掉），下次醒来接着答
        Task {
            let said = await Home.shared?.askAside(ask), raw = said?.whole ?? String(localized: "请先在 iPhone 上打开一次 Yowo")
            let a = String(Wrist.flat(Home.shared?.look.act == "hide" ? Call.mute(raw) : raw).prefix(4000))
            working.remove(id)
            answers.append((id, a, said?.ok == true))
            if answers.count > 5 { answers.removeFirst() }
            let s = WCSession.default
            if s.isReachable {
                s.sendMessage(["answer": a, "for": id], replyHandler: nil, errorHandler: { @Sendable _ in
                    WCSession.default.transferUserInfo(["answer": a, "for": id])      // 没送到：排队，连上了再送
                })
            } else if s.activationState == .activated {
                s.transferUserInfo(["answer": a, "for": id])
            }
            lease.end()
        }
        return ["got": true]
    }

    func result(_ id: String) -> [String: Any] {
        if let a = answers.first(where: { $0.id == id }) { return ["answer": a.text] }
        return working.contains(id) ? ["wait": true] : [:]
    }

    /// 手表上只显示平常的字：星号、井号、代码围栏去掉，公式写成读得懂的，一行还是一行
    nonisolated static func flat(_ s: String) -> String {
        let all = Home.plain(s)
        var out: [String] = []
        for line in (all.contains("$") || all.contains("\\") ? Inline.spoken(all) : all).components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if Piece.fenced(t) { continue }
            let words = Past.plain(t)
            if words.isEmpty, out.last?.isEmpty ?? true { continue }      // 空行最多留一行
            out.append((t.hasPrefix("- ") || t.hasPrefix("* ") ? "• " : "") + words)
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 今天的一件事，变成能传给手表的样子
    nonisolated static func pack(_ i: TodayItem, stamp: String) -> [String: Any] {
        ["id": i.id, "kind": i.kind == .event ? "event" : i.kind == .todo ? "todo" : "remind", "time": stamp, "title": String(i.title.prefix(100)), "done": i.done, "late": i.late]
    }

    // MARK: 手表来的

    nonisolated func session(_ s: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {}
    nonisolated func sessionDidBecomeInactive(_ s: WCSession) {}
    nonisolated func sessionDidDeactivate(_ s: WCSession) { s.activate() }      // 换了一块表：重新接上

    nonisolated func sessionReachabilityDidChange(_ s: WCSession) {
        if !s.isReachable { Wrist.keep(heart: 0) }      // 手表走远了、表上的新家退了：不再有「现在」的心率
    }

    /// 不用回的：实时心率
    nonisolated func session(_ s: WCSession, didReceiveMessage m: [String: Any]) {
        if let bpm = m["hr"] as? Int { Wrist.keep(heart: bpm) }
    }

    /// 要回的：问话、要回复、今天的事、勾待办
    nonisolated func session(_ s: WCSession, didReceiveMessage m: [String: Any], replyHandler reply: @escaping ([String: Any]) -> Void) {
        nonisolated(unsafe) let reply = reply      // 系统给的回调，只回一次
        if let ask = m["ask"] as? String {
            let id = m["id"] as? String ?? UUID().uuidString
            Task { @MainActor in reply(Wrist.shared.take(ask, id: id)) }
        } else if let id = m["result"] as? String {
            Task { @MainActor in reply(Wrist.shared.result(id)) }
        } else if m["today"] != nil {
            let kept = m["kept"] as? [String] ?? []
            Task { @MainActor in
                let now = Date.now, items = await Today.all(now)      // 标题跟列表是同一天的：正好跨零点也不错开
                let title = now.formatted(.dateTime.locale(.shown).month().day().weekday(.wide))
                reply(["title": title, "items": items.prefix(60).map { Wrist.pack($0, stamp: Today.stamp($0)) }, "events": Today.canSeeEvents, "todos": Today.canSeeTodos, "still": kept.filter { Today.isDone($0) }])
            }
        } else if let id = m["done"] as? String {
            let on = m["on"] as? Bool ?? true
            Task { @MainActor in reply(["ok": Today.setDone(id, on)]) }
        } else {
            reply([:])
        }
    }
}
