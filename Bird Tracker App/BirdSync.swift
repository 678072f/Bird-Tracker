import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct SyncAddress {
    let url: URL

    init(_ text: String) throws {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: cleaned),
              let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path == "" || parts.path == "/" else {
            throw JournalError.invalidServer
        }
        let scheme = parts.scheme?.lowercased()
        var allowed = scheme == "https"
        #if DEBUG
        allowed = allowed || (scheme == "http" && host == "127.0.0.1")
        #endif
        guard allowed else { throw JournalError.invalidServer }
        parts.host = host
        parts.scheme = scheme
        parts.path = ""
        if parts.scheme == "https", parts.port == 443 { parts.port = nil }
        guard let url = parts.url else { throw JournalError.invalidServer }
        self.url = url
    }
}

private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct NotebookProfile: Codable, Sendable {
    let notebookId: String
    let displayName: String
    let deviceId: String
    let username: String?
}

struct PairingReply: Decodable, Sendable {
    let notebookId: String
    let displayName: String
    let deviceId: String
    let token: String
}

struct BirdAPI {
    private struct ErrorResponse: Decodable { let error: String }
    private struct VersionResponse: Decodable { let version: String }
    private struct SightingsResponse: Decodable { let sightings: [Sighting] }

    let address: SyncAddress
    let token: String?
    private static let session = URLSession(configuration: .ephemeral, delegate: NoRedirectDelegate(),
                                            delegateQueue: nil)

    struct DeviceInvitation: Decodable {
        let code: String
        let expiresInSeconds: Int
    }

    func createNotebook(name: String, username: String, password: String) async throws -> PairingReply {
        let reply: PairingReply = try await exchange(path: ["v1", "notebooks"], method: "POST",
            body: JSONEncoder().encode(["displayName": name, "username": username, "password": password]))
        return try validated(reply)
    }

    func signIn(username: String, password: String) async throws -> PairingReply {
        let reply: PairingReply = try await exchange(path: ["v1", "login"], method: "POST",
            body: JSONEncoder().encode(["username": username, "password": password]))
        return try validated(reply)
    }

    func addLogin(username: String, password: String) async throws -> String {
        struct Reply: Decodable { let username: String }
        let reply: Reply = try await exchange(path: ["v1", "notebook-login"], method: "POST",
            body: JSONEncoder().encode(["username": username, "password": password]))
        return reply.username
    }

    func newDeviceCode() async throws -> DeviceInvitation {
        let invitation: DeviceInvitation = try await exchange(path: ["v1", "pairing-codes"], method: "POST",
            body: Data("{}".utf8))
        guard invitation.code.range(of: "^[A-Za-z0-9_-]{24}$", options: .regularExpression) != nil,
              invitation.expiresInSeconds > 0 else { throw JournalError.invalidResponse }
        return invitation
    }

    func pair(code: String) async throws -> PairingReply {
        let reply: PairingReply = try await exchange(path: ["v1", "pair"], method: "POST",
            body: JSONEncoder().encode(["code": code]))
        return try validated(reply)
    }

    private func validated(_ reply: PairingReply) throws -> PairingReply {
        guard UUID(uuidString: reply.notebookId) != nil, UUID(uuidString: reply.deviceId) != nil,
              !reply.displayName.isEmpty, reply.token.range(of: "^[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil else {
            throw JournalError.invalidResponse
        }
        return reply
    }

    func profile() async throws -> NotebookProfile {
        try await get(path: ["v1", "profile"])
    }

    func latestVersion() async throws -> String {
        let response: VersionResponse = try await get(path: ["v1", "catalog", "latest"])
        guard !response.version.isEmpty else { throw JournalError.invalidResponse }
        return response.version
    }

    func catalog(version: String) async throws -> Catalog {
        let catalog: Catalog = try await exchange(
            path: ["v1", "catalog"], method: "GET", body: nil,
            query: [URLQueryItem(name: "version", value: version)]
        )
        guard catalog.version == version, !catalog.species.isEmpty,
              Set(catalog.species.map(\.id)).count == catalog.species.count else {
            throw JournalError.invalidResponse
        }
        return catalog
    }

    func sightings() async throws -> [Sighting] {
        let response: SightingsResponse = try await exchange(path: ["v1", "sightings"], method: "GET", body: nil,
            query: [URLQueryItem(name: "includeHistorical", value: "1")])
        return response.sightings
    }

    func places() async throws -> [SavedPlace] {
        struct Reply: Decodable { let locations: [SavedPlace] }
        let reply: Reply = try await get(path: ["v1", "locations"])
        guard Set(reply.locations.map(\.id)).count == reply.locations.count else {
            throw JournalError.invalidResponse
        }
        return reply.locations
    }

