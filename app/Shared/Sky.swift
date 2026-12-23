import Foundation

/// 天气：用 Open-Meteo（免费、不用密钥）。只把地名发过去查经纬度，不用定位、不发她在哪
nonisolated enum Sky {
    nonisolated struct Place: Equatable, Sendable { var name: String; var lat: Double; var lon: Double; var tz: String? = nil }      // tz：那里的时区，手机所在的地方不写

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

    /// 同名的地方可能有好几个：都拿回来，第一个最像
    static func find(_ name: String) async throws -> [Place] {
        var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        c.queryItems = [.init(name: "name", value: name), .init(name: "count", value: "5"), .init(name: "language", value: "zh")]
        return places(try await get(c.url!))
    }

    static func places(_ d: [String: Any]) -> [Place] {
        (d["results"] as? [[String: Any]] ?? []).compactMap { r in
            guard let lat = r["latitude"] as? Double, let lon = r["longitude"] as? Double else { return nil }
            let parts = [r["name"], r["admin1"], r["country"]].compactMap { $0 as? String }
            var seen = Set<String>()
            return Place(name: parts.filter { seen.insert($0).inserted }.joined(separator: "，"), lat: lat, lon: lon, tz: r["timezone"] as? String)
        }
    }
    static func place(_ d: [String: Any]) -> Place? { places(d).first }

    static func forecast(_ p: Place, days: Int) async throws -> [String: Any] {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            .init(name: "latitude", value: String(format: "%.3f", p.lat)), .init(name: "longitude", value: String(format: "%.3f", p.lon)),
            .init(name: "current", value: "temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,wind_speed_10m"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,uv_index_max"),
            .init(name: "timezone", value: "auto"), .init(name: "forecast_days", value: String(days)),
        ]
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
                out += "\n\(date)：\(words(at(code) as? Int ?? -1))，\(n(at(lo)))~\(n(at(hi)))°C，降水概率 \(n(at(rain)))%，紫外线 \(n(at(uv)))"
            }
        }
        return out
    }
}

extension Sky {
    /// 小组件上用的一小块：现在几度、什么天、今天最高最低
    nonisolated struct Brief: Codable, Equatable, Sendable { var place: String; var temp: Int; var code: Int; var hi: Int; var lo: Int }

    static func brief(_ name: String) async -> Brief? {
        guard let p = try? await find(name).first, let d = try? await forecast(p, days: 1) else { return nil }
        return brief(p, d)
    }

    static func brief(_ p: Place, _ d: [String: Any]) -> Brief? {
        func n(_ v: Any?) -> Int? { (v as? Double).map { Int($0.rounded()) } ?? (v as? Int) }
        guard let c = d["current"] as? [String: Any], let t = n(c["temperature_2m"]) else { return nil }
        let day = d["daily"] as? [String: Any]
        return Brief(place: p.name.components(separatedBy: "，").first ?? p.name, temp: t, code: c["weather_code"] as? Int ?? -1,
                     hi: n((day?["temperature_2m_max"] as? [Any])?.first) ?? t, lo: n((day?["temperature_2m_min"] as? [Any])?.first) ?? t)
    }

    /// 界面上写的度数：存的、查的都是摄氏，照手机设的单位换（美国是华氏）
    static func local(_ c: Int, unit: UnitTemperature = UnitTemperature(forLocale: .current, usage: .weather)) -> Int {
        Int(Measurement(value: Double(c), unit: UnitTemperature.celsius).converted(to: unit).value.rounded())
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
