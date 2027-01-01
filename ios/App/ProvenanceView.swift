import LANternKit
import SwiftUI

struct ProvenanceView: View {
    let preset: PrintPreset
    let custom: CustomFilament?
    var body: some View {
        List {
            Section("Profile") {
                LabeledContent("Filament profile", value: preset.filament)
                LabeledContent("Origin", value: custom == nil ? "Built-in Orca profile" : "Imported \(custom!.filename)")
                if let parent = custom?.parent, !parent.isEmpty { LabeledContent("Inherits", value: parent) }
            }
            Section("App overrides") {
                if preset.layerHeight > 0 { LabeledContent("Layer height", value: String(preset.layerHeight)) }
                if preset.infill > 0 { LabeledContent("Infill", value: "\(Int(preset.infill))%") }
                if preset.supportsOn { LabeledContent("Supports", value: preset.supports ? "On" : "Off") }
                LabeledContent("Build plate", value: preset.bedType)
                ForEach(preset.advanced.keys.sorted(), id: \.self) { key in LabeledContent(key, value: preset.advanced[key] ?? "") }
                if preset.layerHeight == 0 && preset.infill == 0 && !preset.supportsOn && preset.advanced.isEmpty { Text("No explicit slicing overrides beyond the selected build plate.").font(.caption) }
            }
            Text("The displayed values are app overrides; other settings remain in the selected profile.").font(.caption).foregroundStyle(.secondary)
        }.navigationTitle("Settings provenance")
    }
}
