import SwiftUI

struct ChatPicker: View {
    private struct LoadRequest: Equatable {
        var folder: ChatFolder.ID?
        var revision = 0
    }

    let kakao: KakaoTalk
    let pick: (String) -> Void
    let cancel: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReportAccessibilityAccess.self) private var accessibility
    @State private var folders: [ChatFolder] = []
    @State private var hasQuietFolder = false
    @State private var selectedFolder: ChatFolder.ID?
    @State private var rooms: [ChatNameOption] = []
    @State private var query = ""
    @State private var loading = true
    @State private var error: String?
    @State private var request = LoadRequest()

    private var palette: ArchivePalette { ArchivePalette(colorScheme) }
    private var visibleFolders: [ChatFolder] { hasQuietFolder ? folders + [.quiet] : folders }

    private var filteredRooms: [ChatNameOption] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? rooms : rooms.filter { $0.name.localizedStandardContains(term) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("실제 채팅방에서 고르기")
                    .font(.system(size: 24, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("취소", action: cancel)
                    .buttonStyle(ArchiveButtonStyle(kind: .quiet))
                    .keyboardShortcut(.cancelAction)
            }
            Text("선택한 채팅방 이름으로 입력란을 채워요.")
                .font(.callout)
                .foregroundStyle(palette.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if accessibility.allowed {
                roomList
            } else {
                ReportAccessibilityGuide(reason: "카카오톡의 채팅방 목록을 읽는 데 사용해요.")
            }
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(width: 548, height: 438)
        .foregroundStyle(palette.ink)
        .background(palette.canvas)
        .onChange(of: scenePhase) {
            if scenePhase == .active { accessibility.refresh() }
        }
        .task(id: accessibility.allowed ? request : nil) {
            guard accessibility.allowed else { return }
            let target = request
            rooms = []
            loading = true
            error = nil
            do {
                try await kakao.listRoomNames(in: target.folder) { available, selected, quietFolderAvailable in
                    guard request == target, !Task.isCancelled else { return }
                    folders = available
                    selectedFolder = selected
                    if let quietFolderAvailable { hasQuietFolder = quietFolderAvailable }
                } onBatch: { batch in
                    guard request == target, !Task.isCancelled else { return }
                    rooms.append(contentsOf: batch)
                }
                guard request == target, !Task.isCancelled else { return }
            } catch is CancellationError {
                return
            } catch {
                guard request == target, !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
            loading = false
        }
    }

    private var roomList: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !visibleFolders.isEmpty {
                folderStrip
            }
            HStack(spacing: 8) {
                TextField("채팅방 이름 검색", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("채팅방 이름 검색")
                Button("목록 새로고침", systemImage: "arrow.clockwise") {
                    load(selectedFolder ?? request.folder)
                }
                    .buttonStyle(ArchiveButtonStyle())
                    .labelStyle(.iconOnly)
                    .help("목록 새로고침")
                    .disabled(loading)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if filteredRooms.isEmpty {
                if loading {
                    ProgressView("채팅방을 불러오는 중…").controlSize(.small)
                } else if error == nil {
                    Text(query.isEmpty ? "표시할 채팅방이 없어요." : "검색에 맞는 채팅방이 없어요.")
                        .foregroundStyle(.secondary)
                }
            } else {
                List(filteredRooms) { room in
                    Button {
                        pick(room.name)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "bubble.left")
                                .foregroundStyle(palette.secondary)
                                .accessibilityHidden(true)
                            Text(room.name).lineLimit(1).help(room.name)
                            Spacer(minLength: 4)
                        }
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                if loading {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel("나머지 채팅방을 불러오는 중")
                }
            }
        }
    }

    private var folderStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(visibleFolders) { folder in
                    let highlighted = selectedFolder == folder.id
                    Button {
                        if !highlighted || error != nil { load(folder.id) }
                    } label: {
                        HStack(spacing: 5) {
                            if folder == .quiet {
                                Image(systemName: "bell.slash")
                                    .accessibilityHidden(true)
                            }
                            Text(folder.name)
                        }
                            .font(.callout.weight(highlighted ? .semibold : .medium))
                            .foregroundStyle(highlighted ? ArchivePalette.buttonInk : palette.ink)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                highlighted ? ArchivePalette.gold : palette.hover,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(folder.name)
                    .accessibilityAddTraits(highlighted ? .isSelected : [])
                }
            }
            .padding(.vertical, 1)
        }
        .scrollIndicators(.hidden)
        .accessibilityLabel("채팅방 폴더")
    }

    private func load(_ folder: ChatFolder.ID?) {
        rooms = []
        loading = true
        error = nil
        selectedFolder = folder
        request = LoadRequest(folder: folder, revision: request.revision + 1)
    }
}

struct ChatNumberPicker: View {
    let name: String
    let count: Int
    let pick: (Int) -> Void
    let cancel: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("열 채팅방 선택")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("취소", action: cancel)
                    .buttonStyle(ArchiveButtonStyle(kind: .quiet))
                    .keyboardShortcut(.cancelAction)
            }
            Text("‘\(name)’ 검색 결과가 \(count)개예요.")
                .fontWeight(.medium)
                .lineLimit(2)
            Text("카카오톡에서 같은 이름의 방이 보이는 순서대로 번호를 골라 주세요.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(52), spacing: 8), count: min(count, 6)),
                          alignment: .leading, spacing: 8) {
                    ForEach(0..<count, id: \.self) { index in
                        Button {
                            pick(index)
                        } label: {
                            Text("\(index + 1)").monospacedDigit().frame(width: 32)
                        }
                        .buttonStyle(ArchiveButtonStyle())
                        .controlSize(.large)
                        .accessibilityLabel("\(index + 1)번")
                    }
                }
                .padding(2)
            }
            .frame(height: min(216, CGFloat((count + 5) / 6) * 44))
        }
        .padding(22)
        .frame(width: 422)
        .foregroundStyle(ArchivePalette(colorScheme).ink)
        .background(ArchivePalette(colorScheme).canvas)
    }
}
