import AppUpdates
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct RoomBoard: View {
    private enum Sheet: Identifiable {
        case picker
        case searchResults(KakaoTalk.SearchResults, roomID: UUID, action: KakaoTalk.RoomAction)
        case pdf(ChatTranscript, source: URL)

        var id: String {
            switch self {
            case .picker: "picker"
            case .searchResults: "searchResults"
            case .pdf: "pdf"
            }
        }
    }

    private enum RoomActivity {
        case working(String)
        case opened
        case openedDrawer
        case exported
        case downloaded(KakaoDrawer.DownloadResult)
        case failed(String)
    }

    private struct ExportListRequest: Equatable {
        let folder: URL
        let revision: Int
    }

    private struct ExportListing {
        let folder: URL
        let transcripts: [SavedTranscript]
        let failed: Bool
    }

    @Binding var showingAdd: Bool
    let ownName: String
    let showSettings: () -> Void
    let updateWorkInProgress: (Bool) -> Void
    @AppStorage("chatExportFolder") private var storedExportFolder = ""
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReportAccessibilityAccess.self) private var accessibility
    @FocusState private var nameFocused: Bool
    @State private var rooms: [SavedRoom] = []
    @State private var selection: UUID?
    @State private var editingRoomID: UUID?
    @State private var draft = ""
    @State private var addError: String?
    @State private var running = false
    @State private var activity: RoomActivity?
    @State private var activityRoom: UUID?
    @State private var sheet: Sheet?
    @State private var pendingNumberSearch: KakaoTalk.SearchResults?
    @State private var readingTranscript = false
    @State private var fileQuery = ""
    @State private var transcriptError: String?
    @State private var exportListRevision = 0
    @State private var exportListing: ExportListing?
    @State private var exportListLoading = false
    @State private var exportsByRoom: [UUID: [SavedTranscript]] = [:]
    @State private var kakao = KakaoTalk()

    private var palette: ArchivePalette { ArchivePalette(colorScheme) }

    private var busy: Bool { running || readingTranscript }

    private var selectedRoom: SavedRoom? { rooms.first { $0.id == selection } }
    private var cleanedDraft: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var exportFolder: URL {
        storedExportFolder.isEmpty ? .downloadsDirectory : URL(fileURLWithPath: storedExportFolder, isDirectory: true)
    }
    private var exportListRequest: ExportListRequest {
        ExportListRequest(folder: exportFolder, revision: exportListRevision)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 226)
            Rectangle().fill(palette.rule).frame(width: 1)
            Group {
                if showingAdd && !running {
                    ScrollView {
                        addPane
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(30)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        mainPane.padding(.horizontal, 30).padding(.vertical, 24)
                        Rectangle().fill(palette.rule).frame(height: 1)
                        ScrollView {
                            savedTranscriptsPane
                                .padding(.horizontal, 30)
                                .padding(.top, 20)
                                .padding(.bottom, 22)
                        }
                        .id(selection)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .foregroundStyle(palette.ink)
            .padding(.top, 22)
            .background { palette.canvas.ignoresSafeArea() }
        }
        .tint(palette.selectionIcon)
        .onAppear {
            accessibility.refresh()
            rooms = SavedRoom.restore()
            if let selection, !rooms.contains(where: { $0.id == selection }) {
                self.selection = nil
            }
            indexRoomExports()
        }
        .onChange(of: selection) { fileQuery = "" }
        .onChange(of: storedExportFolder) { fileQuery = "" }
        .onChange(of: scenePhase) {
            if scenePhase == .active {
                accessibility.refresh()
                refreshExportList()
            }
        }
        .task(id: exportListRequest) { await reloadExportList(exportListRequest) }
        .onChange(of: busy || sheet != nil, initial: true) { _, working in
            updateWorkInProgress(working)
        }
        .onChange(of: showingAdd, initial: true) {
            if showingAdd {
                nameFocused = true
            } else {
                editingRoomID = nil
                draft = ""
                addError = nil
            }
        }
        .sheet(item: $sheet, onDismiss: {
            if let pendingNumberSearch {
                kakao.finishSearch(pendingNumberSearch)
                self.pendingNumberSearch = nil
            }
            if showingAdd { nameFocused = true }
        }) { sheet in
            switch sheet {
            case .picker:
                ChatPicker(kakao: kakao) { name in
                    draft = name
                    addError = nil
                    self.sheet = nil
                } cancel: {
                    self.sheet = nil
                }
                .productInterfaceScale()
            case let .searchResults(search, roomID, action):
                ChatNumberPicker(name: search.name, count: search.count) { index in
                    pendingNumberSearch = nil
                    self.sheet = nil
                    run(roomID: roomID, action: action, index: index) { search }
                } cancel: {
                    self.sheet = nil
                }
                .productInterfaceScale()
            case let .pdf(transcript, source):
                ChatPDFSheet(transcript: transcript, source: source, exportFolder: exportFolder, ownName: ownName)
                    .productInterfaceScale()
            }
        }
        .alert("TXT 파일을 열 수 없어요", isPresented: Binding(
            get: { transcriptError != nil },
            set: { if !$0 { transcriptError = nil } }
        )) {
            Button("확인", role: .cancel) { transcriptError = nil }
        } message: {
            Text(transcriptError ?? "")
        }
    }

    private var sidebar: some View {
        let allSelected = selection == nil && !showingAdd
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "text.bubble.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(ArchivePalette.buttonInk)
                    .frame(width: 34, height: 34)
                    .background(ArchivePalette.gold, in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
                Text("Talk Report")
                    .lineLimit(1)
                    .fixedSize()
                    .font(.system(size: 20, weight: .semibold))
                    .tracking(-0.45)
                    .foregroundStyle(palette.ink)
                Spacer(minLength: 0)
                ProductSettingsButton("Talk Report", action: showSettings)
                    .buttonStyle(.plain)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(palette.secondary)
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 22)

            Button {
                selection = nil
                showingAdd = false
            } label: {
                HStack(spacing: 11) {
                    Image(systemName: "tray.full")
                        .frame(width: 18)
                        .foregroundStyle(allSelected ? palette.selectionIcon : palette.secondary)
                        .accessibilityHidden(true)
                    Text("전체 채팅방")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 11)
                .frame(height: 39)
                .foregroundStyle(palette.ink)
                .background(allSelected ? palette.railSelection : .clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(allSelected ? .isSelected : [])
            .disabled(busy)
            .padding(.horizontal, 12)

            HStack {
                Text("등록한 채팅방")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.secondary)
                Spacer()
                Button {
                    beginNameEdit()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.ink)
                        .frame(width: 25, height: 25)
                        .background(palette.railSelection, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help("채팅방 추가")
                .accessibilityLabel("채팅방 추가")
                .disabled(busy)
            }
            .padding(.horizontal, 19)
            .padding(.top, 18)
            .padding(.bottom, 6)

            List(rooms, selection: Binding(
                get: { selection },
                set: { roomID in
                    if let roomID {
                        selection = roomID
                        showingAdd = false
                    }
                }
            )) { room in
                sidebarRow(room)
                    .tag(room.id)
                    .listRowBackground(Color.clear)
                    .contextMenu {
                        Button("이름 수정") { beginNameEdit(room) }
                        Button("등록 목록에서 제거", role: .destructive) { remove(room.id) }
                    }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .disabled(busy)

            exportFolderBar
        }
        .tint(palette.selectionIcon)
        .padding(.top, 22)
        .background { palette.rail.ignoresSafeArea() }
    }

    private func sidebarRow(_ room: SavedRoom) -> some View {
        let selected = selection == room.id && !showingAdd
        let timeStyle = Date.FormatStyle.dateTime.month(.twoDigits).day(.twoDigits).hour().minute()
        return HStack(spacing: 9) {
            Image(systemName: selected ? "bubble.left.fill" : "bubble.left")
                .frame(width: 17)
                .foregroundStyle(selected ? palette.selectionIcon : palette.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(room.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.ink)
                    .truncationMode(.middle)
                if let date = room.lastExportedAt {
                    Text(date, format: timeStyle)
                        .monospacedDigit()
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondary)
                        .accessibilityLabel("마지막 내보내기 \(date.formatted())")
                } else {
                    Text("내보낸 기록 없음")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondary)
                }
            }
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 5)
        .help(room.name)
    }

    private var mainPane: some View {
        let room = selectedRoom
        let title = room?.name ?? "대화 보관함"
        return VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 18) {
                    roomHeading(title, room: room)
                    Spacer(minLength: 0)
                    workspaceActions(room)
                }
                VStack(alignment: .leading, spacing: 14) {
                    roomHeading(title, room: room)
                    workspaceActions(room)
                }
            }

            if !accessibility.allowed {
                permissionGuide
            }
            if activityRoom == room?.id, let activity {
                activityView(activity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func roomHeading(_ title: String, room: SavedRoom?) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            paneHeader(title)
            if let room {
                if let date = room.lastExportedAt {
                    Text("최근 저장 · \(date.formatted(date: .abbreviated, time: .shortened))")
                        .font(.callout)
                        .foregroundStyle(palette.secondary)
                }
            } else {
                Text("등록한 채팅방 \(rooms.count.formatted())개")
                    .font(.callout)
                    .foregroundStyle(palette.secondary)
            }
        }
        .frame(minWidth: 150, alignment: .leading)
    }

    @ViewBuilder
    private func workspaceActions(_ room: SavedRoom?) -> some View {
        if let room {
            HStack(spacing: 8) {
                Button("채팅방 열기", systemImage: "arrow.up.right.square") {
                    run(roomID: room.id, action: .open) { try await kakao.searchRooms(named: room.name) }
                }
                .buttonStyle(ArchiveButtonStyle())
                Menu {
                    Button("사진·동영상 열기", systemImage: "photo.on.rectangle") {
                        run(roomID: room.id, action: .drawer(.media)) { try await kakao.searchRooms(named: room.name) }
                    }
                    Button("파일 열기", systemImage: "doc") {
                        run(roomID: room.id, action: .drawer(.files)) { try await kakao.searchRooms(named: room.name) }
                    }
                    Divider()
                    Button("사진·동영상 모두 다운로드", systemImage: "arrow.down.to.line") {
                        run(roomID: room.id, action: .download(.media, parent: exportFolder)) { try await kakao.searchRooms(named: room.name) }
                    }
                    Button("파일 모두 다운로드", systemImage: "arrow.down.to.line") {
                        run(roomID: room.id, action: .download(.files, parent: exportFolder)) { try await kakao.searchRooms(named: room.name) }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Label("첨부 서랍", systemImage: "tray")
                        Image(systemName: "chevron.down")
                            .imageScale(.small)
                            .accessibilityHidden(true)
                    }
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(ArchiveButtonStyle())
                Button("TXT 저장", systemImage: "arrow.down.document") {
                    run(roomID: room.id, action: .export(exportFolder)) { try await kakao.searchRooms(named: room.name) }
                }
                .buttonStyle(ArchiveButtonStyle(kind: .primary))
            }
            .fixedSize()
            .disabled(busy || !accessibility.allowed)
        } else {
            Button("TXT 열기…", systemImage: "arrow.up.document", action: chooseTranscript)
                .buttonStyle(ArchiveButtonStyle(kind: .primary))
                .help("TXT로 PDF 만들기")
                .disabled(busy)
        }
    }

    private var savedTranscriptsPane: some View {
        let listing = exportListing?.folder == exportFolder ? exportListing : nil
        let scopedRoomID = selectedRoom?.id
        let transcripts: [SavedTranscript] = if let listing {
            if let scopedRoomID { exportsByRoom[scopedRoomID] ?? [] } else { listing.transcripts }
        } else { [] }

        let query = fileQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = query.isEmpty ? transcripts : transcripts.filter {
            $0.title.localizedStandardContains(query) || $0.url.lastPathComponent.localizedStandardContains(query)
        }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                Text("저장한 대화")
                    .font(.system(size: 19, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                if !transcripts.isEmpty {
                    Text("\(matches.count.formatted())개")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.secondary)
                }
                Spacer()
                if transcripts.count > 1 || !fileQuery.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").accessibilityHidden(true)
                        TextField("대화 파일 찾기", text: $fileQuery,
                                  prompt: Text("대화 파일 찾기").foregroundStyle(palette.secondary))
                            .textFieldStyle(.plain)
                            .foregroundStyle(palette.ink)
                        if !fileQuery.isEmpty {
                            Button("검색 지우기", systemImage: "xmark.circle.fill") { fileQuery = "" }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.plain)
                        }
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondary)
                    .padding(.horizontal, 9)
                    .frame(maxWidth: 165, minHeight: 32)
                    .background(palette.hover, in: RoundedRectangle(cornerRadius: 7))
                }
                if exportListLoading || readingTranscript {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel(readingTranscript ? "대화 파일 읽는 중" : "저장한 대화 확인 중")
                }
                Button("저장한 대화 새로고침", systemImage: "arrow.clockwise", action: refreshExportList)
                    .labelStyle(.iconOnly)
                    .buttonStyle(ArchiveButtonStyle())
                    .help("저장한 대화 새로고침")
                    .disabled(exportListLoading)
            }
            if !matches.isEmpty {
                VStack(spacing: 0) {
                    HStack(spacing: 14) {
                        Text("대화 파일").frame(maxWidth: .infinity, alignment: .leading)
                        Text("저장 시각").frame(width: ArchiveFileRow.dateWidth, alignment: .leading)
                        Text("파일 작업").frame(width: ArchiveFileRow.actionsWidth, alignment: .trailing)
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 10)
                    .background(palette.hover, in: RoundedRectangle(cornerRadius: 6))

                    LazyVStack(spacing: 0) {
                        ForEach(matches) { transcript in
                            ArchiveFileRow(transcript: transcript, busy: busy) {
                                preparePDF(from: transcript.url, title: transcript.title)
                            }
                        }
                    }
                }
            } else if !transcripts.isEmpty {
                Label("일치하는 대화 파일이 없어요.", systemImage: "magnifyingglass")
                    .foregroundStyle(palette.secondary)
                    .padding(.vertical, 20)
            } else if listing?.failed == true {
                Label("기본 저장 폴더를 읽을 수 없어요. 왼쪽 아래에서 폴더를 확인해 주세요.",
                      systemImage: "exclamationmark.circle")
                    .foregroundStyle(palette.secondary)
                    .padding(.vertical, 14)
            } else if listing != nil && !exportListLoading {
                emptyArchive(forRoom: scopedRoomID != nil)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func emptyArchive(forRoom: Bool) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Image(systemName: "tray.2.fill")
                .font(.system(size: 30, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(palette.selectionIcon)
                .padding(.bottom, 5)
                .accessibilityHidden(true)
            Text("아직 저장된 대화가 없어요")
                .font(.system(size: 16, weight: .semibold))
            Text(forRoom ? "위의 TXT 저장으로 이 채팅방의 대화를 내보낼 수 있어요."
                 : "채팅방을 등록해 대화를 저장하거나, 받은 TXT를 열어 PDF로 만들 수 있어요.")
                .foregroundStyle(palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !forRoom {
                Button("채팅방 추가", systemImage: "plus") { beginNameEdit() }
                    .buttonStyle(ArchiveButtonStyle())
                    .disabled(busy)
                    .padding(.top, 3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(23)
        .background(palette.hover, in: RoundedRectangle(cornerRadius: 12))
    }

    private func refreshExportList() { exportListRevision += 1 }

    private func reloadExportList(_ request: ExportListRequest) async {
        exportListLoading = true
        defer {
            if request == exportListRequest, !Task.isCancelled { exportListLoading = false }
        }
        let scan = Task.detached(priority: .utility) { try SavedTranscript.list(in: request.folder) }
        let result = await withTaskCancellationHandler {
            await scan.result
        } onCancel: {
            scan.cancel()
        }
        guard request == exportListRequest, !Task.isCancelled else { return }
        switch result {
        case .success(let transcripts):
            exportListing = ExportListing(folder: request.folder, transcripts: transcripts, failed: false)
            indexRoomExports()
        case .failure:
            exportListing = ExportListing(folder: request.folder, transcripts: [], failed: true)
        }
    }

    private func indexRoomExports() {
        guard let listing = exportListing, listing.folder == exportFolder, !listing.failed else {
            exportsByRoom = [:]
            return
        }
        exportsByRoom = SavedRoom.group(listing.transcripts, by: rooms)
        var datesChanged = false
        for index in rooms.indices {
            let room = rooms[index]
            if let date = exportsByRoom[room.id]?.first?.savedAt, date > (room.lastExportedAt ?? .distantPast) {
                rooms[index].recordExport(at: date)
                datesChanged = true
            }
        }
        if datesChanged { SavedRoom.store(rooms) }
    }

    private func paneHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 34, weight: .bold))
            .tracking(-0.55)
            .accessibilityAddTraits(.isHeader)
            .lineLimit(2)
            .truncationMode(.middle)
            .help(title)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var exportFolderBar: some View {
        let path = exportFolder.path(percentEncoded: false)
        return VStack(spacing: 0) {
            Rectangle().fill(palette.rule).frame(height: 1)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("기본 저장 폴더")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.secondary)
                    Spacer()
                    Button("변경…", action: chooseExportFolder)
                        .font(.caption)
                        .buttonStyle(.plain)
                        .foregroundStyle(palette.ink)
                }
                Button {
                    NSWorkspace.shared.open(exportFolder)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "folder.fill").foregroundStyle(ArchivePalette.gold)
                        Text(exportFolder.lastPathComponent)
                            .lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right").font(.caption)
                    }
                    .font(.system(size: 13, weight: .medium))
                    .padding(9)
                    .foregroundStyle(palette.ink)
                    .background(palette.railSelection, in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .help("Finder에서 보기 · " + path)
                .accessibilityLabel("기본 저장 폴더를 Finder에서 보기")
                .accessibilityValue(path)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .disabled(busy)
        }
    }

    private func chooseExportFolder() {
        guard !busy, sheet == nil else { return }
        ReportExportFolder.choose(current: exportFolder) { storedExportFolder = $0.path(percentEncoded: false) }
    }

    private func chooseTranscript() {
        guard !busy, sheet == nil, let window = NSApp.keyWindow, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.title = "대화 TXT 선택"
        panel.prompt = "선택"
        panel.allowedContentTypes = [.plainText]
        panel.directoryURL = exportFolder
        panel.beginSheetModal(for: window) { response in
            if response == .OK, let url = panel.url { preparePDF(from: url) }
        }
    }

    private func preparePDF(from source: URL, title: String? = nil) {
        guard !busy, sheet == nil else { return }
        readingTranscript = true
        Task {
            defer { readingTranscript = false }
            do {
                let transcript = try await Task.detached(priority: .userInitiated) {
                    try ChatTranscript.read(source, title: title)
                }.value
                sheet = .pdf(transcript, source: source)
            } catch {
                transcriptError = error.localizedDescription
            }
        }
    }

    private var addPane: some View {
        VStack(alignment: .leading, spacing: 16) {
            paneHeader(editingRoomID == nil ? "채팅방 추가" : "이름 수정")

            VStack(alignment: .leading, spacing: 7) {
                Text("채팅방 이름").font(.system(size: 13, weight: .semibold))
                TextField("카카오톡에 표시된 이름", text: $draft)
                    .accessibilityLabel("채팅방 이름")
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                    .focused($nameFocused)
                    .onSubmit(saveName)
                    .onChange(of: draft) { addError = nil }
                if let addError {
                    Label(addError, systemImage: "exclamationmark.circle")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if accessibility.allowed {
                    Button("실제 채팅방에서 고르기", systemImage: "list.bullet") { sheet = .picker }
                        .buttonStyle(ArchiveButtonStyle())
                        .padding(.top, 4)
                } else {
                    permissionGuide.padding(.top, 4)
                }
            }
            .frame(maxWidth: 440, alignment: .leading)

            HStack(spacing: 8) {
                Button(editingRoomID == nil ? "추가" : "저장", action: saveName)
                    .buttonStyle(ArchiveButtonStyle(kind: .primary))
                    .disabled(cleanedDraft.isEmpty)
                Button("취소") { showingAdd = false }
                    .buttonStyle(ArchiveButtonStyle(kind: .quiet))
                    .keyboardShortcut(.cancelAction)
            }
        }
        .disabled(busy)
    }

    private var permissionGuide: some View {
        ReportAccessibilityGuide(reason: "카카오톡에서 채팅방을 찾고 대화와 첨부를 저장할 때 사용해요. TXT 파일을 직접 열어 PDF를 만들 수도 있어요.")
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.hover, in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func activityView(_ activity: RoomActivity) -> some View {
        switch activity {
        case .working(let message):
            ProgressView(message).controlSize(.small)
        case .opened:
            Label("카카오톡에서 채팅방을 열었어요.", systemImage: "checkmark.circle")
                .foregroundStyle(.secondary)
        case .openedDrawer:
            Label("카카오톡에서 첨부 서랍을 열었어요.", systemImage: "checkmark.circle")
                .foregroundStyle(.secondary)
        case .failed(let error):
            Label(error, systemImage: "exclamationmark.circle")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .downloaded(let result):
            let skipped = result.skipped > 0 ? " · 만료 표시 \(result.skipped)개 건너뜀" : ""
            VStack(alignment: .leading, spacing: 6) {
                Label("다운로드 \(result.saved)개 완료 · 저장 실패 \(result.failed)개" + skipped, systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
                if let folder = result.folder {
                    Button("채팅방 폴더 열기 · \(result.organized)개", systemImage: "folder") {
                        _ = NSWorkspace.shared.open(folder)
                    }
                    .buttonStyle(ArchiveButtonStyle())
                }
            }
        case .exported:
            Label("TXT 저장 완료", systemImage: "checkmark.circle.fill")
                .font(.callout.weight(.semibold))
                .foregroundStyle(palette.ink)
        }
    }

    private func beginNameEdit(_ room: SavedRoom? = nil) {
        editingRoomID = room?.id
        draft = room?.name ?? ""
        addError = nil
        showingAdd = true
        nameFocused = true
    }

    private func saveName() {
        let name = cleanedDraft
        guard !name.isEmpty else { return }
        if rooms.contains(where: { $0.name == name && $0.id != editingRoomID }) {
            addError = "이미 등록한 이름이에요."
            return
        }
        let room: SavedRoom
        if let index = rooms.firstIndex(where: { $0.id == editingRoomID }) {
            rooms[index].name = name
            room = rooms.remove(at: index)
        } else {
            room = SavedRoom(name: name)
        }
        rooms.insert(room, at: 0)
        selection = room.id
        SavedRoom.store(rooms)
        indexRoomExports()
        activity = nil
        activityRoom = nil
        showingAdd = false
    }

    private func markRecent(_ roomID: UUID, exportedAt date: Date?) {
        guard let index = rooms.firstIndex(where: { $0.id == roomID }) else { return }
        var room = rooms.remove(at: index)
        room.recordExport(at: date)
        rooms.insert(room, at: 0)
        SavedRoom.store(rooms)
    }

    private func repairSavedRoom(_ roomID: UUID, name: String) -> UUID {
        guard let index = rooms.firstIndex(where: { $0.id == roomID }), rooms[index].name != name else { return roomID }
        let resolvedID: UUID
        if let duplicate = rooms.firstIndex(where: { $0.name == name }) {
            let previousDate = rooms[index].lastExportedAt
            rooms[duplicate].recordExport(at: previousDate)
            resolvedID = rooms[duplicate].id
            rooms.remove(at: index)
        } else {
            rooms[index].name = name
            resolvedID = roomID
        }
        if selection == roomID { selection = resolvedID }
        SavedRoom.store(rooms)
        indexRoomExports()
        return resolvedID
    }

    private func remove(_ roomID: UUID) {
        rooms.removeAll { $0.id == roomID }
        SavedRoom.store(rooms)
        indexRoomExports()
        if selection == roomID { selection = nil }
        if editingRoomID == roomID { showingAdd = false }
        if activityRoom == roomID {
            activityRoom = nil
            activity = nil
        }
    }

    private func run(
        roomID: UUID, action: KakaoTalk.RoomAction, index: Int? = nil,
        search: @escaping @MainActor () async throws -> KakaoTalk.SearchResults
    ) {
        guard !busy else { return }
        running = true
        activityRoom = roomID
        activity = .working(index == nil ? "카카오톡에서 채팅방을 찾는 중…" : "선택한 채팅방을 여는 중…")
        Task {
            defer { running = false; accessibility.refresh() }
            do {
                let results = try await search()
                let resolvedID = repairSavedRoom(roomID, name: results.name)
                activityRoom = resolvedID
                if index == nil && results.count > 1 {
                    activity = nil
                    pendingNumberSearch = results
                    NSApp.activate()
                    sheet = .searchResults(results, roomID: resolvedID, action: action)
                    return
                }
                switch action {
                case .export: activity = .working("TXT 파일을 저장하는 중…")
                case .drawer: activity = .working("채팅방 서랍을 여는 중…")
                case .download: activity = .working("카카오톡에서 첨부 항목을 확인하고 다운로드하는 중…")
                case .open: break
                }
                let outcome = try await kakao.openRoom(in: results, at: index ?? 0, action: action)
                switch outcome {
                case .exported(let file):
                    let date = TranscriptFilename(stem: file.deletingPathExtension().lastPathComponent)?.date ?? .now
                    markRecent(resolvedID, exportedAt: date)
                    activity = .exported
                    refreshExportList()
                    NSApp.activate()
                case .drawer:
                    markRecent(resolvedID, exportedAt: nil)
                    activity = .openedDrawer
                case .opened:
                    markRecent(resolvedID, exportedAt: nil)
                    activity = .opened
                case .downloaded(let result):
                    markRecent(resolvedID, exportedAt: nil)
                    activity = .downloaded(result)
                }
            } catch {
                activity = .failed(error.localizedDescription)
                NSApp.activate()
            }
        }
    }
}
