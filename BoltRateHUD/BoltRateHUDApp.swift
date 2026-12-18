import SwiftUI

@main
struct BoltRateHUDApp: App {
    @StateObject private var pipController = PiPHUDController()

    var body: some Scene {
        WindowGroup {
            ContentView(controller: pipController)
                .preferredColorScheme(.dark)
                .onOpenURL { url in
                    handleIncomingURL(url)
                }
        }
    }

    private func handleIncomingURL(_ url: URL) {
        guard url.scheme?.lowercased() == "boltratehud" else { return }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        if let text = components?.queryItems?.first(where: { $0.name == "text" })?.value {
            _ = pipController.parseAndUpdate(fromRawText: text)
        }
    }
}
