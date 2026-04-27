import SwiftUI
import PhotosUI

struct HomeView: View {
    @Environment(LibraryIndexer.self) private var indexer
    @State private var generator = MosaicGenerator()
    @State private var config = MosaicConfig()
    @State private var selectedItem: PhotosPickerItem? = nil
    @State private var targetImage: UIImage? = nil
    @State private var showingMosaic = false
    @State private var generationTask: Task<Void, Never>? = nil

    var tileCount: Int { indexer.state.tiles?.count ?? 0 }

    var body: some View {
        Group {
            if showingMosaic, case .done(let img) = generator.state {
                MosaicView(
                    image: img,
                    onExportHighRes: { await generator.exportHighRes() }
                ) {
                    generator.reset()
                    showingMosaic = false
                }
            } else {
                mainUI
            }
        }
    }

    @ViewBuilder
    private var mainUI: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 28) {
                    // Target photo picker
                    targetPickerSection

                    // Settings
                    if targetImage != nil {
                        settingsSection
                        generateButton
                    }

                    // Generation progress
                    if case .working(let phase, let progress) = generator.state {
                        generationProgress(phase: phase, progress: progress)
                    }

                    if case .failed(let msg) = generator.state {
                        Text("Error: \(msg)")
                            .foregroundStyle(.red)
                            .font(.caption)
                    }
                }
                .padding()
            }
            .navigationTitle("Photo Mosaic")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Re-index") {
                        Task { await indexer.runFullIndex() }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of: selectedItem) { _, item in
            Task {
                guard let item,
                      let data = try? await item.loadTransferable(type: Data.self),
                      let image = UIImage(data: data)
                else { return }
                targetImage = image
            }
        }
        .onChange(of: generator.state) { _, newState in
            if case .done = newState { showingMosaic = true }
        }
    }

    // MARK: - Sections

    private var targetPickerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Target Image", systemImage: "photo")
                .font(.headline)

            PhotosPicker(
                selection: $selectedItem,
                matching: .images,
                photoLibrary: .shared()
            ) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16)
                        .fill(Color(.secondarySystemFill))
                        .frame(height: 220)

                    if let img = targetImage {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(height: 220)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 40))
                                .foregroundStyle(.tint)
                            Text("Tap to choose a photo")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Settings", systemImage: "slider.horizontal.3")
                .font(.headline)

            VStack(spacing: 0) {
                // Density picker
                HStack {
                    Text("Density")
                    Spacer()
                    Picker("Density", selection: $config.density) {
                        ForEach(MosaicConfig.Density.allCases) { d in
                            Text(d.rawValue).tag(d)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 220)
                }
                .padding()

                Divider().padding(.leading)

                // Tile count preview
                HStack {
                    Text("Estimated tiles")
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let img = targetImage {
                        let maxT = config.allowReuse ? Int.max : tileCount
                        let (cols, rows) = config.density.gridSize(for: img.size, maxTiles: maxT)
                        Text("\((cols * rows).formatted())")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                .padding()

                Divider().padding(.leading)

                // Allow reuse
                Toggle(isOn: $config.allowReuse) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Allow photo reuse")
                        Text("Off = every tile is a unique photo")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding()
            }
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))

            Text("\(tileCount.formatted()) photos + videos in tile library")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var generateButton: some View {
        Group {
            if isGenerating {
                Button {
                    generationTask?.cancel()
                    generator.reset()
                } label: {
                    Label("Cancel", systemImage: "xmark.circle.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding()
                }
                .buttonStyle(.bordered)
                .tint(.red)
            } else {
                Button {
                    guard let img = targetImage,
                          let tiles = indexer.state.tiles,
                          !tiles.isEmpty
                    else { return }
                    generationTask = Task {
                        await generator.generate(target: img, tiles: tiles, config: config)
                    }
                } label: {
                    Label("Create Mosaic", systemImage: "sparkles")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding()
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private func generationProgress(phase: String, progress: Double) -> some View {
        VStack(spacing: 10) {
            ProgressView(value: progress)
                .progressViewStyle(.linear)
                .tint(.blue)

            HStack {
                Text(phase)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(Int(progress * 100))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private var isGenerating: Bool {
        if case .working = generator.state { return true }
        return false
    }
}
