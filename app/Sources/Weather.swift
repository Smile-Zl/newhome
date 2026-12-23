import CoreLocation
import Foundation
import WeatherKit

/// 天气工具：AI 查天气。先用苹果天气（WeatherKit，界面上要标出处），不通再用 Open-Meteo（Sky 在 Shared 里，小组件也用）
extension Home {
    func weather(_ d: [String: Any]) async -> String {
        let text = await weatherText(d)
        return text.hasPrefix("〔天气") && Sky.local(100) != 100 ? text + "\n（对方那边用华氏度，说的时候换算成 °F）" : text
    }

    private func weatherText(_ d: [String: Any]) async -> String {
        // 地名都截短：读过网页以后，问的是哪几个字，发出去的就只有那几个字
        func short(_ k: String) -> String { String((d[k] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(40)) }
        let name = short("place"), en = short("en"), country = String(short("country").prefix(2))
        let days = min(max((d["days"] as? Int) ?? 3, 1), 7), hourly = d["hourly"] as? Bool == true
        if name.isEmpty {      // 没写地点：对方开了位置就查现在所在的地方
            guard Locator.shared.usable else { return "没写哪里。不知道对方在哪就先问一句" }
            if tainted { guard await sure(String(localized: "读取网页后，AI 请求根据你当前的位置查询天气")) else { return "对方没让查" } }
            guard let p = await herePlace() else { return "没定到对方的位置，问一句对方在哪" }
            if let apple = await Home.appleWeather(p, days: days, hourly: hourly) { return apple }
            do { return Sky.text(p, try await Sky.forecast(p, days: days, hourly: hourly)) } catch { return "天气没查到，网络可能不通" }
        }
        // 读过网页以后：地名也是往外发的字，先问
        if tainted { let asked = [name, en, country].filter { !$0.isEmpty }.joined(separator: " "); guard await sure(String(localized: "读取网页后，AI 请求查询天气：「\(asked)」")) else { return "对方没让查" } }
        do {
            let all = try await Sky.find(name, en: en, country: country)
            guard let p = all.first else { return "没找到「\(name)」这个地方，换个写法试试（写城市名，en 写它的英文名或拼音，country 写国家代码）" }
            let others = all.dropFirst().map(\.name).filter { $0 != p.name }
            let note = others.isEmpty ? "" : "\n（同名的还有：\(others.joined(separator: "；"))。不是对方说的那个，就问清楚，地名写全再查）"
            if let apple = await Home.appleWeather(p, days: days, hourly: hourly) { return apple + note }
            return Sky.text(p, try await Sky.forecast(p, days: days, hourly: hourly)) + note
        } catch { return "天气没查到，网络可能不通" }
    }

    /// 苹果天气；没开通、没网就是 nil
    static func appleWeather(_ p: Sky.Place, days: Int, hourly: Bool) async -> String? {
        let loc = CLLocation(latitude: p.lat, longitude: p.lon)
        guard let w = try? await WeatherService.shared.weather(for: loc, including: .current, .daily) else { return nil }
        let (now, daily) = w
        func c(_ m: Measurement<UnitTemperature>) -> Int { Int(m.converted(to: .celsius).value.rounded()) }
        var out = "〔天气，来自 Apple 天气〕\n地点：\(p.name)" + Sky.clock(p.tz)
        out += "\n现在：\(now.condition.description)，\(c(now.temperature))°C（体感 \(c(now.apparentTemperature))°C），湿度 \(Int(now.humidity * 100))%，风速 \(Int(now.wind.speed.converted(to: .kilometersPerHour).value)) km/h"
        for day in daily.forecast.prefix(days) {
            out += "\n\(Sky.day(day.date, p.tz))：\(day.condition.description)，\(c(day.lowTemperature))~\(c(day.highTemperature))°C，降水概率 \(Int(day.precipitationChance * 100))%，紫外线 \(day.uvIndex.value)"
        }
        if hourly {
            guard let h = try? await WeatherService.shared.weather(for: loc, including: .hourly(startDate: .now, endDate: .now.addingTimeInterval(48 * 3600))), !h.forecast.isEmpty else { return nil }      // 问的就是几点：这份没有就去问另一家
            out += "\n一小时一小时的（当地时间）："
            for x in h.forecast.prefix(48) { out += "\n\(Sky.hour(x.date, p.tz)) \(x.condition.description) \(c(x.temperature))°C 降水 \(Int((x.precipitationChance * 100).rounded()))%" }
        }
        return out
    }
}
