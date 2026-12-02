import Foundation

struct SavedRoom: Codable, Identifiable, Sendable {
    let id: UUID
    var name: String
    var lastExportedAt: Date?

    private static let storageKey = "savedRoomRecords"

    init(name: String) {
        id = UUID()
        self.name = name
    }

    mutating func recordExport(at date: Date?) {
        if let date, date > (lastExportedAt ?? .distantPast) {
            lastExportedAt = date
        }
    }

    static func restore(from defaults: UserDefaults = .standard) -> [SavedRoom] {
        let decoder = JSONDecoder()
        if let data = defaults.data(forKey: storageKey),
           let stored = try? decoder.decode([SavedRoom].self, from: data) {
            var identities: Set<UUID> = []
            var names: Set<String> = []
            return stored.filter { identities.insert($0.id).inserted && names.insert($0.name).inserted }
        }

        struct LegacyRoom: Decodable { let name: String }
        let names: [String]
        if let text = defaults.string(forKey: "savedChats"),
           let stored = try? decoder.decode([LegacyRoom].self, from: Data(text.utf8)) {
            names = stored.map(\.name)
        } else if let text = defaults.string(forKey: "savedRoomNames"),
                  let stored = try? decoder.decode([String].self, from: Data(text.utf8)) {
            names = stored
        } else {
            return []
        }

        var seen: Set<String> = []
        let rooms = names.filter { !$0.isEmpty && seen.insert($0).inserted }.map(SavedRoom.init(name:))
        store(rooms, in: defaults)
        return rooms
    }

    static func store(_ rooms: [SavedRoom], in defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(rooms) {
            defaults.set(data, forKey: storageKey)
        }
    }

    static func group(_ transcripts: [SavedTranscript], by rooms: [SavedRoom]) -> [UUID: [SavedTranscript]] {
        let roomsByName = Dictionary(uniqueKeysWithValues: rooms.map { ($0.name, $0.id) })
        let roomsByFilename = Dictionary(grouping: rooms) { TranscriptFilename.safeTitle(for: $0.name) }
        var grouped: [UUID: [SavedTranscript]] = [:]
        for transcript in transcripts {
            let roomID: UUID?
            if transcript.title == transcript.exportStem {
                // Several room names can produce the same sanitized filename.
                let matching = roomsByFilename[transcript.title]
                roomID = matching?.count == 1 ? matching?.first?.id : nil
            } else {
                roomID = roomsByName[transcript.title]
            }
            if let roomID { grouped[roomID, default: []].append(transcript) }
        }
        return grouped
    }
}
