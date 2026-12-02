import Foundation

struct SavedTranscript: Identifiable, Sendable {
    let url: URL
    let title: String
    let exportStem: String?
    let savedAt: Date?
    let sequence: Int

    var id: URL { url }

    static func list(in folder: URL) throws -> [SavedTranscript] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .creationDateKey, .contentModificationDateKey]
        let contents = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles
        )
        var transcripts: [SavedTranscript] = []
        for url in contents where url.pathExtension.lowercased() == "txt" {
            try Task.checkCancellation()
            guard let values = try? url.resourceValues(forKeys: keys),
                  values.isRegularFile == true, values.isSymbolicLink != true,
                  let prefix = try? readPrefix(of: url) else { continue }
            let stem = url.deletingPathExtension().lastPathComponent
            let filename = TranscriptFilename(stem: stem)
            guard let title = ChatTranscript.previewTitle(in: prefix, fallback: filename?.title ?? stem) else { continue }
            transcripts.append(SavedTranscript(
                url: url,
                title: title,
                exportStem: filename?.title,
                savedAt: filename?.date ?? values.creationDate ?? values.contentModificationDate,
                sequence: filename?.sequence ?? 1
            ))
        }
        return transcripts.sorted {
            let leftDate = $0.savedAt ?? .distantPast
            let rightDate = $1.savedAt ?? .distantPast
            if leftDate != rightDate { return leftDate > rightDate }
            if $0.title != $1.title { return $0.title < $1.title }
            if $0.sequence != $1.sequence { return $0.sequence > $1.sequence }
            return $0.url.lastPathComponent < $1.url.lastPathComponent
        }
    }

    private static func readPrefix(of url: URL) throws -> String? {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: 8192) ?? Data()
        return ChatTranscript.decode(data, isPrefix: true)
    }
}

struct TranscriptFilename {
    let title: String
    let date: Date
    let sequence: Int

    private static let pattern = try! NSRegularExpression(
        pattern: #"^(.+)_([0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{6})(?:_([0-9]+))?$"#
    )

    private static let timestampFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HHmmss"
        return formatter
    }()

    init?(stem: String) {
        guard let match = Self.pattern.firstMatch(in: stem, range: NSRange(stem.startIndex..., in: stem)),
              let titleRange = Range(match.range(at: 1), in: stem),
              let dateRange = Range(match.range(at: 2), in: stem),
              let date = Self.timestampFormat.date(from: String(stem[dateRange])) else { return nil }
        title = String(stem[titleRange])
        self.date = date
        sequence = Range(match.range(at: 3), in: stem).flatMap { Int(stem[$0]) } ?? 1
    }

    static func safeTitle(for name: String) -> String {
        let unsafe = CharacterSet(charactersIn: "/\\:").union(.controlCharacters)
        let cleaned = name.components(separatedBy: unsafe).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        var safeName = ""
        for character in cleaned {
            let piece = String(character)
            guard safeName.utf8.count + piece.utf8.count <= 150 else { break }
            safeName += piece
        }
        return safeName.isEmpty ? "KakaoTalk" : safeName
    }

    static func availableURL(for name: String, in folder: URL) -> URL {
        let base = "\(safeTitle(for: name))_\(timestampFormat.string(from: Date()))"
        var file = folder.appendingPathComponent(base + ".txt")
        var counter = 2
        while FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) {
            file = folder.appendingPathComponent("\(base)_\(counter).txt")
            counter += 1
        }
        return file
    }
}
