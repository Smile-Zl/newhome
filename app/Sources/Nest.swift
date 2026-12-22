import HomeKit
import SwiftUI

/// 苹果「家庭」（HomeKit）：不用 Home Assistant，也能让 AI 看、开关家里接进「家庭」App 的设备。
/// 设置 → 外部连接 里打开；门锁、车库门、安防每次都先问她
@MainActor final class Nest: NSObject, HMHomeManagerDelegate {
    static let shared = Nest()
    static var on: Bool {
        get { UserDefaults.standard.bool(forKey: "homekit") }
        set { UserDefaults.standard.set(newValue, forKey: "homekit") }
    }

    private var manager: HMHomeManager?
    private var loaded = false

    /// 家里的设备（第一次会弹系统的权限框）。最多等 8 秒
    func homes() async -> [HMHome] {
        if manager == nil { manager = HMHomeManager(); manager?.delegate = self }
        let until = Date.now.addingTimeInterval(8)
        while !loaded, Date.now < until, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
        return manager?.homes ?? []
    }

    var denied: Bool { manager.map { !$0.authorizationStatus.contains(.authorized) && $0.authorizationStatus.contains(.determined) } ?? false }

    nonisolated func homeManagerDidUpdateHomes(_ m: HMHomeManager) { Task { @MainActor in self.loaded = true } }
    nonisolated func homeManager(_ m: HMHomeManager, didUpdate status: HMHomeManagerAuthorizationStatus) {
        Task { @MainActor in if status.contains(.determined) { self.loaded = true } }
    }

    /// 要紧的：门锁、车库门、安防
    static func risky(_ a: HMAccessory) -> Bool {
        a.services.contains { [HMServiceTypeLockMechanism, HMServiceTypeGarageDoorOpener, HMServiceTypeSecuritySystem, HMServiceTypeDoor].contains($0.serviceType) }
    }

    /// 一个设备一行：编号「名字」（房间）：状态
    static func line(_ a: HMAccessory) async -> String {
        var bits: [String] = []
        func read(_ type: String) async -> Any? {
            guard let c = a.services.lazy.flatMap(\.characteristics).first(where: { $0.characteristicType == type }) else { return nil }
            if a.isReachable { try? await c.readValue() }
            return c.value
        }
        if let on = await read(HMCharacteristicTypePowerState) as? Bool { bits.append(on ? "开" : "关") }
        if let b = await read(HMCharacteristicTypeBrightness) as? Int { bits.append("亮度 \(b)%") }
        if let t = await read(HMCharacteristicTypeCurrentTemperature) as? Double { bits.append(String(format: "室温 %.1f°C", t)) }
        if let t = await read(HMCharacteristicTypeTargetTemperature) as? Double { bits.append(String(format: "设定 %.1f°C", t)) }
        if let l = await read(HMCharacteristicTypeCurrentLockMechanismState) as? Int { bits.append(l == 1 ? "已锁" : l == 0 ? "未锁" : "锁状态不明") }
        if let d = await read(HMCharacteristicTypeCurrentDoorState) as? Int { bits.append(["开着", "关着", "正在开", "正在关", "停住了"][min(max(d, 0), 4)]) }
        if !a.isReachable { bits.append("无法连接") }
        return "hk:\(a.uniqueIdentifier.uuidString)「\(a.name)」" + (a.room.map { "（\($0.name)）" } ?? "") + "：" + (bits.isEmpty ? "无状态" : bits.joined(separator: "，"))
    }
}

