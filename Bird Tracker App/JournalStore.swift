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
    var places: [SavedPlace] { state.savedPlaces ?? [] }
    var notebookName: String? { state.notebookName }
    var notebookUsername: String? { state.notebookUsername }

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
        let code = inputCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard code.range(of: "^[A-Za-z0-9_-]{24}$", options: .regularExpression) != nil else {
            throw JournalError.invalidCode
        }
        try await connect(server: input) { api in
            do { return try await api.pair(code: code) }
            catch JournalError.server(401) { throw JournalError.invalidPairingCode }
        }
    }

    func createNotebook(server input: String, name inputName: String, username: String, password: String) async throws {
        guard state.syncedNotebookId == nil else { throw JournalError.differentNotebook }
        let name = inputName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...80).contains(name.unicodeScalars.count) else { throw JournalError.invalidNotebookName }
        try await connect(server: input) { api in
            do { return try await api.createNotebook(name: name, username: username, password: password) }
            catch JournalError.server(403) { throw JournalError.signupDisabled }
            catch { throw friendlyLoginError(error) }
        }
    }

    func signIn(server input: String, username: String, password: String) async throws {
        try await connect(server: input) { api in
            do { return try await api.signIn(username: username, password: password) }
            catch { throw friendlyLoginError(error) }
        }
    }

    func addNotebookLogin(username: String, password: String) async throws {
        guard !isBusy else { throw JournalError.syncInProgress }
        let address = try SyncAddress(server)
        guard let notebook = state.syncedNotebookId,
              let token = try SyncKeychain.token(account: keychainAccount(address.url.absoluteString, notebook)) else {
            throw JournalError.missingToken
        }
        isBusy = true
        defer { isBusy = false }
        let api = BirdAPI(address: address, token: token)
        do {
            let profile = try await api.profile()
            guard profile.notebookId == notebook else { throw JournalError.differentNotebook }
            let added = try await api.addLogin(username: username, password: password)
            var next = state
            next.notebookUsername = added
            try persist(next)
        } catch { throw friendlyLoginError(error) }
    }

    private func friendlyLoginError(_ error: Error) -> Error {
        switch error {
        case JournalError.server(401): return JournalError.invalidLogin
        case JournalError.server(409): return JournalError.loginInUse
        case JournalError.server(422): return JournalError.invalidNewLogin
        case JournalError.server(429): return JournalError.loginThrottled
        case JournalError.server(404): return JournalError.loginNotAvailable
        default: return error
        }
    }

    private func connect(server input: String, action: (BirdAPI) async throws -> PairingReply) async throws {
        guard !isBusy else { throw JournalError.syncInProgress }
        guard loadError == nil else { throw CocoaError(.fileWriteUnknown) }
        let address = try SyncAddress(input)
        let endpoint = address.url.absoluteString
        try state.validateNotebook(server: endpoint, notebookId: state.syncedNotebookId ?? "")
        isBusy = true
        defer { isBusy = false }
        let reply = try await action(BirdAPI(address: address, token: nil))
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

    func deviceInvitation() async throws -> BirdAPI.DeviceInvitation {
        guard !isBusy else { throw JournalError.syncInProgress }
        let address = try SyncAddress(server)
        guard let notebook = state.syncedNotebookId,
              let token = try SyncKeychain.token(account: keychainAccount(address.url.absoluteString, notebook)) else {
            throw JournalError.missingToken
        }
        isBusy = true
        defer { isBusy = false }
        let api = BirdAPI(address: address, token: token)
        let profile = try await api.profile()
        guard profile.notebookId == notebook else { throw JournalError.differentNotebook }
        return try await api.newDeviceCode()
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
            let places: [SavedPlace]?
            do { places = try await api.places() }
            catch JournalError.server(404) { places = nil } // Older compatible server.

            var knownLabels = state.historicalLabels
            let missing = Dictionary(grouping: remote.filter { $0.speciesId != nil && knownLabels[TaxonLabel($0)] == nil },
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
                    guard let id = sighting.speciesId, let bird = byId[id] else { throw JournalError.invalidResponse }
                    knownLabels[TaxonLabel(sighting)] = bird
                }
            }
            // Re-read state after network suspension so an offline save during sync is retained.
            var next = state
            next.syncedServer = endpoint
            next.notebookName = profile.displayName
            next.notebookUsername = profile.username
            if let places { next.savedPlaces = places }
            next.historicalLabels.merge(knownLabels) { local, _ in local }
            try next.merge(remote)
            // Pin this server before sending any records, including if the reply is lost.
            if next.syncedServer != state.syncedServer || next.sightings != state.sightings
                || next.historicalLabels != state.historicalLabels || next.notebookName != state.notebookName
                || next.notebookUsername != state.notebookUsername || next.savedPlaces != state.savedPlaces {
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

    func reconcileSighting(_ sighting: Sighting, as species: Species, version: String) async throws {
        guard !isBusy else { throw JournalError.syncInProgress }
        guard loadError == nil, let notebook = state.syncedNotebookId else { throw JournalError.missingToken }
        guard sighting.speciesId == nil else { throw JournalError.syncConflict }
        let address = try SyncAddress(server)
        guard let token = try SyncKeychain.token(account: keychainAccount(address.url.absoluteString, notebook)),
              !token.isEmpty else { throw JournalError.missingToken }
        isBusy = true
        defer { isBusy = false }
        let api = BirdAPI(address: address, token: token)
        let profile = try await api.profile()
        guard profile.notebookId == notebook else { throw JournalError.differentNotebook }
        guard try await api.latestVersion() == version else { throw JournalError.syncConflict }
        let saved = try await api.reconcileSighting(sighting, species: species, version: version)
        guard saved.id == sighting.id, saved.speciesId == species.id, saved.catalogVersion == version else {
            throw JournalError.invalidResponse
        }
        var next = state
        next.historicalLabels[TaxonLabel(saved)] = species
        if let index = next.sightings.firstIndex(where: { $0.id == saved.id }) {
            next.sightings[index] = saved
        }
        try persist(next)
    }

    #if os(macOS)
    func previewAviSys(_ files: AviSysFiles, version: String, notebook: String, reconcile: Bool) async throws -> AviSysPreview {
        try await importOperation(notebook: notebook) { api in
            try await api.previewAviSys(files, version: version, notebook: notebook, reconcile: reconcile)
        }
    }

    func commitAviSys(_ files: AviSysFiles, preview: AviSysPreview, version: String, notebook: String,
                      dataset: String, mappings: [String: String?], keepHistorical: Bool, reconcile: Bool) async throws -> AviSysReceipt {
        try await importOperation(notebook: notebook) { api in
            try await api.commitAviSys(files, preview: preview, version: version, notebook: notebook,
                                       dataset: dataset, mappings: mappings, keepHistorical: keepHistorical, reconcile: reconcile)
        }
    }

    private func importOperation<T>(notebook: String, _ operation: (BirdAPI) async throws -> T) async throws -> T {
        guard !isBusy else { throw AviSysImportError.syncBusy }
        guard loadError == nil, state.syncedNotebookId == notebook else { throw JournalError.differentNotebook }
        let address = try SyncAddress(server)
        guard let token = try SyncKeychain.token(account: keychainAccount(address.url.absoluteString, notebook)),
              !token.isEmpty else { throw JournalError.missingToken }
        isBusy = true
        defer { isBusy = false }
        let api = BirdAPI(address: address, token: token)
        let profile = try await api.profile()
        guard profile.notebookId == notebook else { throw JournalError.differentNotebook }
        return try await operation(api)
    }
    #endif

    func savePlace(id: String, name: String, parentId: String?, revision: Int?) async throws {
        guard !isBusy else { throw JournalError.syncInProgress }
        guard loadError == nil, let notebook = state.syncedNotebookId else { throw JournalError.missingToken }
        let address = try SyncAddress(server)
        guard let token = try SyncKeychain.token(account: keychainAccount(address.url.absoluteString, notebook)),
              !token.isEmpty else { throw JournalError.missingToken }
        isBusy = true
        defer { isBusy = false }

        let api = BirdAPI(address: address, token: token)
        let profile = try await api.profile()
        guard profile.notebookId == notebook else { throw JournalError.differentNotebook }
        let saved = try await api.savePlace(id: id, name: name, parentId: parentId, revision: revision)
        var next = state
        next.savedPlaces = places.filter { $0.id != saved.id } + [saved]
        try persist(next)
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
