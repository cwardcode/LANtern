import LANternKit
import SwiftUI

struct DashboardView: View {
    @EnvironmentObject var store: AppStore
    @State private var nozzleTarget = ""
    @State private var bedTarget = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Job") {
                    LabeledContent("State", value: store.connected ? store.status.gcodeState : "Disconnected")
                    if !store.status.jobName.isEmpty { LabeledContent("File", value: store.status.jobName) }
                    ProgressView(value: Double(store.status.percent), total: 100)
                    LabeledContent("Layer", value: "\(store.status.layer) / \(store.status.totalLayers)")
                    LabeledContent("Remaining", value: "\(store.status.remainingMinutes / 60)h \(store.status.remainingMinutes % 60)m")
                    HStack {
                        if store.status.isPaused {
                            Button("Resume") { store.send(PrinterCommand.resume()) }
                        } else {
                            Button("Pause") { store.send(PrinterCommand.pause()) }.disabled(!store.status.isPrinting)
                        }
                        Spacer()
                        Button("Stop", role: .destructive) { store.send(PrinterCommand.stop()) }
                            .disabled(!store.status.isPrinting && !store.status.isPaused)
                    }.buttonStyle(.bordered)
                }
                Section("Temperatures") {
                    tempRow("Nozzle", store.status.nozzle, store.status.nozzleTarget, $nozzleTarget) {
                        store.send(PrinterCommand.nozzleTemp($0))
                    }
                    tempRow("Bed", store.status.bed, store.status.bedTarget, $bedTarget) {
                        store.send(PrinterCommand.bedTemp($0))
                    }
                    LabeledContent("Chamber", value: String(format: "%.0f°C", store.status.chamber))
                }
                Section("Controls") {
                    Picker("Speed", selection: Binding(get: { store.status.speedLevel },
                                                       set: { store.send(PrinterCommand.speed(level: $0)) })) {
                        Text("Silent").tag(1); Text("Standard").tag(2); Text("Sport").tag(3); Text("Ludicrous").tag(4)
                    }
                    Toggle("Chamber light", isOn: Binding(get: { store.status.chamberLight },
                                                          set: { store.send(PrinterCommand.chamberLight(on: $0)) }))
                    fanSlider("Part fan", 1, store.status.partFan)
                    fanSlider("Aux fan", 2, store.status.auxFan)
                    fanSlider("Chamber fan", 3, store.status.chamberFan)
                    Button("Home all axes") { store.send(PrinterCommand.home()) }
                }
                if !store.status.hms.isEmpty {
                    Section("Alerts") {
                        ForEach(store.status.hms.indices, id: \.self) { i in
                            Text(String(format: "HMS %08X_%08X", store.status.hms[i].attr, store.status.hms[i].code))
                        }
                    }
                }
            }
            .navigationTitle("Printer")
            .task { store.connect() }
        }
    }

    func tempRow(_ name: String, _ cur: Double, _ target: Double, _ field: Binding<String>,
                 set: @escaping (Int) -> Void) -> some View {
        HStack {
            Text(name)
            Spacer()
            Text(String(format: "%.0f / %.0f°C", cur, target)).foregroundStyle(.secondary)
            TextField("Set", text: field).keyboardType(.numberPad).frame(width: 50).textFieldStyle(.roundedBorder)
            Button("Set") { if let v = Int(field.wrappedValue) { set(v) } }.buttonStyle(.bordered)
        }
    }

    func fanSlider(_ name: String, _ fan: Int, _ value: Int) -> some View {
        VStack(alignment: .leading) {
            Text("\(name): \(value)%")
            Slider(value: Binding(get: { Double(value) }, set: { _ in }), in: 0...100, step: 10) { editing in
                if !editing { return }
            }
            .gesture(DragGesture(minimumDistance: 0).onEnded { _ in })
            HStack { ForEach([0, 50, 100], id: \.self) { p in Button("\(p)%") { store.send(PrinterCommand.fan(fan, percent: p)) } } }
                .buttonStyle(.bordered)
        }
    }
}
