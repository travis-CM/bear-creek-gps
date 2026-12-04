import SwiftUI

@main
struct GymLogApp: App {
    var body: some Scene {
        WindowGroup {
            WebContainer()
                .ignoresSafeArea()
                .background(Color(red: 0.067, green: 0.075, blue: 0.082))
                .preferredColorScheme(.dark)
        }
    }
}
