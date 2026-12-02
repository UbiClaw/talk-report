import AppKit
import ApplicationServices

@MainActor
struct KakaoDrawer {
    struct DownloadResult {
        var saved: Int
        var failed: Int
        var skipped = 0
        var organized = 0
        var folder: URL? = nil
    }

    private struct ItemPosition: Hashable, Comparable {
        let x: Int
        let y: Int

        static func < (lhs: Self, rhs: Self) -> Bool {
            lhs.y == rhs.y ? lhs.x < rhs.x : lhs.y < rhs.y
        }
    }

    let app: NSRunningApplication
    let root: AXNode
    let window: AXNode
    let roomName: String
    let media: Bool
    let destination: URL?

    private static let selectAllLabels: Set<String> = ["전체 선택", "모두 선택", "Select All"]
    private static let downloadLabels: Set<String> = ["내려받기", "다운로드", "Download"]
    private static let expiredLabels: Set<String> = ["만료", "다운로드 기간 만료", "저장 기간 만료", "Expired"]

    private var batchSize: Int {
        // KakaoTalk 26.10.0 (2010) enables media downloads through 50 cards.
        if media, let appURL = app.bundleURL,
           Bundle(url: appURL)?.object(forInfoDictionaryKey: "CFBundleVersion") as? String == "2010" {
            return 50
        }
        return 40
    }

    func downloadAll() async throws -> DownloadResult {
        try requireFocus()
        guard let heading = window.children.first(where: { $0.matches(["채팅방 서랍", "Chat Room Drawer", "Chat Drawer"]) }),
              let rest = heading.center,
              let expected = totalCount
        else { throw KakaoError.drawerDownloadUnavailable }
        guard expected > 0 else { throw KakaoError.drawerEmpty }
        let batchSize = batchSize

        let previousCursor = CGEvent(source: nil)?.location
        defer {
            if app.isActive, let previousCursor { CGWarpMouseCursorPosition(previousCursor) }
        }

        if media && selectedCount > 0 {
            try await clearSelection()
        }
        if !media && expected <= batchSize && selectedCount < expected,
           let selectAll = window.children.first(where: {
               $0.role == "AXButton" && $0.isEnabled && $0.matches(Self.selectAllLabels)
           }), let point = selectAll.center {
            _ = press(selectAll, at: point)
            try await Task.sleep(for: .milliseconds(120))
        }
        guard let scroll = window.children.first(where: {
            $0.role == "AXScrollArea" && $0.children.contains { $0.role == "AXList" }
        }), let list = scroll.children.first(where: { $0.role == "AXList" })
        else { throw KakaoError.drawerDownloadUnavailable }
        let bar = scroll.children.first(where: { $0.role == "AXScrollBar" })

        var completed: Set<ItemPosition> = []
        var batch: Set<ItemPosition> = []
        var names: Set<String> = []
        var summary = DownloadResult(saved: 0, failed: 0)
        var position: Double = 0
        var rechecking = false
        var photoRuns: [[String]] = [[]]
        var lastPhotoPosition: ItemPosition?
        var batchOrderVerified = true
        if selectedCount > 0 {
            // Resolve checked cards first so a retry never toggles them off.
            // An oversized set has to be cleared before it can be downloaded in batches.
            if selectedCount <= batchSize {
                let selected = selectedCount
                while batch.count < selected {
                    let (viewport, content) = try await layout(scroll: scroll, list: list, bar: bar,
                                                               position: position, pointerRest: rest)
                    for tile in tiles(in: list) {
                        if let bounds = tile.bounds, checkbox(in: tile, bounds: bounds) != nil {
                            batch.insert(itemPosition(bounds, in: content))
                            if !media { names.formUnion(fileNames(in: tile)) }
                        }
                    }
                    if position >= 1 || bar == nil { break }
                    position = nextPosition(position, viewport: viewport, content: content)
                }
                guard batch.count == selected else { throw KakaoError.drawerDownloadUnavailable }
            } else {
                try await clearSelection()
            }
            position = 0
        }

        while completed.count < expected {
            guard totalCount == expected else { throw KakaoError.drawerDownloadUnavailable }
            let (viewport, content) = try await layout(scroll: scroll, list: list, bar: bar,
                                                       position: position, pointerRest: rest)
            let visibleTiles = tiles(in: list).compactMap { tile -> (AXNode, CGRect, ItemPosition)? in
                guard let bounds = tile.bounds, viewport.insetBy(dx: 1, dy: 2).contains(checkPoint(in: bounds))
                else { return nil }
                return (tile, bounds, itemPosition(bounds, in: content))
            }.sorted { $0.2 < $1.2 }
            for (tile, bounds, item) in visibleTiles where batch.count < batchSize {
                guard !completed.contains(item), !batch.contains(item), checkbox(in: tile, bounds: bounds) == nil
                else { continue }
                if tile.find(depth: 2, where: { $0.matches(Self.expiredLabels) }) != nil {
                    if completed.insert(item).inserted { summary.skipped += 1 }
                    batchOrderVerified = false
                } else if try await select(tile, bounds: bounds) {
                    batch.insert(item)
                    if media {
                        if let lastPhotoPosition, item <= lastPhotoPosition { batchOrderVerified = false }
                        lastPhotoPosition = item
                    } else {
                        names.formUnion(fileNames(in: tile))
                    }
                }
            }
            move(to: rest)
            try await Task.sleep(for: .milliseconds(35))
            guard selectedCount == batch.count else { throw KakaoError.drawerDownloadUnavailable }

            if !batch.isEmpty && (batch.count == batchSize || position >= 1 || completed.count + batch.count == expected) {
                let (result, photoOrder) = try await downloadSelected(names: names)
                if media {
                    if batchOrderVerified, result.failed == 0, result.saved == batch.count, let order = photoOrder {
                        photoRuns[photoRuns.count - 1].append(contentsOf: order)
                    } else if photoRuns.last?.isEmpty == false {
                        photoRuns.append([])
                    }
                    batchOrderVerified = true
                }
                summary.saved += result.saved
                summary.failed += result.failed
                summary.organized += result.organized
                completed.formUnion(batch)
                batch.removeAll(keepingCapacity: true)
                names.removeAll(keepingCapacity: true)
                if completed.count == expected { break }
                try await clearSelection()
                // Resume at the same viewport; it can have unselected cards after the batch boundary.
            } else if bar == nil {
                break
            } else if position >= 1 {
                guard !rechecking else { break }
                rechecking = true
                position = 0
            } else {
                position = nextPosition(position, viewport: viewport, content: content, step: rechecking ? 0.45 : 0.72)
            }
        }
        guard completed.count == expected else { throw KakaoError.drawerDownloadUnavailable }
        if let destination, summary.organized > 0 {
            summary.folder = destination
            if media {
                try? PhotoDownloadOrder(newestFirstRuns: photoRuns.filter { !$0.isEmpty }).write(in: destination)
            }
        }
        return summary
    }

