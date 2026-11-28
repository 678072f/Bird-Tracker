import Foundation

struct Species: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let commonName: String
    let scientificName: String
}

struct Catalog: Codable, Sendable {
    let version: String
    let species: [Species]

    func search(_ query: String, limit: Int = 100) -> [Species] {
        let terms = query.split(whereSeparator: \.isWhitespace)
        let matches = species.lazy.filter { bird in
            terms.allSatisfy { term in
                bird.commonName.localizedStandardContains(String(term))
                    || bird.scientificName.localizedStandardContains(String(term))
            }
        }
        return Array(matches.prefix(limit))
    }

    static func startupCatalog(bundle: Bundle = .main) throws -> Catalog {
        guard let file = bundle.url(forResource: "species-catalog", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: file))
    }
}

struct SightingProvenance: Codable, Equatable, Sendable {
    struct Taxonomy: Codable, Equatable, Sendable {
        let version: String?
        let taxonCode: String?
        let commonName: String?
        let scientificName: String?
    }

    let source: String
    let sourceRecordId: String?
    let originalTaxonomy: Taxonomy?

    var displaySource: String {
        switch source {
        case "avisys6": return "AviSys"
        case "ebird": return "eBird"
        default: return source
        }
    }
}

struct Sighting: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let speciesId: String?
    let catalogVersion: String
    let observedTime: String?
    let enteredAt: String
    let observedOn: String?
    let location: String?
    let count: Int?
    let notes: String?
    var locationId: String? = nil
    var revision: Int? = nil
    var provenance: SightingProvenance? = nil

    func matchesUpload(_ other: Sighting) -> Bool {
        var left = self
        var right = other
        left.revision = nil
        right.revision = nil
        return left == right
    }
}

struct SavedPlace: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let parentId: String?
    let revision: Int
}

struct PlaceDirectory {
    let places: [SavedPlace]
    private let byID: [String: SavedPlace]
    private let children: [String: [String]]

    init(_ places: [SavedPlace]) {
        self.places = places
        byID = Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        children = Dictionary(grouping: places.filter { $0.parentId != nil }, by: { $0.parentId ?? "" })
            .mapValues { $0.map(\.id) }
    }

    subscript(id: String) -> SavedPlace? { byID[id] }

    func path(for place: SavedPlace) -> String {
        var parts = [place.name]
        var visited: Set<String> = [place.id]
        var parentID = place.parentId
        while let id = parentID, visited.insert(id).inserted, let parent = byID[id] {
            parts.append(parent.name)
            parentID = parent.parentId
        }
        return parts.reversed().joined(separator: " › ")
    }

    func includingDescendants(_ id: String) -> Set<String> {
        var result = Set<String>()
        var pending = [id]
        while let next = pending.popLast() {
            if result.insert(next).inserted { pending.append(contentsOf: children[next] ?? []) }
        }
        return result
    }

    func search(_ query: String, excluding: Set<String> = []) -> [SavedPlace] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return places.map { ($0, path(for: $0)) }.filter { place, path in
            !excluding.contains(place.id) && (query.isEmpty || path.localizedStandardContains(query))
        }.sorted { a, b in
            let order = a.1.localizedStandardCompare(b.1)
            return order == .orderedSame ? a.0.id < b.0.id : order == .orderedAscending
        }.map { $0.0 }
    }
}

struct SightingDraft {
    var observedOn: Date?
    var observedTime: Date?
    var location = ""
    var locationId: String?
    var count = ""
    var notes = ""

    func makeSighting(species: Species, catalogVersion: String, now: Date = Date()) throws -> Sighting {
        let countValue = count.trimmingCharacters(in: .whitespacesAndNewlines)
        let quantity = Int(countValue)
        if !countValue.isEmpty {
            guard let quantity, (1...1_000_000).contains(quantity) else {
                throw JournalError.invalidCount
            }
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        let day = observedOn.map { formatter.string(from: $0) }
        formatter.dateFormat = "HH:mm"
        let time = observedTime.map { formatter.string(from: $0) }
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        let enteredAt = formatter.string(from: now)
        let place = location.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard place.unicodeScalars.count <= 500, note.unicodeScalars.count <= 4_000 else {
            throw JournalError.metadataTooLong
        }
        return Sighting(
            id: UUID().uuidString.lowercased(), speciesId: species.id,
            catalogVersion: catalogVersion, observedTime: time, enteredAt: enteredAt, observedOn: day,
            location: place.isEmpty ? nil : place, count: quantity,
            notes: note.isEmpty ? nil : note, locationId: locationId
        )
    }
}

struct JournalState: Codable {
    var sightings = [Sighting]()
    var pending = Set<String>()
    var catalog: Catalog?
    var historicalLabels = [TaxonLabel: Species]()
    var syncedServer: String?
    var syncedNotebookId: String?
    var notebookName: String?
    var notebookUsername: String?
    var savedPlaces: [SavedPlace]?

