import CoreLocation
import MapKit
import UserNotifications

/// 到地方提醒：到了（或者离开）某个地方的时候提醒。地方按名字在对方附近找，挑最近的那个；到没到由系统盯着，新家不在后台定位
nonisolated struct NearSpot: Sendable, Equatable {
    var name: String
    var address: String
    var lat: Double
    var lon: Double
    var meters: Double?      // 离对方现在多远
    var shifted = false      // 在内地：地图上的坐标是规定要挪过的那种（GCJ-02），跟手机定位差几百米

    /// 手机定位认的那个点：量远近、系统盯着到没到，都用它。打开导航用的还是上面地图那种
    var fix: CLLocationCoordinate2D { shifted ? NearSpot.unshift(lat, lon) : CLLocationCoordinate2D(latitude: lat, longitude: lon) }

    /// 把挪过的坐标挪回来。只有「往外挪」的算法是公开的：反复试，几次就只差几厘米
    static func unshift(_ lat: Double, _ lon: Double) -> CLLocationCoordinate2D {
        func wave(_ v: Double, _ all: [(k: Double, w: Double)]) -> Double {
            var sum = 0.0
            for one in all { sum += one.k * sin(v * one.w * Double.pi) }
            return sum * 2 / 3
        }
        let near: [(k: Double, w: Double)] = [(20, 6), (20, 2)]
        let north: [(k: Double, w: Double)] = [(20, 1), (40, 1.0 / 3), (160, 1.0 / 12), (320, 1.0 / 30)]
        let east: [(k: Double, w: Double)] = [(20, 1), (40, 1.0 / 3), (150, 1.0 / 12), (300, 1.0 / 30)]
        func off(_ lat: Double, _ lon: Double) -> (Double, Double) {
            let x: Double = lon - 105, y: Double = lat - 35
            let root: Double = sqrt(abs(x)), both: Double = 0.1 * x * y + wave(x, near)
            var a: Double = 2 * x + 3 * y - 100
            a += 0.2 * y * y + 0.2 * root + both + wave(y, north)
            var b: Double = x + 2 * y + 300
            b += 0.1 * x * x + 0.1 * root + both + wave(x, east)
            let axis = 6_378_245.0, e = 0.00669342162296594323, r: Double = lat / 180 * Double.pi
            let m: Double = 1 - e * sin(r) * sin(r)
            let up: Double = axis * (1 - e) / (m * sqrt(m)) * Double.pi, right: Double = axis / sqrt(m) * cos(r) * Double.pi      // 一度有多长
            return (a * 180 / up, b * 180 / right)
        }
        var x = lat, y = lon
        for _ in 0..<4 {
            let d = off(x, y)
            (x, y) = (lat - d.0, lon - d.1)
        }
        return CLLocationCoordinate2D(latitude: x, longitude: y)
    }

    /// 「800 米」「3.2 公里」
    static func far(_ m: Double) -> String { m < 1000 ? "\(Int((m / 10).rounded()) * 10) 米" : String(format: "%.1f 公里", m / 1000) }
}

extension Home {
    /// 按名字找地方：有对方现在的位置就先在附近找、按远近排；没有就按搜到的顺序
    static func findPlaces(_ words: String, near: CLLocation?) async -> [NearSpot] {
        let r = MKLocalSearch.Request()
        r.naturalLanguageQuery = words
        if let near { r.region = MKCoordinateRegion(center: near.coordinate, latitudinalMeters: 30_000, longitudinalMeters: 30_000) }      // 只是让它先找附近的，远处的也会回来
        guard let found = try? await MKLocalSearch(request: r).start() else { return [] }
        let all: [NearSpot] = found.mapItems.map { i in
            let c = i.placemark.coordinate
            var s = NearSpot(name: i.name ?? words, address: i.placemark.title ?? "", lat: c.latitude, lon: c.longitude, shifted: i.placemark.isoCountryCode == "CN")
            s.meters = near.map { $0.distance(from: CLLocation(latitude: s.fix.latitude, longitude: s.fix.longitude)) }
            return s
        }
        return near == nil ? all : all.sorted { ($0.meters ?? 0) < ($1.meters ?? 0) }
    }

    /// 找到的地方能不能直接用：知道对方在哪、最近的那个在五十公里以内才行；不然先问对方是不是这个
    nonisolated static func nearEnough(_ spot: NearSpot) -> Bool { (spot.meters ?? .infinity) <= 50_000 }

