import AppKit
import AppUpdates
import SwiftUI

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct TalkReportApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage("appearanceMode") private var appearance = ProductAppearance.system
    @AppStorage("chatPDFMyName") private var ownName = ""
    @State private var showingAdd = false
    @State private var updates = UpdateController()
    @State private var settingsWindow = ProductSettingsWindow()
    @State private var accessibility = ReportAccessibilityAccess()

    private var hasOwnName: Bool { !ownName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some Scene {
        Window("Talk Report", id: "rooms") {
            Group {
                if hasOwnName {
                    RoomBoard(showingAdd: $showingAdd, ownName: ownName, showSettings: showSettings) { working in
                        updates.setWorking(working)
                    }
                } else {
                    OwnNameSetup { ownName = $0 }
                }
            }
            .productInterfaceScale()
            .frame(minWidth: 760, minHeight: 500)
            .environment(accessibility)
            .preferredColorScheme(appearance.colorScheme)
            .onChange(of: appearance, initial: true) { _, value in
                NSApp.appearance = value.appKitAppearance
            }
            .onAppear { updates.start() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 980, height: 640)
        .commands {
            ProductCommands(slug: "talk-report", settings: showSettings) { updates.check() }
            CommandGroup(replacing: .newItem) {
                Button("채팅방 추가") { showingAdd = true }
                    .keyboardShortcut("n")
                    .disabled(!hasOwnName)
            }
        }

        WindowGroup("채팅 PDF", id: "chat-pdf", for: URL.self) { $url in
            if let url {
                ChatPDFViewer(url: url)
                    .productInterfaceScale()
                    .preferredColorScheme(appearance.colorScheme)
                    .navigationTitle(url.deletingPathExtension().lastPathComponent)
            }
        }
        .defaultSize(width: 650, height: 780)
    }

    private func showSettings() {
        settingsWindow.show("Talk Report") {
            ReportSettingsView(ownName: $ownName, updates: updates)
                .environment(accessibility)
        }
    }
}

private struct ReportSettingsView: View {
    @AppStorage("appearanceMode") private var appearance = ProductAppearance.system
    @Binding var ownName: String
    let updates: UpdateController

    var body: some View {
        ProductSettings("Talk Report", slug: "talk-report",
                        automatic: Binding(get: { updates.automaticChecks }, set: { updates.setAutomaticChecks($0) }),
                        check: { updates.check() }, permissionKeywords: "손쉬운 사용 카카오톡 TXT 자동화",
                        restoreGeneral: { appearance = .system }, panes: [
            ProductSettingsPane("exports", "채팅 PDF 및 저장", symbol: "doc.richtext.fill",
                                summary: "채팅 PDF에 표시할 이름과 파일을 저장할 폴더를 선택합니다.",
                                keywords: "이름 카카오톡 내보내기 다운로드 기본 저장 폴더 export PDF") {
                ReportExportSettings(name: $ownName)
            },
        ]) {
            ReportGeneralSettings(appearance: $appearance)
        } permissions: {
            ReportPermissionSettings()
        }
        .preferredColorScheme(appearance.colorScheme)
        .onChange(of: appearance) { _, value in NSApp.appearance = value.appKitAppearance }
    }
}

private struct OwnNameSetup: View {
    let confirm: (String) -> Void

    @AppStorage("chatExportFolder") private var savedFolder = ""
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var nameFocused: Bool
    @State private var draft = ""
    @State private var recentNames: [String] = []
    @State private var findingRecentNames = false
    @State private var searchedRecentNames = false

    private var name: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let palette = ArchivePalette(colorScheme)
        let previewMinimumWidth: CGFloat = 286
        let formMinimumWidth: CGFloat = 420
        HStack(spacing: 0) {
            SetupPagePreview(name: name)
                .frame(minWidth: previewMinimumWidth, maxWidth: 375, maxHeight: .infinity)
                .background { palette.rail.ignoresSafeArea() }
            VStack(alignment: .leading, spacing: 18) {
                ProductSetupHeader("내 이름 설정",
                                   subtitle: "카카오톡 대화에 표시되는 이름을 입력하세요. PDF에서 내 메시지를 오른쪽 노란 말풍선으로 표시해요.",
                                   prominent: true)
                TextField("카카오톡에 표시되는 내 이름", text: $draft,
                          prompt: Text("카카오톡에 표시되는 내 이름").foregroundStyle(palette.secondary))
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .padding(12)
                    .background(palette.hover, in: RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(nameFocused ? palette.selectionIcon : palette.rule)
                            .allowsHitTesting(false)
                    }
                    .focused($nameFocused)
                    .onSubmit(start)
                if !recentNames.isEmpty {
                    Menu("최근 TXT에서 고르기") {
                        ForEach(recentNames, id: \.self) { candidate in
                            Button(candidate) { draft = candidate }
                        }
                    }
                    .fixedSize()
                } else {
                    Button(findingRecentNames ? "이름 찾는 중…" : "최근 TXT에서 이름 찾기", action: findRecentNames)
                        .buttonStyle(ArchiveButtonStyle(kind: .quiet))
                        .disabled(findingRecentNames)
                    if searchedRecentNames && !findingRecentNames {
                        Text("최근 TXT에서 이름을 찾지 못했어요. 이름을 직접 입력할 수 있어요.")
                            .font(.caption).foregroundStyle(palette.secondary)
                    }
                }
                Text("최근 TXT와 보관함을 읽으려면 macOS에서 다운로드 또는 지정한 저장 폴더의 접근을 요청할 수 있어요.")
                    .font(.caption).foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: start) {
                    HStack {
                        Text("시작하기")
                        Image(systemName: "arrow.right")
                    }
                    .padding(.vertical, 3)
                }
                .buttonStyle(ArchiveButtonStyle(kind: .primary))
                .disabled(name.isEmpty)
            }
            .frame(maxWidth: 360, alignment: .leading)
            .padding(.horizontal, 32)
            .frame(minWidth: formMinimumWidth, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: previewMinimumWidth + formMinimumWidth)
        .foregroundStyle(palette.ink)
        .background { palette.canvas.ignoresSafeArea() }
        .defaultFocus($nameFocused, true)
    }

    private func findRecentNames() {
        guard !findingRecentNames else { return }
        findingRecentNames = true
        let folder = savedFolder.isEmpty
            ? URL.downloadsDirectory : URL(fileURLWithPath: savedFolder, isDirectory: true)
        Task {
            defer { findingRecentNames = false; searchedRecentNames = true }
            recentNames = await Task.detached(priority: .utility) {
                guard let latest = try? SavedTranscript.list(in: folder).first else { return [String]() }
                return (try? ChatTranscript.read(latest.url).participants) ?? []
            }.value
        }
    }

    private func start() {
        if !name.isEmpty { confirm(name) }
    }
}

private struct SetupPagePreview: View {
    let name: String

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Label("Talk Report", systemImage: "text.bubble.fill")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.primary)
            VStack(alignment: .leading, spacing: 20) {
                Text("PDF 미리보기")
                    .font(.system(size: 18, weight: .bold))
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("상대방").font(.caption)
                    Text("상대방 메시지")
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(.white, in: RoundedRectangle(cornerRadius: 8))
                }
                VStack(alignment: .trailing, spacing: 6) {
                    Text(name.isEmpty ? "내 이름" : name).font(.caption).lineLimit(1)
                    Text("내 메시지")
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(ArchivePalette.previewGold, in: RoundedRectangle(cornerRadius: 8))
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(.system(size: 13, weight: .medium))
            .padding(20)
            .frame(height: 244, alignment: .topLeading)
            .foregroundStyle(ArchivePalette.previewInk)
            .background(ArchivePalette.previewPaper, in: RoundedRectangle(cornerRadius: 9))
            .accessibilityElement(children: .combine)
        }
        .frame(maxWidth: 248)
        .padding(.horizontal, 28)
    }
}
