import SwiftUI

@MainActor
struct ContentView: View {
    let journal: JournalStore
    @Environment(\.scenePhase) private var phase
    @State private var showingNew = false

    var body: some View {
        TabView {
            NavigationStack {
                sightings
                    .navigationTitle("Sightings")
                    .toolbar {
                        ToolbarItem(placement: .primaryAction) {
                            Button("Log a Bird", systemImage: "plus") { showingNew = true }
                                .disabled(journal.catalog == nil || journal.loadError != nil)
                        }
                    }
            }
            .tabItem { Label("Sightings", systemImage: "book") }

            NavigationStack {
                lifeList.navigationTitle("Life List")
            }
            .tabItem { Label("Life List", systemImage: "list.bullet") }

            NavigationStack {
                SyncView(journal: journal).navigationTitle("Sync & Species")
            }
            .tabItem { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }
        }
        .sheet(isPresented: $showingNew) {
            if let catalog = journal.catalog {
                AddSightingView(catalog: catalog) { draft, bird, version in
                    try journal.save(draft, species: bird, version: version)
                    Task { await journal.sync() }
                }
            }
        }
        .task(id: phase == .active ? journal.server : "") {
            guard phase == .active, !journal.server.isEmpty else { return }
            while !Task.isCancelled {
                await journal.sync()
                do { try await Task.sleep(for: .seconds(120)) } catch { return }
            }
        }
    }

