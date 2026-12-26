import HealthKit
import UIKit

/// 健康：只读。AI 问的时候第一次弹系统的授权框，她选给哪些就看哪些（没给的看起来就是没有数据，系统不告诉 App 她拒没拒）
@MainActor enum Health {
    static let store = HKHealthStore()

    nonisolated enum Kind: String, CaseIterable, Sendable {
        case steps, sleep, heart, energy, weight, workouts
        var name: String {
            switch self {
            case .steps: "步数"
            case .sleep: "睡眠"
            case .heart: "心率"
            case .energy: "活动能量"
            case .weight: "体重"
            case .workouts: "体能训练"
            }
        }
        var type: HKObjectType {
            switch self {
            case .steps: HKQuantityType(.stepCount)
            case .sleep: HKCategoryType(.sleepAnalysis)
            case .heart: HKQuantityType(.heartRate)
            case .energy: HKQuantityType(.activeEnergyBurned)
            case .weight: HKQuantityType(.bodyMass)
            case .workouts: HKWorkoutType.workoutType()
            }
        }
    }

    static func ask(_ k: Kind) async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        do { try await store.requestAuthorization(toShare: [], read: [k.type]); return true } catch { return false }
    }

    /// 某几天每天加起来（步数、能量）
    static func daily(_ t: HKQuantityType, unit: HKUnit, days: Int) async throws -> [(Date, Double?)] {
        let cal = Calendar.current, start = cal.date(byAdding: .day, value: -(days - 1), to: cal.startOfDay(for: .now))!
        let q = HKStatisticsCollectionQueryDescriptor(predicate: .quantitySample(type: t, predicate: HKQuery.predicateForSamples(withStart: start, end: .now)),
                                                      options: .cumulativeSum, anchorDate: start, intervalComponents: DateComponents(day: 1))
        let r = try await q.result(for: store)
        var out: [(Date, Double?)] = []      // nil：那天没有记录（没带手机、手表），不是零
        r.enumerateStatistics(from: start, to: .now) { s, _ in out.append((s.startDate, s.sumQuantity()?.doubleValue(for: unit))) }
        return out
    }

    static func samples<T: HKSample>(_ t: HKSampleType, as: T.Type, days: Int, limit: Int = 500) async throws -> [T] {
        let start = Calendar.current.date(byAdding: .day, value: -days, to: .now)!
        let d = HKSampleQueryDescriptor(predicates: [.sample(type: t, predicate: HKQuery.predicateForSamples(withStart: start, end: .now))], sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)], limit: limit)
        return try await d.result(for: store).compactMap { $0 as? T }
    }

    /// 一觉一觉地分。手表和手机可能各记一份：重叠的先合起来；中间醒了不到三小时算同一觉（不按零点切，不然早睡的人一晚会拆成两天）
    nonisolated static func sleeps(_ parts: [(from: Date, to: Date)]) -> [(from: Date, to: Date, slept: TimeInterval)] {
        var out: [(from: Date, to: Date, slept: TimeInterval)] = []
        for p in parts.sorted(by: { $0.from < $1.from }) {
            guard let l = out.last, p.from.timeIntervalSince(l.to) < 3 * 3600 else { out.append((p.from, p.to, p.to.timeIntervalSince(p.from))); continue }
            let more = p.to.timeIntervalSince(max(l.to, p.from))
            if more > 0 { out[out.count - 1] = (l.from, p.to, l.slept + more) }
        }
        return out
    }

    /// 练的是什么
    nonisolated static func sport(_ t: HKWorkoutActivityType) -> String {
        switch t {
        case .running: "跑步"
        case .walking: "步行"
        case .cycling: "骑行"
        case .swimming: "游泳"
        case .hiking: "徒步"
        case .yoga: "瑜伽"
        case .pilates: "普拉提"
        case .traditionalStrengthTraining, .functionalStrengthTraining: "力量训练"
        case .coreTraining: "核心训练"
        case .highIntensityIntervalTraining: "高强度间歇训练"
        case .elliptical: "椭圆机"
        case .rowing: "划船"
        case .stairClimbing, .stairs, .stepTraining: "爬楼梯"
        case .jumpRope: "跳绳"
        case .cardioDance, .socialDance: "跳舞"
        case .badminton: "羽毛球"
        case .tableTennis: "乒乓球"
        case .tennis: "网球"
        case .basketball: "篮球"
        case .soccer: "足球"
        default: "体能训练"
        }
    }

    static func day(_ d: Date) -> String { d.formatted(.dateTime.month().day()) }

    /// 一天一行；一天都没有记录是空的
    static func each(_ r: [(Date, Double?)], _ unit: String) -> String {
        r.allSatisfy { ($0.1 ?? 0) == 0 } ? "" : r.map { d, n in "\(day(d))：" + (n.map { "\(Int($0)) \(unit)" } ?? "没有记录") }.joined(separator: "\n")
    }

    static func read(_ k: Kind, days: Int) async throws -> String {
        switch k {
        case .steps:
            let r = try await daily(HKQuantityType(.stepCount), unit: .count(), days: days)
            return each(r, "步")
        case .energy:
            let r = try await daily(HKQuantityType(.activeEnergyBurned), unit: .kilocalorie(), days: days)
            return each(r, "千卡")
        case .heart:
            let live = Wrist.heartNow()      // 手表上开着实时心率的话，先说现在的
            let s: [HKQuantitySample]
            do { s = try await samples(HKQuantityType(.heartRate), as: HKQuantitySample.self, days: days, limit: 1) } catch { if let live { return live }; throw error }
            guard let last = s.first else { return live ?? "" }
            let bpm = HKUnit.count().unitDivided(by: .minute())
            let start = Calendar.current.date(byAdding: .day, value: -days, to: .now)!
            let q = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(.heartRate), predicate: HKQuery.predicateForSamples(withStart: start, end: .now)), options: [.discreteMin, .discreteMax, .discreteAverage])
            let st = try? await q.result(for: store)
            func n(_ q: HKQuantity?) -> Int { Int(q?.doubleValue(for: bpm) ?? 0) }
            return (live.map { $0 + "\n" } ?? "") + "最近一次：\(n(last.quantity)) 次/分（\(last.startDate.formatted(date: .abbreviated, time: .shortened))）" + (st.map { "\n这几天：最低 \(n($0.minimumQuantity()))，最高 \(n($0.maximumQuantity()))，平均 \(n($0.averageQuantity()))" } ?? "")
        case .weight:
            let s = try await samples(HKQuantityType(.bodyMass), as: HKQuantitySample.self, days: days, limit: 10)
            return s.map { "\(day($0.startDate))：" + String(format: "%.1f 公斤", $0.quantity.doubleValue(for: .gramUnit(with: .kilo))) }.joined(separator: "\n")
        case .sleep:
            let s = try await samples(HKCategoryType(.sleepAnalysis), as: HKCategorySample.self, days: days, limit: 2000)
            let asleep = s.filter { [HKCategoryValueSleepAnalysis.asleepCore, .asleepDeep, .asleepREM, .asleepUnspecified].map(\.rawValue).contains($0.value) }
            guard !asleep.isEmpty else { return "" }
            return Health.sleeps(asleep.map { ($0.startDate, $0.endDate) }).reversed().map { n in
                "\(day(n.to))：睡了 \(Int(n.slept / 3600)) 小时 \(Int(n.slept.truncatingRemainder(dividingBy: 3600) / 60)) 分（\(n.from.formatted(date: .omitted, time: .shortened)) 到 \(n.to.formatted(date: .omitted, time: .shortened))）"
            }.joined(separator: "\n")
        case .workouts:
            let s = try await samples(HKWorkoutType.workoutType(), as: HKWorkout.self, days: days, limit: 30)
            return s.map { w in
                "\(day(w.startDate)) \(w.startDate.formatted(date: .omitted, time: .shortened))：\(Health.sport(w.workoutActivityType)) \(Int(w.duration / 60)) 分钟" + (w.totalDistance.map { String(format: "，%.1f 公里", $0.doubleValue(for: .meterUnit(with: .kilo))) } ?? "")
            }.joined(separator: "\n")
        }
    }
}

