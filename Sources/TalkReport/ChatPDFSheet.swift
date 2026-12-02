import AppKit
import SwiftUI

struct ChatPDFSheet: View {
    private enum Phase {
        case ready
        case writing
        case saved(ChatExport.Result)
        case failed(String)

        var busy: Bool {
            if case .writing = self { return true }
            return false
        }
    }

    let transcript: ChatTranscript
    let source: URL
    let exportFolder: URL
    let defaultOwnName: String

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedOwnName: String?
    @State private var phase: Phase = .ready
    @State private var attachments = ChatExport.Options()

    init(transcript: ChatTranscript, source: URL, exportFolder: URL, ownName: String) {
        self.transcript = transcript
        self.source = source
        self.exportFolder = exportFolder
        self.defaultOwnName = ownName
        // The choice is seeded from Settings once, for this export only.
        self._selectedOwnName = State(initialValue: transcript.matchingParticipant(ownName))
    }

    var body: some View {
        let palette = ArchivePalette(colorScheme)
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 7) {
                Text("채팅 PDF 만들기")
                    .font(.system(size: 28, weight: .bold))
                    .tracking(-0.45)
                    .accessibilityAddTraits(.isHeader)
                Text(transcript.title)
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(transcript.title)
                Text("메시지 \(transcript.messageCount.formatted())개 · 참여자 \(transcript.participants.count.formatted())명")
                    .font(.callout)
                    .foregroundStyle(palette.secondary)
            }
            Rectangle().fill(palette.rule).frame(height: 1)

