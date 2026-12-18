import Sparkle
import SwiftUI

/* Only the desktop app starts Sparkle. Local builds omit the feed, and
   --credential-helper exits before GitGateApp is constructed. */
@MainActor final class AppUpdates: ObservableObject {
    static let shared = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") == nil ? nil : AppUpdates()

    private let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil,
                                                          userDriverDelegate: nil)
    @Published private(set) var canCheck = false
    @Published private(set) var automaticChecks = false

    private init() {
        let updater = controller.updater
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$automaticChecks)
    }

    func check() { controller.updater.checkForUpdates() }

    func setAutomaticChecks(_ enabled: Bool) {
        controller.updater.automaticallyChecksForUpdates = enabled
    }
}

struct CheckForUpdates: View {
    @ObservedObject var updates: AppUpdates

    var body: some View {
        Button("Check for Updates…") { updates.check() }.disabled(!updates.canCheck)
    }
}
