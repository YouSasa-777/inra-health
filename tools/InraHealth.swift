// 由 tools/patch.py 自动拼进 AppDelegate.swift，不要单独加进 Xcode 工程
import Foundation
import HealthKit
import UIKit

final class InraHealth {
    static let shared = InraHealth()

    private let store = HKHealthStore()
    private let endpoint = URL(string: "https://health-why.pages.dev/api/ingest")!
    private let diagEndpoint = URL(string: "https://health-why.pages.dev/api/diag")!
    private let ingestKey = "__INRA_KEY__"
    private let lock = NSLock()
    private var metrics: [String: Double] = [:]

    static func start() {
        guard HKHealthStore.isHealthDataAvailable() else {
            alert("这台设备没有健康数据", "HealthKit 不可用。")
            return
        }
        diag("launch bundle=\(Bundle.main.bundleIdentifier ?? "?")")
        InraHealth.shared.sync()
    }

    // MARK: - 自检上报

    static func diag(_ text: String) {
        NSLog("[Inra] %@", text)
        var req = URLRequest(url: InraHealth.shared.diagEndpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
        let df = ISO8601DateFormatter()
        req.httpBody = (df.string(from: Date()) + " " + text).data(using: .utf8)
        URLSession.shared.dataTask(with: req).resume()
    }

    static func alert(_ title: String, _ message: String) {
        DispatchQueue.main.async {
            var win: UIWindow?
            if #available(iOS 13.0, *) {
                win = UIApplication.shared.connectedScenes
                    .compactMap { $0 as? UIWindowScene }
                    .flatMap { $0.windows }
                    .first(where: { $0.isKeyWindow })
            }
            if win == nil { win = UIApplication.shared.keyWindow }
            guard let root = win?.rootViewController else { return }
            var top = root
            while let p = top.presentedViewController { top = p }
            let ac = UIAlertController(title: title, message: message, preferredStyle: .alert)
            ac.addAction(UIAlertAction(title: "知道了", style: .default))
            top.present(ac, animated: true)
        }
    }

    private func qtype(_ id: HKQuantityTypeIdentifier) -> HKQuantityType? {
        return HKObjectType.quantityType(forIdentifier: id)
    }

