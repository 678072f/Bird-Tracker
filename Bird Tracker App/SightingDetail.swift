import Foundation
import SwiftUI

struct SightingDetail: View {
    let journal: JournalStore
    @State private var showingReview = false
    @State private var reviewSearch = ""
    @State private var choice: Species?
    @State private var reviewError: String?
    @State private var saving = false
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
                        Label("Needs Review", systemImage: "clock.badge.questionmark").font(.subheadline.weight(.semibold))
                        Text("The original identification is preserved. This sighting is not yet counted in the modern Life List.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button("Reconcile Identification…") { showingReview = true }
                            .disabled(journal.catalog == nil || journal.notebookName == nil || pending)
                    } else if sighting.provenance != nil {
                        Label("Matched to catalog", systemImage: "checkmark.seal")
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
        .sheet(isPresented: $showingReview, onDismiss: {
            reviewSearch = ""; choice = nil; reviewError = nil
        }) {
            if let catalog = journal.catalog {
                NavigationStack {
                    reviewPicker(catalog)
                        .navigationTitle("Reconcile Identification")
                }
                .interactiveDismissDisabled(saving)
                #if os(macOS)
                .frame(minWidth: 460, minHeight: 370)
                #endif
            }
        }
        .navigationTitle("Sighting")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func reviewPicker(_ catalog: Catalog) -> some View {
        let original = sighting.provenance?.originalTaxonomy
        let proposed = reviewSearch.isEmpty ? catalog.species.filter { species in
            (original?.scientificName?.caseInsensitiveCompare(species.scientificName) == .orderedSame)
                || (original?.commonName?.caseInsensitiveCompare(species.commonName) == .orderedSame)
        } : catalog.search(reviewSearch)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Original: \(original?.commonName ?? original?.scientificName ?? "Unknown")")
                .font(.headline)
            Text("Choose only if you can identify this sighting under the current catalog. The original name will remain on the record.")
                .foregroundStyle(.secondary)
            TextField("Search common or scientific name", text: $reviewSearch).textFieldStyle(.roundedBorder)
            if proposed.isEmpty { Text("No suggestions. Try searching the catalog.").foregroundStyle(.secondary) }
            List(proposed) { species in
                Button {
                    choice = species
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(species.commonName)
                            Text(species.scientificName).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if choice?.id == species.id { Image(systemName: "checkmark") }
                    }
                }.buttonStyle(.plain)
            }
            if let reviewError { Text(reviewError).foregroundStyle(.red) }
            HStack {
                Button("Cancel") { showingReview = false }.disabled(saving)
                Spacer()
                if saving { ProgressView().controlSize(.small) }
                Button("Save Identification") {
                    guard let choice else { return }
                    saving = true
                    Task { @MainActor in
                        defer { saving = false }
                        do {
                            try await journal.reconcileSighting(sighting, as: choice, version: catalog.version)
                            showingReview = false
                        } catch {
                            reviewError = error.localizedDescription
                        }
                    }
                }.buttonStyle(.borderedProminent).disabled(choice == nil || saving)
            }
        }.padding()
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
