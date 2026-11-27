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
