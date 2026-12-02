import Foundation
import UniformTypeIdentifiers

enum ChatExport {
    struct Options: Sendable {
        var includePhotos = true
        var includeFiles = true
        var matchPhotoTimes = false
    }

    struct Result: Sendable {
        let pdf: URL
        let folder: URL
        let photoCount: Int
        let fileCount: Int
        let unmatchedCount: Int
        let hasAttachmentLinks: Bool
    }

    private struct Reference {
        let index: Int
        let attachment: ChatAttachment
        let time: PhotoTime?
    }

    static func save(
        _ transcript: ChatTranscript, myName: String?, source: URL, in parent: URL, options: Options
    ) throws -> Result {
        let fm = FileManager.default
        let base = parent.standardizedFileURL.resolvingSymlinksInPath()
        let folder = RoomAttachmentFolder.room(transcript.title, in: base)
        let downloads = RoomAttachmentFolder.folder(for: transcript.title, in: base)
        try prepareDirectory(folder)

        let original = source.standardizedFileURL.resolvingSymlinksInPath()
        var files: [URL] = []
        if (options.includePhotos || options.includeFiles), fm.fileExists(atPath: downloads.path) {
            try checkDirectoryPath(downloads)
            files = try fm.contentsOfDirectory(at: downloads, includingPropertiesForKeys: Array(fileKeys),
                                               options: .skipsHiddenFiles)
                .filter { readableFile($0) && $0.standardizedFileURL != original }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        }
        let byName = Dictionary(grouping: files, by: { normalizedName($0.lastPathComponent) })
        let references = transcript.entries.enumerated().compactMap { index, entry -> Reference? in
            guard case .message(let message) = entry, let attachment = ChatAttachment(message.text),
                  attachment.symbol == .image ? options.includePhotos : options.includeFiles && attachment.symbol != .sticker
            else { return nil }
            let time = options.matchPhotoTimes && attachment.symbol == .image
                ? message.attachmentTime.flatMap { PhotoTime($0) } : nil
            return Reference(index: index, attachment: attachment, time: time)
        }
        var matches: [Int: [URL]] = [:]
        for reference in references {
            guard let name = reference.attachment.detail,
                  let candidates = byName[normalizedName(name)], candidates.count == 1,
                  let url = candidates.first,
                  reference.attachment.symbol != .image || isImage(url) else { continue }
            matches[reference.index] = [url]
        }
        if options.includePhotos, let order = PhotoDownloadOrder.read(in: downloads) {
            matchOrderedPhotos(order, byName: byName, references: references, matches: &matches)
        }
        if options.includePhotos && options.matchPhotoTimes {
            matchPhotos(in: files, references: references, matches: &matches)
        }

        var inlinePhotos: [Int: [URL]] = [:]
        var matchedFiles: [Int: URL] = [:]
        for reference in references {
            guard let urls = matches[reference.index] else { continue }
            if reference.attachment.symbol == .image {
                inlinePhotos[reference.index] = urls
            } else {
                matchedFiles[reference.index] = urls.first
            }
        }
        let matchedPhotos = Set(inlinePhotos.values.flatMap { $0 })
        let linkedFiles = Set(matchedFiles.values)
        let additionalPhotos = options.includePhotos
            ? files.filter { isImage($0) && !matchedPhotos.contains($0) && !linkedFiles.contains($0) } : []
        let photosToCopy = matchedPhotos.union(additionalPhotos)
        let filesToCopy = options.includeFiles
            ? linkedFiles.union(files.filter { !isImage($0) }) : []

        let staged = folder.appendingPathComponent(".talk-report-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: staged, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staged) }
        let pdfName = source.deletingPathExtension().lastPathComponent + ".pdf"
        let stagedPDF = staged.appendingPathComponent(pdfName)
        var added: [URL] = []
        do {
            try archive(original, in: folder, added: &added)
            try archive(photosToCopy, in: folder.appendingPathComponent("사진", isDirectory: true), added: &added)
            let archivedFiles = try archive(filesToCopy, in: folder.appendingPathComponent(fileDirectory, isDirectory: true),
                                            added: &added)
            let fileLinks = matchedFiles.compactMapValues { source in
                archivedFiles[source].flatMap(attachmentLink)
            }
            try ChatPDF.write(transcript, myName: myName, to: stagedPDF,
                              photos: inlinePhotos, additionalPhotos: additionalPhotos, fileLinks: fileLinks)
            let pdf = availableURL(at: folder, name: pdfName)
            try fm.moveItem(at: stagedPDF, to: pdf)
            return Result(pdf: pdf, folder: folder, photoCount: photosToCopy.count,
                          fileCount: filesToCopy.count, unmatchedCount: references.count - matches.count,
                          hasAttachmentLinks: !fileLinks.isEmpty)
        } catch {
            for file in added { try? fm.removeItem(at: file) }
            throw error
        }
    }

    private static let fileDirectory = "파일"

    private static func attachmentLink(to file: URL) -> URL? {
        var components = URLComponents()
        components.path = "\(fileDirectory)/\(file.lastPathComponent)"
        return components.url
    }

    static func resolveAttachmentLink(_ link: URL, beside pdf: URL) -> URL? {
        guard let components = URLComponents(url: link, resolvingAgainstBaseURL: false), components.scheme == nil,
              components.host == nil, components.query == nil, components.fragment == nil else { return nil }
        let path = components.path.split(separator: "/", omittingEmptySubsequences: false)
        guard path.count == 2, path[0] == fileDirectory, !path[1].isEmpty, path[1] != ".", path[1] != ".." else { return nil }
        let parent = pdf.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        let file = parent.appendingPathComponent(fileDirectory, isDirectory: true).appendingPathComponent(String(path[1]))
        guard file.resolvingSymlinksInPath().path == file.path, readableFile(file) else { return nil }
        return file
    }

    private static func isImage(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension), type != .svg else { return false }
        return type.conforms(to: .image)
    }

