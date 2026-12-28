import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct PoE2BoostApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = BoostModel()

    var body: some Scene {
        WindowGroup("PoE2 Boost") {
            ContentView()
                .environmentObject(model)
        }
        .windowResizability(.contentSize)
    }
}
