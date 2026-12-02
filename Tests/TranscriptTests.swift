import Foundation
import PDFKit
import ImageIO
import UniformTypeIdentifiers

@main
enum TranscriptTests {
    static func main() throws {
        let tests = [
            testMacExportKeepsQuotedNamesAndMultilineMessages,
            testSystemNoticesStayOutOfMessageBubbles,
            testRoomEventsRecognizeModeratorAsExportedSender,
            testMalformedCSVDoesNotReturnPartialTranscript,
            testBracketedExportKeepsSenderTimeAndContinuation,
            testEmptyAndUnrelatedFilesAreRejected,
            testSavedTranscriptsKeepAllExportsAndIgnoreOtherFiles,
            testSavedRoomsRememberLastExportAcrossRelaunchAndRename,
            testPaginatedPDFIsSearchableAndLeavesInputUnchanged,
            testAttachmentBundleMatchesConservativelyAndKeepsOriginals,
            testNumberedPhotoDownloadOrder
        ]
        for test in tests { try test() }
        print("\(tests.count) regression checks passed")
    }

    static func testMacExportKeepsQuotedNamesAndMultilineMessages() throws {
        let text = #"""
            "Date","User","Message"
            2026-11-26 09:30:00,"이름, 둘","첫 줄, 쉼표
            둘째 줄의 ""인용"""
            ,,안내
            2026-11-27 09:31:00,유진,파일: 회의록.pdf
            """#
        let transcript = try ChatTranscript.parse(text.replacingOccurrences(of: "\n", with: "\r\n"), fallbackTitle: "대화")
        try check(transcript.messageCount == 2)
        try check(transcript.participants.contains("이름, 둘"))
        guard case .message(let first) = transcript.entries[1], case .notice(let notice) = transcript.entries[2] else {
            throw Failure("Expected a message and a notice")
        }
        try check(first.text == "첫 줄, 쉼표\n둘째 줄의 \"인용\"")
        try check(first.time == "09:30")
        try check(notice == "안내")
    }

    static func testMalformedCSVDoesNotReturnPartialTranscript() throws {
        let header = "Date,User,Message\n2026-11-26 09:30:00,민서,첫 줄\n"
        for invalidRow in [
            "2026-11-26 09:31:00,유진,\"닫히지 않은 따옴표",
            "2026-11-26 09:31:00,유진,\"인용\"뒤에 값",
            "2026-11-26 09:31:00,누락",
            "시간 없음,민서,본문"
        ] {
            try expectError(.malformedExport) {
                _ = try ChatTranscript.parse(header + invalidRow, fallbackTitle: "대화")
            }
        }
    }

