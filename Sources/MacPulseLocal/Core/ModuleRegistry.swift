import SwiftUI

@MainActor
protocol MacPulseModule {
    var id: String { get }
    var title: String { get }
    var symbol: String { get }
    func view(environment: AppEnvironment, navigate: @escaping (String) -> Void) -> AnyView
}

struct LocalModule: MacPulseModule {
    let id: String
    let title: String
    let symbol: String
    let makeView: @MainActor (AppEnvironment, @escaping (String) -> Void) -> AnyView
    func view(environment: AppEnvironment, navigate: @escaping (String) -> Void) -> AnyView {
        makeView(environment, navigate)
    }
}

@MainActor
enum ModuleRegistry {
    static let modules: [any MacPulseModule] = [
        LocalModule(id: "dashboard", title: "Dashboard", symbol: "rectangle.grid.2x2") { environment, navigate in
            AnyView(DashboardView(environment: environment, navigate: navigate))
        },
        LocalModule(id: "storage", title: "Storage Cleaner", symbol: "internaldrive") { environment, _ in
            AnyView(StorageReviewView(ollama: environment.ollama, screenshots: environment.screenshots))
        },
        LocalModule(id: "screen", title: "Screen AI", symbol: "rectangle.dashed") { environment, _ in
            AnyView(ScreenWorkspaceView(environment: environment))
        },
        LocalModule(id: "clipper", title: "Clipper", symbol: "clipboard") { environment, _ in
            AnyView(ClipboardView(manager: environment.clipper) { environment.clipper.paste($0, into: nil) })
        },
        LocalModule(id: "models", title: "Local AI", symbol: "cube.transparent") { environment, _ in
            AnyView(LocalModelsWorkspace(client: environment.ollama))
        },
        LocalModule(id: "reminders", title: "Reminders", symbol: "bell") { environment, _ in
            AnyView(ReminderSettingsView(service: environment.reminders))
        },
        LocalModule(id: "explain", title: "Explain", symbol: "book.pages") { environment, navigate in
            AnyView(ExplainView(environment: environment, navigate: navigate))
        },
        LocalModule(id: "settings", title: "Settings", symbol: "gearshape") { environment, _ in
            AnyView(SettingsView(environment: environment))
        }
    ]
}
