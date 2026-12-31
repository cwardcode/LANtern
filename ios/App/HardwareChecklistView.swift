import SwiftUI

struct HardwareChecklistView: View {
    @AppStorage("hardwareChecks") private var saved = ""
    private let items = ["AMS removal and replacement", "Spool RFID and tray UUID", "Skip objects with two objects", "SD-card rename and delete", "Firmware staging and touchscreen confirmation", "Pause and resume", "Print rejection and retry", "Second printer and Live Activity"]

    var checked: Set<String> { Set(saved.split(separator: "|").map(String.init)) }

    var body: some View {
        Form {
            Section("Supervised verification") {
                Text("This checklist does not send printer commands. Run each check yourself with the printer supervised, and record only what you actually verified.")
                    .font(.footnote)
                ForEach(items, id: \.self) { item in
                    Toggle(item, isOn: Binding(get: { checked.contains(item) }, set: { enabled in
                        var set = checked
                        if enabled { set.insert(item) } else { set.remove(item) }
                        saved = set.sorted().joined(separator: "|")
                    }))
                }
            }
        }.navigationTitle("Hardware checklist")
    }
}