    private var readTypes: Set<HKObjectType> {
        var set = Set<HKObjectType>()
        let ids: [HKQuantityTypeIdentifier] = [.restingHeartRate, .heartRateVariabilitySDNN,
                                               .stepCount, .activeEnergyBurned,
                                               .bodyMass, .bodyFatPercentage, .respiratoryRate]
        for id in ids { if let t = qtype(id) { set.insert(t) } }
        if let s = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) { set.insert(s) }
        return set
    }

    func sync() {
        // 先记下授权现状：0=未决定 1=已拒绝 2=已授权
        var status = ""
        for id in [HKQuantityTypeIdentifier.restingHeartRate, .heartRateVariabilitySDNN, .stepCount] {
            if let t = qtype(id) { status += "\(id.rawValue)=\(store.authorizationStatus(for: t).rawValue) " }
        }
        InraHealth.diag("before requestAuth " + status)

        store.requestAuthorization(toShare: Set<HKSampleType>(), read: readTypes) { [weak self] ok, err in
            InraHealth.diag("requestAuth ok=\(ok) err=\(err?.localizedDescription ?? "nil")")
            guard let self = self else { return }
            guard ok else {
                InraHealth.alert("健康权限没拿到", (err?.localizedDescription ?? "系统没给错误信息") + "\n\n这条信息已上传到看板后台。")
                return
            }
            self.collect { payload in
                guard let payload = payload else {
                    InraHealth.diag("collect 空结果")
                    InraHealth.alert("授权通过了，但没读到数据", "可能是权限列表里的具体项目没勾上，或者健康 App 里本来没有这些数据。")
                    return
                }
                self.post(payload)
            }
        }
    }

    // MARK: - 采集

    private func put(_ key: String, _ value: Double?, scale: Double = 1.0) {
        guard let v = value, v.isFinite else { return }
        lock.lock(); metrics[key] = (v * scale * 100).rounded() / 100; lock.unlock()
    }

    private func collect(_ done: @escaping ([String: Any]?) -> Void) {
        metrics.removeAll()
        let group = DispatchGroup()
        let now = Date()
        let start = Calendar.current.startOfDay(for: now)

        func sum(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, _ key: String) {
            guard let t = qtype(id) else { return }
            let p = HKQuery.predicateForSamples(withStart: start, end: now, options: .strictStartDate)
            group.enter()
            let q = HKStatisticsQuery(quantityType: t, quantitySamplePredicate: p, options: .cumulativeSum) { [weak self] _, res, _ in
                self?.put(key, res?.sumQuantity()?.doubleValue(for: unit))
                group.leave()
            }
            store.execute(q)
        }

        func avg(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, _ key: String) {
            guard let t = qtype(id) else { return }
            let p = HKQuery.predicateForSamples(withStart: start, end: now, options: .strictStartDate)
            group.enter()
            let q = HKStatisticsQuery(quantityType: t, quantitySamplePredicate: p, options: .discreteAverage) { [weak self] _, res, _ in
                self?.put(key, res?.averageQuantity()?.doubleValue(for: unit))
                group.leave()
            }
            store.execute(q)
        }

        func latest(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, _ key: String, scale: Double = 1.0) {
            guard let t = qtype(id) else { return }
            let from = Calendar.current.date(byAdding: .day, value: -30, to: now) ?? now
            let p = HKQuery.predicateForSamples(withStart: from, end: now, options: [])
            let sort = [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]
            group.enter()
            let q = HKSampleQuery(sampleType: t, predicate: p, limit: 1, sortDescriptors: sort) { [weak self] _, samples, _ in
                if let s = samples?.first as? HKQuantitySample {
                    self?.put(key, s.quantity.doubleValue(for: unit), scale: scale)
                }
                group.leave()
            }
            store.execute(q)
        }

        avg(.restingHeartRate, HKUnit.count().unitDivided(by: .minute()), "rhr")
        avg(.heartRateVariabilitySDNN, HKUnit.secondUnit(with: .milli), "hrv")
        avg(.respiratoryRate, HKUnit.count().unitDivided(by: .minute()), "resp")
        sum(.stepCount, HKUnit.count(), "steps")
        sum(.activeEnergyBurned, HKUnit.kilocalorie(), "active_kcal")
        latest(.bodyMass, HKUnit.gramUnit(with: .kilo), "weight")
        latest(.bodyFatPercentage, HKUnit.percent(), "bodyfat", scale: 100)

        readSleep(group: group, now: now)

        group.notify(queue: .main) { [weak self] in
            guard let self = self else { return }
            self.lock.lock()
            let snapshot = self.metrics
            self.lock.unlock()
            guard !snapshot.isEmpty else { done(nil); return }
            InraHealth.diag("collect keys=" + snapshot.keys.sorted().joined(separator: ","))
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd"
            df.timeZone = TimeZone.current
            done(["date": df.string(from: now), "metrics": snapshot])
        }
    }

    // 昨夜睡眠：从 18 小时前到现在，只算睡着的那几段
    private func readSleep(group: DispatchGroup, now: Date) {
        guard let t = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else { return }
        let from = Calendar.current.date(byAdding: .hour, value: -18, to: now) ?? now.addingTimeInterval(-64800)
        let p = HKQuery.predicateForSamples(withStart: from, end: now, options: [])
        group.enter()
        let q = HKSampleQuery(sampleType: t, predicate: p, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { [weak self] _, samples, _ in
            var asleep = 0.0, deep = 0.0, rem = 0.0, core = 0.0
            if let list = samples as? [HKCategorySample] {
                for s in list {
                    let min = s.endDate.timeIntervalSince(s.startDate) / 60.0
                    guard min > 0 else { continue }
                    // 用原始整型判断，避开 iOS 16 才有的枚举（部署目标 13）
                    // 0 inBed / 1 asleep / 2 awake / 3 core / 4 deep / 5 rem
                    switch s.value {
                    case 4:
                        deep += min; asleep += min
                    case 5:
                        rem += min; asleep += min
                    case 3:
                        core += min; asleep += min
                    case 1:
                        asleep += min
                    default:
                        break
                    }
                }
            }
            guard let self = self, asleep > 0 else { group.leave(); return }
            self.lock.lock()
            if asleep > 0 { self.metrics["sleep_h"] = (asleep / 60.0 * 100).rounded() / 100 }
            if deep > 0 { self.metrics["sleep_deep"] = (deep / 60.0 * 100).rounded() / 100 }
            if rem > 0 { self.metrics["sleep_rem"] = (rem / 60.0 * 100).rounded() / 100 }
            if core > 0 { self.metrics["sleep_core"] = (core / 60.0 * 100).rounded() / 100 }
            self.lock.unlock()
            group.leave()
        }
        store.execute(q)
    }

    // MARK: - 上传

    private func post(_ payload: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: []) else { return }
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(ingestKey, forHTTPHeaderField: "x-inra-key")
        req.httpBody = data
        URLSession.shared.dataTask(with: req) { data, _, _ in
            if let d = data, let s = String(data: d, encoding: .utf8) {
                NSLog("[Inra] 上传返回: %@", s)
            }
        }.resume()
    }
}
