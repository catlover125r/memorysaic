import Photos
import UIKit
import Observation
import Accelerate

enum GeneratorState: Equatable {
    case idle
    case working(phase: String, progress: Double)
    case done(UIImage)
    case failed(String)

    static func == (lhs: GeneratorState, rhs: GeneratorState) -> Bool {
        switch (lhs, rhs) {
        case (.idle, .idle): return true
        case (.working(let a, let b), .working(let c, let d)): return a == c && b == d
        case (.done(let a), .done(let b)): return a === b
        case (.failed(let a), .failed(let b)): return a == b
        default: return false
        }
    }
}

@Observable
@MainActor
final class MosaicGenerator {
    var state: GeneratorState = .idle
    var isExporting = false

    private var lastAssignments: [[String]]? = nil
    private var lastDensity: MosaicConfig.Density? = nil

    func generate(target: UIImage, tiles: [TileColor], config: MosaicConfig) async {
        state = .working(phase: "Planning mosaic…", progress: 0)

        // Phase 1: sample target into grid colors
        let maxTiles = config.allowReuse ? Int.max : tiles.count
        let (cols, rows) = config.density.gridSize(for: target.size, maxTiles: maxTiles)
        guard let cellColors = sampleGrid(image: target, cols: cols, rows: rows) else {
            state = .failed("Could not read target image.")
            return
        }

        state = .working(phase: "Matching photos…", progress: 0.05)

        // Phase 2: vDSP color matching (background thread)
        let assignments = await Task.detached(priority: .userInitiated) {
            Self.assignTilesVDSP(
                cellColors: cellColors,
                tiles: tiles,
                cols: cols,
                rows: rows,
                allowReuse: config.allowReuse
            )
        }.value

        // Store for high-res export reuse
        self.lastAssignments = assignments
        self.lastDensity = config.density

        state = .working(phase: "Loading tiles…", progress: 0.15)

        // Phase 3: load thumbnails from disk cache (PhotoKit fallback)
        let tilePx = config.density.tilePx
        let uniqueIDs = Array(Set(assignments.flatMap { $0 }))

        let thumbnails = await loadThumbnails(
            ids: uniqueIDs,
            tilePx: tilePx,
            onProgress: { [weak self] p in
                Task { @MainActor in
                    self?.state = .working(phase: "Loading tiles…", progress: 0.15 + p * 0.65)
                }
            }
        )

        guard !Task.isCancelled else { state = .idle; return }

        state = .working(phase: "Compositing…", progress: 0.80)

        // Phase 4: composite on background thread
        let mosaic = await Task.detached(priority: .userInitiated) {
            Self.compositeTiles(
                assignments: assignments,
                thumbnails: thumbnails,
                cols: cols,
                rows: rows,
                tilePx: tilePx
            )
        }.value

        guard let mosaic else {
            state = .failed("Could not composite image.")
            return
        }

        state = .done(mosaic)
    }

    func reset() { state = .idle }

    // Re-composite the same mosaic at high resolution using PhotoKit (bypasses 80px cache)
    func exportHighRes() async -> UIImage? {
        guard let assignments = lastAssignments,
              let density = lastDensity,
              !assignments.isEmpty else { return nil }

        isExporting = true
        defer { isExporting = false }

        let tilePx = density.hdTilePx
        let cols = assignments[0].count
        let rows = assignments.count
        let ids = Array(Set(assignments.flatMap { $0 }))

        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var assetMap: [String: PHAsset] = [:]
        fetchResult.enumerateObjects { asset, _, _ in assetMap[asset.localIdentifier] = asset }

        let size = CGSize(width: tilePx, height: tilePx)
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        options.resizeMode = .exact

        var thumbnails: [String: UIImage] = [:]
        let assetArray = Array(assetMap.values)

        for batchStart in stride(from: 0, to: assetArray.count, by: 20) {
            guard !Task.isCancelled else { break }
            let batch = Array(assetArray[batchStart..<Swift.min(batchStart + 20, assetArray.count)])
            let results: [(String, UIImage)] = await withTaskGroup(of: (String, UIImage)?.self) { group in
                for asset in batch {
                    group.addTask { await Self.fetchThumbnail(asset: asset, size: size, options: options) }
                }
                var out: [(String, UIImage)] = []
                for await r in group { if let r { out.append(r) } }
                return out
            }
            for (id, img) in results { thumbnails[id] = img }
        }

        return await Task.detached(priority: .userInitiated) {
            Self.compositeTiles(
                assignments: assignments, thumbnails: thumbnails,
                cols: cols, rows: rows, tilePx: tilePx
            )
        }.value
    }

