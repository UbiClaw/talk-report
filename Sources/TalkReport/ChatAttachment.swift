import Foundation

struct ChatAttachment {
    let label: String
    let detail: String?
    let symbol: Symbol

    var imageCount: Int {
        Int(label.split(separator: " ").last?.dropLast() ?? "") ?? 1
    }

    enum Symbol {
        case document, image, video, sticker, audio
    }

    init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let labels: [(String, Symbol)] = [
            ("파일", .document), ("음성메시지", .audio), ("음성 메시지", .audio),
            ("동영상", .video), ("이모티콘", .sticker), ("사진", .image)
        ]
        for (label, symbol) in labels {
            let bracketed = "[\(label)]"
            if trimmed == label || trimmed == bracketed {
                self.label = label
                detail = nil
                self.symbol = symbol
                return
            }
            let body = if trimmed.hasPrefix(bracketed) {
                trimmed.dropFirst(bracketed.count).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if trimmed.hasPrefix("\(label):") || trimmed.hasPrefix("\(label) :") ||
                        trimmed.hasPrefix("\(label)：") || trimmed.hasPrefix("\(label) ：") {
                trimmed.dropFirst(label.count).trimmingCharacters(in: .whitespaces)
            } else { "" }
            if !body.isEmpty {
                self.label = label
                let value = if let first = body.first, first == ":" || first == "：" {
                    body.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
                } else { body }
                detail = value.isEmpty ? nil : value
                self.symbol = symbol
                return
            }
        }
        if trimmed.range(of: #"^사진 [0-9]+장$"#, options: .regularExpression) != nil {
            label = trimmed
            detail = nil
            symbol = .image
            return
        }
        return nil
    }
}