extension Home {
    /// 工具 apple_home：看家里接进「家庭」App 的设备
    func appleHome(_ d: [String: Any]) async -> String {
        guard Nest.on else { return "苹果家庭没打开，可以请对方在 设置 → 外部连接 里打开" }
        let words = (d["words"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // 设备名、房间要发给这家 AI：先在聊天里问她
        guard granted("homekit", "all") else { return asking("「家庭」App 里的设备", kind: "homekit", id: "all") }
        let homes = await Nest.shared.homes()
        if Nest.shared.denied { return "对方没允许 Yowo 访问「家庭」，可以请对方在 设置 → 隐私与安全性 → HomeKit 里打开" }
        guard !homes.isEmpty else { return "「家庭」App 里还没有家" }
        var out = ""
        for h in homes {
            let list = h.accessories.filter { a in words.isEmpty || a.name.lowercased().contains(words) || (a.room?.name.lowercased().contains(words) ?? false) }
            guard !list.isEmpty else { continue }
            out += "【\(h.name)】\n"
            for a in list.prefix(80) { out += await Nest.line(a) + "\n" }
        }
        return out.isEmpty ? "没找到对得上的设备，换个词或者不写再看" : out
    }

    /// 工具 apple_home_control：开关、调亮度、调温度、锁门开门（后两样每次先问）
    func appleHomeControl(_ d: [String: Any]) async -> String {
        guard Nest.on else { return "苹果家庭没打开" }
        let ids = (d["id"] as? String ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).replacing("hk:", with: "") }
        let action = (d["action"] as? String ?? "").lowercased()
        let value = (d["value"] as? Double) ?? (d["value"] as? Int).map(Double.init)
        guard !ids.isEmpty else { return "没写设备编号（apple_home 里 hk: 开头的那串）" }
        guard granted("homekit", "all") else { return asking("「家庭」App 里的设备", kind: "homekit", id: "all") }
        let all = await Nest.shared.homes().flatMap(\.accessories)
        var done: [String] = []
        for id in ids.prefix(20) {
            if Task.isCancelled || !Nest.on { done.append("停下了，后面的没动"); break }
            guard let a = all.first(where: { $0.uniqueIdentifier.uuidString == id }) else { done.append("\(id)：没找到"); continue }
            guard a.isReachable else { done.append("「\(a.name)」连不上"); continue }
            let (type, v): (String, Any)
            switch action {
            case "on", "off": (type, v) = (HMCharacteristicTypePowerState, action == "on")
            case "brightness":
                guard let n = value else { done.append("亮度要写 value（0 到 100）"); continue }
                (type, v) = (HMCharacteristicTypeBrightness, Int(min(max(n, 0), 100)))
            case "temperature":
                guard let n = value, (10...32).contains(n) else { done.append("温度要写 value（10 到 32）"); continue }
                (type, v) = (HMCharacteristicTypeTargetTemperature, n)
            case "lock", "unlock": (type, v) = (HMCharacteristicTypeTargetLockMechanismState, action == "lock" ? 1 : 0)
            case "open", "close": (type, v) = (HMCharacteristicTypeTargetDoorState, action == "open" ? 0 : 1)
            default: return "action 只能是 on、off、brightness、temperature、lock、unlock、open、close"
            }
            guard let c = a.services.lazy.flatMap(\.characteristics).first(where: { $0.characteristicType == type }) else { done.append("「\(a.name)」不能\(action)"); continue }
            if Nest.risky(a) || ["unlock", "open"].contains(action) {
                guard await sure(String(localized: "AI 请求对「\(a.name)」执行以下操作：\(Home.deed(action))\n门锁、车库门、安防等设备的操作每次都需要你确认。")) else { done.append("对方没让动「\(a.name)」"); continue }
            }
            do { try await c.writeValue(v); done.append("「\(a.name)」\(action) 好了") }
            catch { done.append("「\(a.name)」没动成：\(error.localizedDescription)") }
        }
        return done.joined(separator: "\n")
    }
}

/// 设置 → 外部连接 → 苹果家庭
struct NestRow: View {
    @AppStorage("homekit") private var on = false
    @State private var note: String?
    var body: some View {
        Toggle(isOn: $on) { Label("Apple 家庭（HomeKit）", systemImage: "homekit") }
            .onChange(of: on) { _, v in
                guard v else { note = nil; return }
                Task {
                    let homes = await Nest.shared.homes()
                    note = Nest.shared.denied ? String(localized: "未获得访问权限。请在「设置 → 隐私与安全性 → HomeKit」中允许 Yowo 访问") : String(localized: "已连接 \(homes.count) 个家、\(homes.flatMap(\.accessories).count) 个设备")
                }
            }
        if let note { Text(note).font(.ui(.footnote)).foregroundStyle(.secondary) }
    }
}
