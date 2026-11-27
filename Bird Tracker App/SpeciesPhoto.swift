import CoreFoundation
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI

private struct CommonsQuery: Decodable {
    struct Page: Decodable {
        let title: String
        let imageinfo: [Info]?
    }

    struct Info: Decodable {
        struct Metadata: Decodable { let value: String }

        let thumburl: URL?
        let descriptionurl: URL?
        let mime: String?
        let extmetadata: [String: Metadata]?
    }

    struct Result: Decodable { let pages: [Page]? }
    let query: Result?
}

private struct PhotoCredit {
    let imageURL: URL
    let sourceURL: URL
    let licenseURL: URL
    let license: String
    let artist: String
    let title: String

    init?(_ page: CommonsQuery.Page) {
        guard page.title.hasPrefix("File:"), let info = page.imageinfo?.first,
              info.mime == "image/jpeg",
              let imageURL = info.thumburl,
              imageURL.scheme == "https",
              ["upload.wikimedia.org", "thumb.wikimedia.org"].contains(imageURL.host ?? ""),
              let sourceURL = info.descriptionurl, sourceURL.scheme == "https",
              sourceURL.host == "commons.wikimedia.org",
              let metadata = info.extmetadata, metadata["Restrictions"]?.value.isEmpty != false,
              let license = metadata["LicenseShortName"]?.value,
              let url = metadata["LicenseUrl"]?.value, let licenseURL = URL(string: url),
              licenseURL.scheme == "https", licenseURL.host == "creativecommons.org" else { return nil }

        // Limit reuse to supported Creative Commons licenses; no NC, ND, or unclear terms.
        let supported = ["by", "by-sa"].flatMap { kind in
            ["2.0", "2.5", "3.0", "4.0"].map { "/licenses/\(kind)/\($0)" }
        } + ["/publicdomain/zero/1.0"]
        guard supported.contains(licenseURL.path) else { return nil }
        let artist = Self.plainCredit(metadata["Attribution"]?.value ?? metadata["Artist"]?.value ?? "")
        guard !artist.isEmpty else { return nil }

        var image = URLComponents(url: imageURL, resolvingAgainstBaseURL: false)
        image?.query = nil // Remove Wikimedia campaign parameters from the thumbnail URL.
        guard let cleanImage = image?.url else { return nil }
        self.imageURL = cleanImage
        self.sourceURL = sourceURL
        self.licenseURL = licenseURL
        self.license = license
        self.artist = artist
        self.title = String(page.title.dropFirst("File:".count))
    }

    private static func plainCredit(_ html: String) -> String {
        // Treat external metadata as plain text; never render remote HTML.
        var text = html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (entity, character) in [("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"),
                                    ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: entity, with: character)
        }
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

@MainActor
struct SpeciesPhotoView: View {
    let bird: Species

    private struct Photo {
        let image: CGImage
        let credit: PhotoCredit
    }

    private enum LoadState {
        case loading
        case loaded(Photo)
        case unavailable
        case offline
    }

    @State private var state = LoadState.loading
    @State private var attempt = 0