    // MARK: - Phase 1: grid color sampling

    private func sampleGrid(
        image: UIImage,
        cols: Int,
        rows: Int
    ) -> [[(r: Float, g: Float, b: Float)]]? {
        let size = CGSize(width: cols, height: rows)
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let cg = small.cgImage else { return nil }

        let bpr = cols * 4
        var data = [UInt8](repeating: 0, count: rows * bpr)
        guard let ctx = CGContext(
            data: &data, width: cols, height: rows,
            bitsPerComponent: 8, bytesPerRow: bpr,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cols, height: rows))

        return (0..<rows).map { row in
            (0..<cols).map { col in
                let o = (row * cols + col) * 4
                return (Float(data[o])/255, Float(data[o+1])/255, Float(data[o+2])/255)
            }
        }
    }

    // MARK: - Phase 2: vDSP matching

    private nonisolated static func assignTilesVDSP(
        cellColors: [[(r: Float, g: Float, b: Float)]],
        tiles: [TileColor],
        cols: Int,
        rows: Int,
        allowReuse: Bool
    ) -> [[String]] {
        let n = tiles.count

        // Flatten tile colors into contiguous SIMD-friendly arrays
        var tileRs = [Float](repeating: 0, count: n)
        var tileGs = [Float](repeating: 0, count: n)
        var tileBs = [Float](repeating: 0, count: n)
        for (i, t) in tiles.enumerated() { tileRs[i] = t.r; tileGs[i] = t.g; tileBs[i] = t.b }

        // usedMask: 0 for available tiles, 1e30 for used ones.
        // Adding 1e30 to a distance makes it unreachable without branching.
        var usedMask = [Float](repeating: 0, count: n)

        var result = [[String]](repeating: [String](repeating: "", count: cols), count: rows)
        var dr = [Float](repeating: 0, count: n)
        var dg = [Float](repeating: 0, count: n)
        var db = [Float](repeating: 0, count: n)
        var distances = [Float](repeating: 0, count: n)
        let vn = vDSP_Length(n)

        for row in 0..<rows {
            for col in 0..<cols {
                let cell = cellColors[row][col]
                var negR = -cell.r, negG = -cell.g, negB = -cell.b

                // Vectorized: diff = tile - cell
                vDSP_vsadd(tileRs, 1, &negR, &dr, 1, vn)
                vDSP_vsadd(tileGs, 1, &negG, &dg, 1, vn)
                vDSP_vsadd(tileBs, 1, &negB, &db, 1, vn)

                // Vectorized: square each channel
                vDSP_vsq(dr, 1, &dr, 1, vn)
                vDSP_vsq(dg, 1, &dg, 1, vn)
                vDSP_vsq(db, 1, &db, 1, vn)

                // Vectorized: sum channels
                vDSP_vadd(dr, 1, dg, 1, &distances, 1, vn)
                vDSP_vadd(distances, 1, db, 1, &distances, 1, vn)

                // Vectorized: apply used mask (no branching)
                if !allowReuse {
                    vDSP_vadd(distances, 1, usedMask, 1, &distances, 1, vn)
                }

                // Find minimum index
                var minVal: Float = 0
                var minIdx: vDSP_Length = 0
                vDSP_minvi(&distances, 1, &minVal, &minIdx, vn)

                let best = Int(minIdx)
                result[row][col] = tiles[best].localIdentifier
                if !allowReuse { usedMask[best] = 1e30 }
            }
        }

        return result
    }

    // MARK: - Phase 3: thumbnail loading (disk cache → PhotoKit fallback)

    private func loadThumbnails(
        ids: [String],
        tilePx: Int,
        onProgress: @escaping (Double) -> Void
    ) async -> [String: UIImage] {
        let total = ids.count
        var thumbnails: [String: UIImage] = [:]
        var missedIDs: [String] = []

        // --- Pass 1: disk cache (concurrent, very fast) ---
        let size = CGSize(width: tilePx, height: tilePx)
        let diskResults: [(String, UIImage)] = await withTaskGroup(of: (String, UIImage)?.self) { group in
            for id in ids {
                group.addTask { Self.loadFromDisk(id: id, targetSize: size) }
            }
            var out: [(String, UIImage)] = []
            for await r in group { if let r { out.append(r) } }
            return out
        }

        for (id, img) in diskResults { thumbnails[id] = img }
        onProgress(Double(thumbnails.count) / Double(total))

        missedIDs = ids.filter { thumbnails[$0] == nil }

        // --- Pass 2: PhotoKit for anything not cached ---
        if !missedIDs.isEmpty {
            let fetched = await fetchFromPhotoKit(ids: missedIDs, size: size, onProgress: { p in
                let done = thumbnails.count + Int(p * Double(missedIDs.count))
                onProgress(Double(done) / Double(total))
            })
            for (id, img) in fetched {
                thumbnails[id] = img
                // Save to cache so next time is instant
                let url = CachePaths.thumbnailURL(for: id)
                if let data = img.jpegData(compressionQuality: 0.75) {
                    try? data.write(to: url, options: .atomic)
                }
            }
        }

        onProgress(1.0)
        return thumbnails
    }

    private nonisolated static func loadFromDisk(id: String, targetSize: CGSize) -> (String, UIImage)? {
        let url = CachePaths.thumbnailURL(for: id)
        guard let data = try? Data(contentsOf: url),
              let image = UIImage(data: data)
        else { return nil }

        // Resize to exact tile size if needed
        if abs(image.size.width - targetSize.width) < 2 { return (id, image) }
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        let resized = UIGraphicsImageRenderer(size: targetSize, format: fmt).image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        return (id, resized)
    }

    private func fetchFromPhotoKit(
        ids: [String],
        size: CGSize,
        onProgress: @escaping (Double) -> Void
    ) async -> [(String, UIImage)] {
        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var assetMap: [String: PHAsset] = [:]
        fetchResult.enumerateObjects { asset, _, _ in assetMap[asset.localIdentifier] = asset }

        let options = PHImageRequestOptions()
        options.deliveryMode = .fastFormat
        options.isNetworkAccessAllowed = false
        options.resizeMode = .fast

        var results: [(String, UIImage)] = []
        let total = assetMap.count
        var completed = 0
        let batchSize = 60

        let assetArray = Array(assetMap.values)
        for batchStart in stride(from: 0, to: assetArray.count, by: batchSize) {
            guard !Task.isCancelled else { break }
            let batch = Array(assetArray[batchStart..<min(batchStart + batchSize, assetArray.count)])

            let batchResults: [(String, UIImage)] = await withTaskGroup(of: (String, UIImage)?.self) { group in
                for asset in batch {
                    group.addTask {
                        await Self.fetchThumbnail(asset: asset, size: size, options: options)
                    }
                }
                var out: [(String, UIImage)] = []
                for await r in group { if let r { out.append(r) } }
                return out
            }

            results.append(contentsOf: batchResults)
            completed += batch.count
            onProgress(Double(completed) / Double(total))
        }

        return results
    }

    private nonisolated static func fetchThumbnail(
        asset: PHAsset,
        size: CGSize,
        options: PHImageRequestOptions
    ) async -> (String, UIImage)? {
        await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(
                for: asset, targetSize: size,
                contentMode: .aspectFill, options: options
            ) { image, _ in
                guard let image else { continuation.resume(returning: nil); return }
                continuation.resume(returning: (asset.localIdentifier, image))
            }
        }
    }

    // MARK: - Phase 4: compositing (background thread)

    private nonisolated static func compositeTiles(
        assignments: [[String]],
        thumbnails: [String: UIImage],
        cols: Int,
        rows: Int,
        tilePx: Int
    ) -> UIImage? {
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        let renderer = UIGraphicsImageRenderer(
            size: CGSize(width: cols * tilePx, height: rows * tilePx),
            format: fmt
        )
        return renderer.image { ctx in
            for row in 0..<rows {
                for col in 0..<cols {
                    let rect = CGRect(x: col * tilePx, y: row * tilePx, width: tilePx, height: tilePx)
                    if let img = thumbnails[assignments[row][col]] {
                        drawCenterCropped(img, in: rect, context: ctx.cgContext)
                    } else {
                        UIColor.darkGray.setFill()
                        ctx.fill(rect)
                    }
                }
            }
        }
    }

    private nonisolated static func drawCenterCropped(
        _ image: UIImage, in rect: CGRect, context: CGContext
    ) {
        let iw = image.size.width, ih = image.size.height
        guard iw > 0, ih > 0 else { return }
        let imageAspect = iw / ih
        let rectAspect = rect.width / rect.height
        let drawRect: CGRect
        if imageAspect > rectAspect {
            let w = rect.height * imageAspect
            drawRect = CGRect(x: rect.minX - (w - rect.width) / 2, y: rect.minY, width: w, height: rect.height)
        } else {
            let h = rect.width / imageAspect
            drawRect = CGRect(x: rect.minX, y: rect.minY - (h - rect.height) / 2, width: rect.width, height: h)
        }
        context.saveGState()
        context.clip(to: rect)
        image.draw(in: drawRect)
        context.restoreGState()
    }
}
