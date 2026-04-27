import SwiftUI

struct ContentView: View {
    @Environment(LibraryIndexer.self) private var indexer

    var body: some View {
        Group {
            switch indexer.state {
            case .notStarted, .requestingPermission:
                ZStack {
                    Color(.systemBackground).ignoresSafeArea()
                    ProgressView("Requesting access…")
                }

            case .denied:
                PermissionDeniedView()

            case .indexing:
                IndexingView()

            case .complete:
                HomeView()
            }
        }
        .task {
            await indexer.loadOrIndex()
        }
    }
}
