import SwiftUI
import Photos

struct MosaicView: View {
    let image: UIImage
    var onExportHighRes: (() async -> UIImage?)?
    var onDismiss: () -> Void

    @State private var showSaveSheet = false
    @State private var isExportingHD = false
    @State private var toast: String? = nil

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()

            ZoomableImageView(image: image)
                .ignoresSafeArea()

            // Top bar
            HStack {
                Button(action: onDismiss) {
                    Image(systemName: "chevron.left")
                        .font(.title3.bold())
                        .foregroundStyle(.white)
                        .padding(12)
                        .background(.ultraThinMaterial, in: Circle())
                }

                Spacer()

                Button {
                    showSaveSheet = true
                } label: {
                    Label("Save", systemImage: "square.and.arrow.down")
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .disabled(isExportingHD)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            // HD export progress overlay
            if isExportingHD {
                ZStack {
                    Color.black.opacity(0.6).ignoresSafeArea()
                    VStack(spacing: 16) {
                        ProgressView()
                            .scaleEffect(1.5)
                            .tint(.white)
                        Text("Preparing High Res…")
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                        Text("Fetching full-quality tiles from your library")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.7))
                            .multilineTextAlignment(.center)
                    }
                    .padding(32)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
                }
            }

            // Toast
            if let msg = toast {
                Text(msg)
                    .font(.subheadline.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.75), in: Capsule())
                    .padding(.top, 80)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .statusBar(hidden: true)
        .confirmationDialog("Save Mosaic", isPresented: $showSaveSheet, titleVisibility: .visible) {
            Button("Save Preview") {
                saveImage(image)
            }
            if onExportHighRes != nil {
                Button("Save High Res (~48MP)") {
                    Task { await saveHighRes() }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Preview uses cached tiles. High Res re-fetches from your library at full quality.")
        }
        .onChange(of: toast) { _, msg in
            if msg != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    withAnimation { toast = nil }
                }
            }
        }
    }

    private func saveImage(_ img: UIImage) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { _ in
            UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
            DispatchQueue.main.async {
                withAnimation { toast = "Saved to Photos" }
            }
        }
    }

    private func saveHighRes() async {
        guard let exportFn = onExportHighRes else { return }
        withAnimation { isExportingHD = true }
        if let hdImage = await exportFn() {
            withAnimation { isExportingHD = false }
            saveImage(hdImage)
        } else {
            withAnimation { isExportingHD = false; toast = "Export failed" }
        }
    }
}