extension Home {
    /// 存盘前把读到的健康数据拿掉：苹果不许把个人健康信息放进 iCloud（备份会进 iCloud）
    nonisolated static func unhealthy(_ acts: [Act]) -> [Act] {
        acts.map { a in
            guard a.name == "health_read", !a.result.isEmpty, !a.refused || a.result.hasPrefix("〔"), !a.result.hasPrefix("最近 ") else { return a }      // 没读成的那句里没有健康数据，原样留着：重开还是画叉
            var b = a
            b.result = "（读过健康数据，原始数据不保存）"
            return b
        }
    }

    /// 工具 health_read
    func healthRead(_ d: [String: Any]) async -> String {
        guard HKHealthStore.isHealthDataAvailable() else { return "这台设备没有健康数据" }
        guard let k = (d["kind"] as? String).flatMap(Health.Kind.init(rawValue:)) else { return "kind 只能是：" + Health.Kind.allCases.map(\.rawValue).joined(separator: "、") }
        let days = min(max((d["days"] as? Int) ?? 7, 1), 30)
        // 健康数据要发给这家 AI：先在聊天里问她（苹果审核 5.1.2：发给第三方 AI 要讲清楚、要她明确同意）
        guard granted("health", "all") else { return asking("健康数据", kind: "health", id: "all") }
        guard await Health.ask(k) else { return "没能打开健康数据" }
        guard UIApplication.shared.isProtectedDataAvailable else { return "没看成：手机锁着，健康数据要解锁才读得到" }
        let text: String
        do { text = try await Health.read(k, days: days) } catch {
            guard (error as? HKError)?.code == .errorNoData else { return "没看成：健康数据这会儿读不出来，过一会儿再试" }      // 出了错，跟「没有记录」是两回事
            text = ""
        }
        return text.isEmpty ? "最近 \(days) 天没有\(k.name)数据（也可能对方没允许 Yowo 读取，可以在 健康 App → 共享 → App → Yowo 里打开）" : "〔\(k.name)，最近 \(days) 天〕\n" + text
    }
}
