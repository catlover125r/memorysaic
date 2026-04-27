import CoreGraphics

struct MosaicConfig {
    var density: Density = .medium
    var allowReuse: Bool = true

    enum Density: String, CaseIterable, Identifiable {
        case low = "Low"
        case medium = "Medium"
        case high = "High"
        case max = "Max"

        var id: String { rawValue }

        var maxCols: Int {
            switch self {
            case .low:    return 30
            case .medium: return 60
            case .high:   return 100
            case .max:    return 136
            }
        }

        // Tile render size in pixels — larger tiles look sharper when zoomed
        var tilePx: Int {
            switch self {
            case .low:    return 80
            case .medium: return 50
            case .high:   return 30
            case .max:    return 20
            }
        }

        // Targets ~48MP output for all densities at high-res export
        var hdTilePx: Int {
            switch self {
            case .low:    return 200
            case .medium: return 100
            case .high:   return 60
            case .max:    return 44
            }
        }

        func gridSize(for imageSize: CGSize, maxTiles: Int) -> (cols: Int, rows: Int) {
            let aspect = imageSize.height / imageSize.width
            var cols = maxCols
            var rows = Swift.max(1, Int(Double(cols) * aspect))

            // If no-reuse mode, scale down so we don't exceed tile count
            if cols * rows > maxTiles {
                let scale = sqrt(Double(maxTiles) / Double(cols * rows))
                cols = Swift.max(1, Int(Double(cols) * scale))
                rows = Swift.max(1, Int(Double(rows) * scale))
            }
            return (cols, rows)
        }
    }
}