    private static func matchOrderedPhotos(
        _ order: PhotoDownloadOrder, byName: [String: [URL]], references: [Reference], matches: inout [Int: [URL]]
    ) {
        let photos = references.filter { $0.attachment.symbol == .image }
        let nameAnchors = Dictionary(grouping: photos.enumerated().compactMap { offset, reference -> (URL, Int)? in
            guard reference.attachment.detail != nil, reference.attachment.imageCount == 1,
                  let url = matches[reference.index]?.first else { return nil }
            return (url, offset)
        }, by: { $0.0 })
        guard nameAnchors.count >= 2 else { return }
        var used = Set(matches.values.flatMap { $0 })

        for run in order.newestFirstRuns {
            let files = run.reversed().map { name -> URL? in
                guard let candidates = byName[normalizedName(name)], candidates.count == 1,
                      let url = candidates.first, isImage(url) else { return nil }
                return url
            }
            let anchors = files.enumerated().compactMap { offset, file -> (file: Int, message: Int)? in
                guard let file, let named = nameAnchors[file], named.count == 1 else { return nil }
                return (offset, named[0].1)
            }
            let pairs = zip(anchors, anchors.dropFirst())
            guard pairs.allSatisfy({ $0.message < $1.message }) else { continue }
            for (start, end) in pairs {
                let between = photos[(start.message + 1)..<end.message]
                guard !between.isEmpty, between.allSatisfy({
                    $0.attachment.detail == nil && matches[$0.index] == nil
                }) else { continue }
                let photoFiles = files[(start.file + 1)..<end.file].compactMap { $0 }
                var remaining = photoFiles.count
                let fits = between.allSatisfy { photo in
                    let count = photo.attachment.imageCount
                    guard count > 0, count <= remaining else { return false }
                    remaining -= count
                    return true
                }
                guard photoFiles.count == end.file - start.file - 1, fits, remaining == 0,
                      photoFiles.allSatisfy({ !used.contains($0) }) else { continue }
                var offset = 0
                for photo in between {
                    let next = offset + photo.attachment.imageCount
                    matches[photo.index] = Array(photoFiles[offset..<next])
                    offset = next
                }
                used.formUnion(photoFiles)
            }
        }
    }

    private static func matchPhotos(in files: [URL], references: [Reference], matches: inout [Int: [URL]]) {
        let used = Set(matches.values.flatMap { $0 })
        let available = files.compactMap { url -> (time: PhotoTime, url: URL)? in
            guard !used.contains(url), isImage(url), let time = PhotoTime(filename: url.deletingPathExtension().lastPathComponent)
            else { return nil }
            return (time, url)
        }
        let byMinute = Dictionary(grouping: available, by: { $0.time.minute })
        var candidatesByReference: [Int: [URL]] = [:]
        var claims: [URL: Int] = [:]
        for reference in references where reference.attachment.symbol == .image && reference.attachment.detail == nil
            && matches[reference.index] == nil {
            guard let time = reference.time, let candidates = byMinute[time.minute] else { continue }
            let urls = candidates.filter { time.second == nil || time.second == $0.time.second }.map(\.url)
            for url in urls { claims[url, default: 0] += 1 }
            if urls.count == reference.attachment.imageCount && !urls.isEmpty {
                candidatesByReference[reference.index] = urls.sorted { $0.lastPathComponent < $1.lastPathComponent }
            }
        }
        for (index, urls) in candidatesByReference where urls.allSatisfy({ claims[$0] == 1 }) {
            matches[index] = urls
        }
    }

