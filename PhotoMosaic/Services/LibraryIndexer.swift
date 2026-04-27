import Photos
import UIKit
import Observation

enum IndexingState {
    case notStarted
    case requestingPermission
    case denied
    case indexing(progress: Double, indexed: Int, total: Int)
    case complete([TileColor])

    var tiles: [TileColor]? {
        if case .complete(let t) = self { return t }
        return nil
    }
}

@Observable
@MainActor
final class LibraryIndexer {
    var state: IndexingState = .notStarted

    func loadOrIndex() async {
        guard case .notStarted = state else { return }
        state = .requestingPermission

        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            state = .denied
            return
        }

        if let cached = loadCachedIndex() {
            let currentCount = currentAssetCount()
            let delta = abs(currentCount - cached.assetCount)
            let age = Date().timeIntervalSince(cached.lastIndexedDate)
            let cacheBuilt = CachePaths.tileCacheIsBuilt(expectedCount: cached.tiles.count)

            if cacheBuilt && delta <= 100 && age < 7 * 24 * 3600 {
                state = .complete(cached.tiles)
                if delta > 0 {
                    Task { await self.runFullIndex() }
                }
                return
            }
        }

        await runFullIndex()
    }

    func runFullIndex() async {
        let allAssets = fetchAllAssets()
        let total = allAssets.count
        guard total > 0 else { state = .complete([]); return }

        state = .indexing(progress: 0, indexed: 0, total: total)

        var tiles: [TileColor] = []
        tiles.reserveCapacity(total)

        let options = PHImageRequestOptions()
        options.deliveryMode = .fastFormat
        options.isNetworkAccessAllowed = false
        options.resizeMode = .fast

        // 80px — large enough for all density levels, cached once
        let thumbSize = CGSize(width: 80, height: 80)
        let batchSize = 40

        for batchStart in stride(from: 0, to: total, by: batchSize) {
            guard !Task.isCancelled else { break }
            let batchEnd = min(batchStart + batchSize, total)
            let batch = Array(allAssets[batchStart..<batchEnd])

            let results: [TileColor] = await withTaskGroup(of: TileColor?.self) { group in
                for asset in batch {
                    group.addTask {
                        await Self.processAsset(asset: asset, size: thumbSize, options: options)
                    }
                }
                var out: [TileColor] = []
                for await r in group { if let r { out.append(r) } }
                return out
            }

            tiles.append(contentsOf: results)
            let indexed = batchEnd
            state = .indexing(
                progress: Double(indexed) / Double(total),
                indexed: indexed,
                total: total
            )
        }

        let index = TileIndex(tiles: tiles, lastIndexedDate: Date(), assetCount: total)
        saveIndex(index)
        state = .complete(tiles)
    }

    // MARK: - Private

    private static func processAsset(
        asset: PHAsset,
        size: CGSize,
        options: PHImageRequestOptions
    ) async -> TileColor? {
        let image: UIImage? = await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: size,
                contentMode: .aspectFill,
                options: options
            ) { image, _ in
                continuation.resume(returning: image)
            }
        }

        guard let image, let color = image.averageRGB else { return nil }

        // Save to disk cache — skips if already exists
        let url = CachePaths.thumbnailURL(for: asset.localIdentifier)
        if !FileManager.default.fileExists(atPath: url.path),
           let data = image.jpegData(compressionQuality: 0.75) {
            try? data.write(to: url, options: .atomic)
        }

        return TileColor(localIdentifier: asset.localIdentifier, r: color.r, g: color.g, b: color.b)
    }

    private func fetchAllAssets() -> [PHAsset] {
        var assets: [PHAsset] = []
        PHAsset.fetchAssets(with: .image, options: nil).enumerateObjects { a, _, _ in assets.append(a) }
        PHAsset.fetchAssets(with: .video, options: nil).enumerateObjects { a, _, _ in assets.append(a) }
        return assets
    }

    private func currentAssetCount() -> Int {
        PHAsset.fetchAssets(with: .image, options: nil).count +
        PHAsset.fetchAssets(with: .video, options: nil).count
    }

    private func loadCachedIndex() -> TileIndex? {
        guard let data = try? Data(contentsOf: CachePaths.colorIndex),
              let index = try? JSONDecoder().decode(TileIndex.self, from: data)
        else { return nil }
        return index
    }

    private func saveIndex(_ index: TileIndex) {
        guard let data = try? JSONEncoder().encode(index) else { return }
        try? data.write(to: CachePaths.colorIndex, options: .atomic)
    }
}

// MARK: - UIImage average color
extension UIImage {
    var averageRGB: (r: Float, g: Float, b: Float)? {
        guard let cgImage else { return nil }
        let w = cgImage.width, h = cgImage.height
        guard w > 0, h > 0 else { return nil }

        let bpr = w * 4
        var data = [UInt8](repeating: 0, count: h * bpr)
        guard let ctx = CGContext(
            data: &data, width: w, height: h,
            bitsPerComponent: 8, bytesPerRow: bpr,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        var rSum: Float = 0, gSum: Float = 0, bSum: Float = 0
        let count = w * h
        for i in 0..<count {
            let o = i * 4
            rSum += Float(data[o])
            gSum += Float(data[o + 1])
            bSum += Float(data[o + 2])
        }
        let n = Float(count) * 255
        return (rSum / n, gSum / n, bSum / n)
    }
}