    private func downloadSelected(names: Set<String>) async throws -> (DownloadResult, [String]?) {
        try requireFocus()
        let before = destination == nil ? nil : RoomAttachmentFolder.downloads()
        guard selectedCount > 0, let button = downloadButton(), let point = button.center, press(button, at: point)
        else { throw KakaoError.drawerDownloadUnavailable }
        for _ in 0..<450 {
            try Task.checkCancellation()
            if let (nativeResult, dialog) = downloadResult() {
                var result = nativeResult
                var photoOrder: [String]?
                // The drawer counts cards; a card can produce multiple files.
                if let destination {
                    let organized = RoomAttachmentFolder.organize(
                        from: before, count: result.saved, media: media, names: names, at: destination
                    )
                    result.organized = organized.moved
                    photoOrder = organized.photoOrder
                }
                if let close: AXUIElement = dialog.attribute("AXCloseButton") {
                    AXNode(close).perform("AXPress")
                }
                try await Task.sleep(for: .milliseconds(120))
                return (result, photoOrder)
            }
            try await Task.sleep(for: .milliseconds(400))
        }
        throw KakaoError.drawerDownloadUnconfirmed
    }

    private func clearSelection() async throws {
        try requireFocus()
        guard selectedCount > 0 else { return }
        guard let label = window.children.first(where: {
            $0.role == "AXStaticText" && $0.valueString?.range(of: Self.selectionPattern, options: .regularExpression) != nil
        }), let labelFrame = label.bounds,
              let clear = window.children.first(where: {
                  guard $0.role == "AXButton", $0.isEnabled, let frame = $0.bounds else { return false }
                  return (14...23).contains(frame.width) && abs(frame.midY - labelFrame.midY) < 3
                      && (1...12).contains(labelFrame.minX - frame.maxX)
              }), let point = clear.center, press(clear, at: point)
        else { throw KakaoError.drawerDownloadUnavailable }
        try await Task.sleep(for: .milliseconds(110))
        if selectedCount != 0 { throw KakaoError.drawerDownloadUnavailable }
    }

    private func layout(scroll: AXNode, list: AXNode, bar: AXNode?, position: Double,
                        pointerRest: CGPoint) async throws -> (CGRect, CGRect) {
        try requireFocus()
        move(to: pointerRest)
        if let bar, abs((bar.attribute("AXValue") as Double? ?? 0) - position) > 0.0001,
           !bar.set("AXValue", NSNumber(value: position)) { throw KakaoError.drawerDownloadUnavailable }
        try await Task.sleep(for: .milliseconds(85))
        guard let visible = scroll.bounds, let content = list.bounds else { throw KakaoError.drawerDownloadUnavailable }
        return (visible, content)
    }

    private func tiles(in list: AXNode) -> [AXNode] {
        list.children.flatMap(\.children).filter {
            $0.role == "AXGroup" && $0.children.contains(where: { $0.role == "AXImage" })
        }
    }

    private func fileNames(in tile: AXNode) -> [String] {
        tile.children.compactMap { node in
            guard node.role == "AXStaticText", let name = node.valueString,
                  !name.contains("/"), !(name as NSString).pathExtension.isEmpty
            else { return nil }
            return name
        }
    }

