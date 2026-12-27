import AVFoundation
import MapKit
import SwiftUI

/// 认得的 App 怎么打开：各家自己的网址开头。没列的用网页、或者对方自己建的快捷指令
nonisolated enum Door {
    static let apps: [(names: [String], link: String)] = [
        (["微信扫一扫"], "weixin://scanqrcode"), (["微信", "wechat"], "weixin://"),
        (["支付宝扫一扫", "支付宝扫码"], "alipays://platformapi/startapp?saId=10000007"), (["支付宝付款码", "付款码"], "alipays://platformapi/startapp?saId=20000056"),
        (["支付宝乘车码", "乘车码"], "alipays://platformapi/startapp?saId=200011235"), (["支付宝", "alipay"], "alipays://"),
        (["qq"], "mqq://"), (["企业微信"], "wxwork://"), (["钉钉"], "dingtalk://"), (["飞书"], "feishu://"),
        (["淘宝"], "taobao://"), (["天猫"], "tmall://"), (["京东"], "openapp.jdmobile://"), (["拼多多"], "pinduoduo://"), (["闲鱼"], "fleamarket://"),
        (["美团"], "imeituan://"), (["大众点评", "点评"], "dianping://"), (["饿了么"], "eleme://"), (["盒马"], "wdkhema://"),
        (["滴滴", "滴滴出行"], "diditaxi://"), (["高德", "高德地图"], "iosamap://"), (["百度地图"], "baidumap://"), (["12306", "铁路12306"], "cn.12306://"), (["携程"], "ctrip://"), (["飞猪"], "taobaotravel://"),
        (["抖音"], "snssdk1128://"), (["快手"], "kwai://"), (["小红书"], "xhsdiscover://"), (["微博"], "sinaweibo://"), (["知乎"], "zhihu://"), (["哔哩哔哩", "b站", "bilibili"], "bilibili://"), (["豆瓣"], "douban://"),
        (["网易云音乐", "网易云"], "orpheus://"), (["qq音乐"], "qqmusic://"), (["酷狗", "酷狗音乐"], "kugouURL://"), (["spotify"], "spotify://"), (["音乐", "apple music", "music"], "music://"),
        (["youtube"], "youtube://"), (["instagram", "ins"], "instagram://"), (["x", "推特", "twitter"], "twitter://"), (["whatsapp"], "whatsapp://"), (["telegram"], "tg://"), (["google 地图", "google maps", "谷歌地图"], "comgooglemaps://"), (["gmail"], "googlegmail://"),
        (["地图", "苹果地图", "maps", "apple maps"], "maps://"), (["日历", "calendar"], "calshow://"), (["提醒事项", "reminders"], "x-apple-reminderkit://"), (["备忘录", "notes"], "mobilenotes://"), (["邮件", "mail"], "message://"), (["信息", "短信", "messages"], "sms://"), (["快捷指令", "shortcuts"], "shortcuts://"), (["app store", "应用商店"], "itms-apps://itunes.apple.com"),
        (["健康", "health"], "x-apple-health://"), (["文件", "files"], "shareddocuments://"), (["播客", "podcasts"], "podcasts://"), (["图书", "books", "apple books"], "ibooks://"), (["钱包", "wallet"], "shoebox://"), (["facetime"], "facetime://"),
    ]

    static func link(_ name: String) -> String? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        func tidy(_ s: String) -> String { s.replacingOccurrences(of: " ", with: "") }
        return apps.first { $0.names.contains { tidy($0) == tidy(n) } }?.link
    }

    /// 网页只认 https；别的开头能直接动别的 App，不让 AI 自己拼
    static func web(_ raw: String) -> String? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let c = URLComponents(string: t.contains("://") ? t : "https://" + t), c.scheme?.lowercased() == "https", c.host?.contains(".") == true, c.user == nil else { return nil }
        return c.string
    }

    /// 运行快捷指令，跑完回到 Yowo
    static func shortcut(_ name: String, _ input: String) -> String? {
        var c = URLComponents()
        (c.scheme, c.host, c.path) = ("shortcuts", "x-callback-url", "/run-shortcut")
        c.queryItems = [URLQueryItem(name: "name", value: name)] + (input.isEmpty ? [] : [URLQueryItem(name: "input", value: "text"), URLQueryItem(name: "text", value: input)])
            + ["x-success", "x-cancel", "x-error"].map { URLQueryItem(name: $0, value: "newhome://back") }
        return c.string?.replacingOccurrences(of: "+", with: "%2B")
    }

    /// 去某个地方：苹果地图、高德、百度各自的写法。坐标是国内地图通用的那种
    static func route(_ s: NearSpot, by: String, app: String, from: NearSpot? = nil) -> String? {
        var c = URLComponents()
        let at = "\(s.lat),\(s.lon)", ways = ["drive", "transit", "walk", "ride"]
        let way = ways.firstIndex(of: by) ?? 0
        func items(_ all: [(String, String)]) -> [URLQueryItem] { all.map { URLQueryItem(name: $0.0, value: $0.1) } }
        switch app {
        case "amap":
            (c.scheme, c.host) = ("iosamap", "path")
            c.queryItems = items([("sourceApplication", "Yowo"), ("dname", s.name), ("dlat", "\(s.lat)"), ("dlon", "\(s.lon)"), ("dev", "0"), ("t", "\(way)")])
            if let f = from { c.queryItems? += items([("sname", f.name), ("slat", "\(f.lat)"), ("slon", "\(f.lon)")]) }
        case "baidu":
            (c.scheme, c.host, c.path) = ("baidumap", "map", "/direction")
            c.queryItems = items([("destination", "name:\(s.name)|latlng:\(at)"), ("coord_type", "gcj02"), ("mode", ["driving", "transit", "walking", "riding"][way]), ("src", "ios.newhome.yowo")])
            if let f = from { c.queryItems? += items([("origin", "name:\(f.name)|latlng:\(f.lat),\(f.lon)")]) }
        default:
            (c.scheme, c.host, c.path) = ("https", "maps.apple.com", "/")
            c.queryItems = items([("daddr", at), ("q", s.name), ("dirflg", ["d", "r", "w", "b"][way])])
            if let f = from { c.queryItems? += items([("saddr", "\(f.lat),\(f.lon)")]) }
        }
        return c.string
    }
}