    /// 「盒马（文一西路 1 号），离对方现在 800 米」
    nonisolated static func say(_ s: NearSpot) -> String {
        "「\(s.name)」" + (s.address.isEmpty ? "" : "（\(s.address)）") + (s.meters.map { "，离对方现在 " + NearSpot.far($0) } ?? "")
    }

    /// 工具 remind_near
    func remindNear(_ d: [String: Any], for act: String) async -> String {
        let text = (d["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "没写提醒什么" }
        let place = (d["place"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !place.isEmpty else { return "没写是哪个地方" }
        let leaving = d["when"] as? String == "leave"
        let radius = Double(min(max((d["radius"] as? Int) ?? 200, 100), 1000))
        guard Locator.on else { return "对方没开「位置」。到地方提醒要用它：请对方到 设置 → 服务配置 里打开位置" }
        let chat = id, who = speaker ?? mind      // 等对方点允许的时候可能换了对话：先记下
        guard await Locator.shared.ask() else { return "对方没让 Yowo 用位置。请对方到 iPhone 的 设置 → Yowo → 位置 里选「使用 App 期间」" }
        guard Locator.shared.precise else { return "没定：对方只给了大致位置，到没到一个地方系统判断不出来。请对方到 iPhone 的 设置 → Yowo → 位置 里打开「精确位置」" }
        await Notify.ask()
        guard !Task.isCancelled else { return "停下了" }
        guard await Notify.allowed() else { return "对方没允许 Yowo 发通知" }
        let c = UNUserNotificationCenter.current()
        let watching = await c.pendingNotificationRequests().filter { $0.trigger is UNLocationNotificationTrigger }.count
        guard watching < 15 else { return "到地方的提醒已经排了 \(watching) 条，系统同时盯的地方有限。先用 pending 取消几条不用的" }
        let here = await Locator.shared.here()
        let spots = await Home.findPlaces(place, near: here)
        guard let spot = spots.first else { return "没找到「\(place)」这个地方。换个更具体的名字或者地址再试" }
        let others = spots.dropFirst().prefix(2).filter { $0.address != spot.address }.map(Home.say)
        // 拿不准是不是对方说的那个（不知道对方在哪、或者最近的也很远）：先不定，让对方确认
        if d["sure"] as? Bool != true, !Home.nearEnough(spot) {
            return "还没定。" + (here == nil ? "这会儿拿不到对方的位置，" : "附近没有这个地方，") + "搜到的是" + Home.say(spot) + (others.isEmpty ? "" : "；另外还有" + others.joined(separator: "、")) + "。先问对方是不是这个：是，就把 place 写成这个地方的全名或地址、sure 写 true 再定一次；不是，问清楚再找"
        }
        // 找地方花了一会儿：对方这时候点了停下、关了位置，就不定了
        guard !Task.isCancelled else { return "停下了" }
        guard Locator.on else { return "对方把「位置」关了，没有定" }
        let ticket = "later.near." + UUID().uuidString
        let region = CLCircularRegion(center: spot.fix, radius: radius, identifier: ticket)
        region.notifyOnEntry = !leaving
        region.notifyOnExit = leaving
        let n = UNMutableNotificationContent()
        n.title = who?.name ?? String(localized: "提醒")
        let kept = String(text.prefix(200))
        n.body = kept
        n.sound = .default
        n.categoryIdentifier = "remind"      // 长按能点「晚点再提醒」「完成」
        n.userInfo = ["chat": chat.uuidString, "place": spot.name]
        if let who { n.userInfo["ai"] = who.id }
        do { try await c.add(UNNotificationRequest(identifier: ticket, content: n, trigger: UNLocationNotificationTrigger(region: region, repeats: false))) }
        catch { return "没定上：\(error.localizedDescription)" }
        if Task.isCancelled {      // 正好在排的那一下点了停下：撤回来
            c.removePendingNotificationRequests(withIdentifiers: [ticket])
            return "停下了"
        }
        spotFor[act] = ticket
        let edge = leaving ? "对方走出那里 \(Int(radius)) 米以外时" : "对方走进那里 \(Int(radius)) 米以内时"
        let short = kept == text ? "" : "（通知只放得下 200 字，后面的没放进去，跟对方说一声）"
        return "定好了：\(edge)提醒「\(kept)」\(short)。找到的地方是" + Home.say(spot) + (others.isEmpty ? "" : "（附近还有" + others.joined(separator: "、") + "）") + "。把这个地方告诉对方；不是对方说的那个，就用 pending 取消了、问清楚再定。到没到由手机系统判断，不一定一到就响"
    }
}
