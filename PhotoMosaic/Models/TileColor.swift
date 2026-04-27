import Foundation

struct TileColor: Codable, Sendable {
    let localIdentifier: String
    let r: Float
    let g: Float
    let b: Float

    func squaredDistance(to other: (r: Float, g: Float, b: Float)) -> Float {
        let dr = r - other.r
        let dg = g - other.g
        let db = b - other.b
        return dr * dr + dg * dg + db * db
    }
}

struct TileIndex: Codable {
    var tiles: [TileColor]
    var lastIndexedDate: Date
    var assetCount: Int
}
