import SwiftUI

@main
struct LANternApp: App {
    @StateObject private var store = AppStore()
    @State private var tab = Int(ProcessInfo.processInfo.environment["LANTERN_DOCS_TAB"] ?? "0") ?? 0
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            TabView(selection: $tab) {
                DashboardView().tabItem { Label("Printer", systemImage: "printer.fill") }.tag(0)
                AMSView().tabItem { Label("Filament", systemImage: "square.stack.3d.up.fill") }.tag(1)
                SearchView().tabItem { Label("Models", systemImage: "magnifyingglass") }.tag(2)
                FilesView().tabItem { Label("Files", systemImage: "folder.fill") }.tag(3)
                SettingsView().tabItem { Label("Settings", systemImage: "gearshape") }.tag(4)
            }
            .environmentObject(store)
            .tint(.accentGreen)
            .modifier(AdaptiveTabs())
            .onChange(of: phase) { if phase == .active { store.importSharedFiles() } }
            .onAppear { store.importSharedFiles() }
        }

    }
}

private struct AdaptiveTabs: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18, *) { content.tabViewStyle(.sidebarAdaptable) }
        else { content }
    }
}
