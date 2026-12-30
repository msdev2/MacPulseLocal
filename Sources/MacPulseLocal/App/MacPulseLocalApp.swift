import SwiftUI

@main
struct MacPulseLocalApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var environment = AppEnvironment.shared

    var body: some Scene {
        MenuBarExtra("MacPulse Local", systemImage: "sparkles") {
            MenuBarView(environment: environment)
        }
        .menuBarExtraStyle(.menu)

        Window("MacPulse Local", id: "main") {
            MainWindowView(environment: environment)
                .frame(minWidth: 640, minHeight: 480)
                .onAppear { environment.start() }
        }
        .defaultSize(width: 1100, height: 760)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        DispatchQueue.main.async { AppEnvironment.shared.start() }
    }
}
