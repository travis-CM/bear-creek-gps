import SwiftUI

@main
struct GymLogApp: App {
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            WebContainer()
                .ignoresSafeArea()
                .background(Color(red: 0.027, green: 0.047, blue: 0.035))
                .preferredColorScheme(.dark)
        }
        .onChange(of: phase) { _, now in
            if now == .active { HealthSync.shared.schedule(after: 2) }
        }
    }
}
