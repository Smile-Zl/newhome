import CoreLocation
import Foundation

/// 天气：用 Open-Meteo（免费、不用密钥）。只把地名发给它和苹果的地图查经纬度，不用定位、不发她在哪
nonisolated enum Sky {
    nonisolated struct Place: Equatable, Sendable { var name: String; var lat: Double; var lon: Double; var tz: String? = nil; var land: String? = nil }      // tz：那里的时区，手机所在的地方不写。land：国家代码

    /// WMO 天气代码 → 中文
    static func words(_ code: Int) -> String {
        switch code {
        case 0: String(localized: "晴")
        case 1: String(localized: "大致晴朗")
        case 2: String(localized: "多云")
        case 3: String(localized: "阴")
        case 45, 48: String(localized: "雾")
        case 51, 53, 55: String(localized: "毛毛雨")
        case 56, 57: String(localized: "冻毛毛雨")
        case 61: String(localized: "小雨")
        case 63: String(localized: "中雨")
        case 65: String(localized: "大雨")
        case 66, 67: String(localized: "冻雨")
        case 71: String(localized: "小雪")
        case 73: String(localized: "中雪")
        case 75: String(localized: "大雪")
        case 77: String(localized: "米雪")
        case 80, 81: String(localized: "阵雨")
        case 82: String(localized: "强阵雨")
        case 85, 86: String(localized: "阵雪")
        case 95: String(localized: "雷阵雨")
        case 96, 99: String(localized: "雷阵雨伴冰雹")
        default: String(localized: "未知")
        }
    }

    static func get(_ url: URL) async throws -> [String: Any] {
        var r = URLRequest(url: url)
        r.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: r)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw URLError(.badServerResponse) }
        return d
    }

    /// 地名跟着界面的语言写
    private static var tongue: String { Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true ? "en" : "zh" }

    /// 按名字找地方，第一个最像。
    /// 苹果的地图认得中文名、区县、国外的城市；Open-Meteo 的地名库只认英文名、拼音和一部分中文名：拿「东京」去查是镇江的一个村，「伦敦」是加拿大的。
    /// 所以 en（英文名或拼音）、country（两个字母）写了就两边都查，对得上用苹果那个（细到区县），对不上信英文名的
    static func find(_ name: String, en: String = "", country: String = "") async throws -> [Place] {
        async let mine = apple(name)
        var city: Place?
        if !en.isEmpty { city = try? await search(en, country: country).first }
        let near = await mine
        if let city {
            // 挨着、或者国家对得上（「缅因州波特兰」：英文名那边头一个是俄勒冈的）就信苹果的；国家都不对的信英文名的
            if var p = near.first, CLLocation(latitude: p.lat, longitude: p.lon).distance(from: CLLocation(latitude: city.lat, longitude: city.lon)) < 200_000 || p.land != nil && p.land == country.uppercased() {
                p.tz = p.tz ?? city.tz
                return [p]
            }
            return [city]
        }
        if !near.isEmpty { return near }
        let all = try await search(name, famous: true)
        guard all.isEmpty, name.count > 2, let tail = name.last, "市区县".contains(tail) else { return all }
        return try await search(String(name.dropLast()), famous: true)
    }

    private static func apple(_ name: String) async -> [Place] {
        nonisolated(unsafe) let coder = CLGeocoder()      // 不等了的时候要告诉它一声，不然它自己查到底，小组件跟着等
        let found = (try? await withTaskCancellationHandler { try await coder.geocodeAddressString(name, in: nil, preferredLocale: Locale(identifier: tongue == "en" ? "en_US" : "zh_CN")) } onCancel: { coder.cancelGeocode() }) ?? []
        return found.compactMap { p in
            guard let at = p.location?.coordinate else { return nil }
            var seen = Set<String>()
            let parts = [p.subLocality, p.locality, p.administrativeArea, p.country].compactMap { $0 }.filter { !$0.isEmpty && seen.insert($0).inserted }
            return Place(name: parts.isEmpty ? p.name ?? name : parts.joined(separator: "，"), lat: at.latitude, lon: at.longitude, tz: p.timeZone?.identifier, land: p.isoCountryCode)
        }
    }

    /// famous：只要有点名气的（有人口数的、县城以上的），免得把同名的小村子当成大城市
    private static func search(_ name: String, country: String = "", famous: Bool = false) async throws -> [Place] {
        var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        c.queryItems = [.init(name: "name", value: name), .init(name: "count", value: "10"), .init(name: "language", value: tongue)]
        if country.count == 2 { c.queryItems?.append(.init(name: "countryCode", value: country.uppercased())) }
        return places(pick(try await get(c.url!), famous: famous))
    }

    /// 机场、公园、山这些不要；famous 见上，人多的排前面
    static func pick(_ d: [String: Any], famous: Bool) -> [String: Any] {
        func people(_ r: [String: Any]) -> Int { r["population"] as? Int ?? 0 }
        var all = (d["results"] as? [[String: Any]] ?? []).filter { r in ["PPL", "ADM", "PCL"].contains { (r["feature_code"] as? String ?? "PPL").hasPrefix($0) } }
        if famous {
            all = all.filter { r in people(r) > 0 || ["PPLC", "PPLA", "PPLA2", "PPLA3"].contains(r["feature_code"] as? String ?? "") }
            all = all.enumerated().sorted { (people($0.element), $1.offset) > (people($1.element), $0.offset) }.map(\.element)
        }
        return ["results": all]
    }

    static func places(_ d: [String: Any]) -> [Place] {
        (d["results"] as? [[String: Any]] ?? []).compactMap { r in
            guard let lat = r["latitude"] as? Double, let lon = r["longitude"] as? Double else { return nil }
            let parts = [r["name"], r["admin1"], r["country"]].compactMap { $0 as? String }
            var seen = Set<String>()
            return Place(name: parts.filter { seen.insert($0).inserted }.joined(separator: "，"), lat: lat, lon: lon, tz: r["timezone"] as? String, land: r["country_code"] as? String)
        }
    }
    static func place(_ d: [String: Any]) -> Place? { places(d).first }

    static func forecast(_ p: Place, days: Int, hourly: Bool = false) async throws -> [String: Any] {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            .init(name: "latitude", value: String(format: "%.3f", p.lat)), .init(name: "longitude", value: String(format: "%.3f", p.lon)),
            .init(name: "current", value: "temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,wind_speed_10m"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,uv_index_max"),
            .init(name: "timezone", value: "auto"), .init(name: "forecast_days", value: String(days)),
        ]
        if hourly { c.queryItems? += [.init(name: "hourly", value: "temperature_2m,precipitation_probability,weather_code"), .init(name: "forecast_hours", value: "48")] }
        return try await get(c.url!)
    }

    /// 那边现在几点。跟手机一个钟点的不写
    static func clock(_ tz: String?, now: Date = .now) -> String {
        guard let tz, let z = TimeZone(identifier: tz), z.secondsFromGMT(for: now) != TimeZone.current.secondsFromGMT(for: now) else { return "" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = z
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return "\n当地现在：" + f.string(from: now)
    }

    /// 预报里的一天是那边的几号。start 是那天的零点；往后挪到中午再看，零点按手机还是按那边算都不会差一天
    static func day(_ start: Date, _ tz: String?) -> String {
        start.addingTimeInterval(12 * 3600).formatted(Date.ISO8601FormatStyle(timeZone: tz.flatMap(TimeZone.init(identifier:)) ?? .current).year().month().day())
    }

    /// 那边的几号几点：12-24 19:00
    static func hour(_ at: Date, _ tz: String?) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = tz.flatMap(TimeZone.init(identifier:)) ?? .current
        f.dateFormat = "MM-dd HH:mm"
        return f.string(from: at)
    }

    /// 给 AI 看的一段：现在怎样，往后几天怎样
    static func text(_ p: Place, _ d: [String: Any]) -> String {
        func n(_ v: Any?) -> String { (v as? Double).map { String(format: "%.0f", $0) } ?? (v as? Int).map(String.init) ?? "?" }
        var out = "〔天气，来自 Open-Meteo〕\n地点：\(p.name)" + clock(p.tz)
        if let c = d["current"] as? [String: Any] {
            out += "\n现在：\(words(c["weather_code"] as? Int ?? -1))，\(n(c["temperature_2m"]))°C（体感 \(n(c["apparent_temperature"]))°C），湿度 \(n(c["relative_humidity_2m"]))%，风速 \(n(c["wind_speed_10m"])) km/h"
        }
        if let day = d["daily"] as? [String: Any], let dates = day["time"] as? [String] {
            let code = day["weather_code"] as? [Any] ?? [], hi = day["temperature_2m_max"] as? [Any] ?? [], lo = day["temperature_2m_min"] as? [Any] ?? []
            let rain = day["precipitation_probability_max"] as? [Any] ?? [], uv = day["uv_index_max"] as? [Any] ?? []
            for (i, date) in dates.enumerated() {
                func at(_ a: [Any]) -> Any? { i < a.count ? a[i] : nil }
                out += "\n\(date)：\(words(at(code) as? Int ?? -1))，\(n(at(lo)))~\(n(at(hi)))°C，降水概率 \(n(at(rain)))%（当天最高的那一小时），紫外线 \(n(at(uv)))"
            }
        }
        if let h = d["hourly"] as? [String: Any], let times = h["time"] as? [String] {
            let code = h["weather_code"] as? [Any] ?? [], t = h["temperature_2m"] as? [Any] ?? [], rain = h["precipitation_probability"] as? [Any] ?? []
            out += "\n一小时一小时的（当地时间）："
            for (i, time) in times.enumerated() {
                func at(_ a: [Any]) -> Any? { i < a.count ? a[i] : nil }
                out += "\n\(time.dropFirst(5).replacingOccurrences(of: "T", with: " ")) \(words(at(code) as? Int ?? -1)) \(n(at(t)))°C 降水 \(n(at(rain)))%"
            }
        }
        return out
    }
}

