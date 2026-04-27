import Foundation

enum CachePaths {
    static var colorIndex: URL {
        documents.appendingPathComponent("tile_index.json")
    }

    static var tileCache: URL {
        let dir = documents.appendingPathComponent("tile_cache")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func thumbnailURL(for localIdentifier: String) -> URL {
        // localIdentifiers contain "/" which is invalid in filenames
        let safe = localIdentifier
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ".", with: "_")
        return tileCache.appendingPathComponent(safe + ".jpg")
    }

    static func tileCacheIsBuilt(expectedCount: Int) -> Bool {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: tileCache.path)) ?? []
        return files.count >= (expectedCount / 2)
    }

    private static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
}
