import CoreLocation
import Foundation
import MapKit
import SwiftUI

struct SavedPlace: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    let latitude: Double
    let longitude: Double
    var updatedAt: Date

    init(id: UUID = UUID(), name: String, coordinate: CLLocationCoordinate2D, updatedAt: Date = Date()) {
        self.id = id
        self.name = name
        self.latitude = coordinate.latitude
        self.longitude = coordinate.longitude
        self.updatedAt = updatedAt
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var coordinateText: String {
        String(format: "%.6f, %.6f", latitude, longitude)
    }

    func matches(_ other: CLLocationCoordinate2D) -> Bool {
        abs(latitude - other.latitude) < 0.0001 && abs(longitude - other.longitude) < 0.0001
    }
}

enum CoordinateParser {
    /// Parses decimal latitude/longitude strings such as:
    /// "35.6812, 139.7671", "35.6812，139.7671", "35.6812 139.7671", "(35.6812, 139.7671)"
    static func parse(_ raw: String) -> CLLocationCoordinate2D? {
        let trimmed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "()（）[]"))
        guard !trimmed.isEmpty else { return nil }

        let normalized = trimmed
            .replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: "；", with: ",")
            .replacingOccurrences(of: ";", with: ",")

        let parts: [String]
        if normalized.contains(",") {
            parts = normalized
                .split(separator: ",", omittingEmptySubsequences: true)
                .map { $0.trimmingCharacters(in: .whitespaces) }
        } else {
            parts = normalized
                .split(whereSeparator: { $0.isWhitespace })
                .map(String.init)
        }

        guard parts.count == 2,
              let lat = Double(parts[0]),
              let lon = Double(parts[1]),
              lat.isFinite, lon.isFinite,
              (-90.0...90.0).contains(lat),
              (-180.0...180.0).contains(lon) else {
            return nil
        }

        let coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        return CLLocationCoordinate2DIsValid(coordinate) ? coordinate : nil
    }
}

@MainActor final class PlaceStore: ObservableObject {
    @Published private(set) var favorites: [SavedPlace] = []
    @Published private(set) var recents: [SavedPlace] = []
    @Published private(set) var lastSimulated: SavedPlace?

    private let favoritesKey = "pindrop.favorites.v1"
    private let recentsKey = "pindrop.recents.v1"
    private let simulatedKey = "pindrop.simulated.v1"
    private let maxRecents = 12

    init() {
        favorites = load(forKey: favoritesKey)
        recents = load(forKey: recentsKey)
        if let data = UserDefaults.standard.data(forKey: simulatedKey),
           let decoded = try? JSONDecoder().decode(SavedPlace.self, from: data) {
            lastSimulated = decoded
        }
    }

    func favorite(for coordinate: CLLocationCoordinate2D) -> SavedPlace? {
        favorites.first { $0.matches(coordinate) }
    }

    func isFavorite(_ coordinate: CLLocationCoordinate2D) -> Bool {
        favorite(for: coordinate) != nil
    }

    @discardableResult
    func toggleFavorite(name: String, coordinate: CLLocationCoordinate2D) -> Bool {
        if let index = favorites.firstIndex(where: { $0.matches(coordinate) }) {
            favorites.remove(at: index)
            save(favorites, forKey: favoritesKey)
            return false
        } else {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = (trimmed.isEmpty || trimmed == "地图选点")
                ? String(format: "收藏点 (%.4f, %.4f)", coordinate.latitude, coordinate.longitude)
                : trimmed
            favorites.insert(SavedPlace(name: label, coordinate: coordinate), at: 0)
            save(favorites, forKey: favoritesKey)
            return true
        }
    }

    func renameFavorite(id: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = favorites.firstIndex(where: { $0.id == id }) else { return }
        favorites[index].name = trimmed
        favorites[index].updatedAt = Date()
        save(favorites, forKey: favoritesKey)
    }

    func removeFavorites(at offsets: IndexSet) {
        favorites.remove(atOffsets: offsets)
        save(favorites, forKey: favoritesKey)
    }