    static func testSystemNoticesStayOutOfMessageBubbles() throws {
        let single = "민서님이 유진님을 초대했습니다."
        let multiple = "민서님이 유진님, 지우님과 현우님을 초대했습니다."
        let teamStart = "민서님이 방장이 되어 팀채팅을 시작했어요!"
        let departure = "하늘님이 나갔습니다."
        let transcript = try ChatTranscript.parse(
            """
            "Date","User","Message"
            2026-11-30 14:10:00,민서,\(single)
            2026-11-30 14:10:01,민서,"\(multiple)"
            2026-11-30 14:11:00,유진,\(single)
            2026-11-30 14:12:00,지우,초대했습니다.
            2026-11-30 14:13:00,현우,"현우님이
            유진님을 초대했습니다."
            2026-11-30 14:14:00,민서,\(teamStart)
            2026-11-30 14:15:00,하늘,\(departure)
            2026-11-30 14:16:00,현우,\(teamStart)
            """, fallbackTitle: "대화"
        )
        try check(transcript.messageCount == 4)
        try check(Set(transcript.participants) == Set(["유진", "지우", "현우"]))
        let notices = transcript.entries.compactMap { entry -> String? in
            if case .systemNotice(let text) = entry { return text }
            return nil
        }
        try check(notices == [single, multiple, teamStart, departure])
        guard case .message(let quotation) = transcript.entries[3] else {
            throw Failure("Expected the other sender's quotation to remain a message")
        }
        try check(quotation.text == single)
        try check(quotation.attachmentTime == "2026-11-30 14:11:00")

        let noticesOnly = try ChatTranscript.parse(
            """
            [민서] [오후 2:10] \(single)
            [민서] [오후 2:11] \(teamStart)
            [하늘] [오후 2:12] \(departure)
            """, fallbackTitle: "대화"
        )
        try check(noticesOnly.messageCount == 0)
        try check(noticesOnly.participants.isEmpty)
        let pdf = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: pdf) }
        try ChatPDF.write(noticesOnly, myName: nil, to: pdf)
        guard let document = PDFDocument(url: pdf) else { throw Failure("Could not open notice PDF") }
        for text in [single, teamStart, departure] {
            guard let notice = document.findString(text, withOptions: []).first, let page = notice.pages.first else {
                throw Failure("Missing system notice in PDF")
            }
            try check(abs(notice.bounds(for: page).midX - page.bounds(for: .mediaBox).midX) < 2)
        }
    }

    static func testRoomEventsRecognizeModeratorAsExportedSender() throws {
        let roomNotices = [
            "Parky님이 부방장이 되었습니다.",
            "Parky님이 부방장에서 해제되었습니다.",
            "Parky님으로 방장이 변경되었습니다.",
            "방장님이 민서님에서 Parky님으로 변경되었습니다.\n이전 방장은 채팅방 참여자로 남게됩니다.",
            "민서님의 초대링크로 Parky님이 입장했습니다.",
            "Parky님을 내보냈습니다.",
            "팀 이름이 변경되었습니다.",
            "일반채팅방으로 전환되었습니다.",
            "관리자만 말하기 기능이 활성화되었습니다.",
            "관리자가 2개의 메시지를 가렸습니다.",
            "메시지가 삭제되었습니다."
        ]
        let ordinaryMessages = [
            "Parky님이 부방장이 되었습니다. 축하해요!",
            "“Parky님이 부방장이 되었습니다.”",
            "민서님이 알려주셨는데 Parky님이 부방장이 되었습니다.",
            "관리자가 2개의 메시지를 가렸습니다. 확인해주세요."
        ]
        let rows = (roomNotices + ordinaryMessages).map { "2026-11-30 14:10:00,민서,\"\($0)\"" }
        let transcript = try ChatTranscript.parse(
            (["Date,User,Message"] + rows).joined(separator: "\n"),
            fallbackTitle: "대화"
        )
        let notices = transcript.entries.compactMap { entry -> String? in
            if case .systemNotice(let body) = entry { return body }
            return nil
        }
        let messages = transcript.entries.compactMap { entry -> String? in
            if case .message(let message) = entry { return message.text }
            return nil
        }
        try check(notices == roomNotices)
        try check(messages == ordinaryMessages)
        try check(transcript.messageCount == ordinaryMessages.count)
    }

    static func testBracketedExportKeepsSenderTimeAndContinuation() throws {
        let transcript = try ChatTranscript.parse(
            """
            실무팀 님과 카카오톡 대화
            저장한 날짜 : 2026. 11. 30.

            --------------- 2026년 11월 30일 월요일 ---------------
            [민서] [오후 2:10] 첫 문장
            다음 문장
            [유진] [오후 2:11] [파일] 회의록.pdf
            """, fallbackTitle: "원본"
        )
        try check(transcript.title == "실무팀")
        try check(transcript.messageCount == 2)
        guard case .message(let first) = transcript.entries[1] else { throw Failure("Expected a message") }
        try check(first.text == "첫 문장\n다음 문장")
        try check(first.time == "오후 2:10")
    }

    static func testEmptyAndUnrelatedFilesAreRejected() throws {
        for input in ["", "설명만 들어 있는 TXT", "Date,User,Message\n,,알림"] {
            try expectError(.noMessages) {
                _ = try ChatTranscript.parse(input, fallbackTitle: "대화")
            }
        }
    }

    static func testSavedTranscriptsKeepAllExportsAndIgnoreOtherFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }

        let recent = folder.appendingPathComponent("기획_팀_2026-11-30_112409.txt")
        let sameSecond = folder.appendingPathComponent("기획_팀_2026-11-30_112409_2.txt")
        let older = folder.appendingPathComponent("기획_팀_2026-11-29_131230.txt")
        let mobile = folder.appendingPathComponent("복사한 파일.TXT")
        let csv = "Date,User,Message\r\n2026-11-26 09:30:00,민서,첫 메시지"
        for file in [recent, sameSecond, older] {
            try ("\u{FEFF}" + csv).write(to: file, atomically: true, encoding: .utf8)
        }
        try "모바일 대화 님과 카카오톡 대화\r\n[유진] [오전 9:30] 메시지".write(
            to: mobile, atomically: true, encoding: .utf16
        )
        try "일반 문서".write(
            to: folder.appendingPathComponent("자료_2026-11-30_112410.txt"), atomically: true, encoding: .utf8
        )
        try csv.write(to: folder.appendingPathComponent("대화.csv"), atomically: true, encoding: .utf8)
        let subfolder = folder.appendingPathComponent("하위 폴더", isDirectory: true)
        try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: false)
        try csv.write(to: subfolder.appendingPathComponent("다른 대화.txt"), atomically: true, encoding: .utf8)

        let listed = try SavedTranscript.list(in: folder)
        try check(Set(listed.map(\.url.lastPathComponent)) == Set([recent, sameSecond, older, mobile].map(\.lastPathComponent)))
        let matching = listed.filter { $0.title == "기획_팀" }
        try check(matching.map(\.url.lastPathComponent) == [sameSecond, recent, older].map(\.lastPathComponent))
        try check(matching.map(\.sequence) == [2, 1, 1])
        try check(matching[0].savedAt == matching[1].savedAt && matching[1].savedAt != matching[2].savedAt)
        try check(listed.contains { $0.title == "모바일 대화" && $0.savedAt != nil })
        let room = SavedRoom(name: "기획_팀")
        let other = SavedRoom(name: "모바일 대화")
        let grouped = SavedRoom.group(listed, by: [room, other])
        try check(grouped[room.id]?.map(\.url.lastPathComponent) == matching.map(\.url.lastPathComponent))
        try check(grouped[other.id]?.count == 1)

        let renamedStem = SavedTranscript(
            url: recent, title: "개발 팀", exportStem: "개발 팀", savedAt: matching[0].savedAt, sequence: 1
        )
        let development = SavedRoom(name: "개발/팀")
        try check(SavedRoom.group([renamedStem], by: [development])[development.id]?.count == 1)
        try check(SavedRoom.group([renamedStem], by: [development, SavedRoom(name: "개발:팀")]).isEmpty)

        try FileManager.default.removeItem(at: older)
        try check(try SavedTranscript.list(in: folder).count == 3)
    }

    static func testSavedRoomsRememberLastExportAcrossRelaunchAndRename() throws {
        let suite = "TalkReportTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { throw Failure("Could not create test preferences") }
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(#"["기획, 회의","기획, 회의","프로젝트 방"]"#, forKey: "savedRoomNames")
        var rooms = SavedRoom.restore(from: defaults)
        try check(rooms.map(\.name) == ["기획, 회의", "프로젝트 방"])
        let originalID = rooms[0].id
        try check(SavedRoom.restore(from: defaults)[0].id == originalID)
        let latest = Date(timeIntervalSince1970: 1_789_000_000)
        rooms[0].recordExport(at: latest)
        rooms[0].recordExport(at: latest.addingTimeInterval(-100))
        rooms[0].name = "기획 회의"
        SavedRoom.store(rooms, in: defaults)
        let reopened = SavedRoom.restore(from: defaults)
        try check(reopened[0].id == originalID && reopened[0].name == "기획 회의")
        try check(reopened[0].lastExportedAt == latest && reopened[1].lastExportedAt == nil)
    }

    static func testPaginatedPDFIsSearchableAndLeavesInputUnchanged() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("회의.txt")
        let output = dir.appendingPathComponent("회의.pdf")
        let long = Array(repeating: "길게 이어지는 팀 대화입니다 ✅", count: 100).joined(separator: "\n")
        let text = """
            [민서] [오후 1:10] [파일] 일정표.xlsx
            [유진] [오후 1:11] \(long)
            LONG MESSAGE LAST LINE
            [민서] [오후 1:18] 마지막 메시지
            """
        guard let source = text.data(using: .utf16) else { throw Failure("UTF-16 fixture encoding") }
        try source.write(to: input)
        let transcript = try ChatTranscript.read(input)
        let preferredName = transcript.matchingParticipant("유진")
        let missingName = transcript.matchingParticipant("기본 프로필 이름")
        try check(preferredName == "유진" && missingName == nil)
        for name in [preferredName, "민서", missingName] {
            try ChatPDF.write(transcript, myName: name, to: output)
            guard let document = PDFDocument(url: output) else { throw Failure("Could not open PDF") }
            try check(document.pageCount > 1)
            let pages = (0..<document.pageCount).compactMap { document.page(at: $0) }
            let extracted = pages.compactMap(\.string).joined(separator: "\n").precomposedStringWithCanonicalMapping
            for string in ["일정표.xlsx", "LONG MESSAGE LAST LINE", "마지막 메시지", "오후 1:11"] {
                try check(extracted.contains(string), "Missing \(string)")
            }
            guard let match = document.findString("LONG MESSAGE LAST LINE", withOptions: []).first,
                  let page = match.pages.first else { throw Failure("Could not locate message in PDF") }
            let placement = match.bounds(for: page).minX
            try check(name == "유진" ? placement > 120 : placement < 95, "Message alignment does not match the export selection")
            guard let otherMatch = document.findString("마지막 메시지", withOptions: []).first,
                  let otherPage = otherMatch.pages.first else { throw Failure("Could not locate the other speaker") }
            let otherPlacement = otherMatch.bounds(for: otherPage).minX
            try check(name == "민서" ? otherPlacement > 120 : otherPlacement < 95)
            try check(pages.allSatisfy { $0.annotations.isEmpty })
            let unchanged = try Data(contentsOf: input)
            try check(unchanged == source)
        }
    }

    static func testAttachmentBundleMatchesConservativelyAndKeepsOriginals() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let attachments = RoomAttachmentFolder.folder(for: "회의", in: root)
        try fm.createDirectory(at: attachments, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("회의.txt")
        let text = """
            Date,User,Message
            2026-11-30 13:43:15,민서,사진
            2026-11-30 13:44:15,민서,사진
            2026-11-30 13:45:00,유진,사진: 명시된.png
            2026-11-30 13:47:33,민서,사진
            2026-11-30 13:47:33,유진,사진
            2026-11-30 13:48:00,유진,파일: 자료.pdf
            2026-11-30 13:49:00,유진,파일: 없는.pdf
            """
        try Data(text.utf8).write(to: source)
        let transcript = try ChatTranscript.read(source)
        try Data("document".utf8).write(to: attachments.appendingPathComponent("자료.pdf"))
        try Data("another document".utf8).write(to: attachments.appendingPathComponent("대화에 없는.pdf"))
        try Data("unrelated".utf8).write(to: root.appendingPathComponent("다른 방.pdf"))
        let photoNames = [
            "명시된.png", "첨부.png", "KakaoTalk_Photo_2026-11-30-13-43-15.png",
            "KakaoTalk_Photo_2026-11-30-13-44-16.png", "KakaoTalk_Photo_2026-11-30-13-47-33.png"
        ]
        for filename in photoNames {
            let imageURL = attachments.appendingPathComponent(filename)
            guard let context = CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8,
                                          bytesPerRow: 160, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let writer = CGImageDestinationCreateWithURL(imageURL as CFURL, UTType.png.identifier as CFString, 1, nil)
            else { throw Failure("Could not create image fixture") }
            context.setFillColor(CGColor(red: 0.8, green: 0.1, blue: 0.2, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
            guard let image = context.makeImage() else { throw Failure("Could not render image fixture") }
            CGImageDestinationAddImage(writer, image, nil)
            try check(CGImageDestinationFinalize(writer))
        }

        var options = ChatExport.Options()
        let first = try ChatExport.save(transcript, myName: "유진", source: source, in: root, options: options)
        try check(first.photoCount == 5 && first.fileCount == 2 && first.unmatchedCount == 5)
        options.matchPhotoTimes = true
        let second = try ChatExport.save(transcript, myName: "유진", source: source, in: root, options: options)
        try check(second.photoCount == 5 && second.fileCount == 2 && second.unmatchedCount == 4)
        guard let pdf = PDFDocument(url: second.pdf) else { throw Failure("Missing export") }
        let folder = RoomAttachmentFolder.room("회의", in: root.resolvingSymlinksInPath())
        try check(first.folder == folder && second.folder == folder && first.pdf != second.pdf)
        try check(fm.fileExists(atPath: first.pdf.path))
        let photos = try fm.contentsOfDirectory(atPath: folder.appendingPathComponent("사진").path)
        let files = try fm.contentsOfDirectory(atPath: folder.appendingPathComponent("파일").path)
        try check(Set(photos) == Set(photoNames))
        try check(Set(files) == ["자료.pdf", "대화에 없는.pdf"])
        try check(pdf.pageCount == 2)
        try check(pdf.page(at: 1)?.string?.contains("첨부 사진") == true)
        try check(second.hasAttachmentLinks)
        let annotations = (0..<pdf.pageCount).flatMap { pdf.page(at: $0)?.annotations ?? [] }
        try check(annotations.count == 1)
        guard let link = (annotations.first?.action as? PDFActionURL)?.url else {
            throw Failure("Expected a clickable attachment")
        }
        try check(link.scheme == nil)
        try check(ChatExport.resolveAttachmentLink(link, beside: second.pdf)?.lastPathComponent == "자료.pdf")
        let pdfBytes = try Data(contentsOf: second.pdf)
        try check(pdfBytes.range(of: Data("/Subtype /Image".utf8)) != nil, "Expected embedded images")
        let bundledTXT = try Data(contentsOf: folder.appendingPathComponent(source.lastPathComponent))
        try check(bundledTXT == Data(text.utf8))
        let originalDocument = try Data(contentsOf: attachments.appendingPathComponent("자료.pdf"))
        try check(originalDocument == Data("document".utf8))

        let filesOnly = try ChatExport.save(transcript, myName: nil, source: source, in: root,
                                            options: .init(includePhotos: false))
        try check(filesOnly.photoCount == 0 && filesOnly.fileCount == 2 && filesOnly.unmatchedCount == 1)
        try check(PDFDocument(url: filesOnly.pdf)?.pageCount == 1)
        let photosOnly = try ChatExport.save(transcript, myName: nil, source: source, in: root,
                                            options: .init(includeFiles: false))
        try check(!photosOnly.hasAttachmentLinks)
        let traversal = URL(string: "%ED%8C%8C%EC%9D%BC/../%ED%9A%8C%EC%9D%98.txt")!
        try check(ChatExport.resolveAttachmentLink(traversal, beside: second.pdf) == nil)
        let otherRoom = try ChatTranscript.read(source, title: "다른 방")
        let noDownloads = try ChatExport.save(otherRoom, myName: nil, source: source, in: root, options: .init())
        try check(noDownloads.folder.lastPathComponent == "다른 방")
        try check(noDownloads.photoCount == 0 && noDownloads.fileCount == 0)
        try check(!noDownloads.hasAttachmentLinks)
        try check(fm.fileExists(atPath: noDownloads.pdf.path))
        try check(fm.fileExists(atPath: noDownloads.folder.appendingPathComponent(source.lastPathComponent).path))

        let orderedSource = root.appendingPathComponent("order.txt")
        try """
            Date,User,Message
            2026-11-30 13:40:00,민서,사진
            2026-11-30 13:41:00,민서,사진: 명시된.png
            2026-11-30 13:42:00,민서,사진 2장
            2026-11-30 13:43:00,유진,사진: 첨부.png
            2026-11-30 13:44:00,유진,사진
            """.write(to: orderedSource, atomically: true, encoding: .utf8)
        let orderedTranscript = try ChatTranscript.read(orderedSource, title: "회의")
        let newer = "첨부.png"
        let older = "명시된.png"
        for (runs, unmatched) in [
            ([[newer, photoNames[3], photoNames[2], older]], 2),
            ([[newer, photoNames[3], older]], 3),
            ([[newer, photoNames[3]], [photoNames[2], older]], 3),
            ([[newer, "빠진.png", photoNames[2], older]], 3),
            ([[older, photoNames[2], photoNames[3], newer]], 3)
        ] {
            try PhotoDownloadOrder(newestFirstRuns: runs).write(in: attachments)
            let export = try ChatExport.save(orderedTranscript, myName: nil, source: orderedSource, in: root, options: .init())
            try check(export.unmatchedCount == unmatched)
        }
    }

    static func testNumberedPhotoDownloadOrder() throws {
        let expected = (1...40).map {
            URL(fileURLWithPath: "/tmp/KakaoTalk_Photo_2026-11-30-17-30-16-\($0).jpg")
        }
        try check(PhotoDownloadOrder.selectionOrder(of: Set(expected)) == expected)
        try check(PhotoDownloadOrder.selectionOrder(of: Set(expected.filter { $0 != expected[5] })) == nil)
        let unrelated = URL(fileURLWithPath: "/tmp/KakaoTalk_Photo_2026-11-30-17-30-17-1.jpg")
        try check(PhotoDownloadOrder.selectionOrder(of: [expected[0], unrelated]) == nil)
    }

    private static func check(_ passed: Bool, _ message: String = "", line: UInt = #line) throws {
        if !passed { throw Failure("Line \(line) \(message)") }
    }

    private static func expectError(_ expected: TranscriptError, operation: () throws -> Void) throws {
        do {
            try operation()
        } catch let error as TranscriptError where error == expected {
            return
        }
        throw Failure("Expected \(expected)")
    }

    private struct Failure: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }
}