    private func itemPosition(_ bounds: CGRect, in content: CGRect) -> ItemPosition {
        ItemPosition(x: Int((bounds.minX - content.minX).rounded()), y: Int((bounds.minY - content.minY).rounded()))
    }

    private func nextPosition(_ position: Double, viewport: CGRect, content: CGRect, step: CGFloat = 0.72) -> Double {
        min(1, position + Double(viewport.height * step / max(1, content.height - viewport.height)))
    }

    private func select(_ tile: AXNode, bounds: CGRect) async throws -> Bool {
        try requireFocus()
        let point = checkPoint(in: bounds)
        move(to: point)
        for _ in 0..<8 {
            if let control = checkbox(in: tile, bounds: bounds),
               control.perform("AXPress") || click(at: point, inside: window) {
                try await Task.sleep(for: .milliseconds(23))
                return true
            }
            try await Task.sleep(for: .milliseconds(18))
        }
        guard click(at: point, inside: window) else { return false }
        try await Task.sleep(for: .milliseconds(23))
        return true
    }

    private func checkbox(in tile: AXNode, bounds: CGRect) -> AXNode? {
        tile.children.first {
            guard $0.role == "AXButton", let b = $0.bounds else { return false }
            return abs(b.minX - bounds.minX - 4) < 4 && abs(b.minY - bounds.minY - 4) < 4 && (12...30).contains(b.width)
        }
    }

    private func checkPoint(in bounds: CGRect) -> CGPoint {
        CGPoint(x: bounds.minX + 13, y: bounds.minY + 13)
    }

    private func requireFocus() throws {
        try Task.checkCancellation()
        guard app.isActive, let active: AXUIElement = root.attribute("AXFocusedWindow"),
              CFEqual(active, window.element),
              window.children.contains(where: { $0.role == "AXStaticText" && $0.matches([roomName]) })
        else { throw KakaoError.drawerDownloadUnavailable }
    }

    private static let selectionPattern = #"^([\d,]+)(?:\s*개 선택|\s+selected)$"#

    private var selectedCount: Int { count(in: Self.selectionPattern) ?? 0 }
    private var totalCount: Int? { count(in: #"^([\d,]+)(?:\s*개|\s+items?)$"#) }

    private func count(in pattern: String) -> Int? {
        for child in window.children where child.role == "AXStaticText" {
            guard let value = child.valueString, value.range(of: pattern, options: .regularExpression) != nil
            else { continue }
            return Int(value.prefix { $0.isNumber || $0 == "," }.filter(\.isNumber))
        }
        return nil
    }

    private func downloadButton() -> AXNode? {
        if let identified = window.children.first(where: {
            $0.role == "AXButton" && $0.isEnabled && $0.matches(Self.downloadLabels)
        }) { return identified }

        // Current Mac client exposes unlabeled share/download buttons in the selection bar.
        guard let frame = window.bounds, selectedCount > 0 else { return nil }
        let buttons = window.children.filter {
            guard $0.role == "AXButton", let b = $0.bounds else { return false }
            return (28...36).contains(b.width) && (28...36).contains(b.height)
                && (4...55).contains(frame.maxY - b.maxY) && (8...110).contains(frame.maxX - b.maxX)
        }.sorted { ($0.center?.x ?? 0) < ($1.center?.x ?? 0) }
        guard buttons.count == 2, let share = buttons.first?.center, let download = buttons.last?.center,
              abs(share.y - download.y) < 2, (32...42).contains(download.x - share.x)
        else { return nil }
        return buttons.last?.isEnabled == true ? buttons.last : nil
    }

    private func downloadResult() -> (DownloadResult, AXNode)? {
        guard let focused: AXUIElement = root.attribute("AXFocusedWindow") else { return nil }
        let dialog = AXNode(focused)
        guard dialog.matches(["저장", "Save", "Download"]) else { return nil }
        for child in dialog.children where child.role == "AXStaticText" {
            guard let value = child.valueString,
                  value.contains("저장 완료:") && value.contains("실패:") else { continue }
            let counts = value.split(whereSeparator: { !$0.isASCII || !$0.isNumber }).compactMap { Int($0) }
            if counts.count == 2 { return (DownloadResult(saved: counts[0], failed: counts[1]), dialog) }
        }
        return nil
    }

    private func press(_ node: AXNode, at point: CGPoint) -> Bool {
        guard app.isActive else { return false }
        if node.perform("AXPress") { return true }
        return click(at: point, inside: node)
    }

    private func click(at point: CGPoint, inside node: AXNode) -> Bool {
        guard app.isActive else { return false }
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit) == .success,
              let hit, AXNode(hit).hasAncestor(node),
              let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)
        else { return false }
        down.setIntegerValueField(.mouseEventClickState, value: 1)
        up.setIntegerValueField(.mouseEventClickState, value: 1)
        down.post(tap: .cgSessionEventTap)
        up.post(tap: .cgSessionEventTap)
        return true
    }

    private func move(to point: CGPoint) {
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?
            .post(tap: .cgSessionEventTap)
    }
}
