import Foundation

private struct Failure: Error { let message: String }

private func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    guard try condition() else { throw Failure(message: message) }
}

@main
enum Smoke {
    static func main() throws {
        let url = URL(fileURLWithPath: "Bird Tracker App/species-catalog.json")
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
        try check(catalog.species.count == 11_172, "Incomplete AviList v2026 catalog")
        try check(Set(catalog.species.map(\.id)).count == catalog.species.count, "Duplicate taxonomy IDs")
        let cardinal = try require(catalog.search("northern CARDINAL").first, "Common-name lookup failed")
        try check(cardinal.commonName == "Northern Cardinal", "Wrong common-name match")
        try check(catalog.search("Cardinalis cardinalis").first?.id == cardinal.id, "Scientific-name lookup failed")
        try check(catalog.search("no-such-species-in-this-catalog").isEmpty, "Bad result for unknown name")

        let entered = Date(timeIntervalSince1970: 0)
        let draft = SightingDraft()
        let first = try draft.makeSighting(species: cardinal, catalogVersion: catalog.version, now: entered)
        try check(first.enteredAt == "1970-01-01T00:00:00Z", "Entered timestamp wasn't formatted as UTC")
        try check(first.observedOn == nil && first.observedTime == nil && first.location == nil
                  && first.count == nil && first.notes == nil, "Optional metadata was inferred")
        try check(first.catalogVersion == catalog.version && first.speciesId == cardinal.id, "Lost species identity")
        let second = try SightingDraft(location: " Backyard ", count: "2", notes: " Singing ")
            .makeSighting(species: cardinal, catalogVersion: catalog.version, now: entered)
        try check(second.location == "Backyard" && second.count == 2 && second.notes == "Singing",
                  "Optional fields didn't persist")
        let region = SavedPlace(id: "region", name: "Test Region", parentId: nil, revision: 1)
        let park = SavedPlace(id: "park", name: "Test Park", parentId: region.id, revision: 1)
        let trail = SavedPlace(id: "trail", name: "Test Trail", parentId: park.id, revision: 2)
        let other = SavedPlace(id: "other", name: "Test Park", parentId: nil, revision: 1)
        let places = [region, park, trail, other]
        let placeDirectory = PlaceDirectory(places)
        try check(placeDirectory.path(for: trail) == "Test Region › Test Park › Test Trail", "Wrong place path")
        try check(placeDirectory.includingDescendants(region.id) == Set(["region", "park", "trail"]),
                  "Place scope must include descendants but not unrelated places")
        try check(Set(placeDirectory.search("Test Region").map(\.id)) == Set(["region", "park", "trail"]),
                  "Search must distinguish like-named places by parent")
        try check(placeDirectory.search("Test Park", excluding: placeDirectory.includingDescendants(park.id)) == [other],
                  "Moving a place must exclude itself and all descendants")
        let linked = try SightingDraft(location: placeDirectory.path(for: trail), locationId: trail.id)
            .makeSighting(species: cardinal, catalogVersion: catalog.version, now: entered)
        try check(linked.locationId == trail.id && linked.location?.hasSuffix("Test Trail") == true
                  && second.locationId == nil, "Linked and free-text locations must remain distinct")
        let timeOnly = try SightingDraft(observedTime: entered)
            .makeSighting(species: cardinal, catalogVersion: catalog.version, now: entered)
        try check(timeOnly.observedTime != nil && timeOnly.observedOn == nil, "Time implied a date")
        do {
            _ = try SightingDraft(count: "0").makeSighting(species: cardinal, catalogVersion: catalog.version)
            throw Failure(message: "Accepted zero count")
        } catch JournalError.invalidCount {}

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let stateFile = directory.appendingPathComponent("journal.json")
        var state = try JournalState.load(from: stateFile)
        try check(state.savedPlaces == nil, "Older or new journals should open before their first place sync")
        state.savedPlaces = places
        state.append(first, species: cardinal)
        state.append(second, species: cardinal)
        try state.merge([first]) // A queued row is not duplicated by the server snapshot.
        try state.save(to: stateFile)
        state = try JournalState.load(from: stateFile)
        try check(state.savedPlaces == places, "Saved places did not survive offline storage")
        try check(state.sightings.count == 2 && state.pending.count == 2, "Lost cached records or queued IDs")
        try check(state.lifeList.count == 1 && state.lifeList.first?.reports == 2, "Undated life-list counting failed")
        let changed = Species(id: cardinal.id, commonName: "New Name", scientificName: cardinal.scientificName)
        state.catalog = Catalog(version: "next-release", species: [changed])
        try state.save(to: stateFile)
        state = try JournalState.load(from: stateFile)
        try check(state.historicalLabels[TaxonLabel(first)]?.commonName == "Northern Cardinal",
                  "Catalog update rewrote an old sighting")
        let conflicting = Sighting(id: first.id, speciesId: first.speciesId,
                                   catalogVersion: first.catalogVersion, observedTime: nil, enteredAt: first.enteredAt,
                                   observedOn: nil, location: "Different metadata", count: nil, notes: nil)
        do {
            try state.merge([conflicting])
            throw Failure(message: "Overwrote a sighting on conflict")
        } catch JournalError.syncConflict {}

        var archived = JournalState()
        let historical = Sighting(id: UUID().uuidString, speciesId: nil, catalogVersion: catalog.version,
            observedTime: nil, enteredAt: first.enteredAt, observedOn: "1999-05-12", location: "Test park",
            count: nil, notes: nil, provenance: SightingProvenance(source: "avisys6", sourceRecordId: "9",
                originalTaxonomy: .init(version: nil, taxonCode: "10", commonName: "Historical bird",
                    scientificName: "Aves historica")))
        try archived.merge([historical])
        try archived.save(to: directory.appendingPathComponent("history.json"))
        let reopened = try JournalState.load(from: directory.appendingPathComponent("history.json"))
        try check(reopened.sightings == [historical], "Original identification did not survive offline storage")
        try check(reopened.lifeList.isEmpty, "Unresolved historical sightings inflated the modern life list")

        let notebook = UUID().uuidString
        let origin = "https://example.com"
        try state.validateNotebook(server: origin, notebookId: notebook)
        state.syncedServer = origin
        state.syncedNotebookId = notebook
        do {
            try state.validateNotebook(server: origin, notebookId: UUID().uuidString)
            throw Failure(message: "Allowed a different notebook on the same server")
        } catch JournalError.differentNotebook {}
        state.pending.remove(first.id)
        var revised = conflicting
        revised.revision = 2
        try state.merge([revised])
        try check(state.sightings.contains(revised), "Server edits did not refresh the cache")
        try state.merge([])
        try check(state.sightings == [second], "Server deletes did not remove confirmed rows or removed a queued row")
        do {
            try state.merge([revised, revised])
            throw Failure(message: "Accepted a malformed duplicate-ID snapshot")
        } catch JournalError.invalidResponse {}

        try check(try SyncAddress("https://EXAMPLE.com:443/").url.absoluteString == "https://example.com",
                  "HTTPS origin wasn't canonical")
        try check(try SyncAddress("http://127.0.0.1:8787").url.port == 8787, "Debug loopback failed")
        for bad in ["http://192.168.1.1", "https://user@example.com", "https://example.com/API",
                    "https://example.com?token=secret", "https://example.com/#token"] {
            do {
                _ = try SyncAddress(bad)
                throw Failure(message: "Accepted invalid sync origin")
            } catch JournalError.invalidServer {}
        }
        let inviteCode = String(repeating: "A", count: 24)
        let qr = try PairingQR(server: "https://example.com", code: inviteCode)
        let decoded = try PairingQR.scan(String(decoding: try qr.encoded(), as: UTF8.self))
        try check(decoded.server == "https://example.com" && decoded.code == inviteCode,
                  "QR payload did not preserve the address and code")
        for bad in [
            #"{"version":2,"server":"https://example.com","code":"AAAAAAAAAAAAAAAAAAAAAAAA"}"#,
            #"{"version":1,"server":"http://127.0.0.1","code":"AAAAAAAAAAAAAAAAAAAAAAAA"}"#,
            #"{"version":1,"server":"https://example.com/admin","code":"AAAAAAAAAAAAAAAAAAAAAAAA"}"#,
            #"{"version":1,"server":"https://example.com","code":"invalid"}"#,
        ] {
            do {
                _ = try PairingQR.scan(bad)
                throw Failure(message: "Accepted an invalid QR payload")
            } catch JournalError.invalidCode {} catch JournalError.invalidServer {}
        }
        print("PASS: offline taxonomy, optional metadata, UTC record timestamp, persistence, life list, immutable history, and sync address validation")
    }

    private static func require<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else { throw Failure(message: message) }
        return value
    }
}