extension Home {
    private static let away = "对方这会儿没开着 Yowo，打不开。等对方回来再做"

    /// 工具 open_app：打开别的 App、网页，运行快捷指令；要带过去的话先替对方复制好
    func openApp(_ d: [String: Any]) async -> String {
        let name = (d["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines), run = (d["shortcut"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let page = (d["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines), copy = d["copy"] as? String ?? ""
        guard UIApplication.shared.applicationState == .active else { return Home.away }
        let link: String, what: String
        if !run.isEmpty {
            guard let l = Door.shortcut(run, d["input"] as? String ?? "") else { return "快捷指令的名字不对" }
            (link, what) = (l, "让「快捷指令」去运行「\(run)」了。名字对不上的话那边会提示，跑得怎样这边看不到")
        } else if !page.isEmpty {
            guard let l = Door.web(page) else { return "url 只能写网页地址（https 开头）" }
            (link, what) = (l, "打开了网页")
        } else {
            guard let l = Door.link(name) else { return name.isEmpty ? "没写打开什么" : "不知道「\(name)」怎么打开。可以请对方在「快捷指令」App 里建一个「打开 App」的快捷指令，以后写 shortcut 就能运行它" }
            (link, what) = (l, "打开了「\(name)」")
        }
        if !copy.isEmpty { UIPasteboard.general.string = copy }
        guard await People.open(link) else { return (run.isEmpty ? "没打开，手机上可能没装「\(name.isEmpty ? page : name)」" : "没打开「快捷指令」") + (copy.isEmpty ? "" : "。要带过去的话已经复制好了") }
        return what + (copy.isEmpty ? "" : "，要说的话已经复制好，对方粘贴就行")
    }

    /// 工具 maps：找附近的地方、打开导航
    func maps(_ d: [String: Any], for act: String = "") async -> String {
        if d["action"] as? String == "go", gripsOff.contains(.openApps) { return "「打开别的 App 和快捷指令」关着，导航打不开。对方想要就先用 set_switch 打开" }
        if tainted, Locator.shared.usable {
            let asked = ["place", "near", "from"].compactMap { d[$0] as? String }.filter { !$0.isEmpty }.map { String($0.prefix(40)) }.joined(separator: "、")
            guard await sure(String(localized: "读取网页后，AI 请求根据你当前的位置查找：「\(asked)」")) else { return "对方没让找" }
        }
        let place = (d["place"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !place.isEmpty else { return "没写找什么地方" }
        let around = (d["near"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let go = d["action"] as? String == "go"
        var from: CLLocation?, base = ""
        var start: NearSpot?
        let leave = go || d["action"] as? String == "time" ? (d["from"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : ""
        if !leave.isEmpty {      // 从别处出发：先找起点，去的地方在起点附近找（人在北京问上海站去人民广场，不能找成北京的）
            var mine: CLLocation?
            if Locator.shared.usable { mine = await Locator.shared.here() }
            guard let s = await Home.findPlaces(leave, near: mine).first else { return "没找到起点「\(leave)」，写得具体一点、带上城市再试" }
            guard !Task.isCancelled else { return "停下了" }
            start = s
        }
        if !around.isEmpty {
            var mine: CLLocation?
            if Locator.shared.usable { mine = await Locator.shared.here() }
            guard let s = await Home.findPlaces(around, near: mine).first else { return "没找到「\(around)」这个地方" }
            (from, base) = (CLLocation(latitude: s.fix.latitude, longitude: s.fix.longitude), "「\(s.name)」")
        } else if let s = start {
            (from, base) = (CLLocation(latitude: s.fix.latitude, longitude: s.fix.longitude), "「\(s.name)」")
        } else if Locator.shared.usable {
            from = await Locator.shared.here()
            base = "对方现在"
        }
        guard !Task.isCancelled else { return "停下了" }
        let spots = await Home.findPlaces(place, near: from)
        guard !Task.isCancelled else { return "停下了" }
        guard let first = spots.first else { return "没找到「\(place)」。换个说法、写上城市再试" + (from == nil ? "；对方没开位置，也可以问对方在哪儿，写进 near" : "") }
        let line = { (s: NearSpot) in s.name + (s.address.isEmpty ? "" : "，" + s.address) + (s.meters.map { "，离\(base) " + NearSpot.far($0) } ?? "") }
        if d["action"] as? String == "time" {
            guard start != nil || Locator.shared.usable else { return "没算：不知道从哪儿出发。问一下对方，写进 from" }
            let way = d["by"] as? String ?? "drive", said = await Home.travel(first, from: start, by: way)
            if said.hasPrefix("路程："), !act.isEmpty { roadFor[act] = Door.route(first, by: way, app: "apple", from: start) }
            return said
        }
        guard go else {
            return "〔地图上搜到的，没有评价和营业时间〕\n" + spots.prefix(8).map { "- " + line($0) }.joined(separator: "\n") + (from == nil ? "\n（不知道对方在哪，没按远近排。要按远近找，请对方打开位置，或者问了写进 near）" : "")
        }
        guard UIApplication.shared.applicationState == .active else { return Home.away }
        let by = d["by"] as? String ?? "drive", app = d["app"] as? String ?? "apple"
        var begin = ""
        if let s = start { begin = "从\(s.name)" + (s.address.isEmpty ? "" : "（\(s.address)）") + "出发，" }
        let near = spots.dropFirst().prefix(3).map(line).joined(separator: "；")
        let others = near.isEmpty ? "" : "。名字像的还有：" + near
        // 说的那家没装：退回苹果地图
        for a in app == "apple" ? ["apple"] : [app, "apple"] {
            if let l = Door.route(first, by: by, app: a, from: start), await People.open(l) {
                let map = ["amap": "高德地图", "baidu": "百度地图"][a] ?? "苹果地图", swapped = a == app ? "" : "（对方没装说的那个）"
                return "在\(map)\(swapped)里打开了路线，点开始就走。\(begin)去的是\(line(first))\(others)"
            }
        }
        return "没打开地图"
    }

    /// 工具 device：手电筒、屏幕亮度、电量
    func device(_ d: [String: Any]) async -> String {
        let value = ((d["value"] as? Double) ?? Double(d["value"] as? String ?? "")).flatMap { $0.isFinite ? $0 : nil }
        switch d["action"] as? String ?? "" {
        case "torch_on", "torch_off":
            let on = d["action"] as? String == "torch_on"
            guard let c = AVCaptureDevice.default(for: .video), c.hasTorch, c.isTorchAvailable else { return "这台设备没有手电筒，或者这会儿用不了" }
            do {
                try c.lockForConfiguration()
                defer { c.unlockForConfiguration() }
                if on { try c.setTorchModeOn(level: Float(min(max(value ?? 100, 10), 100) / 100)) } else { c.torchMode = .off }
                return on ? "手电筒开了" : "手电筒关了"
            } catch { return "没开成：\(error.localizedDescription)" }
        case "brightness":
            guard let screen = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.screen }).first else { return Home.away }
            let was = Int((screen.brightness * 100).rounded())
            guard let value else { return "屏幕亮度现在是 \(was)%" }
            screen.brightness = min(max(value, 1), 100) / 100
            return "屏幕亮度从 \(was)% 调到了 \(Int(min(max(value, 1), 100)))%。开着自动亮度的话，手机过一会儿可能自己再变"
        case "battery":
            UIDevice.current.isBatteryMonitoringEnabled = true
            let l = UIDevice.current.batteryLevel, s = UIDevice.current.batteryState
            guard l >= 0 else { return "看不到电量" }
            return "电量 \(Int((l * 100).rounded()))%" + (s == .charging ? "，在充电" : s == .full ? "，充满了" : "") + (ProcessInfo.processInfo.isLowPowerModeEnabled ? "，开着低电量模式" : "")
        default: return "action 只能是 torch_on、torch_off、brightness、battery"
        }
    }
}
