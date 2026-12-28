#if DEBUG && targetEnvironment(simulator)
import SwiftUI
import CoreLocation
import WatchConnectivity
import ActivityKit
/// Side branch only.
enum SimPhone {
    static let env = ProcessInfo.processInfo.environment
    static func say(_ s: String) {
        print(s); fflush(stdout)
        guard let p = env["SIM_LOG"] else { return }
        if !FileManager.default.fileExists(atPath: p) { FileManager.default.createFile(atPath: p, contents: nil) }
        if let h = FileHandle(forWritingAtPath: p) { h.seekToEndOfFile(); h.write(Data((s + "\n").utf8)); try? h.close() }
    }
    @ViewBuilder static func root(_ b: Bridge) -> some View {
        if env["SIM_PREVIEW"] == "1" { SimPreview() } else { WebContainer(bridge: b) }
    }
    static func get(_ m: Any, _ k: String) -> Any? { Mirror(reflecting: m).children.first { $0.label == k }?.value }
    static func run(_ b: Bridge) {
        if env["SIM_ACTIVITY"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                let s = YardsAttributes.ContentState(hole: 6, par: 5, mid: 151, plays: 146, front: 139, back: 164, shots: 12)
                do { _ = try Activity.request(attributes: YardsAttributes(name: "GolfHub"), content: ActivityContent(state: s, staleDate: nil)); say("ACTIVITY started") }
                catch { say("ACTIVITY failed \(error)") }
            }
        }
        if env["SIM_CHECK"] == "1" { Task { @MainActor in
            guard let lm = get(b, "lm") as? CLLocationManager else { say("CHECK FAIL reach lm"); exit(0) }
            lm.stopUpdatingLocation(); lm.delegate = nil
            b.session(WCSession.default, didReceiveMessage: ["lat": 33.587344, "lon": -97.017648, "acc": 5.0])
            try? await Task.sleep(nanoseconds: 500_000_000)
            let a = "\(get(b, "lowPower") ?? "?")"
            try? await Task.sleep(nanoseconds: 21_000_000_000)
            b.locationManager(CLLocationManager(), didUpdateLocations: [CLLocation(coordinate: .init(latitude: 33.58, longitude: -97.01), altitude: 0, horizontalAccuracy: 500, verticalAccuracy: 5, timestamp: Date())])
            let c = "\(get(b, "lowPower") ?? "?")"
            say("CHECK \(a == "true" && c == "false" && lm.distanceFilter == 3 ? "PASS" : "FAIL") A5-02 coarse fix ends low power: \(a)->\(c) filter \(lm.distanceFilter)")
            exit(0)
        } }
    }
}
#endif
