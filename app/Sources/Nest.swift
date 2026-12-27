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

    /// 家里的设备。第一次会弹系统的权限框：对方还没点之前一直等（最多一分钟），点完再给它八秒把家里的东西拿回来
    func homes() async -> [HMHome] {
        if manager == nil { manager = HMHomeManager(); manager?.delegate = self }
        let began = Date.now
        var from = began
        while !loaded, !Task.isCancelled {
            if manager?.authorizationStatus.contains(.determined) != true, Date.now.timeIntervalSince(began) < 60 { from = .now }
            guard Date.now.timeIntervalSince(from) < 8 else { break }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return manager?.homes ?? []
    }

    var denied: Bool { manager.map { !$0.authorizationStatus.contains(.authorized) && $0.authorizationStatus.contains(.determined) } ?? false }

    nonisolated func homeManagerDidUpdateHomes(_ m: HMHomeManager) { Task { @MainActor in self.loaded = true } }
    nonisolated func homeManager(_ m: HMHomeManager, didUpdate status: HMHomeManagerAuthorizationStatus) {
        Task { @MainActor in if status.contains(.determined), !status.contains(.authorized) { self.loaded = true } }      // 不让看的不用等。刚点了允许的，家里的东西要过一会儿才到
    }

    /// 能动的一样东西。平常一个设备就是一样；三键开关、带灯的风扇，一个设备里有好几样，各算各的
    struct Piece {
        let id: String, name: String, room: String?
        let host: HMAccessory, parts: [HMService]
        func has(_ type: String) -> HMCharacteristic? { parts.lazy.flatMap(\.characteristics).first { $0.characteristicType == type } }
        /// 要紧的：门锁、车库门、安防、门窗
        var risky: Bool { parts.contains { [HMServiceTypeLockMechanism, HMServiceTypeGarageDoorOpener, HMServiceTypeSecuritySystem, HMServiceTypeDoor, HMServiceTypeWindow].contains($0.serviceType) } }
    }

    /// 能开能关、能拉能锁的那一项
    nonisolated static let handles: [String] = [HMCharacteristicTypePowerState, HMCharacteristicTypeActive, HMCharacteristicTypeTargetHeatingCooling, HMCharacteristicTypeTargetPosition,
                                                HMCharacteristicTypeTargetDoorState, HMCharacteristicTypeTargetLockMechanismState]

    static func pieces(_ a: HMAccessory) -> [Piece] {
        let keys = a.services.filter { s in s.isUserInteractive && s.characteristics.contains { handles.contains($0.characteristicType) } }
        guard keys.count > 1 else { return [Piece(id: a.uniqueIdentifier.uuidString, name: a.name, room: a.room?.name, host: a, parts: a.services)] }
        let names = Nest.names(keys.map(\.name), of: a.name)
        let each = zip(keys, names).map { Piece(id: $0.uniqueIdentifier.uuidString, name: $1, room: a.room?.name, host: a, parts: [$0]) }
        let rest = a.services.filter { s in !keys.contains { $0 === s } }      // 剩下的（温度、湿度）还算在设备名下
        return each + [Piece(id: a.uniqueIdentifier.uuidString, name: a.name, room: a.room?.name, host: a, parts: rest)]
    }

    /// 一个设备里的几样各叫什么：没单独起过名字的，用设备名加上第几个
    nonisolated static func names(_ own: [String], of host: String) -> [String] {
        own.enumerated().map { i, n in
            let t = n.trimmingCharacters(in: .whitespacesAndNewlines), same = own.filter { $0 == n }.count > 1
            if t.isEmpty || t == host || same { return "\(host) 第 \(i + 1) 个" }
            return t.contains(host) ? t : "\(host) \(t)"
        }
    }

    /// 一样东西一行：编号「名字」（房间）：状态。一个设备里分出来几样的，剩下那份没有状态就不列
    static func line(_ p: Piece) async -> String {
        var bits: [String] = [], stale = !p.host.isReachable
        func read(_ type: String) async -> Double? {
            guard let c = p.has(type) else { return nil }
            if p.host.isReachable { do { try await c.readValue() } catch { stale = true } }      // 没读到新的：手上那个是上次的
            return (c.value as? NSNumber)?.doubleValue
        }
        let heat = await read(HMCharacteristicTypeTargetHeatingCooling)
        var on = await read(HMCharacteristicTypePowerState)
        if on == nil { on = await read(HMCharacteristicTypeActive) }
        if let v = on ?? heat { bits.append(v > 0 ? "开" : "关") }
        if let h = heat, h > 0 { bits.append(["", "制热", "制冷", "自动"][min(Int(h), 3)]) }
        let mode = await read(HMCharacteristicTypeTargetHeaterCoolerState)
        if let m = mode, on != 0 { bits.append(["自动", "制热", "制冷"][min(max(Int(m), 0), 2)]) }
        if let b = await read(HMCharacteristicTypeBrightness) { bits.append("亮度 \(Int(b))%") }
        if let t = await read(HMCharacteristicTypeCurrentTemperature) { bits.append(String(format: "室温 %.1f°C", t)) }
        if let h = await read(HMCharacteristicTypeCurrentRelativeHumidity) { bits.append("湿度 \(Int(h))%") }
        if let t = await read(HMCharacteristicTypeTargetTemperature) { bits.append(String(format: "设定 %.1f°C", t)) }
        if mode != nil, mode != 2, let t = await read(HMCharacteristicTypeHeatingThreshold) { bits.append(String(format: "制热到 %.1f°C", t)) }
        if mode != nil, mode != 1, let t = await read(HMCharacteristicTypeCoolingThreshold) { bits.append(String(format: "制冷到 %.1f°C", t)) }
        if let l = await read(HMCharacteristicTypeCurrentLockMechanismState) { bits.append(l == 1 ? "已锁" : l == 0 ? "未锁" : "锁状态不明") }
        if let d = await read(HMCharacteristicTypeCurrentDoorState) { bits.append(["开着", "关着", "正在开", "正在关", "停住了"][min(max(Int(d), 0), 4)]) }
        if let n = await read(HMCharacteristicTypeCurrentPosition) { bits.append(n <= 0 ? "关着" : n >= 100 ? "全开着" : "开到 \(Int(n))%") }
        if let c = await read(HMCharacteristicTypeContactState) { bits.append(c == 0 ? "合着" : "开着") }
        if bits.isEmpty, p.id == p.host.uniqueIdentifier.uuidString, p.parts.count < p.host.services.count { return "" }
        if stale { bits.append(bits.isEmpty ? "连不上" : "这会儿连不上，前面写的是上一次的") }
        return "hk:\(p.id)「\(p.name)」" + (p.room.map { "（\($0)）" } ?? "") + "：" + (bits.isEmpty ? "无状态" : bits.joined(separator: "，"))
    }

    /// 要往哪一项写什么数
    nonisolated struct Write: Equatable, Sendable { var type: String; var value: Double }
    nonisolated enum Plan: Equatable, Sendable { case write([Write]), cant(String) }

    /// 一句话要动哪几项。has：这样东西有哪几项；mode：空调现在是哪种（制热 1、制冷 2）；modes：能选哪几种，空的是不知道
    /// 开关有三种写法：灯和插座是「电源」，新一点的空调、风扇、净化器是「运行」，温控器是「模式」调到关
    nonisolated static func plan(_ action: String, _ value: Double?, has: Set<String>, mode: Int? = nil, modes: Set<Int> = []) -> Plan {
        let run = HMCharacteristicTypeActive, warm = HMCharacteristicTypeTargetHeatingCooling, air = HMCharacteristicTypeTargetHeaterCoolerState
        func one(_ type: String, _ v: Double) -> Plan { has.contains(type) ? .write([Write(type: type, value: v)]) : .cant("不能\(action)") }
        switch action {
        case "on", "off":
            let on = action == "on"
            if has.contains(HMCharacteristicTypePowerState) { return one(HMCharacteristicTypePowerState, on ? 1 : 0) }
            if has.contains(run) { return one(run, on ? 1 : 0) }
            guard on, has.contains(warm) else { return one(warm, 0) }
            if let mode, mode > 0 { return one(warm, Double(mode)) }      // 本来就开着：还是原来那种
            return one(warm, modes.isEmpty || modes.contains(3) ? 3 : Double(modes.filter { $0 > 0 }.min() ?? 3))
        case "cool", "heat", "auto":
            if has.contains(warm) { return one(warm, action == "cool" ? 2 : action == "heat" ? 1 : 3) }
            guard has.contains(air) else { return .cant("不能\(action)") }
            return .write([Write(type: air, value: action == "cool" ? 2 : action == "heat" ? 1 : 0)] + (has.contains(run) ? [Write(type: run, value: 1)] : []))
        case "temperature":
            guard let n = value, (10...35).contains(n) else { return .cant("温度要写 value（10 到 35）") }
            if has.contains(HMCharacteristicTypeTargetTemperature) { return one(HMCharacteristicTypeTargetTemperature, n) }
            let both = [(HMCharacteristicTypeHeatingThreshold, 1), (HMCharacteristicTypeCoolingThreshold, 2)].filter { has.contains($0.0) }
            let now = both.filter { mode == nil || mode == 0 || mode == $0.1 }
            if now.count == 2 { return .write([Write(type: now[0].0, value: n - 1), Write(type: now[1].0, value: n + 1)]) }      // 冷热自动：两头得隔开一点，写成一个数有的机器不收
            return both.isEmpty ? .cant("不能调温度") : .write((now.isEmpty ? both : now).map { Write(type: $0.0, value: n) })
        case "brightness":
            guard let n = value else { return .cant("亮度要写 value（0 到 100）") }
            return one(HMCharacteristicTypeBrightness, min(max(n, 0), 100).rounded())
        case "position":
            guard let n = value else { return .cant("开多大要写 value（0 是关上，100 是全开）") }
            return one(HMCharacteristicTypeTargetPosition, min(max(n, 0), 100).rounded())
        case "lock", "unlock": return one(HMCharacteristicTypeTargetLockMechanismState, action == "lock" ? 1 : 0)
        case "open", "close":
            if has.contains(HMCharacteristicTypeTargetPosition) { return one(HMCharacteristicTypeTargetPosition, action == "open" ? 100 : 0) }
            return one(HMCharacteristicTypeTargetDoorState, action == "open" ? 0 : 1)
        default: return .cant("action 只能是 on、off、brightness、temperature、cool、heat、auto、position、lock、unlock、open、close")
        }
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
            let list = h.accessories.flatMap(Nest.pieces).filter { p in words.isEmpty || [p.name, p.host.name, p.room ?? ""].contains { $0.lowercased().contains(words) } }
            guard !list.isEmpty else { continue }
            out += "【\(h.name)】\n"
            let asks = list.prefix(100).map { p in Task { await Nest.line(p) } }      // 一起去问：几十个设备一个个等，要好几十秒
            for a in asks { let l = await a.value; if !l.isEmpty { out += l + "\n" } }
        }
        return out.isEmpty ? "没找到对得上的设备，换个词或者不写再看" : out
    }

    /// 工具 apple_home_control：开关、亮度、温度、制冷制热、窗帘、锁门开门（锁和门每次先问）
    func appleHomeControl(_ d: [String: Any]) async -> String {
        guard Nest.on else { return "苹果家庭没打开" }
        let ids = (d["id"] as? String ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).replacing("hk:", with: "").uppercased() }
        let action = (d["action"] as? String ?? "").lowercased()
        let value = (d["value"] as? Double) ?? (d["value"] as? Int).map(Double.init)
        guard !ids.isEmpty else { return "没写设备编号（apple_home 里 hk: 开头的那串）" }
        guard granted("homekit", "all") else { return asking("「家庭」App 里的设备", kind: "homekit", id: "all") }
        let all = await Nest.shared.homes().flatMap(\.accessories).flatMap(Nest.pieces)
        var done: [String] = []
        for id in ids.prefix(20) {
            let mates = all.filter { $0.host.uniqueIdentifier.uuidString == id }
            if mates.count > 1 {      // 写的是整个设备的编号，里面又分着几样：不替它猜是哪样
                done.append("「\(mates[0].host.name)」里有好几样，没动。写其中一样的编号：" + mates.filter { $0.id != id }.map { "hk:\($0.id)「\($0.name)」" }.joined(separator: "，"))
                continue
            }
            guard let one = all.first(where: { $0.id == id }) else { done.append("\(id)：没找到"); continue }
            for p in [one] {
                if Task.isCancelled || !Nest.on { done.append("停下了，后面的没动"); return done.joined(separator: "\n") }
                guard p.host.isReachable else { done.append("「\(p.name)」连不上"); continue }
                let dial = p.has(HMCharacteristicTypeTargetHeatingCooling) ?? p.has(HMCharacteristicTypeTargetHeaterCoolerState)
                if ["on", "temperature"].contains(action), let dial { try? await dial.readValue() }      // 现在是制冷还是制热：看了才知道温度写在哪
                if Task.isCancelled { done.append("停下了，后面的没动"); return done.joined(separator: "\n") }
                let writes: [Nest.Write]
                switch Nest.plan(action, value, has: Set(p.parts.flatMap(\.characteristics).map(\.characteristicType)), mode: (dial?.value as? NSNumber)?.intValue, modes: Set((dial?.metadata?.validValues ?? []).map(\.intValue))) {
                case .cant(let why):
                    if why.hasPrefix("action") { return why }
                    done.append("「\(p.name)」" + why)
                    continue
                case .write(let w): writes = w
                }
                if p.risky || writes.contains(where: { [HMCharacteristicTypeTargetDoorState, HMCharacteristicTypeTargetLockMechanismState].contains($0.type) }) {
                    let deed = action == "position" ? (value ?? 0) > 0 ? "open" : "close" : action
                    guard await sure(String(localized: "AI 请求对「\(p.name)」执行以下操作：\(Home.deed(deed))\n门锁、车库门、安防等设备的操作每次都需要你确认。")) else { done.append("对方没让动「\(p.name)」"); continue }
                }
                do {
                    for (k, w) in writes.enumerated() {
                        if Task.isCancelled { done.append("「\(p.name)」" + (k == 0 ? "没动" : "只改了一半") + "，停下了"); return done.joined(separator: "\n") }      // 上一样还在等设备回话时点的停
                        guard let c = p.has(w.type) else { continue }
                        let form = c.metadata?.format      // 数的写法要跟它要的一样：是非、小数、整数
                        let v: NSNumber = form == HMCharacteristicMetadataFormatBool || w.type == HMCharacteristicTypePowerState ? NSNumber(value: w.value > 0)
                            : form == HMCharacteristicMetadataFormatFloat || w.value != w.value.rounded() ? NSNumber(value: w.value) : NSNumber(value: Int(w.value))
                        try await c.writeValue(v)
                    }
                    done.append("「\(p.name)」\(action) 好了")
                } catch { done.append("「\(p.name)」没动成：\(error.localizedDescription)") }
            }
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
