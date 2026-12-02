import AppKit
import SwiftUI

struct ArchivePalette {
    let canvas: Color
    let ink: Color
    let secondary: Color
    let rule: Color
    let hover: Color
    let rail: Color
    let railSelection: Color
    let selectionIcon: Color
    static let gold = color(0xF4C770)
    static let buttonInk = color(0x322715)
    static let previewPaper = color(0xE8F0F5)
    static let previewInk = color(0x192F41)
    static let previewGold = color(0xFFE28B)

    init(_ scheme: ColorScheme) {
        let dark = scheme == .dark
        canvas = Self.color(dark ? 0x232325 : 0xFCFCFC)
        ink = Self.color(dark ? 0xF2F2F3 : 0x242426)
        secondary = Self.color(dark ? 0xB6B6BB : 0x626267)
        rule = Self.color(dark ? 0x414144 : 0xDEDEE0)
        hover = Self.color(dark ? 0x2D2D30 : 0xEFEFF1)
        rail = Self.color(dark ? 0x1C1C1E : 0xF1F1F3)
        railSelection = Self.color(dark ? 0x39393D : 0xE1E1E4)
        selectionIcon = dark ? Self.gold : Self.color(0x806025)
    }

    private static func color(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255,
              blue: Double(hex & 255) / 255)
    }
}

struct ArchiveButtonStyle: ButtonStyle {
    enum Kind {
        case primary
        case outline
        case quiet
    }

    var kind: Kind = .outline
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let palette = ArchivePalette(colorScheme)
        let shape = RoundedRectangle(cornerRadius: 7)
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .contentShape(shape)
            .padding(.horizontal, 12)
            .frame(minHeight: 32)
            .foregroundStyle(kind == .primary ? ArchivePalette.buttonInk : palette.ink)
            .background {
                if kind == .primary {
                    shape.fill(ArchivePalette.gold.opacity(configuration.isPressed ? 0.76 : 1))
                } else if configuration.isPressed {
                    shape.fill(palette.hover)
                }
            }
            .overlay {
                if kind == .outline {
                    shape.strokeBorder(palette.rule, lineWidth: 1)
                }
            }
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.46)
    }
}

struct ArchiveFileRow: View {
    static let dateWidth: CGFloat = 112
    static let actionsWidth: CGFloat = 150

    let transcript: SavedTranscript
    let busy: Bool
    let makePDF: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var hovered = false

    var body: some View {
        let palette = ArchivePalette(colorScheme)
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                HStack(spacing: 9) {
                    Image(systemName: "text.bubble.fill")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(palette.selectionIcon)
                        .frame(width: 33, height: 38)
                        .background(palette.hover, in: RoundedRectangle(cornerRadius: 7))
                        .accessibilityHidden(true)
                    Text(transcript.title)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .help(transcript.url.lastPathComponent)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    if let date = transcript.savedAt {
                        Text(date, format: .dateTime.year().month(.twoDigits).day(.twoDigits))
                            .foregroundStyle(palette.ink)
                        HStack(spacing: 4) {
                            Text(date, format: .dateTime.hour().minute())
                            if transcript.sequence > 1 {
                                Text("· \(transcript.sequence)번째")
                            }
                        }
                    } else {
                        Text("저장 시간 정보 없음")
                    }
                }
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(palette.secondary)
                .frame(width: Self.dateWidth, alignment: .leading)
                HStack(spacing: 4) {
                    Button("PDF 만들기…", systemImage: "doc.richtext", action: makePDF)
                        .buttonStyle(ArchiveButtonStyle())
                        .disabled(busy)
                    Button("Finder에서 보기", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([transcript.url])
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(ArchiveButtonStyle(kind: .quiet))
                    .help("Finder에서 보기")
                }
                .fixedSize()
                .frame(width: Self.actionsWidth, alignment: .trailing)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 10)
            .frame(minHeight: 64)
            .background(hovered ? palette.hover : .clear)
            Rectangle().fill(palette.rule).frame(height: 1)
        }
        .onHover { hovered = $0 }
    }
}