    func recordRecent(name: String, coordinate: CLLocationCoordinate2D) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = trimmed.isEmpty ? "地图选点" : trimmed
        recents.removeAll { $0.matches(coordinate) }
        recents.insert(SavedPlace(name: label, coordinate: coordinate), at: 0)
        if recents.count > maxRecents {
            recents = Array(recents.prefix(maxRecents))
        }
        save(recents, forKey: recentsKey)
    }

    func removeRecents(at offsets: IndexSet) {
        recents.remove(atOffsets: offsets)
        save(recents, forKey: recentsKey)
    }

    func clearRecents() {
        recents = []
        save(recents, forKey: recentsKey)
    }

    func setLastSimulated(name: String, coordinate: CLLocationCoordinate2D) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = trimmed.isEmpty ? "地图选点" : trimmed
        let item = SavedPlace(name: label, coordinate: coordinate)
        lastSimulated = item
        if let data = try? JSONEncoder().encode(item) {
            UserDefaults.standard.set(data, forKey: simulatedKey)
        }
    }

    func clearLastSimulated() {
        lastSimulated = nil
        UserDefaults.standard.removeObject(forKey: simulatedKey)
    }

    private func load(forKey key: String) -> [SavedPlace] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([SavedPlace].self, from: data) else {
            return []
        }
        return decoded
    }

    private func save(_ items: [SavedPlace], forKey key: String) {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

@MainActor final class SearchCompleter: NSObject, ObservableObject, @preconcurrency MKLocalSearchCompleterDelegate {
    @Published private(set) var suggestions: [MKLocalSearchCompletion] = []
    private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest, .query]
    }

    func update(query: String) {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, CoordinateParser.parse(term) == nil else {
            clear()
            return
        }
        completer.queryFragment = term
    }

    func clear() {
        completer.queryFragment = ""
        suggestions = []
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        suggestions = Array(completer.results.prefix(6))
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        suggestions = []
    }
}

struct SavedPlacesSheet: View {
    @ObservedObject var store: PlaceStore
    let onSelect: (SavedPlace) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var renaming: SavedPlace?
    @State private var draftName = ""
    @State private var feedbackTick = 0

    var body: some View {
        NavigationStack {
            Group {
                if store.favorites.isEmpty && store.recents.isEmpty {
                    ContentUnavailableView(
                        "暂无收藏或最近地点",
                        systemImage: "star.circle",
                        description: Text("在地图上选点后点击星标即可收藏，模拟过的地点会自动保存在最近使用中。")
                    )
                } else {
                    List {
                        if !store.favorites.isEmpty {
                            Section("收藏地点") {
                                ForEach(store.favorites) { place in
                                    placeRow(place, isFavorite: true)
                                }
                                .onDelete(perform: store.removeFavorites)
                            }
                        }

                        if !store.recents.isEmpty {
                            Section {
                                ForEach(store.recents) { place in
                                    placeRow(place, isFavorite: store.isFavorite(place.coordinate))
                                }
                                .onDelete(perform: store.removeRecents)
                            } header: {
                                HStack {
                                    Text("最近使用")
                                    Spacer()
                                    Button("清空") { store.clearRecents() }
                                        .font(.footnote)
                                        .textCase(nil)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("收藏与历史")
            .navigationBarTitleDisplayMode(.inline)
            .sensoryFeedback(.selection, trigger: feedbackTick)
            .animation(.snappy(duration: 0.25), value: store.favorites)
            .animation(.snappy(duration: 0.25), value: store.recents)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .alert("重命名收藏地点", isPresented: Binding(
                get: { renaming != nil },
                set: { if !$0 { renaming = nil } }
            )) {
                TextField("地点名称", text: $draftName)
                Button("取消", role: .cancel) { renaming = nil }
                Button("保存") {
                    if let target = renaming {
                        store.renameFavorite(id: target.id, name: draftName)
                    }
                    renaming = nil
                }
            }
        }
    }

    @ViewBuilder
    private func placeRow(_ place: SavedPlace, isFavorite: Bool) -> some View {
        HStack(spacing: 12) {
            Button {
                onSelect(place)
                dismiss()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: isFavorite ? "star.fill" : "clock.fill")
                        .foregroundStyle(isFavorite ? Color.orange : Color.secondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(place.name)
                            .fontWeight(.medium)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(place.coordinateText)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isFavorite {
                Button {
                    draftName = place.name
                    renaming = place
                } label: {
                    Image(systemName: "pencil")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("重命名")
            } else {
                Button {
                    store.toggleFavorite(name: place.name, coordinate: place.coordinate)
                    feedbackTick += 1
                } label: {
                    Image(systemName: "star")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                        .padding(6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("加入收藏")
            }
        }
    }
}
