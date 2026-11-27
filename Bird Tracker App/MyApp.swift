import SwiftUI

@main @MainActor
struct BirdTrackerApp: App {
    @State private var journal = JournalStore()

    var body: some Scene {
        WindowGroup {
            ContentView(journal: journal)
        }
    }
}
