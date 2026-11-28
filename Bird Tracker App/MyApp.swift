import SwiftUI

@main @MainActor
struct BirdTrackerApp: App {
    @State private var journal = JournalStore()

    var body: some Scene {
        WindowGroup {
            ContentView(journal: journal)
        }
        #if os(macOS)
        .defaultSize(width: 820, height: 690)
        .commands { NotebookCommands() }
        #endif
    }
}

#if os(macOS)
@MainActor
private struct NotebookCommands: Commands {
    @FocusedValue(\.journalActions) private var journal

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Log a Bird…") { journal?.logBird?() }
                .keyboardShortcut("n")
                .disabled(journal?.logBird == nil)
            Button("Import AviSys Sightings…") { journal?.importSightings?() }
                .disabled(journal?.importSightings == nil)
        }
        CommandMenu("Notebook") {
            Button("Find…") { journal?.find() }
                .keyboardShortcut("f")
                .disabled(journal == nil)
            Divider()
            Button("Sightings") { journal?.showSightings() }
                .keyboardShortcut("1")
                .disabled(journal == nil)
            Button("Life List") { journal?.showLifeList() }
                .keyboardShortcut("2")
                .disabled(journal == nil)
            Button("Sync & Species") { journal?.showSync() }
                .keyboardShortcut("3")
                .disabled(journal == nil)
            Button("Places") { journal?.showPlaces() }
                .keyboardShortcut("4")
                .disabled(journal == nil)
            Divider()
            Button("Sync Now") { journal?.syncNow?() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(journal?.syncNow == nil)
        }
    }
}
#endif