    var body: some View {
        JournalCard {
            VStack(alignment: .leading, spacing: 12) {
                Label("Species reference photo", systemImage: "photo")
                    .font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                switch state {
                case .loading:
                    ProgressView("Looking up photo…").font(.subheadline)
                case .loaded(let photo):
                    Image(photo.image, scale: 1, orientation: .up,
                          label: Text("Reference photo of \(bird.commonName)"))
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 360)
                        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                    Text("For identification only. Not a photo from this sighting.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Photo: \(photo.credit.artist)").font(.caption).foregroundStyle(.secondary)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 14) { creditLinks(photo.credit) }
                        VStack(alignment: .leading, spacing: 8) { creditLinks(photo.credit) }
                    }
                    .font(.caption)
                case .unavailable:
                    Text("No reference photo found for this species.").font(.subheadline).foregroundStyle(.secondary)
                case .offline:
                    Text("Couldn’t load a reference photo.").font(.subheadline).foregroundStyle(.secondary)
                    Button("Try Again") { attempt += 1 }.font(.subheadline)
                }
            }
            .padding(18)
        }
        .task(id: "\(bird.scientificName)|\(attempt)") { await load() }
    }

    @ViewBuilder
    private func creditLinks(_ credit: PhotoCredit) -> some View {
        Link(credit.title, destination: credit.sourceURL)
            .accessibilityHint("Opens the original on Wikimedia Commons")
        Link(credit.license, destination: credit.licenseURL)
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = URLCache(memoryCapacity: 8_000_000, diskCapacity: 0, directory: nil)
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 15
        config.httpAdditionalHeaders = ["User-Agent": "BirdTracker/1.0 (https://github.com/678072f/Bird-Tracker)"]
        return URLSession(configuration: config)
    }()

    private func load() async {
        state = .loading
        do {
            let photo = try await lookup()
            try Task.checkCancellation()
            state = photo.map(LoadState.loaded) ?? .unavailable
        } catch {
            if !Task.isCancelled { state = .offline }
        }
    }

    private func lookup() async throws -> Photo? {
        let name = bird.scientificName.trimmingCharacters(in: .whitespacesAndNewlines)
        // Catalog entries without a conventional scientific name should not trigger a lookup.
        guard name.range(of: #"^[A-Z][a-z]+ [a-z]+(?: [a-z]+)?$"#, options: .regularExpression) != nil,
              var components = URLComponents(string: "https://commons.wikimedia.org/w/api.php") else { return nil }
        components.queryItems = [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "formatversion", value: "2"),
            URLQueryItem(name: "generator", value: "categorymembers"),
            URLQueryItem(name: "gcmtitle", value: "Category:\(name)"),
            URLQueryItem(name: "gcmtype", value: "file"),
            URLQueryItem(name: "gcmlimit", value: "24"),
            URLQueryItem(name: "prop", value: "imageinfo"),
            URLQueryItem(name: "iiprop", value: "url|mime|extmetadata"),
            URLQueryItem(name: "iiurlwidth", value: "640"),
            URLQueryItem(name: "iiextmetadatafilter", value: "Artist|Attribution|LicenseShortName|LicenseUrl|Restrictions")
        ]
        guard let url = components.url else { return nil }
        let json = try await Self.get(url, limit: 2_000_000)
        let result = try JSONDecoder().decode(CommonsQuery.self, from: json)
        let candidates = (result.query?.pages ?? []).compactMap { page -> PhotoCredit? in
            let title = page.title.lowercased()
            guard !["?", "range map", "distribution map", "illustration", "museum specimen", "egg", "skeleton"]
                .contains(where: { title.contains($0) }) else { return nil }
            return PhotoCredit(page)
        }
        guard !candidates.isEmpty else { return nil }

        let common = bird.commonName.replacingOccurrences(of: "-", with: " ")
        let preferred = candidates.filter {
            $0.title.replacingOccurrences(of: "-", with: " ").localizedStandardContains(common)
        }
        let backups = candidates.filter { entry in !preferred.contains { $0.imageURL == entry.imageURL } }
        for credit in (preferred + backups).prefix(3) {
            try Task.checkCancellation()
            guard let bytes = try? await Self.get(credit.imageURL, limit: 4_000_000),
                  let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceThumbnailMaxPixelSize: 960
                  ] as CFDictionary) else { continue }
            return Photo(image: image, credit: credit)
        }
        throw URLError(.cannotDecodeContentData)
    }

    private static func get(_ url: URL, limit: Int) async throws -> Data {
        let (bytes, response) = try await session.bytes(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              response.url?.scheme == "https", response.url?.host == url.host,
              response.expectedContentLength <= Int64(limit) else {
            throw URLError(.badServerResponse)
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return data
    }
}
