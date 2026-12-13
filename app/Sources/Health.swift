import HealthKit
import Foundation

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
    static func daily(_ t: HKQuantityType, unit: HKUnit, days: Int) async -> [(Date, Double)] {
        let cal = Calendar.current, start = cal.date(byAdding: .day, value: -(days - 1), to: cal.startOfDay(for: .now))!
        let q = HKStatisticsCollectionQueryDescriptor(predicate: .quantitySample(type: t, predicate: HKQuery.predicateForSamples(withStart: start, end: .now)),
                                                      options: .cumulativeSum, anchorDate: start, intervalComponents: DateComponents(day: 1))
        guard let r = try? await q.result(for: store) else { return [] }
        var out: [(Date, Double)] = []
        r.enumerateStatistics(from: start, to: .now) { s, _ in out.append((s.startDate, s.sumQuantity()?.doubleValue(for: unit) ?? 0)) }
        return out
    }

    static func samples<T: HKSample>(_ t: HKSampleType, as: T.Type, days: Int, limit: Int = 500) async -> [T] {
        let start = Calendar.current.date(byAdding: .day, value: -days, to: .now)!
        let d = HKSampleQueryDescriptor(predicates: [.sample(type: t, predicate: HKQuery.predicateForSamples(withStart: start, end: .now))], sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)], limit: limit)
        return ((try? await d.result(for: store)) ?? []).compactMap { $0 as? T }
    }

    static func day(_ d: Date) -> String { d.formatted(.dateTime.month().day()) }

    static func read(_ k: Kind, days: Int) async -> String {
        switch k {
        case .steps:
            let r = await daily(HKQuantityType(.stepCount), unit: .count(), days: days)
            return r.allSatisfy({ $0.1 == 0 }) ? "" : r.map { "\(day($0.0))：\(Int($0.1)) 步" }.joined(separator: "\n")
        case .energy:
            let r = await daily(HKQuantityType(.activeEnergyBurned), unit: .kilocalorie(), days: days)
            return r.allSatisfy({ $0.1 == 0 }) ? "" : r.map { "\(day($0.0))：\(Int($0.1)) 千卡" }.joined(separator: "\n")
        case .heart:
            let s = await samples(HKQuantityType(.heartRate), as: HKQuantitySample.self, days: days, limit: 1)
            let live = Wrist.heartNow()      // 手表上开着实时心率的话，先说现在的
            guard let last = s.first else { return live ?? "" }
            let bpm = HKUnit.count().unitDivided(by: .minute())
            let start = Calendar.current.date(byAdding: .day, value: -days, to: .now)!
            let q = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(.heartRate), predicate: HKQuery.predicateForSamples(withStart: start, end: .now)), options: [.discreteMin, .discreteMax, .discreteAverage])
            let st = try? await q.result(for: store)
            func n(_ q: HKQuantity?) -> Int { Int(q?.doubleValue(for: bpm) ?? 0) }
            return (live.map { $0 + "\n" } ?? "") + "最近一次：\(n(last.quantity)) 次/分（\(last.startDate.formatted(date: .abbreviated, time: .shortened))）" + (st.map { "\n这几天：最低 \(n($0.minimumQuantity()))，最高 \(n($0.maximumQuantity()))，平均 \(n($0.averageQuantity()))" } ?? "")
        case .weight:
            let s = await samples(HKQuantityType(.bodyMass), as: HKQuantitySample.self, days: days, limit: 10)
            return s.map { "\(day($0.startDate))：" + String(format: "%.1f 公斤", $0.quantity.doubleValue(for: .gramUnit(with: .kilo))) }.joined(separator: "\n")
        case .sleep:
            let s = await samples(HKCategoryType(.sleepAnalysis), as: HKCategorySample.self, days: days, limit: 2000)
            let asleep = s.filter { [HKCategoryValueSleepAnalysis.asleepCore, .asleepDeep, .asleepREM, .asleepUnspecified].map(\.rawValue).contains($0.value) }
            guard !asleep.isEmpty else { return "" }
            // 手表和手机可能各记一份：重叠的时间段先合起来，再按醒来那天算每晚睡了多久、几点睡几点醒
            var spans: [(Date, Date)] = []
            for x in asleep.sorted(by: { $0.startDate < $1.startDate }) {
                if let l = spans.last, x.startDate <= l.1 { spans[spans.count - 1].1 = max(l.1, x.endDate) } else { spans.append((x.startDate, x.endDate)) }
            }
            var nights: [String: (Double, Date, Date)] = [:]
            for (a, b) in spans {
                let k = day(b)
                let o = nights[k] ?? (0, a, b)
                nights[k] = (o.0 + b.timeIntervalSince(a), min(o.1, a), max(o.2, b))
            }
            return nights.sorted { $0.value.2 > $1.value.2 }.map { k, v in
                "\(k)：睡了 \(Int(v.0 / 3600)) 小时 \(Int(v.0.truncatingRemainder(dividingBy: 3600) / 60)) 分（\(v.1.formatted(date: .omitted, time: .shortened)) 到 \(v.2.formatted(date: .omitted, time: .shortened))）"
            }.joined(separator: "\n")
        case .workouts:
            let s = await samples(HKWorkoutType.workoutType(), as: HKWorkout.self, days: days, limit: 30)
            return s.map { w in
                "\(day(w.startDate))：\(Int(w.duration / 60)) 分钟" + (w.totalDistance.map { String(format: "，%.1f 公里", $0.doubleValue(for: .meterUnit(with: .kilo))) } ?? "")
            }.joined(separator: "\n")
        }
    }
}

extension Home {
    /// 存盘前把读到的健康数据拿掉：苹果不许把个人健康信息放进 iCloud（备份会进 iCloud）
    nonisolated static func unhealthy(_ acts: [Act]) -> [Act] {
        acts.map { a in
            guard a.name == "health_read", !a.result.isEmpty else { return a }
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
        let text = await Health.read(k, days: days)
        return text.isEmpty ? "最近 \(days) 天没有\(k.name)数据（也可能对方没允许 Yowo 读取，可以在 健康 App → 共享 → App → Yowo 里打开）" : "〔\(k.name)，最近 \(days) 天〕\n" + text
    }
}
