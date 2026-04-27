import SwiftUI

struct IndexingView: View {
    @Environment(LibraryIndexer.self) private var indexer

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()

            VStack(spacing: 32) {
                VStack(spacing: 12) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 60))
                        .foregroundStyle(.tint)

                    Text("Building Tile Library")
                        .font(.title2.bold())

                    Text("Analyzing your photos and videos.\nThis only happens once.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                if case .indexing(let progress, let indexed, let total) = indexer.state {
                    VStack(spacing: 12) {
                        ProgressView(value: progress)
                            .progressViewStyle(.linear)
                            .frame(maxWidth: 300)
                            .tint(.blue)

                        Text("\(indexed.formatted()) of \(total.formatted()) analyzed")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                } else {
                    ProgressView()
                }
            }
            .padding(40)
        }
    }
}

struct PermissionDeniedView: View {
    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "photo.slash")
                .font(.system(size: 60))
                .foregroundStyle(.secondary)

            Text("Photo Access Required")
                .font(.title2.bold())

            Text("Photo Mosaic needs access to your library to build tiles and pick a target image.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)

            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
    }
}
