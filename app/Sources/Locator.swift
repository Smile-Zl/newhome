import CoreLocation
import SwiftUI

/// 位置：默认关着。对方在「设置 → 服务配置」里打开，才问系统要「使用 App 期间」的定位；
/// 精确还是大致，对方在系统弹窗里自己选。只在 AI 要用的时候定一次位，不跟踪、不在后台定位
@MainActor final class Locator: NSObject, CLLocationManagerDelegate {
    static let shared = Locator()
    private let m = CLLocationManager()
    private var asking: [CheckedContinuation<Void, Never>] = []
    private var fixing: [CheckedContinuation<CLLocation?, Never>] = []
    private var round = 0      // 第几次定位：上一次的超时不去结束这一次

    override init() {
        super.init()
        m.delegate = self
        m.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    /// 对方在设置里开了没有
    static var on: Bool { UserDefaults.standard.bool(forKey: "ability.location") }
    var status: CLAuthorizationStatus { m.authorizationStatus }
    var allowed: Bool { status == .authorizedWhenInUse || status == .authorizedAlways }
    var precise: Bool { m.accuracyAuthorization == .fullAccuracy }
    /// 开了、系统也给了：AI 才看得到这个工具
    var usable: Bool { Locator.on && allowed }

    /// 还没问过就问系统；回：给了没有
    func ask() async -> Bool {
        if status == .notDetermined {
            let first = asking.isEmpty
            await withCheckedContinuation { c in
                asking.append(c)
                guard first else { return }
                m.requestWhenInUseAuthorization()
                Task { try? await Task.sleep(for: .seconds(60)); self.answered() }      // 弹窗没出来（比如切到后台了）：不一直等
            }
        }
        return allowed
    }

    /// 定一次位（最多等 15 秒）
    func here() async -> CLLocation? {
        guard allowed else { return nil }
        let first = fixing.isEmpty
        if first { round += 1 }
        let mine = round
        let l: CLLocation? = await withCheckedContinuation { c in
            fixing.append(c)
            if first {
                m.requestLocation()
                Task { try? await Task.sleep(for: .seconds(15)); if self.round == mine, !self.fixing.isEmpty { self.m.stopUpdatingLocation(); self.finish(nil) } }
            }
        }
        return l
    }

    private func finish(_ l: CLLocation?) {
        let w = fixing
        fixing = []
        w.forEach { $0.resume(returning: l) }
    }

    // 回调都在建它的主线程上
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            guard status != .notDetermined else { return }      // 刚建好时也会叫一次：还没答，不算
            answered()
            if !allowed { finish(nil) }      // 定位途中被收回权限：在等的都别等了
        }
    }

    private func answered() {
        let w = asking
        asking = []
        w.forEach { $0.resume() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        nonisolated(unsafe) let l = locations.last
        MainActor.assumeIsolated { finish(l) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated { finish(nil) }
    }

    /// 地址：精确的写到街道，大致的只写到城市
    static func words(_ l: CLLocation, precise: Bool) async -> String {
        let p = try? await CLGeocoder().reverseGeocodeLocation(l, preferredLocale: Locale(identifier: "zh_CN")).first
        var parts = [p?.country, p?.administrativeArea, p?.locality]
        if precise { parts += [p?.subLocality, p?.thoroughfare] }      // 到街道为止，不写门牌、楼名
        var seen: [String] = []
        for case let s? in parts where !s.isEmpty && !seen.contains(s) { seen.append(s) }
        return seen.joined(separator: " ")
    }
}

extension Home {
    /// 工具：对方现在在哪
    func location() async -> String {
        guard Locator.shared.usable else { return "对方没开位置，或者系统里没给 Yowo 定位权限。要用就请对方在「设置 → 服务配置」里打开「位置」" }      // 系统权限只在设置页问
        if tainted { guard await sure(String(localized: "读取网页后，AI 请求获取你当前的位置")) else { return "对方没让看位置" } }
        guard Locator.shared.usable, let l = await Locator.shared.here() else { return "没定到位置，可能信号不好，过会儿再试或者直接问对方" }
        let precise = Locator.shared.precise
        let place = await Locator.words(l, precise: precise)
        guard Locator.shared.usable else { return "对方刚关掉了位置" }      // 定位、查地名这几秒里关了：不给
        let age = Int(-l.timestamp.timeIntervalSinceNow)
        var out = "〔对方现在的位置〕" + (place.isEmpty ? "认不出地名" : place)
        if precise { out += String(format: "\n坐标：%.3f, %.3f", l.coordinate.latitude, l.coordinate.longitude) }
        else { out += "\n对方只给了大致位置（误差几公里），只到城市一级" }
        if age > 120 { out += "\n（这是 \(age / 60) 分钟前定的位）" }
        return out
    }

    /// 查天气没写地点、对方开了位置：用现在的位置
    func herePlace() async -> Sky.Place? {
        guard Locator.shared.usable, let l = await Locator.shared.here() else { return nil }
        let name = await Locator.words(l, precise: false)
        guard Locator.shared.usable else { return nil }
        let r = { (v: Double) in (v * 20).rounded() / 20 }      // 查天气只用大概的点（约 5 公里），不把精确坐标发给天气服务
        return Sky.Place(name: name.isEmpty ? "当前位置" : name, lat: r(l.coordinate.latitude), lon: r(l.coordinate.longitude))
    }
}

/// 服务配置里的「位置」一节
struct SpotSection: View {
    @AppStorage("ability.location") private var on = false
    @State private var denied = false
    @State private var precise = Locator.shared.precise
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Section {
            Toggle("允许 AI 获取位置", isOn: Binding { on } set: { v in
                guard v else { on = false; return }
                Task {
                    if await Locator.shared.ask() { on = true; precise = Locator.shared.precise } else { on = false; denied = true }
                }
            })
            if on, Locator.shared.allowed {
                LabeledContent("精确度", value: precise ? String(localized: "精确位置") : String(localized: "大致位置"))
            }
        } header: { Text("位置").head() } footer: { Group {
            Text("开启后，AI 在你问到附近、当地天气等需要位置的问题时获取一次当前位置，不会持续跟踪，也不会在后台定位。地名（最细到街道）会发送给当前对话的 AI；换算地名时坐标会发送给 Apple，查当地天气时大致位置会发送给天气服务。精确位置可在系统「设置 → Yowo → 位置」中开关。") }.foot() }
        .onChange(of: phase) { if phase == .active { precise = Locator.shared.precise; if on, !Locator.shared.allowed, Locator.shared.status != .notDetermined { on = false } } }
        .alert("无法获取位置", isPresented: $denied) {
            Button("前往设置") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
            Button("取消", role: .cancel) {}
        } message: { Text("请在系统「设置 → Yowo → 位置」中允许使用位置。") }
    }
}
