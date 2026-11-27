import Foundation
import Observation

@MainActor @Observable
final class JournalStore {
    private let stateFile: URL
    private(set) var state = JournalState()
    private(set) var catalog: Catalog?
    private(set) var loadError: String?
    private(set) var isBusy = false
    private(set) var latestVersion: String?
    private(set) var lastSync: Date?
    private(set) var connectionMessage: String?
    var server: String { state.syncedNotebookId != nil ? state.syncedServer ?? "" : "" }
    var notebookName: String? { state.notebookName }

    var availableUpdate: String? {
        guard let latestVersion, latestVersion != catalog?.version else { return nil }
        return latestVersion
    }

    init() {
        let appSupport = URL.applicationSupportDirectory
        stateFile = appSupport.appendingPathComponent("Bird Tracker", isDirectory: true)
            .appendingPathComponent("journal-v1.json")
        do {
            state = try JournalState.load(from: stateFile)
            catalog = try state.catalog ?? Catalog.startupCatalog()
        } catch {
            loadError = "The journal couldn’t open. Local files were not changed. \(error.localizedDescription)"
        }
    }

    func save(_ draft: SightingDraft, species: Species, version: String) throws {
        guard loadError == nil else { throw CocoaError(.fileWriteUnknown) }
        var next = state
        next.append(try draft.makeSighting(species: species, catalogVersion: version), species: species)
        try persist(next)
    }

    func pair(server input: String, code inputCode: String) async throws {
        guard !isBusy else { throw JournalError.syncInProgress }
        guard loadError == nil else { throw CocoaError(.fileWriteUnknown) }
        let address = try SyncAddress(input)
        let endpoint = address.url.absoluteString
        if let linked = state.syncedServer, linked != endpoint { throw JournalError.differentServer }
        let code = inputCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard code.range(of: "^[A-Za-z0-9_-]{24}$", options: .regularExpression) != nil else {
            throw JournalError.invalidCode
        }
        isBusy = true
        defer { isBusy = false }
        let reply: PairingReply
        do {
            reply = try await BirdAPI(address: address, token: nil).pair(code: code)
        } catch JournalError.server(401) { throw JournalError.invalidPairingCode }
        var next = state
        try next.validateNotebook(server: endpoint, notebookId: reply.notebookId)
        next.syncedServer = endpoint
        next.syncedNotebookId = reply.notebookId
        next.notebookName = reply.displayName
        try SyncKeychain.save(reply.token, account: keychainAccount(endpoint, reply.notebookId))
        try persist(next)
        latestVersion = nil
        connectionMessage = nil
    }

    private func keychainAccount(_ origin: String, _ notebook: String) -> String {
        "\(origin)|\(notebook)"
    }

    func sync() async {
        guard !server.isEmpty else { return }
        await runOnline { api in
            let endpoint = api.address.url.absoluteString
            let profile = try await api.profile()
            guard profile.notebookId == state.syncedNotebookId else { throw JournalError.differentNotebook }
            let remote = try await api.sightings()
            var knownLabels = state.historicalLabels
            let missing = Dictionary(grouping: remote.filter { knownLabels[TaxonLabel($0)] == nil },
                                     by: \.catalogVersion)
            for (version, sightings) in missing {
                let list: Catalog
                if let catalog, catalog.version == version {
                    list = catalog
                } else {
                    list = try await api.catalog(version: version)
                }
                let byId = Dictionary(uniqueKeysWithValues: list.species.map { ($0.id, $0) })
                for sighting in sightings {
                    guard let bird = byId[sighting.speciesId] else { throw JournalError.invalidResponse }
                    knownLabels[TaxonLabel(sighting)] = bird
                }
            }
            // Re-read state after network suspension so an offline save during sync is retained.
            var next = state
            next.syncedServer = endpoint
            next.notebookName = profile.displayName
            next.historicalLabels.merge(knownLabels) { local, _ in local }
            try next.merge(remote)
            // Pin this server before sending any records, including if the reply is lost.
            if next.syncedServer != state.syncedServer || next.sightings != state.sightings
                || next.historicalLabels != state.historicalLabels || next.notebookName != state.notebookName {
                try persist(next)
            }

            let pending = state.sightings.filter { state.pending.contains($0.id) }.reversed()
            for sighting in pending {
                try Task.checkCancellation()
                try await api.upload(sighting)
                var updated = state
                updated.pending.remove(sighting.id)
                try persist(updated)
            }
            lastSync = Date()
            latestVersion = try await api.latestVersion()
        }
    }

    func downloadCatalog() async {
        guard let target = availableUpdate else { return }
        await runOnline { api in
            let list = try await api.catalog(version: target)
            var next = state
            next.catalog = list
            try persist(next)
            catalog = list
        }
    }

    private func runOnline(_ operation: (BirdAPI) async throws -> Void) async {
        guard !isBusy, loadError == nil else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let address = try SyncAddress(server)
            if let linked = state.syncedServer, linked != address.url.absoluteString {
                throw JournalError.differentServer
            }
            guard let notebook = state.syncedNotebookId,
                  let token = try SyncKeychain.token(account: keychainAccount(address.url.absoluteString, notebook)),
                  !token.isEmpty else { throw JournalError.missingToken }
            try await operation(BirdAPI(address: address, token: token))
            connectionMessage = nil
        } catch is CancellationError {
            // A foreground sync cancelled on backgrounding will retry on activation.
        } catch let error as URLError where error.code == .cancelled {
            // URLSession cancellation follows the same retry path.
        } catch {
            connectionMessage = error.localizedDescription
        }
    }

    private func persist(_ next: JournalState) throws {
        try next.save(to: stateFile)
        state = next
    }
}