extension Sky {
    /// 小组件上用的一小块：现在几度、什么天、今天最高最低
    nonisolated struct Brief: Codable, Equatable, Sendable { var place: String; var temp: Double; var code: Int; var hi: Double; var lo: Double }      // 度数留着小数：先取整再换华氏会差一度

    static func brief(_ name: String) async -> Brief? {
        guard let p = try? await find(name).first, let d = try? await forecast(p, days: 1) else { return nil }
        return brief(p, d)
    }

    static func brief(_ p: Place, _ d: [String: Any]) -> Brief? {
        func n(_ v: Any?) -> Double? { v as? Double ?? (v as? Int).map(Double.init) }
        guard let c = d["current"] as? [String: Any], let t = n(c["temperature_2m"]) else { return nil }
        let day = d["daily"] as? [String: Any]
        return Brief(place: p.name.components(separatedBy: "，").first ?? p.name, temp: t, code: c["weather_code"] as? Int ?? -1,
                     hi: n((day?["temperature_2m_max"] as? [Any])?.first) ?? t, lo: n((day?["temperature_2m_min"] as? [Any])?.first) ?? t)
    }

    /// 界面上写的度数：存的、查的都是摄氏，照手机设的单位换（美国是华氏）
    static func local(_ c: Double, unit: UnitTemperature = UnitTemperature(forLocale: .current, usage: .weather)) -> Int {
        Int(((Measurement(value: c, unit: UnitTemperature.celsius).converted(to: unit).value * 1000).rounded() / 1000).rounded())      // 先收掉换算带出来的零头：54.4999999 是 54.5
    }

    /// SF Symbol
    static func icon(_ code: Int) -> String {
        switch code {
        case 0, 1: "sun.max"
        case 2: "cloud.sun"
        case 3: "cloud"
        case 45, 48: "cloud.fog"
        case 51...67, 80...82: "cloud.rain"
        case 71...77, 85, 86: "cloud.snow"
        case 95...99: "cloud.bolt.rain"
        default: "cloud"
        }
    }
}
