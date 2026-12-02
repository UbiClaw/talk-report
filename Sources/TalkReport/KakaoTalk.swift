import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum ChatFolder: Hashable, Identifiable, Sendable {
    case tab(name: String, occurrence: Int)
    case quiet

    var id: Self { self }
    var name: String {
        switch self {
        case .tab(let name, _): name
        case .quiet: "조용한 채팅방"
        }
    }
}

struct ChatNameOption: Identifiable, Sendable {
    let id = UUID()
    let name: String
}

enum KakaoError: LocalizedError {
    case permission, unavailable, chatListUnavailable, searchUnavailable, noMatch, openFailed
    case searchChanged, folderUnavailable
    case systemBusy, interactionFailed, settingsUnavailable, exportUnavailable, savePanelUnavailable
    case exportFolderUnavailable, exportLocationUnverified, exportWriteFailed, drawerUnavailable
    case drawerDownloadUnavailable, drawerDownloadUnconfirmed, drawerEmpty

    var errorDescription: String? {
        switch self {
        case .permission: "시스템 설정의 손쉬운 사용에서 Talk Report를 허용해 주세요."
        case .unavailable: "이 Mac에서 카카오톡을 열 수 없어요."
        case .chatListUnavailable: "카카오톡의 채팅 목록 창을 찾을 수 없어요. 카카오톡이 로그인된 상태인지 확인해 주세요."
        case .searchUnavailable: "카카오톡 채팅 목록의 검색창을 열 수 없어요."
        case .noMatch: "정확히 일치하는 채팅방이 없어요. 카카오톡에 표시된 이름을 확인해 주세요."
        case .searchChanged: "카카오톡 검색 결과가 바뀌었어요. 채팅방을 다시 찾아 주세요."
        case .folderUnavailable: "카카오톡에서 채팅방 폴더를 열 수 없어요."
        case .openFailed: "카카오톡에서 채팅방이 열렸는지 확인할 수 없어요."
        case .systemBusy: "카카오톡에서 열려 있는 설정이나 저장 창을 닫고 다시 시도해 주세요."
        case .interactionFailed: "카카오톡의 메뉴를 열 수 없어요. 카카오톡 창을 가리는 창이 있는지 확인해 주세요."
        case .settingsUnavailable: "채팅방 설정을 찾을 수 없어요."
        case .exportUnavailable: "이 채팅방에서 텍스트 저장 버튼을 찾을 수 없어요."
        case .savePanelUnavailable: "카카오톡에서 텍스트 저장 창이 열렸는지 확인할 수 없어요."
        case .exportFolderUnavailable: "기본 저장 폴더에 접근할 수 없어요. 저장 폴더를 다시 선택해 주세요."
        case .exportLocationUnverified: "카카오톡 저장 창에서 기본 폴더를 확인할 수 없어요."
        case .exportWriteFailed: "TXT 저장을 완료했는지 확인할 수 없어요. 카카오톡 저장 창과 기본 폴더를 확인해 주세요."
        case .drawerUnavailable: "채팅방 메뉴에서 채팅방 서랍을 열어 주세요."
        case .drawerDownloadUnavailable: "채팅방 서랍의 선택 상태를 확인할 수 없어요. 카카오톡 창을 가리지 않은 상태에서 다시 시도해 주세요."
        case .drawerDownloadUnconfirmed: "카카오톡의 다운로드 결과를 확인하지 못했어요. 카카오톡의 저장 창과 다운로드 폴더를 확인해 주세요."
        case .drawerEmpty: "이 서랍에는 다운로드할 항목이 없어요."
        }
    }
}

@MainActor
final class KakaoTalk {
    enum RoomAction {
        case open
        case export(URL)
        case drawer(DrawerTab)
        case download(DrawerTab, parent: URL? = nil)
    }

    enum RoomResult {
        case opened
        case drawer
        case exported(URL)
        case downloaded(KakaoDrawer.DownloadResult)
    }

    enum DrawerTab {
        case media
        case files

        fileprivate var labels: Set<String> {
            switch self {
            case .media: ["사진/동영상", "사진 / 동영상", "Photos/Videos", "Photos & Videos"]
            case .files: ["파일", "Files"]
            }
        }
    }

    private static let bundleID = "com.kakao.KakaoTalkMac"
    private static let searchLabels: Set<String> = ["채팅방 이름, 참여자 검색", "Search chat rooms and members"]
    private static let chatsLabels: Set<String> = ["채팅", "Chats"]
    private nonisolated static let chatsSidebarLabels: Set<String> = ["채팅 (⌘2)", "Chats (⌘2)", "Chat (⌘2)"]
    private nonisolated static let quietFolderLabels: Set<String> = [
        "조용한 채팅방", "Quiet Chats", "Quiet Chat Rooms", "Quiet Chatrooms"
    ]
    private static let openQuietFolderLabels: Set<String> = [
        "조용한 채팅방 열기", "Open Quiet Chats", "Open Quiet Chat Rooms", "Open Quiet Chatrooms"
    ]
    private static let drawerLabels: Set<String> = ["채팅방 서랍", "Chat Room Drawer", "Chat Drawer"]
    private static let settingsLabels: Set<String> = ["채팅방 설정", "Chat Room Settings", "Chatroom Settings"]
    private static let contentLabels: Set<String> = ["대화 내용 관리", "Manage Chat History", "Manage Chat Content"]
    private static let explicitSaveLabels: Set<String> = ["텍스트 파일로 저장", "Save as Text File", "Save as Text"]
    private static let saveSectionLabels: Set<String> = ["대화 내용 저장", "Save Chat History", "Save Chat Content"]
    private var openedSettings: AXNode?
    private var roomListTask: Task<Void, Error>?
    private var roomListRevision = 0

    static var isAllowed: Bool { AXIsProcessTrusted() }

