import SwiftUI

@main
struct PhotoMosaicApp: App {
    @State private var indexer = LibraryIndexer()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(indexer)
        }
    }
}
