import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        NavigationStack {
            Form {
                Section("Printer (LAN mode)") {
                    TextField("IP address", text: $store.printerIP).keyboardType(.decimalPad)
                    TextField("Serial number", text: $store.serial).textInputAutocapitalization(.characters)
                    SecureField("Access code", text: $store.accessCode)
                }
                Section("Slicing proxy") {
                    TextField("URL", text: $store.proxyURL).textInputAutocapitalization(.never).keyboardType(.URL)
                    SecureField("API token (optional)", text: $store.proxyToken)
                }
                Section {
                    Button("Save & reconnect") { store.saveSettings(); store.connect() }
                    if let e = store.lastError { Text(e).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Settings")
        }
    }
}
