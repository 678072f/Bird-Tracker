import Foundation
import SwiftUI

struct SightingDetail: View {
    let sighting: Sighting
    let bird: Species?
    let pending: Bool

    @AppStorage("showSpeciesReferencePhotos") private var showReferencePhotos = true

    private var fields: [(label: String, symbol: String, value: String)] {
        var rows: [(String, String, String)] = []
        if let day = sighting.observedOn { rows.append(("Date seen", "calendar", day)) }
        if let time = sighting.observedTime { rows.append(("Time seen", "clock", time)) }
        if let place = sighting.location { rows.append(("Location", "mappin", place)) }
        if let count = sighting.count { rows.append(("Count", "number", "\(count)")) }
        return rows
    }

    var body: some View {
        JournalPage {
            JournalBanner(eyebrow: "FIELD JOURNAL · SIGHTING",
                          title: bird?.commonName ?? sighting.provenance?.originalTaxonomy?.commonName ?? "Unresolved historical species",
                          subtitle: bird?.scientificName ?? sighting.provenance?.originalTaxonomy?.scientificName ?? "This species isn’t in the local catalog.") {
                if pending {
                    Label("Waiting to sync", systemImage: "arrow.up.circle")
                        .font(.caption.weight(.semibold))
                }
            }

            if showReferencePhotos, let bird {
                SpeciesPhotoView(bird: bird)
            }

            JournalCard {
                VStack(alignment: .leading, spacing: 13) {
                    Text("Observation").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    if fields.isEmpty && sighting.notes == nil {
                        Text("No optional details recorded.").foregroundStyle(.secondary)
                    }
                    ForEach(fields.indices, id: \.self) { index in
                        let row = fields[index]
                        detailRow(row.label, symbol: row.symbol, value: row.value)
                    }
                    if let notes = sighting.notes {
                        if !fields.isEmpty { Divider() }
                        Label("Field notes", systemImage: "text.alignleft")
                            .font(.subheadline.weight(.semibold))
                        Text(notes).textSelection(.enabled)
                    }
                }
                .padding(18)
            }

            JournalCard {
                VStack(alignment: .leading, spacing: 13) {
                    Text("Journal record").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    detailRow("Entered", symbol: "square.and.pencil", value: enteredAtLabel)
                }
                .padding(18)
            }

            JournalCard {
                VStack(alignment: .leading, spacing: 13) {
                    Text("Taxonomy").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    detailRow(sighting.provenance == nil ? "Recorded under" : (sighting.speciesId == nil ? "Reviewed against" : "Bird Tracker catalog"),
                              symbol: "books.vertical", value: sighting.catalogVersion)
                    if sighting.speciesId == nil {
                        Label("Historical identification only; not counted in the modern Life List.",
                              systemImage: "clock.badge.questionmark")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let source = sighting.provenance {
                        let original = source.originalTaxonomy
                        let version = original?.version ?? "Version not recorded"
                        detailRow("Original taxonomy source", symbol: "clock.arrow.circlepath",
                                  value: "\(source.displaySource) · \(version)")
                        if let name = original?.commonName {
                            detailRow("Original common name", symbol: "bird", value: name)
                        }
                        if let name = original?.scientificName {
                            detailRow("Original scientific name", symbol: "textformat", value: name)
                        }
                    }
                }
                .padding(18)
            }
        }
        .navigationTitle("Sighting")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func detailRow(_ label: String, symbol: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .frame(width: 20).foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                Text(value).font(.subheadline).textSelection(.enabled)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var enteredAtLabel: String {
        ISO8601DateFormatter().date(from: sighting.enteredAt)?
            .formatted(date: .abbreviated, time: .shortened) ?? sighting.enteredAt
    }
}
