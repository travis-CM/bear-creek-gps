import SwiftUI

@main
struct GymLogApp: App {
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            WebContainer()
                .ignoresSafeArea()
                .background(Color(red: 0.067, green: 0.075, blue: 0.082))
                .preferredColorScheme(.dark)
        }
        .onChange(of: phase) { _, now in
            if now == .active { HealthSync.shared.schedule(after: 2) }
        }
    }
}
