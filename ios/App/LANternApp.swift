import SwiftUI

@main
struct LANternApp: App {
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            TabView {
                DashboardView().tabItem { Label("Printer", systemImage: "printer.fill") }
                AMSView().tabItem { Label("Filament", systemImage: "square.stack.3d.up.fill") }
                SearchView().tabItem { Label("Models", systemImage: "magnifyingglass") }
                FilesView().tabItem { Label("Files", systemImage: "folder.fill") }
                SettingsView().tabItem { Label("Settings", systemImage: "gearshape") }
            }
            .environmentObject(store)
            .tint(.accentGreen)
        }
    }
}