    static func openPermissionSettings(requestAccess: Bool) {
        if requestAccess && !isAllowed {
            let prompt = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(prompt)
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func listRoomNames(
        in folder: ChatFolder.ID?,
        onFolders: @escaping ([ChatFolder], ChatFolder.ID?, Bool?) -> Void,
        onBatch: @escaping ([ChatNameOption]) -> Void
    ) async throws {
        roomListRevision += 1
        let revision = roomListRevision
        let previous = roomListTask
        previous?.cancel()
        let task = Task {
            // Let the last request close any temporary quiet-chat window before changing folders.
            if let previous { _ = await previous.result }
            try Task.checkCancellation()
            try await loadRoomNames(in: folder, onFolders: onFolders, onBatch: onBatch)
        }
        roomListTask = task
        defer { if revision == roomListRevision { roomListTask = nil } }
        try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func loadRoomNames(
        in requestedFolder: ChatFolder.ID?,
        onFolders: ([ChatFolder], ChatFolder.ID?, Bool?) -> Void,
        onBatch: ([ChatNameOption]) -> Void
    ) async throws {
        guard Self.isAllowed else { throw KakaoError.permission }
        let (app, root) = try await connect()
        defer { if app.isActive, !Task.isCancelled { NSApp?.activate() } }
        try await closePreviousSettings(in: root)
        try checkForBlockingWindow(in: root)
        let window = try await revealChatWindow(in: root, app: app)
        if searchField(in: window) != nil {
            try await setSearchVisibility(false, in: window, app: app)
            // The unfiltered table can arrive after the search field disappears.
            try await Task.sleep(for: .milliseconds(350))
        }
        let strip = folderStrip(in: window)
        let tabs = strip?.controls.map(\.folder) ?? []
        let selected = strip.flatMap { strip in
            strip.controls.first { $0.folder == requestedFolder } ?? strip.controls.first
        }
        let isAllChats = selected?.folder == tabs.first
        onFolders(tabs, requestedFolder == .quiet ? .quiet : selected?.folder, nil)
        if let strip, let selected {
            try await selectFolder(selected.node, in: strip.scrollArea, window: window, app: app)
        }
        guard let table = try await waitFor({ Self.chatTable(in: window) }) else {
            if strip != nil {
                onFolders(tabs, selected?.folder, isAllChats ? false : nil)
                NSApp?.activate()
                return
            }
            throw KakaoError.chatListUnavailable
        }
        let entry = quietFolderEntry(in: table)
        // Filtered tabs may omit the row even when it exists in All.
        let hasQuietFolder: Bool? = entry != nil ? true : (isAllChats ? false : nil)
        if requestedFolder == .quiet, let entry {
            onFolders(tabs, .quiet, true)
            let folder = try await revealQuietFolder(at: entry.row, cell: entry.cell, in: table, root: root)
            defer { if folder.openedHere { closeWindow(folder.window, in: root) } }
            try await streamRoomNames(pid: app.processIdentifier, source: .quiet, onBatch: onBatch)
        } else {
            onFolders(tabs, selected?.folder, hasQuietFolder)
            try await streamRoomNames(pid: app.processIdentifier, source: .tab(excluding: entry?.index), onBatch: onBatch)
        }
    }

    private func streamRoomNames(
        pid: pid_t, source: CatalogSource, onBatch: ([ChatNameOption]) -> Void
    ) async throws {
        try Task.checkCancellation()
        NSApp?.activate()
        for try await batch in Self.readCatalog(pid: pid, source: source) {
            onBatch(batch)
        }
    }

    private struct FolderStrip {
        let scrollArea: AXNode
        let controls: [(folder: ChatFolder, node: AXNode)]
    }

    private func folderStrip(in window: AXNode) -> FolderStrip? {
        for area in window.children where area.role == "AXScrollArea" {
            guard let outer = area.children.first(where: { $0.role == "AXList" }),
                  let list = outer.children.first(where: { $0.role == "AXList" }) else { continue }
            var seen: [String: Int] = [:]
            let controls = list.children.compactMap { group -> (folder: ChatFolder, node: AXNode)? in
                guard group.role == "AXGroup",
                      let label = group.children.first(where: { $0.role == "AXStaticText" }),
                      let value = label.valueString, let fallback = folderName(from: value) else { return nil }
                let text = label.displayedText
                let name = text == value ? fallback : (text ?? fallback)
                let occurrence = seen[name, default: 0]
                seen[name] = occurrence + 1
                return (ChatFolder.tab(name: name, occurrence: occurrence), group)
            }
            if !controls.isEmpty { return FolderStrip(scrollArea: area, controls: controls) }
        }
        return nil
    }

    private func folderName(from label: String) -> String? {
        for suffix in [" 폴더", " folder"] {
            guard let marker = label.range(of: suffix, options: [.backwards, .caseInsensitive]) else { continue }
            let remainder = label[marker.upperBound...]
            let name = label[..<marker.lowerBound]
            if !name.isEmpty, remainder.isEmpty || remainder.hasPrefix(",") { return String(name) }
        }
        return nil
    }

    private func selectFolder(
        _ control: AXNode, in area: AXNode, window: AXNode, app: NSRunningApplication
    ) async throws {
        // Off-screen groups keep their content coordinates even when clipped.
        if let bar: AXUIElement = area.attribute("AXHorizontalScrollBar") {
            let scrollBar = AXNode(bar)
            var lower = 0.0
            var upper = 1.0
            for _ in 0..<10 {
                try Task.checkCancellation()
                guard let center = control.center, let visible = area.bounds?.insetBy(dx: 4, dy: 0),
                      let offset: Double = scrollBar.attribute("AXValue") else { break }
                if visible.contains(center) { break }
                if center.x < visible.minX {
                    upper = offset
                } else {
                    lower = offset
                }
                let next = (lower + upper) / 2
                guard next != offset, scrollBar.set("AXValue", NSNumber(value: next)) else { break }
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        func currentRows() -> (Int, [String]) {
            let rows = Self.chatTable(in: window)?.rows ?? []
            return (rows.count, rows.prefix(3).compactMap { Self.chatCell(in: $0)?.1 })
        }

        let previousRows = currentRows()
        var pressed = false
        for _ in 0..<5 {
            try Task.checkCancellation()
            window.perform("AXRaise")
            if try await pressControl(control, app: app) {
                try await Task.sleep(for: .milliseconds(350))
                if currentRows() != previousRows || pressed { return }
                // The first click can dismiss search focus. Selecting the same
                // folder twice is safe when the table has not changed.
                pressed = true
            } else {
                try await Task.sleep(for: .milliseconds(120))
            }
        }
        if !pressed { throw KakaoError.folderUnavailable }
    }

    private struct QuietFolder {
        let window: AXNode
        let openedHere: Bool
    }

    private nonisolated static func quietFolder(in root: AXNode) -> AXNode? {
        root.windows.first { window in
            window.matches(quietFolderLabels) && chatTable(in: window) != nil &&
                window.children.contains { $0.role == "AXStaticText" && $0.matches(quietFolderLabels) }
        }
    }

    private func quietFolderEntry(in table: AXNode) -> (index: Int, row: AXNode, cell: AXNode)? {
        // KakaoTalk places the folder alongside the pinned rows at the top.
        for (index, row) in table.rows.prefix(24).enumerated() {
            if let (cell, name) = Self.chatCell(in: row), Self.quietFolderLabels.contains(name) {
                return (index, row, cell)
            }
        }
        return nil
    }

    private func revealQuietFolder(at row: AXNode, cell: AXNode, in table: AXNode, root: AXNode) async throws -> QuietFolder {
        if let window = Self.quietFolder(in: root) { return QuietFolder(window: window, openedHere: false) }
        let previousSelection: [AXUIElement] = table.attribute("AXSelectedRows") ?? []
        func menu() -> AXNode? {
            cell.find(depth: 4) { $0.role == "AXMenu" && !$0.children.isEmpty }
        }
        defer {
            menu()?.perform("AXCancel")
            let selected: [AXUIElement] = table.attribute("AXSelectedRows") ?? []
            if selected.count == 1, let selectedRow = selected.first, CFEqual(selectedRow, row.element) {
                _ = table.set("AXSelectedRows", previousSelection as CFArray)
            }
        }
        guard table.set("AXSelectedRows", [row.element] as CFArray) || row.set("AXSelected", kCFBooleanTrue),
              cell.perform("AXShowMenu"),
              let menu = try await waitFor(menu),
              let open = menu.children.first(where: {
                  $0.role == "AXMenuItem" && $0.matches(Self.openQuietFolderLabels)
              }), open.perform("AXPress") else {
            throw KakaoError.folderUnavailable
        }
        // Once KakaoTalk is opening the window, wait for it even if the user switches tabs.
        // The caller closes the temporary window before the next request can run.
        let opening = Task { try await waitFor { Self.quietFolder(in: root).map { _ in true } } }
        _ = try await opening.value
        guard let window = Self.quietFolder(in: root) else { throw KakaoError.folderUnavailable }
        return QuietFolder(window: window, openedHere: true)
    }

    private enum CatalogSource: Sendable {
        case tab(excluding: Int?)
        case quiet
    }

    private nonisolated static func readCatalog(
        pid: pid_t, source: CatalogSource
    ) -> AsyncThrowingStream<[ChatNameOption], Error> {
        AsyncThrowingStream { stream in
            let reader = Task.detached(priority: .userInitiated) {
                do {
                    let element = AXUIElementCreateApplication(pid)
                    _ = AXUIElementSetMessagingTimeout(element, 0.45)
                    let root = AXNode(element)
                    switch source {
                    case .tab(let folderRow):
                        guard let window = mainChatWindow(in: root), let table = chatTable(in: window) else {
                            throw KakaoError.chatListUnavailable
                        }
                        try scanCatalog(table: table, excluding: folderRow, into: stream)
                    case .quiet:
                        guard let window = quietFolder(in: root), let table = chatTable(in: window) else {
                            throw KakaoError.folderUnavailable
                        }
                        try scanCatalog(table: table, excluding: nil, into: stream)
                    }
                    stream.finish()
                } catch {
                    stream.finish(throwing: error)
                }
            }
            stream.onTermination = { _ in reader.cancel() }
        }
    }

    private nonisolated static func scanCatalog(
        table: AXNode, excluding folderRow: Int?,
        into stream: AsyncThrowingStream<[ChatNameOption], Error>.Continuation
    ) throws {
        // Read only on this task. AX calls for off-screen rows can take a while.
        let rows = table.rows
        for start in stride(from: 0, to: rows.count, by: 8) {
            try Task.checkCancellation()
            let batch = (start..<min(start + 8, rows.count)).compactMap { index -> ChatNameOption? in
                guard let (_, name) = chatCell(in: rows[index]),
                      index != folderRow || !quietFolderLabels.contains(name) else { return nil }
                return ChatNameOption(name: name)
            }
            if !batch.isEmpty { stream.yield(batch) }
        }
    }

    fileprivate struct SearchSession {
        let app: NSRunningApplication
        let root: AXNode
        let window: AXNode
        let openedList: Bool
    }

    struct SearchResults {
        let name: String
        fileprivate let session: SearchSession
        fileprivate let table: AXNode
        fileprivate let rows: [AXNode]

        var count: Int { rows.count }
    }

    func searchRooms(named name: String) async throws -> SearchResults {
        guard Self.isAllowed else { throw KakaoError.permission }
        let runningApp = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first
        let initialWindows = runningApp.flatMap { Self.accessibilityRoot(for: $0).attribute("AXWindows") as [AXUIElement]? }
        let openedList = runningApp == nil || initialWindows.map { Self.mainChatWindow(in: $0.map(AXNode.init)) == nil } == true
        let (app, root) = try await connect()
        var searchWindow: AXNode?
        var lastQuery: String?
        var foundResults = false
        defer {
            if !foundResults, let window = searchWindow ?? (openedList ? Self.mainChatWindow(in: root) : nil) {
                finishSearch(in: SearchSession(app: app, root: root, window: window, openedList: openedList), query: lastQuery)
            }
        }
        try await closePreviousSettings(in: root)
        try checkForBlockingWindow(in: root)
        let window = try await revealChatWindow(in: root, app: app)
        searchWindow = window
        try await setSearchVisibility(true, in: window, app: app)
        guard let field = searchField(in: window) else { throw KakaoError.searchUnavailable }
        _ = field.set("AXFocused", kCFBooleanTrue)

        var queries = [name]
        if let legacyTitle = Self.recoverTeamChatTitle(from: name) { queries.append(legacyTitle) }
        for query in queries {
            guard field.set("AXValue", query as CFString) else { throw KakaoError.searchUnavailable }
            lastQuery = query
            // The filtered table arrives after the search field updates.
            try await Task.sleep(for: .milliseconds(550))
            if let (table, matches) = try await waitFor({ () -> (AXNode, [AXNode])? in
                guard field.valueString == query, let table = Self.chatTable(in: window) else { return nil }
                let rows = Self.exactMatches(in: table, named: query)
                return rows.isEmpty ? nil : (table, rows)
            }) {
                foundResults = true
                let session = SearchSession(app: app, root: root, window: window, openedList: openedList)
                return SearchResults(name: query, session: session, table: table, rows: matches)
            }
        }
        throw KakaoError.noMatch
    }

    func finishSearch(_ search: SearchResults) {
        finishSearch(in: search.session, query: search.name)
    }

    private func finishSearch(in session: SearchSession, query: String?) {
        if let field = searchField(in: session.window), let current = field.valueString, !current.isEmpty {
            // A delayed selection should not erase a new search typed in KakaoTalk.
            guard current == query else { return }
            _ = field.set("AXValue", "" as CFString)
        }
        if session.openedList, !session.root.windows.contains(where: hasSavePanel) {
            closeWindow(session.window, in: session.root)
        }
    }

    private static func recoverTeamChatTitle(from name: String) -> String? {
        let prefixes = ["팀채팅, ", "Team Chat, "]
        guard let prefix = prefixes.first(where: { name.hasPrefix($0) }) else { return nil }
        let title = name.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : title
    }

    private func connect() async throws -> (NSRunningApplication, AXNode) {
        let workspace = NSWorkspace.shared
        guard let url = workspace.urlForApplication(withBundleIdentifier: Self.bundleID) else {
            throw KakaoError.unavailable
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let app: NSRunningApplication
        do { app = try await workspace.openApplication(at: url, configuration: configuration) }
        catch { throw KakaoError.unavailable }
        return (app, Self.accessibilityRoot(for: app))
    }

    private static func accessibilityRoot(for app: NSRunningApplication) -> AXNode {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        _ = AXUIElementSetMessagingTimeout(element, 0.45)
        return AXNode(element)
    }

    private func checkForBlockingWindow(in root: AXNode) throws {
        guard !root.windows.contains(where: isSettings), !root.windows.contains(where: hasSavePanel) else {
            throw KakaoError.systemBusy
        }
    }

    private nonisolated static func chatTable(in window: AXNode) -> AXNode? {
        window.find(depth: 4) { $0.role == "AXTable" }
    }

    private nonisolated static func chatCell(in row: AXNode) -> (AXNode, String)? {
        guard let cell = row.children.first(where: { $0.role == "AXCell" }),
              let name = cell.children.first(where: { $0.role == "AXStaticText" })?.displayedText,
              !name.isEmpty else { return nil }
        return (cell, name)
    }

    private static func exactMatches(in table: AXNode, named name: String) -> [AXNode] {
        table.rows.filter { chatCell(in: $0)?.1 == name }
    }

    func openRoom(in search: SearchResults, at index: Int, action: RoomAction) async throws -> RoomResult {
        let session = search.session
        defer { finishSearch(search) }
        guard Self.isAllowed else { throw KakaoError.permission }
        try checkForBlockingWindow(in: session.root)
        _ = session.app.activate()
        session.window.perform("AXRaise")
        guard search.rows.indices.contains(index),
              searchField(in: session.window)?.valueString == search.name else { throw KakaoError.searchChanged }
        guard let (table, cell) = try await waitFor({ () throws -> (AXNode, AXNode)? in
            guard searchField(in: session.window)?.valueString == search.name,
                  let table = Self.chatTable(in: session.window) else { return nil }
            let matches = Self.exactMatches(in: table, named: search.name)
            guard matches.count == search.count else { return nil }
            if search.count > 1 {
                guard CFEqual(table.element, search.table.element),
                      zip(matches, search.rows).allSatisfy({ CFEqual($0.element, $1.element) }) else {
                    throw KakaoError.searchChanged
                }
            }
            let row = matches[index]
            guard let (cell, _) = Self.chatCell(in: row),
                  table.set("AXSelectedRows", [row.element] as CFArray) ||
                  row.set("AXSelected", kCFBooleanTrue) else { return nil }
            return (table, cell)
        }) else { throw KakaoError.searchChanged }
        _ = table.set("AXFocused", kCFBooleanTrue)
        func roomMenuItem() -> AXNode? {
            cell.find(depth: 5) { $0.role == "AXMenuItem" && $0.matches(["채팅방 열기", "Open Chat Room", "Open Chatroom"]) }
        }
        let initialWindows: [AXUIElement]? = session.root.attribute("AXWindows")
        guard cell.perform("AXShowMenu"),
              let menuItem = try await waitFor(roomMenuItem), menuItem.perform("AXPress"),
              let room = try await waitFor({
                  guard let focused: AXUIElement = session.root.attribute("AXFocusedWindow") else { return nil as AXNode? }
                  let room = AXNode(focused)
                  return room.matchesTitle(search.name) && room.find(depth: 4, where: isRoomMenu) != nil ? room : nil
              }) else { throw KakaoError.openFailed }
        room.perform("AXRaise")
        switch action {
        case .open:
            return .opened
        case .drawer(let tab):
            _ = try await openDrawer(tab, in: room, app: session.app, root: session.root)
            return .drawer
        case .download(let tab, let parent):
            let drawer = try await openDrawer(tab, in: room, app: session.app, root: session.root)
            let folderName = search.count > 1 ? "\(search.name) \(index + 1)" : search.name
            let destination = parent.map { RoomAttachmentFolder.folder(for: folderName, in: $0) }
            let transfer = KakaoDrawer(app: session.app, root: session.root, window: drawer,
                                       roomName: search.name, media: tab == .media, destination: destination)
            return .downloaded(try await transfer.downloadAll())
        case .export: break
        }
        guard case .export(let exportFolder) = action else { return .opened }
        defer {
            if initialWindows?.contains(where: { CFEqual($0, room.element) }) == false,
               !session.root.windows.contains(where: hasSavePanel) {
                closeWindow(room, in: session.root)
            }
        }
        let file = try await exportRoom(
            room, name: search.name, to: exportFolder, app: session.app, root: session.root
        )
        return .exported(file)
    }

    private func closeWindow(_ window: AXNode, in root: AXNode) {
        guard root.windows.contains(where: { CFEqual($0.element, window.element) }),
              let close: AXUIElement = window.attribute("AXCloseButton") else { return }
        AXNode(close).perform("AXPress")
    }

    private nonisolated static func chatsSidebar(in window: AXNode) -> AXNode? {
        window.find(depth: 3) {
            $0.role == "AXButton" && ($0.matches(chatsSidebarLabels) ||
                ($0.attribute("AXHelp") as String?).map(chatsSidebarLabels.contains) == true)
        }
    }

    private nonisolated static func mainChatWindow(in root: AXNode) -> AXNode? {
        mainChatWindow(in: root.windows)
    }

    private nonisolated static func mainChatWindow(in windows: [AXNode]) -> AXNode? {
        windows.first { chatsSidebar(in: $0) != nil } ??
            windows.first { $0.matches(["카카오톡", "KakaoTalk"]) }
    }

    private func revealChatWindow(in root: AXNode, app: NSRunningApplication) async throws -> AXNode {
        func chatsMenu() -> AXNode? {
            guard let menu: AXUIElement = root.attribute("AXMenuBar") else { return nil }
            return AXNode(menu).find(depth: 4) {
                $0.role == "AXMenuItem" && $0.matches(Self.chatsLabels)
            }
        }
        if Self.mainChatWindow(in: root) == nil { chatsMenu()?.perform("AXPress") }
        guard let window = try await waitFor({ Self.mainChatWindow(in: root) }) else {
            throw KakaoError.chatListUnavailable
        }
        if (window.attribute("AXMinimized") as Bool?) == true {
            _ = window.set("AXMinimized", kCFBooleanFalse)
        }
        _ = app.activate()
        window.perform("AXRaise")

        if searchField(in: window) != nil { return window }

        // Friends and Open Chat have their own lists and search controls.
        if let chats = Self.chatsSidebar(in: window) {
            guard try await pressControl(chats, app: app) else { throw KakaoError.chatListUnavailable }
        } else {
            guard chatsMenu()?.perform("AXPress") == true else { throw KakaoError.chatListUnavailable }
        }
        try await Task.sleep(for: .milliseconds(180))
        return window
    }

    private func searchField(in window: AXNode) -> AXNode? {
        window.find(depth: 4) {
            $0.role == "AXTextField" &&
                ($0.attribute("AXPlaceholderValue") as String?).map(Self.searchLabels.contains) == true
        }
    }

    private func setSearchVisibility(_ visible: Bool, in window: AXNode, app: NSRunningApplication) async throws {
        func hasDesiredVisibility() -> Bool {
            (searchField(in: window) != nil) == visible
        }
        if hasDesiredVisibility() { return }
        guard let search = window.find(depth: 3, where: {
            $0.role == "AXButton" && $0.matches(["검색", "Search"])
        }), try await pressControl(search, app: app),
              try await waitFor({ hasDesiredVisibility() ? true : nil }) != nil else {
            throw KakaoError.searchUnavailable
        }
    }

    private func openDrawer(_ tab: DrawerTab, in room: AXNode, app: NSRunningApplication, root: AXNode) async throws -> AXNode {
        guard let menu = room.find(depth: 4, where: isRoomMenu),
              try await waitFor({ app.isActive ? true : nil }) != nil else { throw KakaoError.interactionFailed }
        func drawerItem() -> AXNode? {
            menu.find(depth: 5) { $0.role == "AXMenuItem" && $0.matches(Self.drawerLabels) }
        }
        if drawerItem() == nil, !menu.perform("AXPress"), drawerItem() == nil {
            guard try await pressControl(menu, app: app, tryAXPress: false) else { throw KakaoError.interactionFailed }
        }
        guard let drawer = try await waitFor(drawerItem) else { throw KakaoError.drawerUnavailable }

        func tabItem() -> AXNode? {
            drawer.find(depth: 3) { $0.role == "AXMenuItem" && $0.matches(tab.labels) }
        }
        if tabItem() == nil {
            _ = drawer.perform("AXShowMenu") || drawer.perform("AXPress")
        }
        guard let item = try await waitFor(tabItem), item.perform("AXPress"),
              let window = try await waitFor({
                  guard let focused: AXUIElement = root.attribute("AXFocusedWindow") else { return nil as AXNode? }
                  let window = AXNode(focused)
                  let tabIsSelected = window.children.contains {
                      $0.matches(tab.labels) && ($0.attribute("AXSelected") as Bool?) == true
                  }
                  return tabIsSelected && window.children.contains(where: { $0.matches(Self.drawerLabels) }) ? window : nil
              }) else { throw KakaoError.drawerUnavailable }
        return window
    }

    private func prepareExport(
        room: AXNode, currentApp app: NSRunningApplication, root: AXNode
    ) async throws -> (settings: AXNode, panel: AXNode) {
        guard !root.windows.contains(where: isSettings), !root.windows.contains(where: hasSavePanel) else {
            throw KakaoError.systemBusy
        }
        guard let menu = room.find(depth: 4, where: isRoomMenu),
              try await waitFor({ app.isActive ? true : nil }) != nil else { throw KakaoError.interactionFailed }
        func settingsItem() -> AXNode? {
            menu.find(depth: 4) { $0.role == "AXMenuItem" && $0.matches(Self.settingsLabels) }
        }
        if settingsItem() == nil, !menu.perform("AXPress"), settingsItem() == nil {
            guard try await pressControl(menu, app: app, tryAXPress: false) else { throw KakaoError.interactionFailed }
        }
        guard let item = try await waitFor(settingsItem), item.perform("AXPress"),
           let settings = try await waitFor({ root.windows.first(where: isSettings) }) else {
            throw KakaoError.settingsUnavailable
        }
        openedSettings = settings
        if saveButton(in: settings) == nil {
            let labeledTab = settings.find(depth: 8, where: {
                ["AXButton", "AXRadioButton", "AXRow", "AXStaticText", "AXTab"].contains($0.role) &&
                    $0.matches(Self.contentLabels)
            })
            guard let content = labeledTab ?? secondSettingsTab(in: settings),
                  try await pressControl(content, app: app) else { throw KakaoError.exportUnavailable }
        }
        guard let save = try await waitFor({ saveButton(in: settings) }),
              try await pressControl(save, app: app) else { throw KakaoError.exportUnavailable }
        guard let panel = try await waitFor({ savePanel(in: settings) }) else {
            throw KakaoError.savePanelUnavailable
        }
        return (settings, panel)
    }

    private func exportRoom(
        _ room: AXNode, name: String, to destination: URL, app: NSRunningApplication, root: AXNode
    ) async throws -> URL {
        let folder = destination.standardizedFileURL.resolvingSymlinksInPath()
        let path = folder.path(percentEncoded: false)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue,
              path.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw KakaoError.exportFolderUnavailable
        }
        let file = TranscriptFilename.availableURL(for: name, in: folder)
        let (settings, panel) = try await prepareExport(room: room, currentApp: app, root: root)
        try await navigateSavePanel(panel, to: folder, app: app, root: root)

        let filename = file.lastPathComponent
        guard let field = panel.find(depth: 5, where: { $0.identifier == "saveAsNameTextField" }),
              field.set("AXValue", filename as CFString),
              let confirm = try await waitFor({
                  panel.find(depth: 5) {
                      $0.role == "AXButton" && $0.identifier == "OKButton" && $0.isEnabled
                  }
              }), field.valueString == filename, !FileManager.default.fileExists(atPath: file.path(percentEncoded: false)),
              confirm.perform("AXPress") else {
            throw KakaoError.exportWriteFailed
        }
        try await waitForExport(file, settings: settings)
        try? await closePreviousSettings(in: root)
        return file
    }

    private func navigateSavePanel(
        _ panel: AXNode, to folder: URL, app: NSRunningApplication, root: AXNode
    ) async throws {
        func isFocused(in control: AXNode) -> Bool {
            guard app.isActive, let focused: AXUIElement = root.attribute("AXFocusedUIElement") else {
                return false
            }
            return AXNode(focused).hasAncestor(control)
        }

        guard try await waitFor({ isFocused(in: panel) ? true : nil }) != nil,
              postKey(CGKeyCode(kVK_ANSI_G), flags: [.maskCommand, .maskShift]),
              let pathField = try await waitFor({
                  panel.find(depth: 5) { $0.role == "AXTextField" && $0.identifier == "PathTextField" }
              }), isFocused(in: pathField), postKey(CGKeyCode(kVK_ANSI_A), flags: .maskCommand) else {
            throw KakaoError.exportLocationUnverified
        }
        let path = folder.path(percentEncoded: false)
        var chunk: [UniChar] = []
        for scalar in path.unicodeScalars {
            chunk.append(contentsOf: String(scalar).utf16)
            if chunk.count >= 12 {
                guard isFocused(in: pathField), postKey(CGKeyCode(kVK_ANSI_A), text: chunk) else {
                    throw KakaoError.exportLocationUnverified
                }
                chunk.removeAll(keepingCapacity: true)
            }
        }
        if !chunk.isEmpty, !isFocused(in: pathField) || !postKey(CGKeyCode(kVK_ANSI_A), text: chunk) {
            throw KakaoError.exportLocationUnverified
        }
        guard try await waitFor({
            guard pathField.valueString == path,
                  let suggestions = panel.find(depth: 6, where: { $0.identifier == "GoToWindow" })?
                    .find(depth: 5, where: { $0.role == "AXTable" }),
                  let selected: [AXUIElement] = suggestions.attribute("AXSelectedRows"), !selected.isEmpty
            else { return nil as Bool? }
            return true
        }) != nil, isFocused(in: pathField), postKey(CGKeyCode(kVK_Return)),
            try await waitFor({ () -> AXNode? in
                guard panel.find(depth: 5, where: { $0.identifier == "GoToWindow" }) == nil else { return nil }
                return panel.find(depth: 5) { $0.identifier == "where popup" }
            }).map({ popup in popup.perform("AXPress") }) == true,
            let menu = try await waitFor({
                panel.find(depth: 8) { $0.role == "AXMenu" && !$0.children.isEmpty }
            }) else {
            throw KakaoError.exportLocationUnverified
        }
        defer { menu.perform("AXCancel") }
        guard locationMenu(menu, matches: folder) else { throw KakaoError.exportLocationUnverified }
    }

    private func locationMenu(_ menu: AXNode, matches folder: URL) -> Bool {
        let items = menu.children
        guard let current = items.firstIndex(where: {
            ($0.attribute("AXMenuItemMarkChar") as String?)?.isEmpty == false
        }) else { return false }
        var allowedNames: [Set<String>] = []
        var directory = folder
        while directory.path != "/" && directory.path != "/Volumes" {
            allowedNames.append(breadcrumbNames(for: directory))
            directory.deleteLastPathComponent()
        }
        if allowedNames.isEmpty {
            let volumeName = try? folder.resourceValues(forKeys: [.volumeNameKey]).volumeName
            allowedNames.append([FileManager.default.displayName(atPath: folder.path), volumeName ?? ""])
        }
        let ancestors = items[current...].prefix(allowedNames.count)
        return ancestors.count == allowedNames.count && zip(ancestors, allowedNames).allSatisfy { item, names in
            item.role == "AXMenuItem" && item.matches(names)
        }
    }

    private func breadcrumbNames(for directory: URL) -> Set<String> {
        let name = directory.lastPathComponent
        var labels: Set<String> = [name, FileManager.default.displayName(atPath: directory.path)]
        // KakaoTalk's native panel can be in Korean while Talk Report resolves
        // the same system folder's display name in English.
        if directory.path == "/Users" { labels.insert("사용자") }
        if directory.path == NSHomeDirectory() { labels.insert(NSFullUserName()) }
        if directory.deletingLastPathComponent().path == NSHomeDirectory() {
            let homeFolderLabels = [
                "Desktop": "데스크탑", "Documents": "문서", "Downloads": "다운로드",
                "Library": "라이브러리", "Movies": "동영상", "Music": "음악", "Pictures": "그림"
            ]
            if let localized = homeFolderLabels[name] { labels.insert(localized) }
        }
        return labels
    }

    private func postKey(_ code: CGKeyCode, flags: CGEventFlags = [], text: [UniChar] = []) -> Bool {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false) else { return false }
        for event in [down, up] {
            event.flags = flags
            if !text.isEmpty { event.keyboardSetUnicodeString(stringLength: text.count, unicodeString: text) }
            // macOS hosts the Save panel separately and routes its shortcuts through the active session.
            event.post(tap: .cgSessionEventTap)
        }
        return true
    }

    private func waitForExport(_ file: URL, settings: AXNode) async throws {
        let deadline = ContinuousClock.now + .seconds(120)
        var previousSize: Int?
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            let values = try? FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))
            let currentSize = values?[.type] as? FileAttributeType == .typeRegular ? values?[.size] as? Int : nil
            if let pendingSave = savePanel(in: settings) {
                if pendingSave.children.contains(where: { $0.role == "AXSheet" }) {
                    throw KakaoError.exportWriteFailed
                }
            } else {
                let sheets = settings.children.filter { $0.role == "AXSheet" }
                let completeMessages: Set<String> = [
                    "대화내용 내보내기가 완료되었습니다.", "Chat history export is complete."
                ]
                if let complete = sheets.first(where: { sheet in
                    sheet.find(depth: 5, where: { $0.role == "AXStaticText" && $0.matches(completeMessages) }) != nil
                }) {
                    let done = complete.find(depth: 5) {
                        $0.role == "AXButton" && $0.matches(["확인", "OK"]) && $0.isEnabled
                    }
                    if done?.perform("AXPress") == true, let currentSize, currentSize > 0 { return }
                } else if sheets.isEmpty, let currentSize, currentSize > 0, currentSize == previousSize {
                    return
                }
            }
            previousSize = currentSize
            try await Task.sleep(for: .milliseconds(350))
        }
        throw KakaoError.exportWriteFailed
    }

    private func saveButton(in settings: AXNode) -> AXNode? {
        if let button = settings.find(depth: 10, where: {
            $0.role == "AXButton" && $0.matches(Self.explicitSaveLabels)
        }) { return button }

        // Some channel chats put a single "저장" button under the export heading.
        guard settings.find(depth: 9, where: {
            $0.role == "AXStaticText" && $0.matches(Self.saveSectionLabels)
        }) != nil else { return nil }
        return settings.find(depth: 9) { $0.role == "AXButton" && $0.matches(["저장", "Save"]) }
    }

    private func secondSettingsTab(in settings: AXNode) -> AXNode? {
        // The current Mac app omits AX labels for its two settings tabs.
        // Recognize the two full-width buttons in the left sidebar only.
        let controls = settings.children
        guard let pane = controls.first(where: { $0.role == "AXScrollArea" })?.bounds else { return nil }
        let tabs = controls.compactMap { node -> (AXNode, CGRect)? in
            guard node.role == "AXButton", let frame = node.bounds,
                  frame.width >= 85, (26...70).contains(frame.height),
                  abs(frame.maxX - pane.minX) < 8, frame.midY > pane.minY else { return nil }
            return (node, frame)
        }.sorted { $0.1.minY < $1.1.minY }
        guard tabs.count == 2, abs(tabs[0].1.minX - tabs[1].1.minX) < 4,
              abs(tabs[0].1.height - tabs[1].1.height) < 4,
              abs(tabs[0].1.maxY - tabs[1].1.minY) < 8 else { return nil }
        return tabs[1].0
    }

    private func isSettings(_ node: AXNode) -> Bool {
        // Custom settings windows may expose their heading without setting AXTitle.
        node.find(depth: 2) { ["AXWindow", "AXStaticText"].contains($0.role) && $0.matches(Self.settingsLabels) } != nil
    }

    private func hasSavePanel(_ node: AXNode) -> Bool {
        savePanel(in: node) != nil
    }

    private func savePanel(in window: AXNode) -> AXNode? {
        window.find(depth: 2) { $0.identifier == "save-panel" }
    }

    private func closePreviousSettings(in root: AXNode) async throws {
        guard !root.windows.contains(where: hasSavePanel) else { throw KakaoError.systemBusy }
        guard let previous = openedSettings else { return }
        closeWindow(previous, in: root)
        _ = try await waitFor {
            root.windows.contains(where: { CFEqual($0.element, previous.element) }) ? nil : true
        }
        openedSettings = nil
    }

    private func isRoomMenu(_ node: AXNode) -> Bool {
        node.role == "AXButton" && node.matches(["메뉴", "Menu"])
    }

    private func pressControl(
        _ node: AXNode, app: NSRunningApplication, tryAXPress: Bool = true
    ) async throws -> Bool {
        if tryAXPress, node.perform("AXPress") { return true }
        // KakaoTalk's custom controls expose geometry but may omit AXPress.
        // Only click if the target belongs to the frontmost app and hit testing agrees.
        guard app.isActive, let point = node.center, let cursor = CGEvent(source: nil)?.location,
              let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) else { return false }
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit) == .success,
              let hit, AXNode(hit).hasAncestor(node) else { return false }
        CGWarpMouseCursorPosition(point)
        defer { CGWarpMouseCursorPosition(cursor) }
        down.setIntegerValueField(.mouseEventClickState, value: 1)
        up.setIntegerValueField(.mouseEventClickState, value: 1)
        down.post(tap: .cgSessionEventTap)
        up.post(tap: .cgSessionEventTap)
        try await Task.sleep(for: .milliseconds(120))
        return true
    }

    private func waitFor<T>(_ read: () throws -> T?) async throws -> T? {
        for _ in 0..<20 {
            try Task.checkCancellation()
            if let result = try read() { return result }
            try await Task.sleep(for: .milliseconds(150))
        }
        return nil
    }
}