    @ViewBuilder private var sightings: some View {
        if let error = journal.loadError {
            ContentUnavailableView("Journal Unavailable", systemImage: "exclamationmark.triangle",
                                   description: Text(error))
        } else if journal.state.sightings.isEmpty {
            ContentUnavailableView {
                Label("No Sightings Yet", systemImage: "bird")
            } description: {
                Text("Choose a species to get started. Everything else is optional.")
            } actions: {
                Button("Log a Bird") { showingNew = true }
                    .disabled(journal.catalog == nil)
            }
        } else {
            List(journal.state.sightings) { sighting in
                let bird = journal.state.historicalLabels[TaxonLabel(sighting)]
                NavigationLink {
                    SightingDetail(sighting: sighting, bird: bird)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(bird?.commonName ?? "Unresolved historical species")
                            .font(.headline)
                        let context = [sighting.observedOn, sighting.observedTime, sighting.location]
                            .compactMap { $0 }.joined(separator: " · ")
                        if !context.isEmpty { Text(context).font(.subheadline).foregroundStyle(.secondary) }
                        if journal.state.pending.contains(sighting.id) {
                            Label("Saved on this device", systemImage: "arrow.up.circle")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private var lifeList: some View {
        let entries = journal.state.lifeList
        return Group {
            if entries.isEmpty {
                ContentUnavailableView("No Species Yet", systemImage: "list.bullet",
                                       description: Text("Species appear here even if you don’t record a date or location."))
            } else {
                List {
                    Section("\(entries.count) species seen") {
                        ForEach(entries) { entry in
                            HStack {
                                SpeciesLabel(entry.bird)
                                Spacer()
                                Text(entry.reports == 1 ? "1 sighting" : "\(entry.reports) sightings")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }
}

@MainActor
private struct AddSightingView: View {
    let catalog: Catalog
    let onSave: (SightingDraft, Species, String) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selected: Species?
    @State private var draft = SightingDraft()
    @State private var observedDate = Date()
    @State private var observedClock = Date()
    @State private var hasDate = false
    @State private var hasTime = false
    @State private var error: String?

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 0) {
            Text("Log a Bird").font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 24).padding(.vertical, 16)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Species (required)").font(.headline)
                        speciesInput
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Optional details").font(.headline)
                        Text("Leave any of these blank.").foregroundStyle(.secondary)
                        observationInputs
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Location").font(.subheadline).accessibilityHidden(true)
                            TextField("Location", text: $draft.location, prompt: Text("e.g. Backyard"))
                                .labelsHidden().textFieldStyle(.roundedBorder)
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Count").font(.subheadline).accessibilityHidden(true)
                            TextField("Count", text: $draft.count, prompt: Text("Number of birds seen"))
                                .labelsHidden().textFieldStyle(.roundedBorder)
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Notes").font(.subheadline).accessibilityHidden(true)
                            TextField("Notes", text: $draft.notes, prompt: Text("What stood out?"), axis: .vertical)
                                .labelsHidden().textFieldStyle(.roundedBorder).lineLimit(2...4)
                        }
                    }
                    errorMessage
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24).padding(.vertical, 16)
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save", action: save).keyboardShortcut(.defaultAction).disabled(selected == nil)
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
        .frame(width: 470)
        .frame(idealHeight: 500, maxHeight: 560)
        #else
        NavigationStack {
            Form {
                Section("Species (required)") { speciesInput }
                Section {
                    observationInputs
                    TextField("Location", text: $draft.location, prompt: Text("e.g. Backyard"))
                    TextField("Count", text: $draft.count, prompt: Text("Number of birds seen"))
                        .keyboardType(.numberPad)
                    TextField("Notes", text: $draft.notes, axis: .vertical).lineLimit(2...4)
                } header: {
                    Text("Optional details")
                } footer: {
                    Text("Leave any of these blank.")
                }
                errorMessage
            }
            .navigationTitle("Log a Bird")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(selected == nil)
                }
            }
        }
        #endif
    }

    @ViewBuilder private var speciesInput: some View {
        if let selected {
            SpeciesLabel(selected)
            Button("Change Species") { self.selected = nil }
        } else {
            TextField("Search common or scientific name", text: $query)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("speciesSearch")
            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let matches = catalog.search(query, limit: 12)
                if matches.isEmpty { Text("No matching species").foregroundStyle(.secondary) }
                ForEach(matches) { bird in
                    Button { selected = bird } label: { SpeciesLabel(bird) }
                        .buttonStyle(.plain)
                }
                if matches.count == 12 {
                    Text("Showing up to 12 matches. Type more to narrow the list.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var observationInputs: some View {
        Toggle("Add date seen", isOn: $hasDate)
        if hasDate { DatePicker("Date seen", selection: $observedDate, displayedComponents: .date) }
        Toggle("Add time seen", isOn: $hasTime)
        if hasTime { DatePicker("Time seen", selection: $observedClock, displayedComponents: .hourAndMinute) }
    }

    @ViewBuilder private var errorMessage: some View {
        if let error { Text(error).foregroundStyle(.red) }
    }

    private func save() {
        guard let selected else { return }
        var snapshot = draft
        snapshot.observedOn = hasDate ? observedDate : nil
        snapshot.observedTime = hasTime ? observedClock : nil
        do {
            try onSave(snapshot, selected, catalog.version)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct SpeciesLabel: View {
    let bird: Species
    init(_ bird: Species) { self.bird = bird }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(bird.commonName).font(.headline)
            if !bird.scientificName.isEmpty {
                Text(bird.scientificName).italic().font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct SightingDetail: View {
    let sighting: Sighting
    let bird: Species?

    var body: some View {
        Form {
            Section("Identification") {
                if let bird { SpeciesLabel(bird) }
                LabeledContent("Catalog", value: sighting.catalogVersion)
            }
            Section("Record") {
                LabeledContent("Entered", value: enteredAtLabel)
            }
            Section("Sighting") {
                if let day = sighting.observedOn { LabeledContent("Date seen", value: day) }
                if let time = sighting.observedTime { LabeledContent("Time seen", value: time) }
                if let place = sighting.location { LabeledContent("Location", value: place) }
                if let count = sighting.count { LabeledContent("Count", value: "\(count)") }
                if let notes = sighting.notes { Text(notes) }
                if sighting.observedOn == nil, sighting.observedTime == nil, sighting.location == nil,
                   sighting.count == nil, sighting.notes == nil {
                    Text("No optional details recorded.").foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(bird?.commonName ?? "Sighting")
    }

    private var enteredAtLabel: String {
        ISO8601DateFormatter().date(from: sighting.enteredAt)?
            .formatted(date: .abbreviated, time: .shortened) ?? sighting.enteredAt
    }
}

@MainActor
private struct SyncView: View {
    let journal: JournalStore
    @State private var showingSetup = false

    var body: some View {
        Form {
            Section("Private Server") {
                if journal.server.isEmpty {
                    Text("No server is connected. You can still log birds, search species, and view your life list offline.")
                } else {
                    if let notebook = journal.notebookName { LabeledContent("Notebook", value: notebook) }
                    LabeledContent("Server", value: journal.server)
                    LabeledContent("Waiting to upload", value: "\(journal.state.pending.count)")
                    if let lastSync = journal.lastSync {
                        LabeledContent("Last sync", value: lastSync.formatted(date: .abbreviated, time: .shortened))
                    }
                    Button("Sync Now") { Task { await journal.sync() } }.disabled(journal.isBusy)
                }
                if journal.isBusy { ProgressView("Connecting…") }
                if let message = journal.connectionMessage { Text(message).foregroundStyle(.secondary) }
                Button(journal.server.isEmpty ? "Pair with a Notebook" : "Pair This Device Again") {
                    showingSetup = true
                }.disabled(journal.isBusy)
            }
            Section("Species Catalog") {
                if let catalog = journal.catalog {
                    LabeledContent("Installed", value: catalog.version)
                    if let target = journal.availableUpdate {
                        LabeledContent("Update available", value: target)
                        Button("Download Species List") { Task { await journal.downloadCatalog() } }
                            .disabled(journal.isBusy)
                    }
                }
                Link("AviList: The Global Avian Checklist v2026", destination: URL(string: "https://doi.org/10.2173/avilist.v2026")!)
                Link("AviList Core Team · CC BY 4.0", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
                Text("Reformatted and limited to species rank and three fields.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .sheet(isPresented: $showingSetup) {
            ServerSetupView(journal: journal, address: journal.server)
        }
    }
}

@MainActor
private struct ServerSetupView: View {
    let journal: JournalStore
    @State var address: String
    @State private var pairingCode = ""
    @State private var pairing = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 16) {
            Text("Pair with a Notebook").font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 6) {
                Text("Server address").font(.headline).accessibilityHidden(true)
                TextField("Server address", text: $address, prompt: Text("https://…"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("One-time pairing code").font(.headline).accessibilityHidden(true)
                SecureField("One-time pairing code", text: $pairingCode,
                            prompt: Text("Paste pairing code"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                guidance.font(.callout)
            }
            status
            Divider()
            HStack {
                Spacer()
                cancelButton.keyboardShortcut(.cancelAction)
                pairButton.keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 420, alignment: .leading)
        .padding(24)
        .interactiveDismissDisabled(pairing)
        #else
        NavigationStack {
            Form {
                TextField("Server address (https://…)", text: $address)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                SecureField("One-time pairing code", text: $pairingCode)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                guidance
                status
            }
            .navigationTitle("Pair with a Notebook")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { cancelButton }
                ToolbarItem(placement: .confirmationAction) { pairButton }
            }
        }
        .interactiveDismissDisabled(pairing)
        #endif
    }

    private var guidance: some View {
        Text("Create a code for the right notebook in Bird Tracker Admin. It expires after 15 minutes.")
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var status: some View {
        if pairing { ProgressView("Pairing…") }
        if let error {
            Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var cancelButton: some View {
        Button("Cancel") { dismiss() }.disabled(pairing)
    }

    private var pairButton: some View {
        Button("Pair") {
            pairing = true
            error = nil
            Task {
                defer { pairing = false }
                do {
                    try await journal.pair(server: address, code: pairingCode)
                    dismiss()
                    await journal.sync()
                } catch { self.error = error.localizedDescription }
            }
        }.disabled(pairing || address.isEmpty || pairingCode.isEmpty)
    }
}
