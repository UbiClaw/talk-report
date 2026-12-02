import Foundation

struct ChatTranscript: Sendable {
    struct Message: Sendable {
        let name: String
        let time: String
        let text: String
        let attachmentTime: String?
    }

    enum Entry: Sendable {
        case day(String)
        case notice(String)
        case systemNotice(String)
        case message(Message)
    }

    let title: String
    let entries: [Entry]
    let participants: [String]
    let messageCount: Int

    private init(title: String, entries: [Entry]) throws {
        var names: Set<String> = []
        var count = 0
        for case .message(let message) in entries {
            names.insert(message.name)
            count += 1
        }
        guard count > 0 || entries.contains(where: {
            if case .systemNotice = $0 { return true }
            return false
        }) else { throw TranscriptError.noMessages }
        self.title = title
        self.entries = entries
        participants = names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        messageCount = count
    }

    func matchingParticipant(_ name: String) -> String? {
        participants.first { $0 == name }
    }

    static func read(_ url: URL, title: String? = nil) throws -> ChatTranscript {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard let text = decode(data) else { throw TranscriptError.encoding }
        let filename = url.deletingPathExtension().lastPathComponent
        return try parse(text, fallbackTitle: title ?? TranscriptFilename(stem: filename)?.title ?? filename)
    }

