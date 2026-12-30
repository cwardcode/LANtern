import LANternKit
import SwiftUI

struct SearchView: View {
    @EnvironmentObject var store: AppStore
    @State private var query = ""
    @State private var results: [ModelSummary] = []
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List(results) { m in
                NavigationLink(value: m) {
                    HStack {
                        AsyncImage(url: m.thumbnail.flatMap(URL.init)) { $0.resizable().scaledToFill() } placeholder: { Color.gray.opacity(0.2) }
                            .frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading) {
                            Text(m.title).lineLimit(2)
                            Text("\(m.provider) · \(m.author ?? "unknown")").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .overlay { if let error { Text(error).foregroundStyle(.red).padding() } }
            .navigationTitle("Models")
            .searchable(text: $query)
            .onSubmit(of: .search) { Task { await search() } }
            .navigationDestination(for: ModelSummary.self) { PrintView(model: $0) }
        }
    }

    func search() async {
        do { results = try await store.proxy?.search(query) ?? []; error = nil } catch { self.error = error.localizedDescription }
    }
}
