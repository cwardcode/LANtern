import LANternKit
import SwiftUI

/// Browse (popular/newest) and search across all sites the proxy has enabled.
struct SearchView: View {
    @EnvironmentObject var store: AppStore
    @State private var query = ""
    @State private var sort = ProxyClient.Sort.popular
    @State private var results: [ModelSummary] = []
    @State private var page = 1
    @State private var loading = false
    @State private var canLoadMore = true
    @State private var error: String?
    @State private var favoritesOnly = false
    @State private var site: BrowserSite?
    @State private var downloads = false
    @State private var cached = false
    @State private var generation = 0

    private let columns = [GridItem(.adaptive(minimum: 160), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                Group {
                    Picker("Show", selection: $favoritesOnly) {
                        Text("Discover").tag(false)
                        Text("Favorites").tag(true)
                    }
                    .pickerStyle(.segmented).padding(.horizontal).padding(.top, 8)
                    Picker("Sort", selection: $sort) {
                        Text("Popular").tag(ProxyClient.Sort.popular)
                        Text("Newest").tag(ProxyClient.Sort.newest)
                        if !query.isEmpty { Text("Best match").tag(ProxyClient.Sort.relevant) }
                    }
                    .pickerStyle(.segmented).padding(.horizontal).padding(.top, 8)
                    .disabled(favoritesOnly).opacity(favoritesOnly ? 0.4 : 1)
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).padding()
                }
                if cached { Label("Offline cache · results may be out of date", systemImage: "clock.arrow.circlepath").font(.caption).foregroundStyle(.orange) }
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(favoritesOnly ? store.library.favorites : results, id: \.marketplaceIdentity) { m in
                        NavigationLink(value: m) { tile(m) }.buttonStyle(.plain)
                            .task {
                                if !favoritesOnly && m.marketplaceIdentity == results.last?.marketplaceIdentity {
                                    await loadMore()
                                }
                            }
                    }
                }
                .padding()
                if loading { ProgressView().padding() }
                if favoritesOnly && store.library.favorites.isEmpty {
                    ContentUnavailableView("No favorites", systemImage: "heart", description: Text("Tap the heart on a model to save it."))
                }
                if !favoritesOnly && !loading && results.isEmpty && error == nil {
                    ContentUnavailableView("No results", systemImage: "cube.transparent",
                                           description: Text("Try a different search or check the proxy in Settings."))
                }
            }
            .screenBackground()
            .navigationTitle("Models")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        ForEach(BrowserSite.all) { s in Button(s.name) { site = s } }
                    } label: { Label("Browse websites", systemImage: "globe") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { downloads = true } label: { Label("Downloads", systemImage: "arrow.down.circle") }.accessibilityLabel("Download manager")
                }
            }
            .sheet(item: $site) { ModelBrowserView(start: $0.url) }
            .sheet(isPresented: $downloads) { NavigationStack { DownloadManagerView() } }
            .searchable(text: $query, prompt: "Search all sites")
            .onSubmit(of: .search) { Task { await reload() } }
            .onChange(of: query) { _, q in if q.isEmpty { Task { await reload() } } }
            .onChange(of: sort) { _, _ in Task { await reload() } }
            .onChange(of: store.showNSFW) { _, _ in Task { await reload() } }
            .refreshable { await Task { await reload() }.value }
            .task { if results.isEmpty { await reload() } }
            .navigationDestination(for: ModelSummary.self) { PrintView(model: $0) }
        }
    }

    func tile(_ m: ModelSummary) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if let data = store.cachedThumbnail(m), let image = UIImage(data: data) { Image(uiImage: image).resizable().scaledToFill() }
                else { AsyncImage(url: m.thumbnail.flatMap(URL.init)) { $0.resizable().scaledToFill() } placeholder: { Color.gray.opacity(0.15) } }
            }
            .frame(height: 140).clipped()
            .overlay(alignment: .topTrailing) {
                if m.nsfw {
                    Text("18+").font(.caption2.bold()).padding(5).background(.red, in: Capsule())
                        .foregroundStyle(.white).padding(6)
                }
            }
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

    func reload() async {
        generation += 1
        page = 1
        canLoadMore = true
        results = []
        await fetch()
    }

    func loadMore() async {
        guard canLoadMore, !loading else { return }
        page += 1
        await fetch()
    }

    func fetch() async {
        guard let proxy = store.proxy else { return }
        let current = generation
        let requestedPage = page
        loading = true
        error = nil
        cached = false
        defer { if current == generation { loading = false } }
        let effective = query.isEmpty && sort == .relevant ? ProxyClient.Sort.popular : sort
        do {
            let result = try await proxy.searchWithWarnings(query, page: requestedPage, sort: effective, nsfw: store.showNSFW)
            guard current == generation else { return }
            let batch = result.models
            store.cacheSearch(query, effective.rawValue, store.showNSFW, batch)
            let known = Set(results.map(\.marketplaceIdentity))
            results += batch.filter { !known.contains($0.marketplaceIdentity) }
            canLoadMore = !batch.isEmpty
            error = result.failedProviders.isEmpty ? nil :
                "Unavailable right now: \(result.failedProviders.joined(separator: ", ")). The proxy log has the reason."
        } catch where error.isCancellation {
            if current == generation { page = max(1, page - 1) }
        } catch {
            guard current == generation else { return }
            if let cache = store.cachedSearch(query, effective.rawValue, store.showNSFW) {
                results = cache.models; cached = true; canLoadMore = false
                self.error = "Marketplace unavailable; showing cached results."
            } else { self.error = error.localizedDescription }
        }
    }
}