    static func decode(_ data: Data, isPrefix: Bool = false) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            if !isPrefix { return String(data: data, encoding: .utf16) }
            // A prefix can end partway through a code unit or a surrogate pair.
            let aligned = data.prefix(data.count - data.count % 2)
            return String(data: aligned, encoding: .utf16) ?? String(data: aligned.dropLast(2), encoding: .utf16)
        }
        return isPrefix ? String(decoding: data, as: UTF8.self) : String(data: data, encoding: .utf8)
    }

    static func previewTitle(in prefix: String, fallback: String) -> String? {
        let lines = prefix.split(maxSplits: 24, omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        if let first = lines.first,
           isCSVHeader(String(first).trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}"))) {
            return fallback
        }
        for line in lines.prefix(24) {
            let content = String(line).trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\u{FEFF}")))
            if let title = roomTitle(content) { return title }
            if captures(in: content, with: brackets) != nil || captures(in: content, with: datedMessage) != nil {
                return fallback
            }
        }
        return nil
    }

    static func parse(_ input: String, fallbackTitle: String) throws -> ChatTranscript {
        let text = input.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}"))
        let firstEnd = text.firstIndex(of: "\n") ?? text.endIndex
        if isCSVHeader(String(text[..<firstEnd])) {
            return try parseMacExport(text[firstEnd...], title: fallbackTitle)
        }
        var title = fallbackTitle
        var entries: [Entry] = []
        var activeDay: String?
        var pending: (name: String, time: String, lines: [String])?
        var seenContent = false

        func finishMessage() {
            guard var current = pending else { return }
            while current.lines.count > 1 && current.lines.last?.isEmpty == true {
                current.lines.removeLast()
            }
            entries.append(chatEntry(
                name: current.name, time: current.time, text: current.lines.joined(separator: "\n"),
                attachmentTime: activeDay.map { "\($0) \(current.time)" }
            ))
            pending = nil
        }

        func recordDay(_ label: String) {
            finishMessage()
            let key = dateKey(label) ?? label
            if key != activeDay {
                entries.append(.day(label))
                activeDay = key
            }
            seenContent = true
        }

        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !seenContent, let header = roomTitle(trimmed) {
                title = header
                continue
            }
            if !seenContent, exportMetadata.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) != nil {
                continue
            }
            if let day = captures(in: trimmed, with: dayDivider)?.first {
                recordDay(day)
                continue
            }
            if let fields = captures(in: line, with: brackets), !fields[0].isEmpty {
                finishMessage()
                pending = (fields[0], fields[1], [fields[2]])
                seenContent = true
                continue
            }
            if let fields = captures(in: line, with: datedMessage), !fields[2].isEmpty {
                recordDay(fields[0])
                pending = (fields[2], fields[1], [fields[3]])
                continue
            }
            if let fields = captures(in: line, with: datedNotice) {
                recordDay(fields[0])
                entries.append(.notice(fields[2]))
                continue
            }
            if pending != nil {
                pending?.lines.append(line)
            } else if !trimmed.isEmpty {
                entries.append(.notice(trimmed))
            }
        }
        finishMessage()
        return try ChatTranscript(title: title, entries: entries)
    }

    private static func parseMacExport(_ text: Substring, title: String) throws -> ChatTranscript {
        var entries: [Entry] = []
        var day = ""
        var fields: [String] = []
        var field = ""
        var quoted = false
        var character = text.makeIterator()
        var current = character.next()

        func finishRow() throws {
            guard !fields.isEmpty || !field.isEmpty else { return }
            fields.append(field)
            field = ""
            defer { fields.removeAll(keepingCapacity: true) }
            guard fields.count == 3 else { throw TranscriptError.malformedExport }
            let timestamp = fields[0]
            let name = fields[1]
            let body = fields[2]
            if timestamp.isEmpty, name.isEmpty {
                if !body.isEmpty { entries.append(.notice(body)) }
                return
            }
            guard let fields = captures(in: timestamp, with: csvTimestamp) else {
                throw TranscriptError.malformedExport
            }
            let date = fields[0]
            if day != date {
                day = date
                entries.append(.day(dayLabel(for: date)))
            }
            if name.isEmpty {
                if !body.isEmpty { entries.append(.notice(body)) }
                return
            }
            entries.append(chatEntry(
                name: name, time: fields[1], text: body,
                attachmentTime: "\(date) \(fields[1])" + (fields[2].isEmpty ? "" : ":\(fields[2])")
            ))
        }

        while let symbol = current {
            current = character.next()
            if quoted {
                if symbol == "\"" {
                    if current == "\"" {
                        field.append(symbol)
                        current = character.next()
                    } else {
                        quoted = false
                        guard current == nil || current == "," || current == "\n" else {
                            throw TranscriptError.malformedExport
                        }
                    }
                } else {
                    field.append(symbol)
                }
            } else if symbol == "\"", field.isEmpty {
                quoted = true
            } else if symbol == "," {
                fields.append(field)
                field = ""
            } else if symbol == "\n" {
                try finishRow()
            } else {
                field.append(symbol)
            }
        }
        guard !quoted else { throw TranscriptError.malformedExport }
        try finishRow()
        return try ChatTranscript(title: title, entries: entries)
    }

    private static func chatEntry(name: String, time: String, text: String, attachmentTime: String?) -> Entry {
        if isSystemNotice(text, from: name) {
            return .systemNotice(text)
        }
        return .message(Message(name: name, time: time, text: text, attachmentTime: attachmentTime))
    }

    private static func isSystemNotice(_ text: String, from name: String) -> Bool {
        guard text.last == "." || text.last == "!" else { return false }
        // The exported sender can be the moderator who made the change, not the member named in the notice.
        if fixedSystemNotices.contains(text)
            || roomEventNotice.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil {
            return true
        }
        let prefix = "\(name)님이 "
        guard text.hasPrefix(prefix) else { return false }
        let action = text.dropFirst(prefix.count)
        switch action {
        case "방장이 되어 팀채팅을 시작했어요!", "나갔습니다.", "들어왔습니다.":
            return true
        default:
            let suffix = "님을 초대했습니다."
            return action.hasSuffix(suffix) && !action.contains(where: \.isNewline) &&
                !action.dropLast(suffix.count).trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    private static let fixedSystemNotices: Set<String> = [
        "팀 이름이 변경되었습니다.",
        "일반채팅방으로 전환되었습니다.",
        "관리자만 말하기 기능이 활성화되었습니다.",
        "관리자만 말하기 기능이 해제되었습니다.",
        "채팅방 관리자가 회원님을 내보냈습니다.",
        "관리자가 메시지를 가렸습니다.",
        "가려진 메시지입니다.",
        "참여자들에 의해 메시지가 가려졌습니다.",
        "메시지가 삭제되었습니다.",
        "미디어 백업이 중단되었습니다.",
        "미디어 백업이 재개됩니다."
    ]

    private static let roomEventNotice: NSRegularExpression = {
        let name = #"(?:(?!님(?:이 |에서 |으로 |을 |의 초대링크로 ))[^\n“”‘’"])+"#
        let formats = [
            #"\#(name)님이 부방장(?:이 되었습니다|에서 해제되었습니다)\."#,
            #"\#(name)님으로 방장이 변경되었습니다\."#,
            #"방장(?:님)?이 \#(name)님에서 \#(name)님으로 변경되었습니다\.(?:\n(?:이전 방장은 채팅방 참여자로 남게됩니다\.|\#(name)님은 참여자 관리와 채팅방 관리에 신경써주세요!))?"#,
            #"\#(name)님의 초대링크로 \#(name)님이 입장했습니다\."#,
            #"\#(name)님을 내보냈습니다\."#,
            #"\#(name)님이 기억할 친구로 전환되어 그룹채팅방에서 나가기 처리 되었습니다\."#,
            #"관리자가 [0-9]+개의 메시지를 가렸습니다\."#
        ]
        return try! NSRegularExpression(pattern: #"\A(?:"# + formats.joined(separator: "|") + #")\z"#)
    }()

    private static let datePattern = #"\d{4}(?:년\s*\d{1,2}월\s*\d{1,2}일|\s*[./-]\s*\d{1,2}\s*[./-]\s*\d{1,2}\.?)"#
    private static let csvHeader = try! NSRegularExpression(
        pattern: #"^(?:Date|"Date"),(?:User|"User"),(?:Message|"Message")\s*$"#, options: .caseInsensitive
    )
    private static let csvTimestamp = try! NSRegularExpression(
        pattern: #"^(\d{4}-\d{2}-\d{2})[ T](\d{1,2}:\d{2})(?::(\d{2}))?$"#
    )
    private static let timePattern = #"(?:(?:오전|오후|AM|PM)[ \t]*)?\d{1,2}:\d{2}(?::\d{2})?(?:[ \t]*(?:AM|PM))?"#
    private static let dayDivider = try! NSRegularExpression(
        pattern: #"^[-─=]{3,}\s*(\#(datePattern).*?)\s*[-─=]{3,}$"#
    )
    private static let brackets = try! NSRegularExpression(
        pattern: #"^\[(.+?)\][ \t]*\[(\#(timePattern))\][ \t]?(.*)$"#
    )
    private static let datedMessage = try! NSRegularExpression(
        pattern: #"^(\#(datePattern))[ \t]+(\#(timePattern)),[ \t]*(.+?)[ \t]+[:：][ \t]?(.*)$"#
    )
    private static let datedNotice = try! NSRegularExpression(
        pattern: #"^(\#(datePattern))[ \t]+(\#(timePattern)),[ \t]*(.+)$"#
    )
    private static let exportMetadata = try! NSRegularExpression(
        pattern: #"^(?:저장한 날짜|저장 일시|내보낸 날짜|Date Saved)\s*[:：]"#, options: .caseInsensitive
    )
    private static let dateParts = try! NSRegularExpression(
        pattern: #"^(\d{4})\s*[년./-]\s*(\d{1,2})\s*[월./-]\s*(\d{1,2})"#
    )

    private static func isCSVHeader(_ line: String) -> Bool {
        csvHeader.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
    }

    private static func captures(in text: String, with pattern: NSRegularExpression) -> [String]? {
        guard let match = pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else {
            return nil
        }
        return (1..<match.numberOfRanges).map { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
        }
    }

    private static func dateKey(_ label: String) -> String? {
        captures(in: label, with: dateParts)?.compactMap(Int.init).map(String.init).joined(separator: "-")
    }

    private static func dayLabel(for date: String) -> String {
        guard let components = captures(in: date, with: dateParts)?.compactMap(Int.init), components.count == 3 else {
            return date
        }
        return "\(components[0])년 \(components[1])월 \(components[2])일"
    }

    private static func roomTitle(_ text: String) -> String? {
        let suffixes = [" 님과 카카오톡 대화", "님과 카카오톡 대화", " 카카오톡 대화", " KakaoTalk Chat"]
        guard let suffix = suffixes.first(where: { text.hasSuffix($0) }) else { return nil }
        let title = text.dropLast(suffix.count).trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : title
    }
}

enum TranscriptError: LocalizedError {
    case encoding, noMessages, malformedExport, writeFailed, unsafeExportFolder

    var errorDescription: String? {
        switch self {
        case .encoding: "TXT 파일의 문자 인코딩을 읽을 수 없어요."
        case .noMessages: "카카오톡에서 내보낸 대화 메시지를 찾을 수 없어요."
        case .malformedExport: "대화 기록의 일부를 읽을 수 없어요. 카카오톡에서 TXT 파일을 다시 내보내 주세요."
        case .writeFailed: "채팅 PDF를 만들 수 없어요."
        case .unsafeExportFolder: "채팅방 저장 폴더가 다른 위치를 가리켜 저장할 수 없어요."
        }
    }
}