struct AXNode {
    let element: AXUIElement
    init(_ element: AXUIElement) { self.element = element }

    func attribute<T>(_ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? T
    }

    var role: String { attribute("AXRole") ?? "" }
    var identifier: String? { attribute("AXIdentifier") }
    var isEnabled: Bool { attribute("AXEnabled") ?? false }
    var valueString: String? { attribute("AXValue") }
    var displayedText: String? {
        var values: CFArray?
        let attributes = ["AXValue", "AXNumberOfCharacters"] as CFArray
        guard AXUIElementCopyMultipleAttributeValues(element, attributes, [], &values) == .success,
              let result = values as? [Any], result.count == 2,
              let spokenText = result[0] as? String else { return valueString }

        // KakaoTalk prepends a spoken type label to a team chat's AXValue.
        // The text range still contains the actual title shown in the list.
        guard let count = result[1] as? Int, count > 0, count != spokenText.utf16.count else {
            return spokenText
        }
        var range = CFRange(location: 0, length: count)
        guard let parameter = AXValueCreate(.cfRange, &range) else { return spokenText }
        var text: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element, "AXStringForRange" as CFString, parameter, &text
        ) == .success, let displayed = text as? String, !displayed.isEmpty else { return spokenText }
        return displayed
    }
    var children: [AXNode] { nodes("AXChildren") }
    var windows: [AXNode] { nodes("AXWindows") }
    var rows: [AXNode] { nodes("AXRows") }

    private func nodes(_ name: String) -> [AXNode] {
        (attribute(name) as [AXUIElement]? ?? []).map(AXNode.init)
    }

    func matchesTitle(_ title: String) -> Bool { (attribute("AXTitle") as String?) == title }

    func matches(_ labels: Set<String>) -> Bool {
        let attributes = role == "AXStaticText" ? ["AXValue", "AXTitle", "AXDescription"] : ["AXTitle", "AXDescription"]
        return attributes.contains { name in
            (attribute(name) as String?).map { labels.contains($0.trimmingCharacters(in: .whitespacesAndNewlines)) } == true
        }
    }

    func find(depth: Int, where predicate: (AXNode) -> Bool) -> AXNode? {
        if predicate(self) { return self }
        guard depth > 0 else { return nil }
        for child in children {
            if let found = child.find(depth: depth - 1, where: predicate) { return found }
        }
        return nil
    }

    @discardableResult
    func perform(_ action: String) -> Bool {
        AXUIElementPerformAction(element, action as CFString) == .success
    }

    func set(_ name: String, _ value: CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(element, name as CFString, value) == .success
    }

    func hasAncestor(_ node: AXNode) -> Bool {
        var current: AXNode? = self
        for _ in 0..<8 {
            guard let item = current else { return false }
            if CFEqual(item.element, node.element) { return true }
            current = (item.attribute("AXParent") as AXUIElement?).map(AXNode.init)
        }
        return false
    }

    var bounds: CGRect? {
        guard let position: AXValue = attribute("AXPosition"), let size: AXValue = attribute("AXSize") else { return nil }
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position, .cgPoint, &point),
              AXValueGetValue(size, .cgSize, &dimensions),
              dimensions.width > 0, dimensions.height > 0 else { return nil }
        return CGRect(origin: point, size: dimensions)
    }

    var center: CGPoint? { bounds.map { CGPoint(x: $0.midX, y: $0.midY) } }
}
