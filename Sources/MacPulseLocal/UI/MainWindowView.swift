import SwiftUI

struct MainWindowView: View {
    @ObservedObject var environment: AppEnvironment
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if environment.selectedSection == "dashboard" {
                DashboardView(environment: environment) { environment.navigate(to: $0) }
            } else {
                HStack(spacing: 0) {
                    sidebar
                    Divider()
                    if let module = ModuleRegistry.modules.first(where: { $0.id == environment.selectedSection }) {
                        VStack(alignment: .leading, spacing: 0) {
                            if let subtitle = sectionSubtitle(module.id) {
                                WorkspaceSectionHeader(title: module.id == "settings" ? "Mac Manage" : module.title,
                                                       subtitle: subtitle, icon: module.symbol)
                                    .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 8)
                            }
                            module.view(environment: environment) { environment.navigate(to: $0) }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
                .background { WorkspaceBackdrop() }
            }
        }
        .font(.system(.body, design: .rounded))
        .buttonStyle(PremiumButtonStyle())
        .toggleStyle(.switch)
        .onAppear {
            environment.openWorkspace = { section in
                environment.navigate(to: section)
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            }
            environment.openDashboard = {
                environment.navigate(to: "dashboard")
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            }
        }
    }

    private func sectionSubtitle(_ id: String) -> String? {
        switch id {
        case "models": "Manage local models and disk usage."
        case "reminders": "Configure voice announcements and reminders."
        case "explain": "Visual guide, examples, and everything you can do with MacPulse Local."
        case "settings": "Manage permissions, voice and shortcuts."
        default: nil
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "waveform.path").font(.system(.title2, design: .rounded).bold()).foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(LinearGradient(colors: [.indigo, .blue, .teal], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 2) {
                    Text("MacPulse Local").font(.headline)
                    Text("Local AI workspace").font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.bottom, 16)
            ScrollView {
            VStack(alignment: .leading, spacing: 6) {
            if let dashboard = ModuleRegistry.modules.first(where: { $0.id == "dashboard" }) {
                navRow(dashboard)
            }
            Text("MODES").font(.caption2.bold()).tracking(1.1).foregroundStyle(.secondary).padding(.top, 5)
            ForEach(ModuleRegistry.modules.filter { !["dashboard", "settings"].contains($0.id) }, id: \.id) { module in
                navRow(module)
            }
            Divider().padding(.vertical, 4)
            if let settings = ModuleRegistry.modules.first(where: { $0.id == "settings" }) {
                navRow(settings)
            }
            }
            }.scrollIndicators(.hidden)
            Spacer(minLength: 8)
            VStack(alignment: .leading, spacing: 5) {
                Label("Local & private", systemImage: "lock.shield.fill").font(.subheadline.bold())
                Text("Your workspace stays on this Mac.").font(.caption).foregroundStyle(.secondary)
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(.indigo.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
        }
        .padding(14).frame(width: 205)
        .background {
            if scheme == .dark { Color(nsColor: .windowBackgroundColor) }
            else {
                LinearGradient(colors: [Color(red: 0.87, green: 0.85, blue: 0.98),
                                        Color(red: 0.93, green: 0.91, blue: 0.99)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
    }

    private func navTint(_ id: String) -> Color {
        switch id {
        case "storage": .blue
        case "screen": .purple
        case "models": .indigo
        case "reminders": .orange
        case "explain": .indigo
        case "settings": .teal
        default: .indigo
        }
    }

    private func navRow(_ module: any MacPulseModule) -> some View {
        let active = environment.selectedSection == module.id
        let tint = navTint(module.id)
        return Button { environment.navigate(to: module.id) } label: {
            HStack(spacing: 10) {
                Image(systemName: module.symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(active ? Color.white : tint)
                    .frame(width: 30, height: 30)
                    .background(active ? Color.white.opacity(0.20) : tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                Text(module.id == "storage" ? "Mac Clear" : module.id == "settings" ? "Mac Manage" : module.title)
                    .font(.subheadline.weight(active ? .bold : .medium))
                    .lineLimit(2)
                Spacer(minLength: 0)
                if active { Image(systemName: "chevron.right").font(.caption2.bold()).opacity(0.8) }
            }
            .foregroundStyle(active ? Color.white : Color.primary)
            .padding(.horizontal, 9).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if active {
                    RoundedRectangle(cornerRadius: 13)
                        .fill(LinearGradient(colors: [.indigo, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .shadow(color: .indigo.opacity(0.28), radius: 7, y: 3)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 13))
        }.buttonStyle(SurfaceButtonStyle())
    }
}
