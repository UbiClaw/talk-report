import CoreGraphics
import CoreText
import Foundation
import ImageIO

enum ChatPDF {
    static func write(
        _ transcript: ChatTranscript, myName: String?, to url: URL,
        photos: [Int: [URL]] = [:], additionalPhotos: [URL] = [], fileLinks: [Int: URL] = [:]
    ) throws {
        let data = NSMutableData()
        var bounds = CGRect(x: 0, y: 0, width: 420, height: 720)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &bounds, [
                  kCGPDFContextTitle: transcript.title,
                  kCGPDFContextCreator: "Talk Report"
              ] as CFDictionary) else {
            throw TranscriptError.writeFailed
        }
        var page = Page(context: context, bounds: bounds, title: transcript.title)
        page.begin()
        for (index, entry) in transcript.entries.enumerated() {
            autoreleasepool {
                switch entry {
                case .day(let label):
                    page.day(label)
                case .notice(let message), .systemNotice(let message):
                    page.notice(message)
                case .message(let message):
                    let isMine = message.name == myName
                    let didDrawPhoto = page.photos(photos[index] ?? [], message: message, isMine: isMine)
                    if !didDrawPhoto { page.message(message, isMine: isMine, fileLink: fileLinks[index]) }
                }
            }
        }
        if !additionalPhotos.isEmpty {
            page.appendPhotos(additionalPhotos)
        }
        page.end()
        context.closePDF()
        guard data.length > 0 else { throw TranscriptError.writeFailed }
        try (data as Data).write(to: url, options: .atomic)
    }

    private struct TextLine {
        var line: CTLine
        var ascent: CGFloat
        var width: CGFloat
        var height: CGFloat

        init(_ line: CTLine) {
            self.line = line
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            let advance = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
            self.ascent = ascent
            width = max(0, advance - CTLineGetTrailingWhitespaceWidth(line))
            height = ceil(ascent + descent) + 3
        }
    }

    private enum Palette {
        static let paper = color(0xE8F0F5)
        static let white = color(0xFFFFFF)
        static let ink = color(0x192F41)
        static let muted = color(0x4A6579)
        static let link = color(0x245F89)
        static let line = color(0xCAD9E3)
        static let date = color(0xD7E4ED)
        static let avatar = color(0xC8DBE9)
        static let mine = color(0xFFE28B)
        static let mineLine = color(0xE9C971)
        static let iconBackground = color(0xEDF3F7)
        static let mineIconBackground = color(0xF5D16F)

        static func color(_ hex: Int) -> CGColor {
            CGColor(
                red: CGFloat((hex >> 16) & 255) / 255,
                green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255,
                alpha: 1
            )
        }
    }

    private struct Page {
        let context: CGContext
        let bounds: CGRect
        let title: String
        private(set) var number = 0
        private var top: CGFloat = 0
        private var lastSender: String?
        private var lastTime: String?
        private var bottom: CGFloat { bounds.height - 46 }
        private let contentTop: CGFloat = 76
        private let bubblePadding: CGFloat = 10
        private let bubbleWidth: CGFloat = 258
        private let incomingX: CGFloat = 67
        private let outerMargin: CGFloat = 24

        init(context: CGContext, bounds: CGRect, title: String) {
            self.context = context
            self.bounds = bounds
            self.title = title
        }

        mutating func begin() {
            number += 1
            context.beginPDFPage(nil)
            fill(x: 0, y: 0, width: bounds.width, height: bounds.height, radius: 0, color: Palette.paper)
            fill(x: 0, y: 0, width: bounds.width, height: 58, radius: 0, color: Palette.white)
            fill(x: 0, y: 57, width: bounds.width, height: 1, radius: 0, color: Palette.line)
            draw(fitted(title, size: 21, strong: true, width: bounds.width - outerMargin * 2),
                 x: outerMargin, y: 17)
            top = contentTop
            lastSender = nil
        }

        func end() {
            fill(x: outerMargin, y: bounds.height - 34, width: bounds.width - outerMargin * 2, height: 1,
                 radius: 0, color: Palette.line)
            let label = text("Talk Report", size: 9, color: Palette.muted)
            let page = text("\(number)", size: 9, strong: true, color: Palette.muted)
            draw(label, x: outerMargin, y: bounds.height - 24)
            draw(page, x: bounds.width - outerMargin - page.width, y: bounds.height - 24)
            context.endPDFPage()
        }

        mutating func day(_ label: String) {
            if top + 92 > bottom { nextPage() }
            let line = fitted(label, size: 11, strong: true, width: bounds.width - 90)
            let pillWidth = line.width + 24
            let left = (bounds.width - pillWidth) / 2
            fill(x: outerMargin, y: top + 12, width: bounds.width - outerMargin * 2, height: 1,
                 radius: 0, color: Palette.line)
            fill(x: left, y: top, width: pillWidth, height: 24, radius: 12, color: Palette.date)
            draw(line, x: left + 12, y: top + (24 - line.height) / 2 + 1)
            top += 37
            lastSender = nil
        }

        mutating func notice(_ message: String) {
            if top + 26 > bottom { nextPage() }
            for line in wrapped(message, size: 11, width: bounds.width - 66, color: Palette.muted) {
                if top + line.height > bottom { nextPage() }
                draw(line, x: (bounds.width - line.width) / 2, y: top)
                top += line.height
            }
            top += 10
            lastSender = nil
        }

        mutating func appendPhotos(_ urls: [URL]) {
            nextPage()
            notice("첨부 사진")
            _ = photos(urls, message: nil, isMine: false)
        }

        mutating func photos(_ urls: [URL], message: ChatTranscript.Message?, isMine: Bool) -> Bool {
            var drewImage = false
            for url in urls {
                autoreleasepool {
                    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                              kCGImageSourceCreateThumbnailFromImageAlways: true,
                              kCGImageSourceCreateThumbnailWithTransform: true,
                              kCGImageSourceThumbnailMaxPixelSize: 960
                          ] as CFDictionary) else { return }
                    drawPhoto(image, message: message, isMine: isMine)
                    drewImage = true
                }
            }
            return drewImage
        }

        private mutating func drawPhoto(_ image: CGImage, message: ChatTranscript.Message?, isMine: Bool) {
            let width = CGFloat(image.width)
            let height = CGFloat(image.height)
            let scale = min(1, (bubbleWidth - bubblePadding * 2) / width, 245 / height)
            let bubbleWidth = width * scale + bubblePadding * 2
            let bubbleHeight = height * scale + bubblePadding * 2
            let x = isMine ? bounds.width - outerMargin - bubbleWidth : incomingX
            var showIdentity = message != nil && !isMine && (lastSender != message?.name || lastTime != message?.time)
            if top + bubbleHeight + (showIdentity ? 17 : 0) > bottom {
                nextPage()
                showIdentity = message != nil && !isMine
            }
            if showIdentity, let message {
                draw(fitted(message.name, size: 11, strong: true, width: bubbleWidth), x: x, y: top)
                avatar(x: outerMargin + 4, y: top + 1)
                top += 17
            }

            fill(x: x, y: top, width: bubbleWidth, height: bubbleHeight, radius: 12,
                 color: isMine ? Palette.mine : Palette.white, stroke: isMine ? Palette.mineLine : Palette.line)
            context.draw(image, in: CGRect(x: x + bubblePadding, y: bounds.height - top - bubbleHeight + bubblePadding,
                                           width: width * scale, height: height * scale))
            if let message, !message.time.isEmpty {
                let time = text(message.time, size: 8.5, color: Palette.muted)
                let timeX = isMine ? x - 7 - time.width : x + bubbleWidth + 7
                draw(time, x: timeX, y: top + bubbleHeight - time.height - 2)
            }
            top += bubbleHeight + 8
            lastSender = message?.name
            lastTime = message?.time
        }

        mutating func message(_ message: ChatTranscript.Message, isMine: Bool, fileLink: URL?) {
            let attachment = ChatAttachment(message.text)
            let iconSpace: CGFloat = attachment == nil ? 0 : 36
            let textWidth = bubbleWidth - bubblePadding * 2 - iconSpace
            var lines: [TextLine]
            if let attachment {
                let label = fileLink == nil ? attachment.label : "\(attachment.label) 열기"
                lines = [text(label, size: 11, strong: true, color: fileLink == nil ? Palette.muted : Palette.link)]
                if let detail = attachment.detail {
                    lines += wrapped(detail, size: 13, width: textWidth, color: Palette.ink)
                }
            } else {
                lines = wrapped(message.text, size: 13, width: textWidth, color: Palette.ink)
            }
            let maxLineWidth = lines.map(\.width).max() ?? 0
            let width = min(bubbleWidth, max(30, ceil(maxLineWidth) + bubblePadding * 2 + iconSpace))
            let x = isMine ? bounds.width - outerMargin - width : incomingX
            let left = x + bubblePadding + iconSpace
            let minBubbleHeight: CGFloat = attachment == nil ? 0 : 43
            let fullHeight = max(minBubbleHeight, lines.reduce(0) { $0 + $1.height } + bubblePadding * 2)
            var offset = 0
            while offset < lines.count {
                var showIdentity = !isMine && (lastSender != message.name || lastTime != message.time || offset > 0)
                if needsNewPage(totalHeight: fullHeight, firstLineHeight: lines[offset].height, showIdentity: showIdentity,
                                minBubbleHeight: minBubbleHeight) {
                    nextPage()
                    showIdentity = !isMine
                }
                if showIdentity {
                    let name = fitted(message.name, size: 11, strong: true, width: bubbleWidth)
                    draw(name, x: x, y: top)
                    avatar(x: outerMargin + 4, y: top + 1)
                    top += 17
                }

                var end = offset
                var height: CGFloat = 0
                while end < lines.count, max(minBubbleHeight, height + lines[end].height + bubblePadding * 2) <= bottom - top {
                    height += lines[end].height
                    end += 1
                }
                let bubbleHeight = max(minBubbleHeight, height + bubblePadding * 2)
                fill(x: x, y: top, width: width, height: bubbleHeight, radius: 12,
                     color: isMine ? Palette.mine : Palette.white, stroke: isMine ? Palette.mineLine : Palette.line)
                if let fileLink {
                    context.setURL(fileLink as CFURL, for: CGRect(x: x, y: bounds.height - top - bubbleHeight,
                                                                  width: width, height: bubbleHeight))
                }
                if let attachment {
                    drawSymbol(attachment.symbol, x: x + bubblePadding, y: top + 8, isMine: isMine)
                }
                var lineY = top + (bubbleHeight - height) / 2
                for line in lines[offset..<end] {
                    draw(line, x: left, y: lineY)
                    lineY += line.height
                }
                if end == lines.count && !message.time.isEmpty {
                    let time = text(message.time, size: 8.5, color: Palette.muted)
                    let timeX = isMine ? x - 7 - time.width : x + width + 7
                    draw(time, x: timeX, y: top + bubbleHeight - time.height - 2)
                }
                top += bubbleHeight + 8
                lastSender = message.name
                lastTime = message.time
                offset = end
                if offset < lines.count { nextPage() }
            }
        }

        private func needsNewPage(totalHeight: CGFloat, firstLineHeight: CGFloat, showIdentity: Bool,
                                  minBubbleHeight: CGFloat) -> Bool {
            let identityHeight: CGFloat = showIdentity ? 17 : 0
            if top + identityHeight + max(minBubbleHeight, firstLineHeight + bubblePadding * 2) > bottom {
                return true
            }
            let required = totalHeight + identityHeight
            return top + required > bottom && totalHeight + 17 <= bottom - contentTop
        }

        private mutating func nextPage() {
            end()
            begin()
        }

        private func avatar(x: CGFloat, y: CGFloat) {
            fill(x: x, y: y, width: 28, height: 28, radius: 14, color: Palette.avatar)
            fill(x: x + 10, y: y + 6, width: 8, height: 8, radius: 4, color: Palette.muted)
            fill(x: x + 6, y: y + 16, width: 16, height: 7, radius: 3.5, color: Palette.muted)
        }

        private func drawSymbol(_ symbol: ChatAttachment.Symbol, x: CGFloat, y: CGFloat, isMine: Bool) {
            fill(x: x, y: y, width: 29, height: 27, radius: 6,
                 color: isMine ? Palette.mineIconBackground : Palette.iconBackground)
            switch symbol {
            case .document:
                stroke([(8, 6), (17, 6), (21, 10), (21, 21), (8, 21), (8, 6)], x: x, y: y)
                stroke([(17, 6), (17, 10), (21, 10)], x: x, y: y)
                stroke([(11, 14), (18, 14)], x: x, y: y)
                stroke([(11, 17), (16, 17)], x: x, y: y)
            case .image:
                fill(x: x + 7, y: y + 7, width: 15, height: 13, radius: 2,
                     color: isMine ? Palette.mineIconBackground : Palette.iconBackground, stroke: Palette.muted)
                fill(x: x + 16, y: y + 9, width: 3, height: 3, radius: 1.5, color: Palette.muted)
                stroke([(8, 18), (12, 14), (15, 17), (18, 14), (21, 17)], x: x, y: y)
            case .video:
                stroke([(11, 7), (21, 13.5), (11, 20), (11, 7)], x: x, y: y)
            case .sticker:
                fill(x: x + 7, y: y + 6, width: 15, height: 15, radius: 7.5,
                     color: isMine ? Palette.mineIconBackground : Palette.iconBackground, stroke: Palette.muted)
                fill(x: x + 11, y: y + 10, width: 2, height: 2, radius: 1, color: Palette.muted)
                fill(x: x + 16, y: y + 10, width: 2, height: 2, radius: 1, color: Palette.muted)
                stroke([(11, 15), (14.5, 17), (18, 15)], x: x, y: y)
            case .audio:
                stroke([(8, 12), (8, 15)], x: x, y: y)
                stroke([(12, 9), (12, 18)], x: x, y: y)
                stroke([(16, 6), (16, 21)], x: x, y: y)
                stroke([(20, 10), (20, 17)], x: x, y: y)
            }
        }

        private func stroke(_ points: [(CGFloat, CGFloat)], x: CGFloat, y: CGFloat) {
            context.setLineWidth(1.1)
            context.setStrokeColor(Palette.muted)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.strokeLineSegments(between: zip(points, points.dropFirst()).flatMap { first, second in
                [first, second].map { CGPoint(x: x + $0.0, y: bounds.height - y - $0.1) }
            })
        }

        private func fill(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, radius: CGFloat,
                          color: CGColor, stroke: CGColor? = nil) {
            let rect = CGRect(x: x, y: bounds.height - y - height, width: width, height: height)
            let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            context.addPath(path)
            context.setFillColor(color)
            if let stroke {
                context.setStrokeColor(stroke)
                context.setLineWidth(0.7)
                context.drawPath(using: .fillStroke)
            } else {
                context.fillPath()
            }
        }

        private func draw(_ line: TextLine, x: CGFloat, y: CGFloat) {
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: x, y: bounds.height - y - line.ascent)
            CTLineDraw(line.line, context)
        }

        private func text(_ string: String, size: CGFloat, strong: Bool = false, color: CGColor) -> TextLine {
            TextLine(CTLineCreateWithAttributedString(attributed(string, size: size, strong: strong, color: color)))
        }

        private func fitted(_ string: String, size: CGFloat, strong: Bool, width: CGFloat) -> TextLine {
            let line = text(string, size: size, strong: strong, color: Palette.ink)
            if line.width <= width { return line }
            let token = text("…", size: size, strong: strong, color: Palette.ink)
            return CTLineCreateTruncatedLine(line.line, width, .end, token.line).map(TextLine.init) ?? token
        }

        private func wrapped(_ string: String, size: CGFloat, width: CGFloat, color: CGColor) -> [TextLine] {
            string.components(separatedBy: "\n").flatMap { paragraph -> [TextLine] in
                if paragraph.isEmpty { return [text(" ", size: size, color: color)] }
                let paragraph = paragraph.replacingOccurrences(of: "\t", with: "    ")
                let typesetter = CTTypesetterCreateWithAttributedString(attributed(paragraph, size: size, color: color))
                let length = paragraph.utf16.count
                var start = 0
                var lines: [TextLine] = []
                while start < length {
                    let suggested = CTTypesetterSuggestLineBreak(typesetter, start, width)
                    let count = suggested > 0 ? suggested : max(1, CTTypesetterSuggestClusterBreak(typesetter, start, width))
                    lines.append(TextLine(CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count))))
                    start += count
                }
                return lines
            }
        }

        private func attributed(_ text: String, size: CGFloat, strong: Bool = false, color: CGColor) -> CFAttributedString {
            let face = strong ? "AppleSDGothicNeo-SemiBold" : "AppleSDGothicNeo-Regular"
            let font = CTFontCreateWithName(face as CFString, size, nil)
            return NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
            ]) as CFAttributedString
        }
    }
}
