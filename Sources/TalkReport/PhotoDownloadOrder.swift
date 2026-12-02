import Foundation

struct PhotoDownloadOrder: Codable {
    let newestFirstRuns: [[String]]

    private static let filename = ".talk-report-photo-order.json"
    private static let downloadName = try! NSRegularExpression(
        pattern: #"^KakaoTalk_(?:Photo|Video)_(\d{4}-\d{2}-\d{2}-\d{2}-\d{2}-\d{2})(?:-(\d+))?$"#,
        options: .caseInsensitive
    )

    static func read(in folder: URL) -> PhotoDownloadOrder? {
        let url = folder.appendingPathComponent(filename)
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let data = try? Data(contentsOf: url),
              let order = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        let names = order.newestFirstRuns.flatMap { $0 }
        guard names.count == Set(names).count else { return nil }
        return order
    }

    func write(in folder: URL) throws {
        let url = folder.appendingPathComponent(Self.filename)
        if newestFirstRuns.allSatisfy(\.isEmpty) {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            return
        }
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    // Use the native counter, never file size, creation time, or Finder sort order.
    static func selectionOrder(of files: Set<URL>) -> [URL]? {
        var stamp: String?
        var numbered: [(number: Int, url: URL)] = []
        for file in files {
            let stem = file.deletingPathExtension().lastPathComponent
            guard let match = downloadName.firstMatch(in: stem, range: NSRange(stem.startIndex..., in: stem)),
                  let date = Range(match.range(at: 1), in: stem) else { return nil }
            let batchStamp = String(stem[date])
            guard stamp == nil || stamp == batchStamp else { return nil }
            stamp = batchStamp
            let number = Range(match.range(at: 2), in: stem).flatMap { Int(stem[$0]) }
            guard let ordinal = number ?? (files.count == 1 ? 1 : nil) else { return nil }
            numbered.append((ordinal, file))
        }
        numbered.sort { $0.number < $1.number }
        guard numbered.enumerated().allSatisfy({ $0.offset + 1 == $0.element.number }) else { return nil }
        return numbered.map(\.url)
    }
}
