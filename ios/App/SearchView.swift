import LANternKit
import SwiftUI

struct SearchView: View {
    @EnvironmentObject var store: AppStore
    @State private var query = ""
    @State private var results: [ModelSummary] = []
    @State private var loading = false
    @State private var searched = false
    @State private var error: String?

    private let columns = [GridItem(.adaptive(minimum: 160), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).padding()
                } else if loading {
                    ProgressView().padding(40)
                } else if results.isEmpty {
                    ContentUnavailableView(searched ? "No results" : "Find something to print",
                                           systemImage: "cube.transparent",
                                           description: Text(searched ? "Try a different search." : "Searches Printables and Thingiverse together."))
                        .padding(.top, 60)
                } else {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(results) { m in
                            NavigationLink(value: m) { tile(m) }.buttonStyle(.plain)
                        }
                    }
                    .padding()
                }
            }
            .screenBackground()
            .navigationTitle("Models")
            .searchable(text: $query, prompt: "Search models")
            .onSubmit(of: .search) { Task { await search() } }
            .navigationDestination(for: ModelSummary.self) { PrintView(model: $0) }
        }
    }

    func tile(_ m: ModelSummary) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            AsyncImage(url: m.thumbnail.flatMap(URL.init)) { $0.resizable().scaledToFill() } placeholder: {
                Color.gray.opacity(0.15)
            }
            .frame(height: 140).clipped()
            VStack(alignment: .leading, spacing: 4) {
                Text(m.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                HStack {
                    Text(m.provider.capitalized).font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.accentGreen.opacity(0.15), in: Capsule())
                    Spacer()
                    Label("\(m.likes)", systemImage: "heart.fill").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    func search() async {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        loading = true
        defer { loading = false; searched = true }
        do {
            results = try await store.proxy?.search(query) ?? []
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