    mutating func append(_ sighting: Sighting, species: Species) {
        historicalLabels[TaxonLabel(sighting)] = species
        sightings.insert(sighting, at: 0)
        pending.insert(sighting.id)
    }

    func validateNotebook(server: String, notebookId: String) throws {
        if let syncedServer, syncedServer != server { throw JournalError.differentServer }
        if let syncedNotebookId, syncedNotebookId != notebookId { throw JournalError.differentNotebook }
        // A pre-pairing development cache with previously sent records has no
        // trustworthy notebook identifier. Never silently bind it to a new account.
        if syncedNotebookId == nil && sightings.contains(where: { !pending.contains($0.id) }) {
            throw JournalError.legacyNotebook
        }
    }

    mutating func merge(_ remote: [Sighting]) throws {
        let ids = Set(remote.map(\.id))
        guard ids.count == remote.count else { throw JournalError.invalidResponse }
        let queued = sightings.filter { pending.contains($0.id) }
        let queuedByID = Dictionary(uniqueKeysWithValues: queued.map { ($0.id, $0) })
        for item in remote {
            if let local = queuedByID[item.id], !item.matchesUpload(local) {
                throw JournalError.syncConflict
            }
        }
        // The remote list is a full snapshot. Confirmed rows reflect edits and
        // deletes on other devices; only the unsent local outbox survives absence.
        sightings = queued + remote.filter { !pending.contains($0.id) }
    }

    static func load(from url: URL) throws -> JournalState {
        do {
            let journal = try JSONDecoder().decode(JournalState.self, from: Data(contentsOf: url))
            let ids = Set(journal.sightings.map(\.id))
            guard ids.count == journal.sightings.count, journal.pending.isSubset(of: ids) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return journal
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return JournalState()
        }
    }

    func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: [.atomic])
    }
}

struct TaxonLabel: Codable, Hashable {
    let version: String
    let id: String

    init(_ sighting: Sighting) {
        version = sighting.catalogVersion
        id = sighting.speciesId ?? ""
    }
}

struct LifeListEntry: Identifiable {
    let bird: Species
    let reports: Int
    var id: String { bird.id }
}

extension JournalState {
    var lifeList: [LifeListEntry] {
        let groups = Dictionary(grouping: sightings.filter { $0.speciesId != nil }, by: \.speciesId)
        return groups.values.compactMap { sightings in
            guard let first = sightings.first, let speciesId = first.speciesId else { return nil }
            let bird = catalog?.species.first(where: { $0.id == first.speciesId }) ?? historicalLabels[TaxonLabel(first)] ?? Species(
                id: speciesId, commonName: "Unresolved historical species", scientificName: ""
            )
            return LifeListEntry(bird: bird, reports: sightings.count)
        }.sorted { $0.bird.commonName.localizedStandardCompare($1.bird.commonName) == .orderedAscending }
    }
}

enum JournalError: LocalizedError {
    case invalidCount, metadataTooLong, invalidServer, missingToken, server(Int), syncConflict, differentServer
    case keychain(Int32), invalidResponse, syncInProgress, differentNotebook, invalidCode, invalidPairingCode, legacyNotebook, invalidNotebookName, signupDisabled
    case invalidLogin, invalidNewLogin, loginInUse, loginThrottled, loginNotAvailable

    var errorDescription: String? {
        switch self {
        case .invalidCount: "Enter a whole number from 1 to 1,000,000, or leave Count blank."
        case .metadataTooLong: "Location can have up to 500 characters, and notes up to 4,000."
        case .invalidServer: "Enter a server address that starts with https://."
        case .missingToken: "Pair this device with a code from the admin console."
        case .invalidLogin: "The notebook username or password is incorrect."
        case .invalidNewLogin: "Use a 3–40 character username and a password of at least 8 characters."
        case .loginInUse: "That username is unavailable or this notebook already has a sign-in."
        case .loginThrottled: "Too many attempts. Wait a minute and try again."
        case .loginNotAvailable: "This server may need an update before you can use notebook sign-in."
        case .invalidNotebookName: "Enter a notebook name between 1 and 80 characters."
        case .signupDisabled: "This server doesn’t allow new notebooks from the app. You can still connect with a pairing code."
        case .invalidCode: "Enter the 24-character pairing code."
        case .invalidPairingCode: "The pairing code was rejected. Ask for a fresh code."
        case .differentNotebook: "That code belongs to a different notebook. This device’s local records were kept."
        case .legacyNotebook: "The earlier preview contains records that aren’t linked to a notebook. Its local data was kept."
        case .server(401), .server(403): "The server didn’t accept this device. Pair it again with a new code."
        case .server(409), .syncConflict: "Two copies of a sighting don’t match. The local copy was kept."
        case .server(let status): "The server returned HTTP \(status). Local sightings were kept."
        case .differentServer: "This journal is already linked to a different server."
        case .keychain(let status): "The token could not be stored or read from Keychain (\(status))."
        case .syncInProgress: "Wait for the current sync to finish before changing settings."
        case .invalidResponse: "The server didn’t return a valid response."
        }
    }
}
