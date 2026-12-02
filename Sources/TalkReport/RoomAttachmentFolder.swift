import Foundation

enum RoomAttachmentFolder {
    static func room(_ name: String, in parent: URL) -> URL {
        parent.appendingPathComponent("Talk Report", isDirectory: true)
            .appendingPathComponent(TranscriptFilename.safeTitle(for: name), isDirectory: true)
    }

    static func folder(for name: String, in parent: URL) -> URL {
        room(name, in: parent).appendingPathComponent("첨부", isDirectory: true)
    }

    static func downloads() -> Set<URL>? {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: .downloadsDirectory, includingPropertiesForKeys: keys, options: .skipsHiddenFiles
        ) else { return nil }
        return Set(entries.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
            return url.standardizedFileURL
        })
    }

    static func organize(
        from previous: Set<URL>?, count: Int, media: Bool, names: Set<String>, at folder: URL
    ) -> (moved: Int, photoOrder: [String]?) {
        guard count > 0, let previous, let current = downloads() else { return (0, nil) }
        let expectedNames = Set(names.map(normalize))
        let files = current.subtracting(previous).filter { url in
            let filename = normalize(url.lastPathComponent)
            return media ? filename.hasPrefix("kakaotalk_photo_") || filename.hasPrefix("kakaotalk_video_")
                         : expectedNames.contains(filename)
        }
        // Leave KakaoTalk's files in Downloads unless every new file is accounted for.
        guard files.count == count else { return (0, nil) }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            guard folder.resolvingSymlinksInPath() == folder.standardizedFileURL else { return (0, nil) }
        } catch { return (0, nil) }
        let ordered = media ? PhotoDownloadOrder.selectionOrder(of: files) : nil
        var moved = 0
        var photoNames: [String] = []
        for file in ordered ?? Array(files) {
            let destination = ChatExport.availableURL(at: folder, name: file.lastPathComponent)
            do {
                try fm.moveItem(at: file, to: destination)
                moved += 1
                if ordered != nil && normalize(file.lastPathComponent).hasPrefix("kakaotalk_photo_") {
                    photoNames.append(destination.lastPathComponent)
                }
            } catch { continue }
        }
        return (moved, ordered != nil && moved == count ? photoNames : nil)
    }

    private static func normalize(_ path: String) -> String {
        path.precomposedStringWithCanonicalMapping.lowercased()
    }
}
