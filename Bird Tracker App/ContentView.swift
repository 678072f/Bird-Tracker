import SwiftUI

enum JournalTab: Hashable { case sightings, lifeList, places, sync }

#if os(macOS)
struct JournalActions {
    let logBird: (() -> Void)?
    let importSightings: (() -> Void)?
    let find: () -> Void
    let showSightings: () -> Void
    let showLifeList: () -> Void
    let showPlaces: () -> Void
    let showSync: () -> Void
    let syncNow: (() -> Void)?
}

private struct JournalActionsKey: FocusedValueKey {
    typealias Value = JournalActions
}

extension FocusedValues {
    var journalActions: JournalActions? {
        get { self[JournalActionsKey.self] }
        set { self[JournalActionsKey.self] = newValue }
    }
}
#endif

@MainActor
struct ContentView: View {
    let journal: JournalStore
    @Environment(\.scenePhase) private var phase
    @State private var needsReviewOnly = false
    @State private var showingNew = false
    #if os(macOS)
    @State private var showingImport = false
    #endif
    @State private var tab: JournalTab = .sightings
    @State private var sightingQuery = ""
    @State private var speciesQuery = ""
    @State private var placeScope: SavedPlace?
    @FocusState private var finding: JournalTab?

    private var canLog: Bool { journal.catalog != nil && journal.loadError == nil }
    private var canSync: Bool { !journal.server.isEmpty && !journal.isBusy && journal.loadError == nil }

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack {
                sightings.navigationTitle("Sightings")
                    #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .primaryAction) {
                            Menu {
                                Button("Log a Bird", systemImage: "plus") { showingNew = true }.disabled(!canLog)
                                Button("Find Sightings", systemImage: "magnifyingglass") { finding = .sightings }
                                Button("Sync Now", systemImage: "arrow.triangle.2.circlepath") { syncNow() }.disabled(!canSync)
                            } label: {
                                Label("Journal actions", systemImage: "ellipsis.circle")
                            }
                        }
                    }
                    #endif
            }
            .tabItem { Label("Sightings", systemImage: "book") }
            .tag(JournalTab.sightings)

            NavigationStack {
                lifeList.navigationTitle("Life List")
                    #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                    #endif
            }
            .tabItem { Label("Life List", systemImage: "list.bullet") }
            .tag(JournalTab.lifeList)

            NavigationStack {
                PlacesView(journal: journal) { place in
                    placeScope = place
                    sightingQuery = ""
                    tab = .sightings
                }
                .navigationTitle("Places")
            }
            .tabItem { Label("Places", systemImage: "mappin.and.ellipse") }
            .tag(JournalTab.places)

            NavigationStack {
                SyncView(journal: journal).navigationTitle("Sync & Species")
            }
            .tabItem { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }
            .tag(JournalTab.sync)
        }
        #if os(macOS)
        .focusedSceneValue(\.journalActions, JournalActions(
            logBird: canLog ? { showingNew = true } : nil,
            importSightings: { showingImport = true },
            find: {
                if tab == .sync || tab == .places { tab = .sightings }
                Task { @MainActor in
                    await Task.yield()
                    finding = tab
                }
            },
            showSightings: { tab = .sightings },
            showLifeList: { tab = .lifeList },
            showPlaces: { tab = .places },
            showSync: { tab = .sync },
            syncNow: canSync ? { syncNow() } : nil
        ))
        .sheet(isPresented: $showingImport) { AviSysImportView(journal: journal) }
        #endif
        .sheet(isPresented: $showingNew) {
            if let catalog = journal.catalog {
                AddSightingView(catalog: catalog, places: journal.places) { draft, bird, version in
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

    private func syncNow() {
        Task { await journal.sync() }
    }

    private var sightings: some View {
        let directory = PlaceDirectory(journal.places)
        let scopedIDs = placeScope.map { directory.includingDescendants($0.id) }
        let records = journal.state.sightings.filter { sighting in
            guard let scopedIDs else { return true }
            return sighting.locationId.map { scopedIDs.contains($0) } ?? false
        }
        let query = sightingQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let reviewCount = records.count(where: { $0.speciesId == nil })
        let filtered = records.filter { record in
            if needsReviewOnly && record.speciesId != nil { return false }
            guard !query.isEmpty else { return true }
            let bird = journal.state.historicalLabels[TaxonLabel(record)]
            let original = record.provenance?.originalTaxonomy
            return [bird?.commonName, bird?.scientificName, original?.commonName, original?.scientificName,
                    record.location, record.notes, record.observedOn]
                .compactMap { $0 }.contains { $0.localizedStandardContains(query) }
        }
        return JournalPage {
            JournalBanner(eyebrow: "FIELD JOURNAL", title: "Bird Tracker",
                          subtitle: "A personal record of the birds you’ve seen.") {
                Button {
                    showingNew = true
                } label: {
                    Label("Log a Bird", systemImage: "plus")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color(red: 0.10, green: 0.23, blue: 0.16))
                        .padding(.horizontal, 15).padding(.vertical, 9)
                        .background(Color(red: 0.95, green: 0.97, blue: 0.86), in: RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain).disabled(!canLog).opacity(canLog ? 1 : 0.55)
            }
            if let error = journal.loadError {
                JournalCard {
                    ContentUnavailableView("Journal Unavailable", systemImage: "exclamationmark.triangle",
                                           description: Text(error))
                }
            } else {
                resultsHeader("Sightings", count: records.count)
                if reviewCount > 0 || needsReviewOnly {
                    Toggle("Needs Review (\(reviewCount))", isOn: $needsReviewOnly)
                }
                if let placeScope {
                    HStack {
                        Label(directory[placeScope.id].map { directory.path(for: $0) } ?? placeScope.name,
                              systemImage: "mappin.and.ellipse")
                        Spacer()
                        Button("Show All Places") { self.placeScope = nil }
                    }
                    Text("Includes sightings at this place and its sub-places.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                searchField("Find by species, place, or notes", text: $sightingQuery, field: .sightings)
                if filtered.isEmpty {
                    JournalCard {
                        ContentUnavailableView(
                            records.isEmpty ? "No Sightings Yet" : "No Matching Sightings",
                            systemImage: records.isEmpty ? "bird" : "magnifyingglass",
                            description: Text(records.isEmpty ? (placeScope == nil ? "Pick a species to get started. Everything else is optional."
                                              : "No sightings are linked to this place or its sub-places.")
                                              : "Try a different species, location, or date.")
                        )
                    }
                } else {
                    JournalCard {
                        LazyVStack(spacing: 0) {
                            ForEach(filtered) { sighting in
                                let bird = journal.state.historicalLabels[TaxonLabel(sighting)]
                                let original = sighting.provenance?.originalTaxonomy
                                NavigationLink {
                                    SightingDetail(journal: journal, sighting: sighting, bird: bird,
                                                   pending: journal.state.pending.contains(sighting.id))
                                } label: {
                                    JournalRow(name: bird?.commonName ?? original?.commonName ?? "Unresolved historical species",
                                               scientificName: bird?.scientificName ?? original?.scientificName,
                                               metadata: (sighting.speciesId == nil ? "Needs Review · " : "") + sightingSummary(sighting),
                                               pending: journal.state.pending.contains(sighting.id),
                                               opensDetail: true)
                                }.buttonStyle(.plain)
                                if sighting.id != filtered.last?.id { Divider().padding(.leading, 65) }
                            }
                        }
                    }
                }
            }
        }
    }

    private var lifeList: some View {
        let entries = journal.state.lifeList
        let query = speciesQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = entries.filter {
            query.isEmpty || $0.bird.commonName.localizedStandardContains(query)
                || $0.bird.scientificName.localizedStandardContains(query)
        }
        return JournalPage {
            JournalBanner(eyebrow: "LIFE LIST", title: entries.count == 1 ? "1 species seen" : "\(entries.count) species seen",
                          subtitle: "Every species you’ve recorded, including sightings without a date.") {
                EmptyView()
            }
            resultsHeader("Species", count: filtered.count)
            searchField("Find by common or scientific name", text: $speciesQuery, field: .lifeList)
            if filtered.isEmpty {
                JournalCard {
                    ContentUnavailableView(entries.isEmpty ? "No Species Yet" : "No Matching Species",
                                           systemImage: entries.isEmpty ? "bird" : "magnifyingglass",
                                           description: Text(entries.isEmpty ? "Your first sighting will start your life list."
                                                             : "Try a different common or scientific name."))
                }
            } else {
                JournalCard {
                    LazyVStack(spacing: 0) {
                        ForEach(filtered) { entry in
                            JournalRow(name: entry.bird.commonName, scientificName: entry.bird.scientificName,
                                       metadata: entry.reports == 1 ? "1 sighting" : "\(entry.reports) sightings",
                                       pending: false)
                            if entry.id != filtered.last?.id { Divider().padding(.leading, 65) }
                        }
                    }
                }
            }
        }
    }

    private func resultsHeader(_ title: String, count: Int) -> some View {
        HStack {
            Text(title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Spacer()
            Text("\(count)").font(.subheadline.monospacedDigit().weight(.semibold))
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(.primary.opacity(0.07), in: Capsule())
                .accessibilityLabel("\(count) entries")
        }
    }

    private func searchField(_ hint: String, text: Binding<String>, field: JournalTab) -> some View {
        JournalCard {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField(hint, text: text)
                    .textFieldStyle(.plain)
                    .focused($finding, equals: field)
                if !text.wrappedValue.isEmpty {
                    Button("Clear search", systemImage: "xmark.circle.fill") { text.wrappedValue = "" }
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }.padding(12)
        }
    }

    private func sightingSummary(_ record: Sighting) -> String {
        let date = record.observedOn ?? "No date recorded"
        let count = record.count.map { $0 == 1 ? "1 bird" : "\($0) birds" }
        return [date, record.observedTime, record.location, count].compactMap { $0 }.joined(separator: " · ")
    }
}

@MainActor
private struct AddSightingView: View {
    let catalog: Catalog
    let places: [SavedPlace]
    let onSave: (SightingDraft, Species, String) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selected: Species?
    @State private var draft = SightingDraft()
    @State private var selectedPlacePath: String?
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
                        locationInput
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
                    locationInput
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

    private var locationInput: some View {
        let directory = PlaceDirectory(places)
        let hasQuery = !draft.location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let matches = hasQuery ? directory.search(draft.location) : []
        return VStack(alignment: .leading, spacing: 6) {
            Text("Location").font(.subheadline).accessibilityHidden(true)
            if let selectedPlacePath {
                Label(selectedPlacePath, systemImage: "mappin.circle.fill")
                Button("Change Location") {
                    draft.locationId = nil
                    self.selectedPlacePath = nil
                }.buttonStyle(.borderless)
            } else {
                TextField("Location", text: $draft.location, prompt: Text("Search saved places or enter your own"))
                    .labelsHidden().textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("sightingLocation")
                if !matches.isEmpty {
                    Text("Saved places").font(.caption).foregroundStyle(.secondary)
                    ForEach(Array(matches.prefix(6))) { place in
                        Button {
                            draft.locationId = place.id
                            let path = directory.path(for: place)
                            draft.location = path.unicodeScalars.count <= 500 ? path : place.name
                            selectedPlacePath = path
                        } label: {
                            Label(directory.path(for: place), systemImage: "mappin")
                        }.buttonStyle(.plain)
                    }
                    if matches.count > 6 {
                        Text("Type more to narrow the list.").font(.caption).foregroundStyle(.secondary)
                    }
                } else if hasQuery {
                    Text("Your text will be saved with this sighting only.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if hasQuery && !matches.isEmpty {
                    Text("Choose a match to link it, or leave your text as-is.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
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

@MainActor
private struct SyncView: View {
    let journal: JournalStore
    @AppStorage("showSpeciesReferencePhotos") private var showReferencePhotos = true
    @State private var showingSetup = false
    @State private var showingInvite = false
    @State private var showingLogin = false

    var body: some View {
        Form {
            Section("Private Server") {
                if journal.server.isEmpty {
                    Text("No server is connected. You can still log birds, search species, and view your life list offline.")
                } else {
                    if let notebook = journal.notebookName { LabeledContent("Notebook", value: notebook) }
                    if let username = journal.notebookUsername {
                        LabeledContent("Username", value: username)
                    } else {
                        Button("Set Up Notebook Login") { showingLogin = true }.disabled(journal.isBusy)
                    }
                    LabeledContent("Server", value: journal.server)
                    LabeledContent("Waiting to upload", value: "\(journal.state.pending.count)")
                    if let lastSync = journal.lastSync {
                        LabeledContent("Last sync", value: lastSync.formatted(date: .abbreviated, time: .shortened))
                    }
                    Button("Connect Another Device") { showingInvite = true }.disabled(journal.isBusy)
                    Button("Sync Now") { Task { await journal.sync() } }.disabled(journal.isBusy)
                }
                if journal.isBusy { ProgressView("Connecting…") }
                if let message = journal.connectionMessage { Text(message).foregroundStyle(.secondary) }
                Button(journal.server.isEmpty ? "Set Up Sync" : "Pair This Device Again") {
                    showingSetup = true
                }.disabled(journal.isBusy)
            }
            Section("Reference Photos") {
                Toggle("Show species reference photos", isOn: $showReferencePhotos)
                Text("Photo lookups send the scientific name to Wikimedia Commons, not your sighting details.")
                    .font(.caption).foregroundStyle(.secondary)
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
        #if os(macOS)
        .formStyle(.grouped)
        #endif
        .sheet(isPresented: $showingSetup) {
            ServerSetupView(journal: journal, address: journal.server)
        }
        .sheet(isPresented: $showingInvite) { DeviceInviteView(journal: journal) }
        .sheet(isPresented: $showingLogin) { ExistingNotebookLoginView(journal: journal) }
    }
}

@MainActor
private struct ServerSetupView: View {
    let journal: JournalStore
    @State var address: String
    @State private var pairingCode = ""
    @State private var notebookName = ""
    private enum SetupMode: Hashable { case signIn, create, code }
    @State private var mode: SetupMode = .signIn
    @State private var username = ""
    @State private var password = ""
    @State private var confirmation = ""
    @State private var pairing = false
    @State private var error: String?
    #if os(iOS)
    @State private var showingScanner = false
    #endif
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 16) {
            Text("Set Up Sync").font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 6) {
                Text("Server address").font(.headline).accessibilityHidden(true)
                TextField("Server address", text: $address, prompt: Text("https://…"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
            }
            setupChoice
            VStack(alignment: .leading, spacing: 8) {
                setupFields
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
                setupChoice
                setupFields
                guidance
                status
            }
            .navigationTitle("Set Up Sync")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { cancelButton }
                ToolbarItem(placement: .confirmationAction) { pairButton }
            }
        }
        .interactiveDismissDisabled(pairing)
        .sheet(isPresented: $showingScanner) {
            NavigationStack {
                PairingQRScanner(onCode: acceptQR, onFailure: cameraUnavailable)
                    .navigationTitle("Scan Pairing QR Code")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { showingScanner = false }
                        }
                    }
            }
        }
        #endif
    }

    private var setupChoice: some View {
        Picker("Notebook setup", selection: $mode) {
            Text("Sign In").tag(SetupMode.signIn)
            if journal.server.isEmpty { Text("Create").tag(SetupMode.create) }
            Text("Use Code").tag(SetupMode.code)
        }.pickerStyle(.segmented).disabled(pairing)
    }

    @ViewBuilder private var setupFields: some View {
        if mode == .code {
            SecureField("One-time pairing code", text: $pairingCode)
                .textFieldStyle(.roundedBorder)
            #if os(iOS)
            if PairingQRScanner.isSupported {
                Button("Scan QR Code", systemImage: "qrcode.viewfinder") {
                    Task {
                        if await PairingQRScanner.grantAccess() { showingScanner = true }
                        else { cameraUnavailable() }
                    }
                }.disabled(pairing)
            }
            #endif
        } else {
            if mode == .create { TextField("Your name", text: $notebookName).textFieldStyle(.roundedBorder) }
            LoginFields(username: $username, password: $password, confirmation: $confirmation,
                        newPassword: mode == .create)
        }
    }

    private var guidance: some View {
        Text(mode == .create
             ? "Choose a username and password for your private notebook. Use them to sign in on another device."
             : mode == .signIn
             ? "Sign in with the username and password you set for this notebook."
             : "Get a one-time code from Sync → Connect Another Device on an already-connected device.")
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
        Button(mode == .create ? "Create Notebook" : mode == .signIn ? "Sign In" : "Connect") {
            pairing = true
            error = nil
            Task {
                defer { pairing = false }
                do {
                    switch mode {
                    case .create:
                        try await journal.createNotebook(server: address, name: notebookName,
                                                         username: username, password: password)
                    case .signIn:
                        try await journal.signIn(server: address, username: username, password: password)
                    case .code:
                        try await journal.pair(server: address, code: pairingCode)
                    }
                    dismiss()
                    await journal.sync()
                } catch { self.error = error.localizedDescription }
            }
        }.disabled(pairing || address.isEmpty || !canSubmit)
    }

    #if os(iOS)
    private func acceptQR(_ text: String) {
        showingScanner = false
        do {
            let invitation = try PairingQR.scan(text)
            address = invitation.server
            pairingCode = invitation.code
            error = nil
        } catch {
            self.error = "That QR code isn’t a valid Bird Tracker invitation. Scan a new code or enter it manually."
        }
    }

    private func cameraUnavailable() {
        showingScanner = false
        error = "The camera isn’t available. Allow camera access in Settings or enter the pairing code manually."
    }
    #endif

    private var canSubmit: Bool {
        switch mode {
        case .code: return !pairingCode.isEmpty
        case .signIn: return !username.isEmpty && !password.isEmpty
        case .create: return !notebookName.isEmpty && !username.isEmpty && password.count >= 8 && password == confirmation
        }
    }
}

@MainActor
private struct DeviceInviteView: View {
    let journal: JournalStore
    @State private var invitation: BirdAPI.DeviceInvitation?
    @State private var error: String?
    @State private var sending = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Connect Another Device").font(.title2.bold())
            Text("On your iPhone, open Sync → Set Up Sync → Use Code. Scan the QR code or enter the server address and code manually.")
                .fixedSize(horizontal: false, vertical: true)
            Text(journal.server).textSelection(.enabled)
            if let invitation {
                #if os(macOS)
                if let qr = try? PairingQR(server: journal.server, code: invitation.code) {
                    PairingQRImage(invitation: qr)
                        .frame(maxWidth: .infinity)
                }
                #endif
                Text(invitation.code).font(.system(.headline, design: .monospaced)).textSelection(.enabled)
                Text("This code is valid once and expires in \(invitation.expiresInSeconds / 60) minutes.")
                    .foregroundStyle(.secondary)
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Button("Done") { dismiss() }.disabled(sending)
                Spacer()
                if sending { ProgressView().controlSize(.small) }
                Button(invitation == nil ? "Generate Code" : "Generate Another") {
                    sending = true
                    error = nil
                    Task {
                        defer { sending = false }
                        do { invitation = try await journal.deviceInvitation() }
                        catch { self.error = error.localizedDescription }
                    }
                }.disabled(sending)
            }
        }
        .padding(24)
        #if os(macOS)
        .frame(width: 460)
        #endif
        .interactiveDismissDisabled(sending)
    }
}

private struct LoginFields: View {
    @Binding var username: String
    @Binding var password: String
    @Binding var confirmation: String
    let newPassword: Bool

    var body: some View {
        Group {
            TextField("Username", text: $username)
                #if os(iOS)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                #endif
                .textFieldStyle(.roundedBorder)
            SecureField("Password", text: $password)
                #if os(iOS)
                .textContentType(newPassword ? .newPassword : .password)
                #endif
                .textFieldStyle(.roundedBorder)
            if newPassword {
                SecureField("Confirm password", text: $confirmation).textFieldStyle(.roundedBorder)
                Text("Use at least 8 characters. A long passphrase works well.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

@MainActor
private struct ExistingNotebookLoginView: View {
    let journal: JournalStore
    @State private var username = ""
    @State private var password = ""
    @State private var confirmation = ""
    @State private var busy = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Set Up Notebook Login").font(.title2.bold())
            Text("Set a login for this notebook without changing its sightings or paired devices.")
                .fixedSize(horizontal: false, vertical: true)
            LoginFields(username: $username, password: $password, confirmation: $confirmation, newPassword: true)
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Button("Cancel") { dismiss() }.disabled(busy)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("Save Login") {
                    busy = true
                    error = nil
                    Task {
                        defer { busy = false }
                        do {
                            try await journal.addNotebookLogin(username: username, password: password)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }.disabled(busy || username.isEmpty || password.count < 8 || password != confirmation)
            }
        }
        .padding(24)
        #if os(macOS)
        .frame(width: 460)
        #endif
        .interactiveDismissDisabled(busy)
    }
}


@MainActor
private struct PlacesView: View {
    let journal: JournalStore
    let showSightings: (SavedPlace) -> Void
    @State private var query = ""
    @State private var editor: PlaceEdit?

    var body: some View {
        let directory = PlaceDirectory(journal.places)
        let matches = directory.search(query)
        let connected = !journal.server.isEmpty && journal.loadError == nil
        return JournalPage {
            JournalBanner(eyebrow: "FIELD JOURNAL", title: "Saved Places",
                          subtitle: "Find a site or region, see its sightings, and organize places in your notebook.") {
                Button("New Place", systemImage: "plus") { editor = PlaceEdit() }
                    .disabled(!connected || journal.isBusy)
            }
            TextField("Find by name or parent place", text: $query)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("savedPlaceSearch")
            if matches.isEmpty {
                JournalCard {
                    ContentUnavailableView(
                        journal.places.isEmpty ? "No Saved Places Yet" : "No Matching Places",
                        systemImage: "mappin.slash",
                        description: Text(journal.places.isEmpty
                            ? (connected ? "Add a place or sync to download saved places." : "Connect a notebook to use saved places.")
                            : "Try another place name or parent."))
                }
            } else {
                JournalCard {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(matches) { place in
                            HStack {
                                Button {
                                    showSightings(place)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Label(place.name, systemImage: "mappin.and.ellipse").font(.headline)
                                        if place.parentId != nil {
                                            Text(directory.path(for: place)).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                Menu {
                                    Button("View Sightings") { showSightings(place) }
                                    Button("Add Sub-place…") { editor = PlaceEdit(parentId: place.id) }
                                        .disabled(!connected || journal.isBusy)
                                    Button("Edit Place…") { editor = PlaceEdit(place: place) }
                                        .disabled(!connected || journal.isBusy)
                                } label: { Image(systemName: "ellipsis.circle") }
                                .accessibilityLabel("Actions for \(place.name)")
                            }.padding(.horizontal, 14).padding(.vertical, 10)
                            if place.id != matches.last?.id { Divider() }
                        }
                    }
                }
            }
        }
        .sheet(item: $editor) { item in PlaceEditView(journal: journal, edit: item) }
    }
}

private struct PlaceEdit: Identifiable {
    var id = UUID().uuidString.lowercased()
    var name = ""
    var parentId: String?
    var revision: Int?

    init(parentId: String? = nil) { self.parentId = parentId }

    init(place: SavedPlace) {
        id = place.id
        name = place.name
        parentId = place.parentId
        revision = place.revision
    }
}

@MainActor
private struct PlaceEditView: View {
    let journal: JournalStore
    @State private var edit: PlaceEdit
    @Environment(\.dismiss) private var dismiss
    @State private var parentQuery = ""
    @State private var error: String?
    @State private var saving = false

    init(journal: JournalStore, edit: PlaceEdit) {
        self.journal = journal
        _edit = State(initialValue: edit)
    }

    var body: some View {
        let directory = PlaceDirectory(journal.places)
        let matches = directory.search(parentQuery, excluding: directory.includingDescendants(edit.id))
        let name = edit.name.trimmingCharacters(in: .whitespacesAndNewlines)
        NavigationStack {
            Form {
                Section("Place") {
                    TextField("Name", text: $edit.name)
                    if let parent = edit.parentId, let place = directory[parent] {
                        Label(directory.path(for: place), systemImage: "mappin")
                        Button("Remove Parent") { edit.parentId = nil }
                    } else {
                        Text("No parent place").foregroundStyle(.secondary)
                    }
                    TextField("Find an optional parent place", text: $parentQuery)
                    if !parentQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        ForEach(Array(matches.prefix(8))) { place in
                            Button(directory.path(for: place)) {
                                edit.parentId = place.id
                                parentQuery = ""
                            }.buttonStyle(.borderless)
                        }
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            .navigationTitle(edit.revision == nil ? "New Place" : "Edit Place")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(name) }
                        .disabled(!(1...160).contains(name.unicodeScalars.count) || journal.isBusy || saving)
                }
            }
            .disabled(saving)
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 360)
        #endif
        .interactiveDismissDisabled(saving)
    }

    private func save(_ name: String) {
        let item = edit
        saving = true
        error = nil
        Task { @MainActor in
            defer { saving = false }
            do {
                try await journal.savePlace(id: item.id, name: name, parentId: item.parentId, revision: item.revision)
                dismiss()
            } catch JournalError.server(412) {
                error = "This place changed on another device. Close this editor, sync, and reopen it."
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
