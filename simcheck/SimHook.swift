#if DEBUG && targetEnvironment(simulator)
import SwiftUI
import CoreLocation
import WatchConnectivity
/// Side branch only: feeds the Watch app the state the phone would send, and runs behaviour checks.
enum SimHook {
    static let env = ProcessInfo.processInfo.environment
    static var scroll: Bool { env["SIM_SCROLL"] == "1" }
    static var dim: Bool { env["SIM_DIM"] == "1" }
    static func say(_ s: String) {
        print(s); fflush(stdout)
        guard let p = env["SIM_LOG"] else { return }
        if !FileManager.default.fileExists(atPath: p) { FileManager.default.createFile(atPath: p, contents: nil) }
        if let h = FileHandle(forWritingAtPath: p) { h.seekToEndOfFile(); h.write(Data((s + "\n").utf8)); try? h.close() }
    }
    static func get(_ m: Any, _ k: String) -> Any? { Mirror(reflecting: m).children.first { $0.label == k }?.value }
    static func opt(_ v: Any?) -> String { v.map { "\($0)" } ?? "?" }
    static func send(_ m: WatchModel, _ d: [String: Any]) { m.session(WCSession.default, didReceiveApplicationContext: d) }
    static func run(_ m: WatchModel) {
        if env["SIM_CHECK"] == "1" {   // same run-loop turn as start(): no fix can have arrived yet
            let w = opt(get(m, "wxTime")), l = opt(get(m, "last"))
            say("CHECK \(w == "nil" && l == "nil" ? "PASS" : "FAIL") A6-6 no weather request before a fix: wxTime \(w) last \(l)")
        }
        if env["SIM_CHECK"] == "1" { Task { @MainActor in await checks(m); exit(0) }; return }
        guard let s = env["SIM_STATE"], let d = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { send(m, d) }
        if env["SIM_PAGE"] == "1" { Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in m.page = 1 } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            say("STATE hole=\(m.hole) label=\(m.holeLabel) dist=\(opt(m.dist)) plays=\(opt(m.plays)) front=\(opt(m.front)) back=\(opt(m.back)) shots=\(m.shotCount) pinSet=\(m.pinSet) workout=\(m.workoutOn)")
            for h in m.hazards { say("  \(h.name) reach \(Int(h.reach)) carry \(Int(h.carry))") }
        }
    }
    @MainActor static func checks(_ m: WatchModel) async {
        func t(_ n: String, _ ok: Bool, _ d: String = "") { say("CHECK \(ok ? "PASS" : "FAIL") \(n) \(d)") }
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
        guard let lm = get(m, "lm") as? CLLocationManager else { t("reach lm", false); return }
        lm.stopUpdatingLocation(); lm.delegate = nil
        let mgr = CLLocationManager()
        func fix(_ la: Double, _ lo: Double, acc: Double = 5, age: Double = 0, speed: Double = 0) {
            m.locationManager(mgr, didUpdateLocations: [CLLocation(coordinate: .init(latitude: la, longitude: lo), altitude: 200,
                horizontalAccuracy: acc, verticalAccuracy: 5, course: 0, speed: speed, timestamp: Date().addingTimeInterval(-age))])
        }
        func st(_ hole: Int, _ pin: [Double], _ set: Bool, _ shots: Int, _ cur: Int) -> [String: Any] {
            ["course": "Kiowa", "club": "lk", "hole": hole, "pin": pin, "pinSet": set, "shots": shots, "cur": cur, "streamGPS": false]
        }
        let p6 = [33.588680, -97.017633]
        send(m, st(6, p6, true, 3, 6)); await wait(0.3)
        fix(33.587344, -97.017648); let d0 = m.dist ?? -1
        t("distance to the pin", abs(d0 - 162) < 2, "\(d0)")
        fix(33.583785, -97.017423, acc: 500); t("A6-10 coarse fix ignored", m.dist == d0, opt(m.dist))
        fix(33.583785, -97.017423, age: 60); t("A6-10 old fix ignored", m.dist == d0, opt(m.dist))
        fix(33.587344, -97.017648)
        m.step(1); t("peek at 7 shows CENTER", m.hole == 7 && !m.pinSet)
        m.step(-1); t("A6-11 pin kept after peek and return", m.pinSet && m.dist == d0, "pinSet \(m.pinSet) \(opt(m.dist))")
        m.step(1); send(m, st(7, [33.5862, -97.0200], true, 0, 7)); await wait(0.3)
        t("A6-11 phone reaching the peeked hole brings its pin", m.hole == 7 && m.pinSet, "pinSet \(m.pinSet)")
        m.step(1); send(m, st(7, [33.5862, -97.0200], true, 1, 7)); await wait(0.3)
        t("hole picked on the watch still holds for 60 s", m.hole == 8 && !m.pinSet && m.shotCount == 1)
        send(m, ["streamGPS": true, "ts": Date().timeIntervalSince1970]); await wait(0.3)
        t("state without round data keeps the round", m.shotCount == 1 && m.curHole == 7 && m.hole == 8, "shots \(m.shotCount) cur \(m.curHole)")
        send(m, st(7, [33.5862, -97.0200], true, -1, 0)); await wait(0.3)
        t("a real end still clears the round", m.shotCount == -1 && m.curHole == 0)
        fix(33.587344, -97.017648, speed: 3); let r1 = opt(get(m, "roaming"))
        lm.distanceFilter = 5; await wait(6.5)
        t("A6-9 filter off after stopping", r1 == "true" && opt(get(m, "roaming")) == "false" && lm.distanceFilter == kCLDistanceFilterNone, "roaming \(r1)->\(opt(get(m, "roaming"))) filter \(lm.distanceFilter)")
        fix(33.587344, -97.017648, speed: 3); m.setActive(false); m.setActive(true)
        t("A6-9 filter off on wrist raise", lm.distanceFilter == kCLDistanceFilterNone, "filter \(lm.distanceFilter)")
        say("CHECKS DONE")
    }
}
#endif
