#if os(macOS)
import Foundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct AviSysImportView: View {
    let journal: JournalStore
    @Environment(\.dismiss) private var dismiss
    @State private var selecting = false
    @State private var working = false
    @State private var confirming = false
    @State private var problem: String?
    @State private var session: Review?
    @State private var receipt: AviSysReceipt?
    @State private var dataset = ""
    @State private var filter = ""
    @State private var onlyUnmapped = true
    @State private var keepHistorical = true
    @State private var mappings: [String: String] = [:]
    @State private var editing: AviSysPreview.Taxon?
    @State private var speciesQuery = ""

    private struct Review {
        let files: AviSysFiles
        let preview: AviSysPreview
        let catalog: Catalog
        let notebookID: String
        let notebook: String
        let byID: [String: Species]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Import AviSys Sightings").font(.title2.bold())
            if let receipt {
                ContentUnavailableView("Import complete", systemImage: "checkmark.circle", description:
                    Text("\(receipt.added) added, \(receipt.unchanged) already present, \(receipt.skipped) skipped, \(receipt.resolved) historical identifications resolved. \(receipt.historical) of the additions keep their historical identification only."))
            } else {
                if let review = session {
                    reviewContent(review)
                } else {
                    Text("Choose a copy of the bird dataset folder, not the top-level AVI6 folder. Bird Tracker reads SIGHTING.DAT, MASTER.AVI, and PLACES.AVI together.")
                    if let notebook = journal.notebookName {
                        Text("Destination: \(notebook)").font(.headline)
                        Text("The three files are sent to your connected Bird Tracker server for preview. Nothing is saved until you confirm.")
                            .foregroundStyle(.secondary)
                        Button("Choose Dataset Folder…") { selecting = true }
                            .disabled(working || journal.catalog == nil)
                    } else {
                        Text("Connect to the notebook you want to import into before continuing.")
                            .foregroundStyle(.secondary)
                    }
                }
                if working { ProgressView().controlSize(.small) }
                if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            }
            HStack {
                Spacer()
                Button(receipt == nil ? "Close" : "Done") { dismiss() }.keyboardShortcut(.cancelAction)
                    .disabled(working)
                if let review = session, receipt == nil {
                    Button("Import Sightings…") { confirming = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(working || dataset.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  || reviewedTotal(review) == 0)
                }
            }
        }
        .padding(24)
        .frame(width: 660)
        .interactiveDismissDisabled(working)
        .fileImporter(isPresented: $selecting, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let folder): Task { await read(folder) }
            case .failure(let error): problem = error.localizedDescription
            }
        }
        .alert("Import into \(session?.notebook ?? "this notebook")?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Import") { Task { await commit() } }
        } message: {
            if let review = session {
                Text("Save up to \(reviewedTotal(review)) sightings. The source files won’t be changed. Unchanged records are skipped. Use the same dataset label for later copies of this dataset.")
            }
        }
        .sheet(item: $editing) { taxon in
            if let review = session { speciesPicker(taxon, review: review) }
        }
    }

    private func reviewContent(_ review: Review) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Destination: \(review.notebook)").font(.headline)
            Text("\(review.preview.sightingCount) sightings · \(review.preview.taxa.count) historical taxa · \(review.preview.placeCount) places including ancestors")
                .foregroundStyle(.secondary)
            if review.preview.warningCount > 0 {
                Text("\(review.preview.warningCount) sightings have format warnings. If essential data can’t be preserved, the server will stop the import.").foregroundStyle(.orange)
            }
            TextField("Dataset label (keep this the same for repeat imports)", text: $dataset)
            Text("A matching name is a suggestion, not proof that the species definition is unchanged.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Keep unassigned sightings under their original names", isOn: $keepHistorical)
            HStack {
                TextField("Find an original bird name or code", text: $filter)
                Toggle("Unassigned only", isOn: $onlyUnmapped)
            }
            let filtered = review.preview.taxa.filter { taxon in
                (!onlyUnmapped || mappings[String(taxon.code)] == nil)
                && (filter.isEmpty || taxon.label.localizedStandardContains(filter)
                    || (taxon.scientificName?.localizedStandardContains(filter) ?? false)
                    || String(taxon.code) == filter)
            }
            List(filtered) { taxon in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(taxon.label)
                        if let name = taxon.scientificName { Text(name).italic().foregroundStyle(.secondary) }
                        Text("\(taxon.sightingCount) sightings").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let choice = mappings[String(taxon.code)].flatMap({ review.byID[$0] }) {
                        Text(choice.commonName).foregroundStyle(.secondary)
                    } else if taxon.candidateSpeciesIds.count == 1,
                              let suggestion = taxon.candidateSpeciesIds.first.flatMap({ review.byID[$0] }) {
                        Button("Use \(suggestion.commonName)") { mappings[String(taxon.code)] = suggestion.id }
                    }
                    Button("Choose…") { speciesQuery = ""; editing = taxon }
                }
            }
            .frame(height: 280)
            Text("\(review.preview.taxa.filter { mappings[String($0.code)] != nil }.map(\.sightingCount).reduce(0, +)) sightings assigned a modern identification")
                .font(.caption).foregroundStyle(.secondary)
        }
        .disabled(working)
    }

    private func speciesPicker(_ taxon: AviSysPreview.Taxon, review: Review) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Identify \(taxon.label)").font(.headline)
            TextField("Search the Bird Tracker catalog", text: $speciesQuery)
            List(speciesQuery.isEmpty
                 ? taxon.candidateSpeciesIds.compactMap { review.byID[$0] }
                 : review.catalog.search(speciesQuery)) { bird in
                Button {
                    mappings[String(taxon.code)] = bird.id
                    editing = nil
                } label: {
                    VStack(alignment: .leading) {
                        Text(bird.commonName)
                        Text(bird.scientificName).italic().foregroundStyle(.secondary)
                    }
                }.buttonStyle(.plain)
            }.frame(height: 240)
            HStack {
                Button("Keep Original Only") { mappings.removeValue(forKey: String(taxon.code)); editing = nil }
                Spacer()
                Button("Cancel") { editing = nil }.keyboardShortcut(.cancelAction)
            }
        }.padding().frame(width: 480)
    }

    private func reviewedTotal(_ review: Review) -> Int {
        keepHistorical ? review.preview.sightingCount
            : review.preview.taxa.filter { mappings[String($0.code)] != nil }.map(\.sightingCount).reduce(0, +)
    }

    private func read(_ folder: URL) async {
        guard let notebookID = journal.state.syncedNotebookId, let notebook = journal.notebookName,
              let catalog = journal.catalog else { return }
        working = true
        defer { working = false }
        problem = nil
        do {
            let files = try await Task.detached {
                let accessed = folder.startAccessingSecurityScopedResource()
                defer { if accessed { folder.stopAccessingSecurityScopedResource() } }
                return try AviSysFiles.read(from: folder)
            }.value
            let result = try await journal.previewAviSys(files, version: catalog.version, notebook: notebookID)
            session = Review(files: files, preview: result, catalog: catalog, notebookID: notebookID,
                             notebook: notebook, byID: Dictionary(uniqueKeysWithValues: catalog.species.map { ($0.id, $0) }))
            dataset = folder.lastPathComponent
        } catch { problem = error.localizedDescription }
    }

    private func commit() async {
        guard let review = session else { return }
        working = true
        defer { working = false }
        problem = nil
        do {
            receipt = try await journal.commitAviSys(review.files, preview: review.preview, version: review.catalog.version,
                notebook: review.notebookID, dataset: dataset, mappings: mappings, keepHistorical: keepHistorical)
            await journal.sync()
        } catch { problem = error.localizedDescription }
    }
}
#endif