    func savePlace(id: String, name: String, parentId: String?, revision: Int?) async throws -> SavedPlace {
        struct Changes: Encodable {
            let name: String
            let parentId: String?

            func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(name, forKey: .name)
                if let parentId { try container.encode(parentId, forKey: .parentId) }
                else { try container.encodeNil(forKey: .parentId) }
            }

            private enum CodingKeys: String, CodingKey { case name, parentId }
        }
        let result: SavedPlace = try await exchange(path: ["v1", "locations", id],
            method: revision == nil ? "PUT" : "PATCH",
            body: JSONEncoder().encode(Changes(name: name, parentId: parentId)), revision: revision)
        guard result.id == id, result.name == name, result.parentId == parentId,
              result.revision >= (revision ?? 1) else { throw JournalError.invalidResponse }
        return result
    }

    func upload(_ sighting: Sighting) async throws {
        let result: Sighting = try await exchange(path: ["v1", "sightings", sighting.id], method: "PUT",
                                                 body: JSONEncoder().encode(sighting))
        guard result.matchesUpload(sighting) else { throw JournalError.invalidResponse }
    }

    func reconcileSighting(_ sighting: Sighting, species: Species, version: String) async throws -> Sighting {
        guard let revision = sighting.revision else { throw JournalError.invalidResponse }
        return try await exchange(path: ["v1", "sightings", sighting.id], method: "PATCH",
            body: JSONEncoder().encode(["speciesId": species.id, "catalogVersion": version]), revision: revision)
    }

    #if os(macOS)
    func previewAviSys(_ files: AviSysFiles, version: String, notebook: String, reconcile: Bool) async throws -> AviSysPreview {
        struct Request: Encodable {
            let files: AviSysFiles
            let catalogVersion: String
            let notebookId: String
        }
        return try await exchange(path: ["v1", "import", "avisys"] + (reconcile ? ["reconcile", "preview"] : ["preview"]), method: "POST",
            body: JSONEncoder().encode(Request(files: files, catalogVersion: version, notebookId: notebook)))
    }

    func commitAviSys(_ files: AviSysFiles, preview: AviSysPreview, version: String, notebook: String,
                      dataset: String, mappings: [String: String?], keepHistorical: Bool, reconcile: Bool) async throws -> AviSysReceipt {
        struct Request: Encodable {
            let files: AviSysFiles
            let catalogVersion: String
            let notebookId: String
            let fingerprint: String
            let dataset: String
            let mappings: [String: String?]
            let useAutoMatches = true
            let matchPlan: String
            let keepHistorical: Bool
        }
        guard let matchPlan = preview.matchPlan else {
            throw AviSysImportError.serverUpdateRequired
        }
        return try await exchange(path: ["v1", "import", "avisys"] + (reconcile ? ["reconcile", "commit"] : ["commit"]), method: "POST",
            body: JSONEncoder().encode(Request(files: files, catalogVersion: version, notebookId: notebook,
                fingerprint: preview.fingerprint, dataset: dataset, mappings: mappings, keepHistorical: keepHistorical, matchPlan: matchPlan)))
    }
    #endif

    private func get<T: Decodable>(path: [String]) async throws -> T {
        try await exchange(path: path, method: "GET", body: nil)
    }

    private func exchange<T: Decodable>(path: [String], method: String, body: Data?,
                                        query: [URLQueryItem] = [], revision: Int? = nil) async throws -> T {
        let pathURL = path.reduce(address.url) { $0.appendingPathComponent($1) }
        guard var parts = URLComponents(url: pathURL, resolvingAgainstBaseURL: false) else {
            throw JournalError.invalidResponse
        }
        if !query.isEmpty { parts.queryItems = query }
        guard let url = parts.url else { throw JournalError.invalidResponse }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.httpBody = body
        if let revision { request.setValue("\"\(revision)\"", forHTTPHeaderField: "If-Match") }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw JournalError.invalidResponse }
        guard (200...299).contains(http.statusCode) else {
            #if os(macOS)
            if path.prefix(3).elementsEqual(["v1", "import", "avisys"]),
               let problem = try? JSONDecoder().decode(ErrorResponse.self, from: data) {
                throw AviSysImportError.server(problem.error)
            }
            #endif
            throw JournalError.server(http.statusCode)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

struct PairingQR: Codable {
    private let version: Int
    let server: String
    let code: String

    init(server: String, code: String) throws {
        self.version = 1
        self.server = try SyncAddress(server).url.absoluteString
        self.code = code
        try validate()
    }

    func encoded() throws -> Data {
        try JSONEncoder().encode(self)
    }

    static func scan(_ text: String) throws -> PairingQR {
        guard text.utf8.count <= 1024 else { throw JournalError.invalidCode }
        let value = try JSONDecoder().decode(Self.self, from: Data(text.utf8))
        try value.validate()
        return value
    }

    private func validate() throws {
        let address = try SyncAddress(server).url
        guard version == 1, address.scheme == "https", address.absoluteString == server,
              code.utf8.count == 24, code.utf8.allSatisfy({
                  (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
              }) else { throw JournalError.invalidCode }
    }
}
