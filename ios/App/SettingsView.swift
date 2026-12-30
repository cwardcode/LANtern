import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    @State private var scanning = false
    @State private var found: [String] = []

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Image(systemName: store.connected ? "checkmark.circle.fill" : "circle.dashed")
                            .foregroundStyle(store.connected ? Color.accentGreen : .secondary)
                        Text(store.connected ? "Connected to printer" : "Not connected")
                    }
                }
                Section {
                    TextField("IP address", text: $store.printerIP).keyboardType(.decimalPad)
                    SecureField("Access code", text: $store.accessCode)
                    TextField("Serial number (auto-detected)", text: $store.serial).textInputAutocapitalization(.characters)
                    Button {
                        Task { scanning = true; found = await PrinterDiscovery.scan(); scanning = false }
                    } label: {
                        HStack { Label("Find printer on network", systemImage: "dot.radiowaves.left.and.right"); if scanning { Spacer(); ProgressView() } }
                    }
                    ForEach(found, id: \.self) { ip in
                        Button(ip) { store.printerIP = ip }
                    }
                } header: { Text("Printer (LAN mode)") } footer: {
                    Text("Find the access code on the printer: Settings › WLAN. Leave the serial blank to detect it automatically.")
                }
                Section {
                    TextField("URL", text: $store.proxyURL).textInputAutocapitalization(.never).keyboardType(.URL)
                    SecureField("API token (optional)", text: $store.proxyToken)
                } header: { Text("Slicing proxy") } footer: {
                    Text("The LANtern Docker service on your home server.")
                }
                Section {
                    Toggle("Show adult (NSFW) models", isOn: $store.showNSFW)
                } header: { Text("Models") } footer: {
                    Text("Includes mature content in browse and search results on sites that flag it.")
                }
                Section {
                    Button("Save & reconnect") { store.saveSettings(); store.connect() }.fontWeight(.semibold)
                    if let e = store.saveError ?? store.lastError { Text(e).foregroundStyle(.red).font(.footnote) }
                }
            }
            .navigationTitle("Settings")
        }
    }
}