            if case .saved(let result) = phase {
                VStack(alignment: .leading, spacing: 7) {
                    Label("내보내기 완료", systemImage: "checkmark.circle")
                        .font(.headline)
                    Text(result.folder.lastPathComponent)
                        .foregroundStyle(palette.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(result.folder.path)
                    if attachments.includePhotos || attachments.includeFiles {
                        Text("사진 \(result.photoCount)개 · 파일 \(result.fileCount)개")
                            .font(.callout)
                            .foregroundStyle(palette.secondary)
                        if result.unmatchedCount > 0 {
                            Text("연결되지 않은 첨부 메시지 \(result.unmatchedCount)개는 PDF에 표시만 남겼어요.")
                                .font(.callout)
                                .foregroundStyle(palette.secondary)
                        }
                    }
                }
            } else {
                HStack(alignment: .top, spacing: 22) {
                    if !transcript.participants.isEmpty {
                        preview.frame(width: 251)
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        ownNameOptions
                        Rectangle().fill(palette.rule).frame(height: 1)
                        attachmentOptions
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .disabled(phase.busy)
            }

            if case .failed(let error) = phase {
                Label(error, systemImage: "exclamationmark.circle")
                    .foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Rectangle().fill(palette.rule).frame(height: 1)

            HStack(spacing: 8) {
                if case .writing = phase {
                    ProgressView("PDF를 만드는 중…").controlSize(.small)
                }
                Spacer(minLength: 0)
                if case .saved(let result) = phase {
                    Button("닫기", action: close)
                        .buttonStyle(ArchiveButtonStyle(kind: .quiet))
                        .keyboardShortcut(.cancelAction)
                    Button("폴더 열기", systemImage: "folder") { _ = NSWorkspace.shared.open(result.folder) }
                        .buttonStyle(ArchiveButtonStyle())
                    Button("PDF 열기", systemImage: "arrow.up.right.square") {
                        if result.hasAttachmentLinks {
                            openWindow(id: "chat-pdf", value: result.pdf)
                            close()
                        } else if NSWorkspace.shared.open(result.pdf) {
                            close()
                        }
                    }
                    .buttonStyle(ArchiveButtonStyle(kind: .primary))
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button("취소", action: close)
                        .buttonStyle(ArchiveButtonStyle(kind: .quiet))
                        .keyboardShortcut(.cancelAction)
                        .disabled(phase.busy)
                    Button("내보내기", action: save)
                        .buttonStyle(ArchiveButtonStyle(kind: .primary))
                        .keyboardShortcut(.defaultAction)
                        .disabled(phase.busy)
                }
            }
        }
        .padding(24)
        .frame(width: 584)
        .foregroundStyle(palette.ink)
        .background(palette.canvas)
        .interactiveDismissDisabled(phase.busy)
    }

    private var ownNameOptions: some View {
        let palette = ArchivePalette(colorScheme)
        return VStack(alignment: .leading, spacing: 7) {
            Text("본인 이름")
                .font(.headline)
            Picker("본인 이름", selection: $selectedOwnName) {
                Text("본인 표시 없음").tag(nil as String?)
                ForEach(transcript.participants, id: \.self) { name in
                    Text(name).tag(Optional(name))
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(maxWidth: .infinity, alignment: .leading)
            .disabled(transcript.participants.isEmpty)
            if !transcript.participants.isEmpty,
               selectedOwnName == nil, transcript.matchingParticipant(defaultOwnName) == nil {
                Text("기본 이름 ‘\(defaultOwnName)’을 이 대화에서 찾을 수 없어요. 본인 이름을 직접 선택해 주세요.")
                    .font(.callout)
                    .foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var attachmentOptions: some View {
        let palette = ArchivePalette(colorScheme)
        return VStack(alignment: .leading, spacing: 9) {
            Text("첨부 내보내기").font(.headline)
            HStack(spacing: 16) {
                Toggle("사진 포함", isOn: $attachments.includePhotos)
                Toggle("파일 포함", isOn: $attachments.includeFiles)
            }
            .toggleStyle(.checkbox)

            if attachments.includePhotos {
                Toggle("사진 파일명의 시각으로 연결", isOn: $attachments.matchPhotoTimes)
                    .toggleStyle(.checkbox)
                    .help("사진 파일명과 메시지의 발송 시각이 일치하고 후보가 하나로 정해질 때만 대화 위치에 넣어요.")
            }

            Text("기본 저장 폴더의 채팅방 이름 폴더에 PDF와 원본 TXT를 저장해요.")
                .font(.callout)
                .foregroundStyle(palette.secondary)
        }
    }

    private var preview: some View {
        let messages = transcript.entries.lazy.compactMap { entry -> ChatTranscript.Message? in
            if case .message(let message) = entry { return message }
            return nil
        }
        let snippets: [ChatTranscript.Message]
        if let selectedOwnName, let mine = messages.first(where: { $0.name == selectedOwnName }) {
            snippets = [messages.first(where: { $0.name != selectedOwnName }), mine].compactMap { $0 }
        } else {
            snippets = Array(messages.prefix(2))
        }
        return VStack(alignment: .leading, spacing: 8) {
            Text("미리보기")
                .font(.system(size: 11, weight: .semibold))
            if let first = snippets.first { bubble(first, isMine: first.name == selectedOwnName) }
            if snippets.count == 2 { bubble(snippets[1], isMine: snippets[1].name == selectedOwnName) }
        }
        .padding(16)
        .frame(minHeight: 174, alignment: .topLeading)
        .foregroundStyle(ArchivePalette.previewInk)
        .background(ArchivePalette.previewPaper, in: RoundedRectangle(cornerRadius: 8))
    }

    private func bubble(_ message: ChatTranscript.Message, isMine: Bool) -> some View {
        VStack(alignment: isMine ? .trailing : .leading, spacing: 3) {
            Text(message.name)
                .font(.system(size: 10, weight: .medium))
                .lineLimit(1)
            Text(message.text.isEmpty ? " " : message.text)
                .font(.system(size: 11))
                .lineLimit(2)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(isMine ? ArchivePalette.previewGold : .white, in: RoundedRectangle(cornerRadius: 6))
        }
        .frame(maxWidth: .infinity, alignment: isMine ? .trailing : .leading)
        .accessibilityElement(children: .combine)
        .accessibilityHint(isMine ? "오른쪽 노란 말풍선" : "왼쪽 말풍선")
    }

    private func close() { dismiss() }

    private func save() {
        guard !phase.busy else { return }
        let name = selectedOwnName
        let document = transcript
        let options = attachments
        let source = source
        let destination = exportFolder
        phase = .writing
        Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try ChatExport.save(document, myName: name, source: source, in: destination, options: options)
                }.value
                phase = .saved(result)
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }
}
