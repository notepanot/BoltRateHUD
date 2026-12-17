import SwiftUI

@main
struct BoltRateHUDApp: App {
    @StateObject private var pipController = PiPHUDController()

    var body: some Scene {
        WindowGroup {
            ContentView(controller: pipController)
                .preferredColorScheme(.dark)
        }
    }
}
