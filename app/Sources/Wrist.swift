import Foundation
import WatchConnectivity

/// 手表那头的新家：手表上说的话、要的东西都从这里进来，回复和今天的事从这里回去。
/// 手机没开着 App 也行：手表发消息来，系统会在后台把 App 叫起来。
/// 消息都是字典——
///   ["ask": 话]                 → ["answer": 回复]
///   ["today": true]             → ["title": 日期, "items": [[id, kind, time, title, done, late]]]
///   ["done": 待办编号, "on": 勾没勾] → ["ok": 成没成]
///   ["hr": 心率, "at": 时间戳]    不用回（实时心率，手表上开着才发）
final class Wrist: NSObject, WCSessionDelegate {
    static let shared = Wrist()

    func start() {
        guard WCSession.isSupported() else { return }      // iPad 没有配对手表这回事
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// 手表刚发来的实时心率：多少、什么时候。两分钟以前的不算「现在」
    nonisolated static var heart: (bpm: Int, at: Date)? {
        let d = UserDefaults.standard
        let at = d.double(forKey: "wrist.hr.at"), bpm = d.integer(forKey: "wrist.hr")
        guard bpm > 0, at > 0 else { return nil }
        return (bpm, Date(timeIntervalSince1970: at))
    }

    /// 给 AI 看的一句：手表正在实时测的话，现在多少
    nonisolated static func heartNow(_ now: Date = .now) -> String? {
        guard let h = heart, now.timeIntervalSince(h.at) < 120 else { return nil }
        let ago = Int(now.timeIntervalSince(h.at))
        return "手表实时心率：\(h.bpm) 次/分（\(ago < 10 ? "刚刚" : "\(ago) 秒前")）"
    }

    nonisolated static func keep(heart bpm: Int, at: Double) {
        guard (25...250).contains(bpm) else { return }      // 不像心率的数不记
        UserDefaults.standard.set(bpm, forKey: "wrist.hr")
        UserDefaults.standard.set(at, forKey: "wrist.hr.at")
    }

    /// 今天的一件事，变成能传给手表的样子
    nonisolated static func pack(_ i: TodayItem, stamp: String) -> [String: Any] {
        ["id": i.id, "kind": i.kind == .event ? "event" : i.kind == .todo ? "todo" : "remind", "time": stamp, "title": i.title, "done": i.done, "late": i.late]
    }

    // MARK: 手表来的

    nonisolated func session(_ s: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {}
    nonisolated func sessionDidBecomeInactive(_ s: WCSession) {}
    nonisolated func sessionDidDeactivate(_ s: WCSession) { s.activate() }      // 换了一块表：重新接上

    /// 不用回的：实时心率
    nonisolated func session(_ s: WCSession, didReceiveMessage m: [String: Any]) {
        if let bpm = m["hr"] as? Int { Wrist.keep(heart: bpm, at: m["at"] as? Double ?? Date.now.timeIntervalSince1970) }
    }

    /// 要回的：问话、今天的事、勾待办
    nonisolated func session(_ s: WCSession, didReceiveMessage m: [String: Any], replyHandler reply: @escaping ([String: Any]) -> Void) {
        nonisolated(unsafe) let reply = reply      // 系统给的回调，只回一次
        if let ask = m["ask"] as? String {
            Task { @MainActor in
                let answer = await Home.shared?.askAside(ask) ?? "请先在 iPhone 上打开一次新家"
                reply(["answer": String(answer.prefix(4000))])
            }
        } else if m["today"] != nil {
            Task { @MainActor in
                let items = await Today.all()
                let title = Date.now.formatted(.dateTime.locale(Locale(identifier: "zh_CN")).month().day().weekday(.wide))
                reply(["title": title, "items": items.prefix(30).map { Wrist.pack($0, stamp: Today.stamp($0)) }, "allowed": Today.canSeeEvents || Today.canSeeTodos])
            }
        } else if let id = m["done"] as? String {
            let on = m["on"] as? Bool ?? true
            Task { @MainActor in reply(["ok": Today.setDone(id, on)]) }
        } else {
            reply([:])
        }
    }
}
