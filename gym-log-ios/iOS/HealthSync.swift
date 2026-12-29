import Foundation
import HealthKit
import UIKit
import WebKit

// Apple Health link. Writes Gym Log's food, water, weigh-ins and workouts to Health so other apps (like Crunch) can read them,
// and reads what the Apple Watch or other apps put in Health (active calories, steps, workouts, weight, sleep, HRV, heart rate, resting pulse) to show in Gym Log.
// Every sample carries a Gym Log sync identifier, and what was written is remembered on the phone, so nothing is written twice.
final class HealthSync: NSObject, WKScriptMessageHandler {
    static let shared = HealthSync()
    private let store = HKHealthStore()
    weak var webView: WKWebView?
    private var running = false
    private var again = false
    private var pending: DispatchWorkItem?

    private static let central = TimeZone(identifier: "America/Chicago")!
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = HealthSync.central; return c }

    private func q(_ id: HKQuantityTypeIdentifier) -> HKQuantityType { HKObjectType.quantityType(forIdentifier: id)! }
    private var shareTypes: Set<HKSampleType> {
        [q(.dietaryEnergyConsumed), q(.dietaryProtein), q(.dietaryFatTotal), q(.dietaryCarbohydrates), q(.bodyMass), q(.dietaryWater), HKObjectType.workoutType()]
    }
    private var readTypes: Set<HKObjectType> {
        [q(.activeEnergyBurned), q(.stepCount), q(.bodyMass), HKObjectType.workoutType(), q(.dietaryEnergyConsumed), q(.dietaryProtein),
         q(.heartRateVariabilitySDNN), q(.restingHeartRate), q(.heartRate), HKObjectType.categoryType(forIdentifier: .sleepAnalysis)!]
    }

    // The page pings "sync" after you save food or a set.
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        schedule(after: 2)
    }

    func schedule(after seconds: Double) {
        DispatchQueue.main.async {
            self.pending?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.start() }
            self.pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        }
    }

    private func start() {
        // Only the iPhone talks to Apple Health. An iPad has its own copy of Health and no record of what the phone already wrote,
        // so it would write his food, water and workouts a second time and could send up emptier sleep and pulse numbers.
        // On the iPad the app shows what the phone sent to the log.
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        guard HKHealthStore.isHealthDataAvailable() else { return }
        if running { again = true; return }
        running = true
        // iOS shows the Health permission sheet only the first time; after that this returns right away.
        store.requestAuthorization(toShare: shareTypes, read: readTypes) { _, _ in
            Task {
                var report: [String: Any] = [:]
                do { report = try await self.sync() } catch { report = ["ok": false, "error": String(describing: error)] }
                let extra = await self.readToday()
                for (k, v) in extra { report[k] = v }
                let recovery = await self.syncRecovery()
                for (k, v) in recovery { report[k] = v }
                self.send(report)
                DispatchQueue.main.async {
                    self.running = false
                    if self.again { self.again = false; self.schedule(after: 3) }
                }
            }
        }
    }

    // MARK: - Write Gym Log data to Health

    private struct Feed: Decodable {
        struct Food: Decodable { let id: String; let date: String; let name: String; let amount: String?; let calories: Double?; let protein: Double?; let fat: Double?; let carbs: Double?; let createdAt: String }
        struct Body: Decodable { let date: String; let weight: Double }
        struct Session: Decodable { let date: String; let workout: String?; let start: String; let end: String; let sets: Int }
        struct Water: Decodable { let id: String; let date: String; let ml: Double; let createdAt: String }
        let foods: [Food]; let body: [Body]; let sessions: [Session]; let water: [Water]?
    }

    private func dayString(_ d: Date) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    private func date(_ day: String, hour: Int) -> Date? {
        let p = day.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: hour))
    }
    private func parseTime(_ s: String) -> Date? {
        let a = ISO8601DateFormatter(); a.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = a.date(from: s) { return d }
        let b = ISO8601DateFormatter(); b.formatOptions = [.withInternetDateTime]
        if let d = b.date(from: s) { return d }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.date(from: s)
    }

    private let defaults = UserDefaults.standard
    private func dict(_ key: String) -> [String: String] { defaults.dictionary(forKey: key) as? [String: String] ?? [:] }

    private func sync() async throws -> [String: Any] {
        let today = Date()
        let fromDate = cal.date(byAdding: .day, value: -13, to: today)!
        let from = dayString(fromDate)
        var req = URLRequest(url: URL(string: "https://\(WebContainer.host)/api/health/feed?from=\(from)")!)
        req.setValue(DeviceKey.value, forHTTPHeaderField: "x-gym-key")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return ["ok": false, "error": "feed"] }
        let feed = try JSONDecoder().decode(Feed.self, from: data)

        var wroteFoods = 0, wroteWeights = 0, wroteWorkouts = 0, wroteWater = 0, removed = 0
        var failed: [String] = []   // one kind that can't save doesn't stop the others

        // Food: one sample per nutrient, stamped with the food's name.
        var syncedFoods = dict("hk.foods")   // food id -> day and numbers, so an edit goes to Health too
        let kinds: [(String, HKQuantityTypeIdentifier, HKUnit, KeyPath<Feed.Food, Double?>)] = [
            ("cal", .dietaryEnergyConsumed, HKUnit.kilocalorie(), \Feed.Food.calories),
            ("p", .dietaryProtein, HKUnit.gram(), \Feed.Food.protein),
            ("f", .dietaryFatTotal, HKUnit.gram(), \Feed.Food.fat),
            ("c", .dietaryCarbohydrates, HKUnit.gram(), \Feed.Food.carbs)]
        var samples: [HKSample] = []
        var newIds: [String: String] = [:]
        let version = Int(Date().timeIntervalSince1970)
        for food in feed.foods {
            let stamp = "\(food.date)|\(food.name)|\(food.calories ?? 0)|\(food.protein ?? 0)|\(food.fat ?? 0)|\(food.carbs ?? 0)"
            if syncedFoods[food.id] == stamp { continue }
            guard let t = parseTime(food.createdAt) else { continue }
            for (k, id, unit, path) in kinds {
                guard let v = food[keyPath: path], v > 0 else { continue }
                let meta: [String: Any] = [HKMetadataKeyFoodType: food.name,
                                           HKMetadataKeySyncIdentifier: "gymlog-food-\(food.id)-\(k)",
                                           HKMetadataKeySyncVersion: version]
                samples.append(HKQuantitySample(type: q(id), quantity: HKQuantity(unit: unit, doubleValue: v), start: t, end: t, metadata: meta))
            }
            newIds[food.id] = stamp
        }
        if !samples.isEmpty {
            if (try? await store.save(samples)) != nil {
                for (k, v) in newIds { syncedFoods[k] = v }
                wroteFoods = newIds.count
            } else { failed.append("food") }
        }
        // Foods deleted in Gym Log come out of Health too.
        let liveIds = Set(feed.foods.map(\.id))
        let gone = syncedFoods.filter { $0.value >= from && !liveIds.contains($0.key) }.map(\.key)
        if !gone.isEmpty {
            let syncIds = gone.flatMap { fid in kinds.map { "gymlog-food-\(fid)-\($0.0)" } }
            let pred = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: syncIds)
            for (_, id, _, _) in kinds { _ = try? await deleteObjects(of: q(id), predicate: pred) }
            for g in gone { syncedFoods[g] = nil }
            removed = gone.count
        }
        defaults.set(syncedFoods, forKey: "hk.foods")

        // Weigh-ins: one per morning, replaced if the number changes.
        var syncedWeights = dict("hk.weights")  // day -> weight text
        var wSamples: [HKSample] = []
        var wNew: [String: String] = [:]
        for b in feed.body {
            let text = String(format: "%.1f", b.weight)
            if syncedWeights[b.date] == text { continue }
            guard let t = date(b.date, hour: 7) else { continue }
            let meta: [String: Any] = [HKMetadataKeySyncIdentifier: "gymlog-weight-\(b.date)",
                                       HKMetadataKeySyncVersion: Int(Date().timeIntervalSince1970)]
            wSamples.append(HKQuantitySample(type: q(.bodyMass), quantity: HKQuantity(unit: .pound(), doubleValue: b.weight), start: t, end: t, metadata: meta))
            wNew[b.date] = text
        }
        if !wSamples.isEmpty {
            if (try? await store.save(wSamples)) != nil {
                for (k, v) in wNew { syncedWeights[k] = v }
                wroteWeights = wNew.count
            } else { failed.append("weigh-ins") }
        }
        // A weigh-in taken back in Gym Log comes out of Health too.
        let liveDays = Set(feed.body.map(\.date))
        let goneDays = syncedWeights.keys.filter { $0 >= from && !liveDays.contains($0) }
        if !goneDays.isEmpty {
            let pred = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: goneDays.map { "gymlog-weight-\($0)" })
            _ = try? await deleteObjects(of: q(.bodyMass), predicate: pred)
            for d in goneDays { syncedWeights[d] = nil }
        }
        defaults.set(syncedWeights, forKey: "hk.weights")

        // Water: one sample per entry, at the time it was logged. Entries undone in Gym Log come out of Health.
        var syncedWater = dict("hk.water")  // water id -> day and amount
        let water = feed.water ?? []
        var waterSamples: [HKSample] = []
        var waterNew: [String: String] = [:]
        for w in water where w.ml > 0 && syncedWater[w.id] != "\(w.date)|\(w.ml)" {
            guard let t = parseTime(w.createdAt) else { continue }
            let meta: [String: Any] = [HKMetadataKeySyncIdentifier: "gymlog-water-\(w.id)", HKMetadataKeySyncVersion: version]
            waterSamples.append(HKQuantitySample(type: q(.dietaryWater), quantity: HKQuantity(unit: .literUnit(with: .milli), doubleValue: w.ml), start: t, end: t, metadata: meta))
            waterNew[w.id] = "\(w.date)|\(w.ml)"
        }
        if !waterSamples.isEmpty {
            if (try? await store.save(waterSamples)) != nil {
                for (k, v) in waterNew { syncedWater[k] = v }
                wroteWater = waterNew.count
            } else { failed.append("water") }
        }
        let liveWater = Set(water.map(\.id))
        let goneWater = syncedWater.filter { $0.value >= from && !liveWater.contains($0.key) }.map(\.key)
        if !goneWater.isEmpty {
            let pred = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: goneWater.map { "gymlog-water-\($0)" })
            _ = try? await deleteObjects(of: q(.dietaryWater), predicate: pred)
            for g in goneWater { syncedWater[g] = nil }
        }
        defaults.set(syncedWater, forKey: "hk.water")

        // Workouts: one strength workout per day you logged sets, unless the Watch or another app already recorded one then.
        var syncedWorkouts = dict("hk.workouts")  // day -> "saved" or "watch"
        for s in feed.sessions {
            if syncedWorkouts[s.date] != nil { continue }
            if s.date == dayString(today) && !isFinished(s) { continue }
            guard let first = parseTime(s.start), let last = parseTime(s.end) else { continue }
            var start = first.addingTimeInterval(-5 * 60), end = last.addingTimeInterval(2 * 60)
            if end.timeIntervalSince(start) < 20 * 60 { end = last; start = last.addingTimeInterval(-60 * 60) }  // logged all at once: assume an hour
            if try await otherWorkout(from: start.addingTimeInterval(-30 * 60), to: end.addingTimeInterval(30 * 60)) {
                syncedWorkouts[s.date] = "watch"; continue
            }
            try await saveWorkout(day: s.date, name: s.workout ?? "Forty", start: start, end: end)
            syncedWorkouts[s.date] = "saved"; wroteWorkouts += 1
        }
        defaults.set(syncedWorkouts, forKey: "hk.workouts")

        return ["ok": failed.isEmpty, "error": failed.joined(separator: ", "), "at": ISO8601DateFormatter().string(from: Date()),
                "wrote": ["foods": wroteFoods, "weights": wroteWeights, "workouts": wroteWorkouts, "water": wroteWater, "removedFoods": removed]]
    }

    // Today's session counts once you've been done for an hour (no new sets), so a workout in progress isn't cut short.
    private func isFinished(_ s: Feed.Session) -> Bool {
        guard let last = parseTime(s.end) else { return false }
        return Date().timeIntervalSince(last) > 60 * 60
    }

    private func deleteObjects(of type: HKObjectType, predicate: NSPredicate) async throws -> Int {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Int, Error>) in
            store.deleteObjects(of: type, predicate: predicate) { _, n, err in
                if let err = err { c.resume(throwing: err) } else { c.resume(returning: n) }
            }
        }
    }

    private func otherWorkout(from: Date, to: Date) async throws -> Bool {
        let pred = HKQuery.predicateForSamples(withStart: from, end: to, options: [])
        let list = try await samples(of: HKObjectType.workoutType(), predicate: pred, limit: 20)
        let me = HKSource.default().bundleIdentifier
        return list.contains { $0.sourceRevision.source.bundleIdentifier != me }
    }

    private func saveWorkout(day: String, name: String, start: Date, end: Date) async throws {
        let cfg = HKWorkoutConfiguration()
        cfg.activityType = .traditionalStrengthTraining
        cfg.locationType = .indoor
        let b = HKWorkoutBuilder(healthStore: store, configuration: cfg, device: HKDevice.local())
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            b.beginCollection(withStart: start) { _, err in if let err = err { c.resume(throwing: err) } else { c.resume() } }
        }
        let meta: [String: Any] = [HKMetadataKeySyncIdentifier: "gymlog-workout-\(day)", HKMetadataKeySyncVersion: 1,
                                   HKMetadataKeyWorkoutBrandName: "Forty: \(name)", HKMetadataKeyIndoorWorkout: true]
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            b.addMetadata(meta) { _, err in if let err = err { c.resume(throwing: err) } else { c.resume() } }
        }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            b.endCollection(withEnd: end) { _, err in if let err = err { c.resume(throwing: err) } else { c.resume() } }
        }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            b.finishWorkout { _, err in if let err = err { c.resume(throwing: err) } else { c.resume() } }
        }
    }

    private func samples(of type: HKSampleType, predicate: NSPredicate, limit: Int) async throws -> [HKSample] {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<[HKSample], Error>) in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: limit, sortDescriptors: [sort]) { _, res, err in
                if let err = err { c.resume(throwing: err) } else { c.resume(returning: res ?? []) }
            }
            store.execute(query)
        }
    }

    // MARK: - Read what the Watch and other apps put in Health

    // Health's own total, which counts a minute once when the iPhone and the Watch both recorded it.
    private func activeKcal(_ predicate: NSPredicate) async -> Double? {
        await withCheckedContinuation { (c: CheckedContinuation<Double?, Never>) in
            let query = HKStatisticsQuery(quantityType: q(.activeEnergyBurned), quantitySamplePredicate: predicate, options: .cumulativeSum) { _, stats, _ in
                c.resume(returning: stats?.sumQuantity()?.doubleValue(for: .kilocalorie()))
            }
            store.execute(query)
        }
    }

    // Health's own total per Central day (the same figure the Health app shows): a minute or a step recorded by both the iPhone and the Watch counts once.
    private func dailySums(_ id: HKQuantityTypeIdentifier, unit: HKUnit, from: Date, to: Date) async -> [String: Double] {
        await withCheckedContinuation { (c: CheckedContinuation<[String: Double], Never>) in
            let pred = HKQuery.predicateForSamples(withStart: from, end: to, options: [])
            let query = HKStatisticsCollectionQuery(quantityType: q(id), quantitySamplePredicate: pred, options: .cumulativeSum,
                                                    anchorDate: cal.startOfDay(for: from), intervalComponents: DateComponents(day: 1))
            query.initialResultsHandler = { _, results, _ in
                var out: [String: Double] = [:]
                results?.enumerateStatistics(from: from, to: to) { stats, _ in
                    if let v = stats.sumQuantity()?.doubleValue(for: unit) { out[self.dayString(stats.startDate)] = v }
                }
                c.resume(returning: out)
            }
            store.execute(query)
        }
    }

    private func readToday() async -> [String: Any] {
        var out: [String: Any] = [:]
        let now = Date()
        let dayStart = cal.startOfDay(for: now)
        let me = HKSource.default().bundleIdentifier
        let todayPred = HKQuery.predicateForSamples(withStart: dayStart, end: now, options: [])

        if let kcal = await activeKcal(todayPred) { out["activeCalToday"] = Int(kcal.rounded()) }
        if let wk = try? await samples(of: HKObjectType.workoutType(), predicate: todayPred, limit: 10) {
            out["workoutsToday"] = wk.compactMap { $0 as? HKWorkout }
                .filter { $0.sourceRevision.source.bundleIdentifier != me }
                .map { w -> [String: Any] in
                    var e = 0.0
                    if let st = w.statistics(for: self.q(.activeEnergyBurned)), let s = st.sumQuantity() { e = s.doubleValue(for: .kilocalorie()) }
                    return ["app": w.sourceRevision.source.name, "minutes": Int((w.duration / 60).rounded()), "cal": Int(e.rounded()),
                            "type": w.workoutActivityType == .traditionalStrengthTraining ? "Strength" : (w.workoutActivityType == .functionalStrengthTraining ? "Strength" : "Workout")]
                }
        }
        let weekPred = HKQuery.predicateForSamples(withStart: cal.date(byAdding: .day, value: -7, to: now), end: now, options: [])
        if let bm = try? await samples(of: q(.bodyMass), predicate: weekPred, limit: 20),
           let other = bm.compactMap({ $0 as? HKQuantitySample }).first(where: { $0.sourceRevision.source.bundleIdentifier != me }) {
            out["otherWeight"] = ["lb": (other.quantity.doubleValue(for: .pound()) * 10).rounded() / 10, "app": other.sourceRevision.source.name,
                                  "day": dayString(other.startDate)]
        }
        return out
    }

    // MARK: - Sleep, HRV and resting pulse to Forty

    // Each day also goes up in two halves, because a reading first thing in the morning says more than one after coffee, a pre-workout or training.
    // The halves are sent as they are: how much more an early one counts is decided on the server (web/src/morning.js).
    // A reading before 8:00:00 AM US Central is early, one at 8:00:00 or later is late. It goes by the hour on the clock, so it holds on the two days a year the clocks change.
    private static let earlyHour = 8
    private func isEarly(_ t: Date) -> Bool { cal.component(.hour, from: t) < HealthSync.earlyHour }

    private struct Halves { var early: [Double] = []; var late: [Double] = [] }

    // One resting pulse out of many still readings: the 25th percentile, and only from 5 readings up.
    // Resting pulse means the low end of his pulse while at rest (Apple describes its own figure that way), so the median is too high: it follows every coffee and hour at the desk.
    // The single lowest reading is too low, and one bad reading would set it. With 5 readings this is the second lowest, so no one reading decides it.
    // Both halves use the same rule, so they can be set against each other.
    private static let minStill = 5
    private static func resting(_ list: [Double]) -> Double? {
        guard list.count >= minStill else { return nil }
        let s = list.sorted()
        let at = 0.25 * Double(s.count - 1)
        let i = Int(at)
        let next = min(i + 1, s.count - 1)
        return s[i] + (s[next] - s[i]) * (at - Double(i))
    }
    private static func mean(_ list: [Double]) -> Double? { list.isEmpty ? nil : list.reduce(0.0, +) / Double(list.count) }

    // Adds a measure's halves to a day: hrvEarly, hrvEarlyN (how many readings), hrvLate, hrvLateN. A half with no figure is left out.
    private func add(_ halves: Halves, as key: String, to row: inout [String: Any], figure: ([Double]) -> Double?) {
        if let v = figure(halves.early) { row[key + "Early"] = (v * 10).rounded() / 10; row[key + "EarlyN"] = halves.early.count }
        if let v = figure(halves.late) { row[key + "Late"] = (v * 10).rounded() / 10; row[key + "LateN"] = halves.late.count }
    }

    // Pulse readings taken at rest, by day. Health does the sorting out: only readings marked sedentary come back, which Apple Watch sets when he has been still for at least 5 minutes.
    // Readings with no mark (some apps, or when the watch can't tell) are left out. Still is not the same as rested: Apple warns that sitting down after a hard workout counts as sedentary
    // with the pulse still high. So anything inside a workout, or in the hour after one, is left out too.
    // Health never says a permission was refused; it just returns nothing, and the day then goes up with Apple's own figure alone.
    private func stillPulse(from: Date, to: Date) async -> [String: Halves] {
        let still = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyHeartRateMotionContext, operatorType: .equalTo,
                                                value: NSNumber(value: HKHeartRateMotionContext.sedentary.rawValue))
        let span = HKQuery.predicateForSamples(withStart: from, end: to, options: .strictStartDate)
        let pred = NSCompoundPredicate(andPredicateWithSubpredicates: [span, still])
        guard let list = try? await samples(of: q(.heartRate), predicate: pred, limit: HKObjectQueryNoLimit), !list.isEmpty else { return [:] }
        let after: TimeInterval = 60 * 60
        let near = HKQuery.predicateForSamples(withStart: from.addingTimeInterval(-after), end: to, options: [])
        // No list of workouts, no telling which readings to leave out: better Apple's figure than a wrong one.
        guard let workouts = try? await samples(of: HKObjectType.workoutType(), predicate: near, limit: HKObjectQueryNoLimit) else { return [:] }
        let bpm = HKUnit.count().unitDivided(by: .minute())
        var out: [String: Halves] = [:]
        for case let s as HKQuantitySample in list {
            let t = s.startDate
            if workouts.contains(where: { t >= $0.startDate && t < $0.endDate.addingTimeInterval(after) }) { continue }
            let v = s.quantity.doubleValue(for: bpm)
            let day = dayString(t)
            if isEarly(t) { out[day, default: Halves()].early.append(v) } else { out[day, default: Halves()].late.append(v) }
        }
        return out
    }

    // The last 14 mornings, one row each. A number Health doesn't have (or won't share) is left out, so it never overwrites a saved one.
    private func syncRecovery() async -> [String: Any] {
        let now = Date()
        // Pulse readings run to hundreds a day and this runs after every food he saves: all 14 days once a day, then only today and yesterday. The server keeps the halves it has for the rest.
        let today = dayString(now)
        let reach = defaults.string(forKey: "hk.pulseDay2") == today ? 1 : 13
        let pulseFrom = cal.date(byAdding: .day, value: -reach, to: cal.startOfDay(for: now)) ?? cal.startOfDay(for: now)
        let pulse = await stillPulse(from: pulseFrom, to: now)
        // Steps and active (Move) calories, one total per day for the same 14 days, so a day he opens the app late (or after a trip) still fills in whole.
        let actFrom = cal.date(byAdding: .day, value: -13, to: cal.startOfDay(for: now)) ?? cal.startOfDay(for: now)
        let steps = await dailySums(.stepCount, unit: .count(), from: actFrom, to: now)
        let active = await dailySums(.activeEnergyBurned, unit: .kilocalorie(), from: actFrom, to: now)
        var days: [[String: Any]] = []
        for back in 0..<14 {
            guard let noon = cal.date(byAdding: .day, value: -back, to: cal.startOfDay(for: now).addingTimeInterval(12 * 3600)) else { continue }
            let dayStart = cal.startOfDay(for: noon)
            guard let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) else { continue }
            var row: [String: Any] = [:]
            // A night belongs to the morning you wake up: 6 PM the evening before to noon.
            if let h = await sleepHours(from: dayStart.addingTimeInterval(-6 * 3600), to: noon) { row["sleep"] = h }
            let day = HKQuery.predicateForSamples(withStart: dayStart, end: dayEnd, options: .strictStartDate)
            if let list = try? await samples(of: q(.heartRateVariabilitySDNN), predicate: day, limit: HKObjectQueryNoLimit) {
                var halves = Halves()
                for case let s as HKQuantitySample in list {
                    let v = s.quantity.doubleValue(for: .secondUnit(with: .milli))
                    if isEarly(s.startDate) { halves.early.append(v) } else { halves.late.append(v) }
                }
                if let all = HealthSync.mean(halves.early + halves.late) { row["hrv"] = Int(all.rounded()) }   // the plain average, for a server that doesn't know the halves
                add(halves, as: "hrv", to: &row, figure: HealthSync.mean)
            }
            // Apple can update the day's resting heart rate during the day: the lowest figure it gave counts (Travis, Dec 29: "Use the lowest")
            if let list = try? await samples(of: q(.restingHeartRate), predicate: day, limit: HKObjectQueryNoLimit) {
                let vals = list.compactMap { ($0 as? HKQuantitySample)?.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute())) }
                if let m = vals.min() { row["rhr"] = Int(m.rounded()) }
            }
            if let halves = pulse[dayString(noon)] { add(halves, as: "rhr", to: &row, figure: HealthSync.resting) }
            // The day's lowest resting reading: the second-lowest still reading (from 3 readings up), so one stray low sample can't set the day
            if let halves = pulse[dayString(noon)] {
                let all = (halves.early + halves.late).sorted()
                if all.count >= 3 { row["rhrLow"] = Int(all[1].rounded()); row["rhrLowN"] = all.count }
            }
            if let v = steps[dayString(noon)] { row["steps"] = Int(v.rounded()) }
            if let v = active[dayString(noon)] { row["activeCal"] = Int(v.rounded()) }
            if row.isEmpty { continue }
            row["date"] = dayString(noon)
            days.append(row)
        }
        guard !days.isEmpty else { return [:] }
        var out: [String: Any] = [:]
        if let first = days.first, first["date"] as? String == today { out["recovery"] = first }
        guard let body = try? JSONSerialization.data(withJSONObject: ["days": days]) else { return out }
        var req = URLRequest(url: URL(string: "https://\(WebContainer.host)/api/health/daily")!)
        req.httpMethod = "PUT"
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue(DeviceKey.value, forHTTPHeaderField: "x-gym-key")
        var saved = false
        if let answer = try? await URLSession.shared.data(for: req), (answer.1 as? HTTPURLResponse)?.statusCode == 200 {
            saved = true
            let reply = (try? JSONSerialization.jsonObject(with: answer.0)) as? [String: Any] ?? [:]
            // The server kept the halves, so the older days are done for today. A server that can't keep them yet gets all 14 days again next time.
            if (reply["split"] as? Bool) == true, !pulse.isEmpty { defaults.set(today, forKey: "hk.pulseDay2") }
            // Show today's figures the way Home does, with the early readings counting more.
            if var shown = out["recovery"] as? [String: Any], let latest = reply["latest"] as? [String: Any], (latest["date"] as? String) == today {
                for k in ["hrv", "rhr"] { if let v = latest[k] as? Double { shown[k] = v } }
                if let notes = latest["notes"] as? [String] { shown["notes"] = notes }
                out["recovery"] = shown
            }
        }
        out["recoverySaved"] = saved
        return out
    }

    // Hours asleep in the window. Watch sleep stages win over plain "asleep" blocks, and overlapping samples count once.
    private func sleepHours(from: Date, to: Date) async -> Double? {
        let pred = HKQuery.predicateForSamples(withStart: from, end: to, options: [])
        let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis)!
        guard let list = try? await samples(of: type, predicate: pred, limit: HKObjectQueryNoLimit) else { return nil }
        let all = list.compactMap { $0 as? HKCategorySample }
        let stages: Set<Int> = [HKCategoryValueSleepAnalysis.asleepCore.rawValue, HKCategoryValueSleepAnalysis.asleepDeep.rawValue, HKCategoryValueSleepAnalysis.asleepREM.rawValue]
        let staged = all.filter { stages.contains($0.value) }
        let use = staged.isEmpty ? all.filter { $0.value == HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue } : staged
        var total = 0.0
        var reached = from
        for s in use.sorted(by: { $0.startDate < $1.startDate }) {
            let a = max(s.startDate, reached), b = min(s.endDate, to)
            if b > a { total += b.timeIntervalSince(a); reached = b }
        }
        return total > 0 ? (total / 360).rounded() / 10 : nil
    }

    private func send(_ report: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: report), let json = String(data: data, encoding: .utf8) else { return }
        DispatchQueue.main.async {
            self.webView?.evaluateJavaScript("window.gymHealth && window.gymHealth(\(json))", completionHandler: nil)
        }
    }
}
