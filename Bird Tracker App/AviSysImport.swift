import Foundation

enum AviSysImportError: LocalizedError {
    case serverUpdateRequired
    case missingFile(String)
    case tooLarge
    case syncBusy
    case server(String)

    var errorDescription: String? {
        switch self {
        case .serverUpdateRequired: return "Update the Bird Tracker server before applying AviSys matches."
        case .missingFile(let name): return "Select the dataset folder containing \(name)."
        case .tooLarge: return "The three AviSys files must total 12 MB or less."
        case .syncBusy: return "The notebook is syncing. Try again when sync finishes."
        case .server(let message): return message == "Not found"
            ? "This server does not have the AviSys importer yet. Update the Bird Tracker backend and try again."
            : message
        }
    }
}

struct AviSysFiles: Encodable, Sendable {
    let sightings: Data
    let master: Data
    let places: Data

    static func read(from folder: URL) throws -> Self {
        let manager = FileManager.default
        let urls = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        let byName = Dictionary(grouping: urls, by: { $0.lastPathComponent.uppercased() })
        var budget = 12 * 1024 * 1024
        func read(_ name: String) throws -> Data {
            guard let matches = byName[name], matches.count == 1, let url = matches.first,
                  let flags = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  flags.isRegularFile == true, flags.isSymbolicLink != true else {
                throw AviSysImportError.missingFile(name)
            }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var data = Data()
            while let block = try handle.read(upToCount: min(64 * 1024, budget + 1)), !block.isEmpty {
                guard block.count <= budget else { throw AviSysImportError.tooLarge }
                data.append(block)
                budget -= block.count
            }
            return data
        }
        return try Self(sightings: read("SIGHTING.DAT"), master: read("MASTER.AVI"), places: read("PLACES.AVI"))
    }
}

struct AviSysPreview: Decodable, Sendable {
    struct Taxon: Decodable, Identifiable, Sendable {
        let code: Int
        let commonName: String?
        let scientificName: String?
        let candidateSpeciesIds: [String]
        let sightingCount: Int
        let automaticSpeciesId: String?

        var id: Int { code }
        var label: String { commonName ?? scientificName ?? "Unknown taxon \(code)" }
    }

    let sourceChecklist: String?
    let matchPlan: String?
    let fingerprint: String
    let sightingCount: Int
    let placeCount: Int
    let warningCount: Int
    let taxa: [Taxon]
}

struct AviSysReceipt: Decodable, Sendable {
    let added: Int
    let unchanged: Int
    let historical: Int
    let resolved: Int
    let skipped: Int
    let autoMatched: Int?
    let needsReview: Int?
}
