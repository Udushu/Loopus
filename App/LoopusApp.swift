import SwiftUI

@main
struct LoopusApp: App {
    @State private var store = DemoStore()

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(store)
                .preferredColorScheme(LaunchOptions.forcedColorScheme)
        }
    }
}

/// Launch arguments used only by UI tests to capture screenshots in each appearance.
enum LaunchOptions {
    static var forcedColorScheme: ColorScheme? {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-UITestDarkMode") { return .dark }
        if args.contains("-UITestLightMode") { return .light }
        return nil
    }
}

struct RootTabView: View {
    var body: some View {
        TabView {
            LiveView()
                .tabItem { Label("Live", systemImage: "waveform.path.ecg") }
            ReportsView()
                .tabItem { Label("Reports", systemImage: "chart.bar.doc.horizontal") }
            InsulinView()
                .tabItem { Label("Insulin", systemImage: "drop") }
            AnalysisView()
                .tabItem { Label("Analysis", systemImage: "magnifyingglass") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
    }
}
