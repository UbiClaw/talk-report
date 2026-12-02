import AppUpdates
import SwiftUI

@MainActor
@Observable
final class ReportAccessibilityAccess {
    private(set) var allowed = KakaoTalk.isAllowed
    @ObservationIgnored private var didRequest = false
    @ObservationIgnored private var permissionCheck: Task<Void, Never>?

    func refresh() {
        allowed = KakaoTalk.isAllowed
        if allowed { permissionCheck?.cancel(); permissionCheck = nil }
    }

    func openSettings() {
        refresh()
        KakaoTalk.openPermissionSettings(requestAccess: !allowed && !didRequest)
        guard !allowed else { return }
        didRequest = true
        permissionCheck?.cancel()
        permissionCheck = Task { [weak self] in
            for _ in 0..<120 {
                do { try await Task.sleep(for: .seconds(1)) }
                catch { return }
                guard let self else { return }
                refresh()
                if allowed { return }
            }
        }
    }
}

struct ReportAccessibilityGuide: View {
    @Environment(ReportAccessibilityAccess.self) private var access
    let reason: String

    var body: some View {
        PermissionGuide("손쉬운 사용 권한이 필요해요", reason: reason) {
            ProductSettingsStatus("현재 상태 · 허용 필요", state: .needsAttention)
        } actions: {
            Button("시스템 설정 열기", action: access.openSettings)
            Button("다시 확인", action: access.refresh).buttonStyle(ArchiveButtonStyle(kind: .quiet))
        }
        .buttonStyle(ArchiveButtonStyle())
    }
}

struct ReportGeneralSettings: View {
    @Binding var appearance: ProductAppearance

    private func preview(_ scheme: ColorScheme) -> AppearancePreviewColors {
        let colors = ArchivePalette(scheme)
        return AppearancePreviewColors(sidebar: colors.rail, canvas: colors.canvas,
                                       ink: colors.ink, rule: colors.rule, accent: ArchivePalette.gold)
    }

    var body: some View {
        ProductSettingsGroup {
            ProductAppearancePicker(selection: $appearance, lightPreview: preview(.light), darkPreview: preview(.dark))
        }
    }
}

struct ReportExportSettings: View {
    @Binding var name: String
    @AppStorage("chatExportFolder") private var folder = ""
    @State private var draft = ""
    private var trimmed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var directory: URL { folder.isEmpty ? .downloadsDirectory : URL(fileURLWithPath: folder, isDirectory: true) }

    var body: some View {
        Group {
            ProductSettingsGroup("채팅 PDF") {
                LabeledContent("내 이름") {
                    HStack {
                        TextField("카카오톡에 표시되는 이름", text: $draft).labelsHidden().onSubmit(save)
                        Button("저장", action: save).disabled(trimmed.isEmpty || trimmed == name)
                    }
                }
                Text("대화에서 이 이름으로 보낸 메시지를 오른쪽 말풍선으로 표시합니다.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ProductSettingsGroup("기본 저장 폴더") {
                Text(directory.path(percentEncoded: false)).font(.callout).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                HStack {
                    Button("폴더 선택…") { ReportExportFolder.choose(current: directory) { folder = $0.path(percentEncoded: false) } }
                    Button("Finder에서 열기") { NSWorkspace.shared.open(directory) }
                    Spacer()
                    Button("다운로드 폴더 사용") { folder = "" }.disabled(folder.isEmpty)
                }
            }
        }
        .onAppear { draft = name }
        .onChange(of: name) { draft = name }
    }

    private func save() {
        guard !trimmed.isEmpty else { return }
        name = trimmed
    }
}

@MainActor
enum ReportExportFolder {
    static func choose(current: URL, selected: @escaping (URL) -> Void) {
        guard let window = NSApp.keyWindow, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.title = "기본 저장 폴더 선택"
        panel.prompt = "이 폴더 사용"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = current
        panel.beginSheetModal(for: window) { response in
            if response == .OK, let url = panel.url { selected(url) }
        }
    }
}

struct ReportPermissionSettings: View {
    @Environment(ReportAccessibilityAccess.self) private var access

    var body: some View {
        PermissionGuide("손쉬운 사용", reason: "카카오톡에서 채팅방을 찾고 대화를 TXT로 저장할 때 사용해요.") {
            ProductSettingsStatus(access.allowed ? "허용됨" : "허용 필요",
                                  state: access.allowed ? .ready : .needsAttention)
        } actions: {
            Button("시스템 설정 열기", action: access.openSettings)
                .buttonStyle(ArchiveButtonStyle())
        }
        .onAppear(perform: access.refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            access.refresh()
        }
    }
}