    private static let fileKeys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]

    private static func readableFile(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: fileKeys) else { return false }
        return values.isRegularFile == true && values.isSymbolicLink != true
    }

    private static func normalizedName(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.lowercased()
    }

    private static func prepareDirectory(_ url: URL) throws {
        try checkDirectoryPath(url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try checkDirectoryPath(url)
    }

    private static func checkDirectoryPath(_ url: URL) throws {
        guard url.resolvingSymlinksInPath().path == url.standardizedFileURL.path else {
            throw TranscriptError.unsafeExportFolder
        }
    }

    @discardableResult
    private static func archive(_ files: Set<URL>, in directory: URL, added: inout [URL]) throws -> [URL: URL] {
        guard !files.isEmpty else { return [:] }
        try prepareDirectory(directory)
        var archived: [URL: URL] = [:]
        for source in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            archived[source] = try archive(source, in: directory, added: &added)
        }
        return archived
    }

    @discardableResult
    private static func archive(_ source: URL, in directory: URL, added: inout [URL]) throws -> URL {
        let fm = FileManager.default
        let name = source.lastPathComponent
        let (output, reused) = archiveDestination(in: directory, name: name, reusing: source)
        if !reused {
            try fm.copyItem(at: source, to: output)
            added.append(output)
        }
        return output
    }

    static func availableURL(at parent: URL, name: String) -> URL {
        archiveDestination(in: parent, name: name).url
    }

    private static func archiveDestination(in parent: URL, name: String, reusing source: URL? = nil)
        -> (url: URL, reused: Bool) {
        let fm = FileManager.default
        var destination = parent.appendingPathComponent(name, isDirectory: false)
        let ext = destination.pathExtension
        let stem = ext.isEmpty ? name : destination.deletingPathExtension().lastPathComponent
        var number = 2
        while fm.fileExists(atPath: destination.path)
                || (try? fm.destinationOfSymbolicLink(atPath: destination.path)) != nil {
            if let source, readableFile(destination), fm.contentsEqual(atPath: source.path, andPath: destination.path) {
                return (destination, true)
            }
            let numbered = "\(stem) \(number)" + (ext.isEmpty ? "" : ".\(ext)")
            destination = parent.appendingPathComponent(numbered, isDirectory: false)
            number += 1
        }
        return (destination, false)
    }
}

private struct PhotoTime {
    let minute: Int64
    let second: Int?

    private static let messagePattern = #"^\d{4}-\d{1,2}-\d{1,2} (?:(?:오전|오후|AM|PM)\s*)?\d{1,2}:\d{2}(?::\d{2})?(?:\s*(?:AM|PM))?$"#
    private static let filePattern = #"^KakaoTalk_Photo_\d{4}-\d{2}-\d{2}-\d{2}-\d{2}-\d{2}(?:[-_ ]\d+| \(\d+\))?$"#

    init?(_ message: String) {
        guard message.range(of: Self.messagePattern, options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
        self.init(parts: Self.numbers(in: message), twelveHour: message.uppercased())
    }

    init?(filename: String) {
        guard filename.range(of: Self.filePattern, options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
        self.init(parts: Array(Self.numbers(in: filename).prefix(6)), twelveHour: "")
    }

    private init?(parts: [Int], twelveHour: String) {
        guard parts.count == 5 || parts.count == 6, (1...12).contains(parts[1]),
              (1...31).contains(parts[2]), (0...59).contains(parts[4]),
              parts.count == 5 || (0...59).contains(parts[5]) else { return nil }
        var hour = parts[3]
        let am = twelveHour.contains("오전") || twelveHour.contains("AM")
        let pm = twelveHour.contains("오후") || twelveHour.contains("PM")
        if am || pm {
            guard (1...12).contains(hour) else { return nil }
            hour = hour % 12 + (pm ? 12 : 0)
        }
        guard (0...23).contains(hour) else { return nil }
        let yearMonth = Int64(parts[0] * 100 + parts[1])
        let dayHour = Int64(parts[2] * 100 + hour)
        minute = (yearMonth * 10_000 + dayHour) * 100 + Int64(parts[4])
        second = parts.count == 6 ? parts[5] : nil
    }

    private static func numbers(in value: String) -> [Int] {
        value.split(whereSeparator: { !$0.isASCII || !$0.isNumber }).compactMap { Int($0) }
    }
}
