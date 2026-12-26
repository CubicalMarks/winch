import CoreGraphics

struct SwitchPanelLayout {
    struct Card {
        let width: CGFloat
        let height: CGFloat
        let preview: CGSize?
    }

    private static let minimumPanelWidth: CGFloat = 296
    private static let minimumPreviewPanelWidth: CGFloat = 1000
    private static let maximumPreviewPanelWidth: CGFloat = 1800
    private static let previewPanelWidthFraction: CGFloat = 0.8
    private static let previewPanelWidthToDisplayHeight: CGFloat = 1.35
    private static let minimumPreviewCardWidth: CGFloat = 110
    private static let titleOnlyCardWidth: CGFloat = 224
    private static let titleOnlyCardHeight: CGFloat = 42
    private static let preferredTitleOnlyCardsPerRow: CGFloat = 4

    let padding: CGFloat = 18
    let spacing: CGFloat = 10
    let cardInset: CGFloat = 6
    let titleHeight: CGFloat = 22
    let footerHeight: CGFloat = 44
    private let area: CGRect
    private let thumbnailWidth: CGFloat?
    let style: SwitchStyle
    let cards: [Card]
    let rows: [Range<Int>]
    private let rowBounds: [Range<CGFloat>]
    let frame: CGRect
    let requiresScrolling: Bool

    init(
        area: CGRect, windows: [CGSize], thumbnailWidth: CGFloat?, style: SwitchStyle = .thumbnails,
        maximumWidth: CGFloat = .infinity
    ) {
        self.area = area
        self.thumbnailWidth = thumbnailWidth
        self.style = style
        let screenWidth = max(1, area.width - 2 * padding)
        // Use the display's usable size in points. On smaller displays, use
        // the available width so the preview setting can still fit.
        let previewWidth = max(
            Self.minimumPreviewPanelWidth,
            min(
                Self.maximumPreviewPanelWidth, area.width * Self.previewPanelWidthFraction,
                area.height * Self.previewPanelWidthToDisplayHeight
            )
        )
        let titleOnlyCount = Self.preferredTitleOnlyCardsPerRow
        let titleOnlyWidth = titleOnlyCount * Self.titleOnlyCardWidth + (titleOnlyCount - 1) * spacing + 2 * padding
        let preferredWidth: CGFloat =
            switch style {
            case .thumbnails: thumbnailWidth == nil ? titleOnlyWidth : previewWidth
            case .icons: 690
            case .list: 460
            }
        let availableWidth = min(screenWidth, preferredWidth, maximumWidth)
        let rowLimit = max(1, availableWidth - 2 * padding)
        let inset = cardInset
        let headerHeight = titleHeight
        if style == .icons {
            cards = Array(repeating: Card(width: min(106, rowLimit), height: 96, preview: nil), count: windows.count)
        } else if style == .thumbnails, let thumbnailWidth {
            let maxWidth = max(1, min(thumbnailWidth, rowLimit - 2 * inset))
            let maxHeight = max(1, min(maxWidth * 9 / 16, area.height - 4 * padding - footerHeight - headerHeight - 3 * inset))
            cards = windows.map { window in
                let source = window.width > 0 && window.height > 0 ? window : CGSize(width: 16, height: 9)
                let scale = min(maxWidth / source.width, maxHeight / source.height)
                let preview = CGSize(width: source.width * scale, height: source.height * scale)
                return Card(
                    width: min(rowLimit, max(Self.minimumPreviewCardWidth, preview.width + 2 * inset)),
                    height: headerHeight + preview.height + 3 * inset,
                    preview: preview
                )
            }
        } else {
            let width = style == .list ? rowLimit : min(Self.titleOnlyCardWidth, rowLimit)
            cards = Array(repeating: Card(width: width, height: Self.titleOnlyCardHeight, preview: nil), count: windows.count)
        }

        let maxHeight = max(1, area.height - 2 * padding)
        let chromeHeight = 2 * padding + footerHeight
        var layout = Self.packRows(cards, spacing: spacing, limit: rowLimit)
        if layout.height + chromeHeight > maxHeight {
            // Uneven row heights can make the most balanced widths scroll.
            let shorter = Self.packRows(cards, spacing: spacing, limit: rowLimit, preferShorter: true)
            if shorter.height + chromeHeight <= maxHeight { layout = shorter }
        }
        rows = layout.rows
        var top = padding
        var bounds: [Range<CGFloat>] = []
        var widestRow: CGFloat = 0
        for row in layout.rows {
            let bottom = top + (cards[row].map(\.height).max() ?? 0)
            bounds.append(top..<bottom)
            top = bottom + spacing
            widestRow = max(widestRow, cards[row].reduce(0) { $0 + $1.width } + CGFloat(row.count - 1) * spacing)
        }
        rowBounds = bounds
        let width = min(availableWidth, max(Self.minimumPanelWidth, widestRow + 2 * padding))
        let totalHeight = layout.height + chromeHeight
        let height = min(maxHeight, totalHeight)
        requiresScrolling = height < totalHeight
        frame = CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height)
    }

    func reflow(windows: [CGSize], maximumWidth: CGFloat = .infinity) -> SwitchPanelLayout {
        SwitchPanelLayout(area: area, windows: windows, thumbnailWidth: thumbnailWidth, style: style, maximumWidth: maximumWidth)
    }

    private static func packRows(
        _ cards: [Card], spacing: CGFloat, limit: CGFloat, preferShorter: Bool = false
    ) -> (rows: [Range<Int>], height: CGFloat) {
        struct Plan {
            let height: CGFloat
            let count: Int
            let unevenness: CGFloat
            let end: Int

            func isBetter(than other: Self, preferShorter: Bool) -> Bool {
                if preferShorter && height != other.height { return height < other.height }
                if count != other.count { return count < other.count }
                return unevenness <= other.unevenness
            }
        }
        let empty = Plan(height: 0, count: 0, unevenness: 0, end: cards.count)
        let unplanned = Plan(height: .infinity, count: cards.count + 1, unevenness: .infinity, end: cards.count)
        var plans = Array(repeating: unplanned, count: cards.count + 1)
        plans[cards.count] = empty
        // Squared unused widths favor similarly sized rows when fit and row counts tie.
        for start in cards.indices.reversed() {
            var width: CGFloat = 0
            var height: CGFloat = 0
            for index in start..<cards.count {
                width += cards[index].width + (index == start ? 0 : spacing)
                guard width <= limit else { break }
                height = max(height, cards[index].height)
                let tail = plans[index + 1]
                let remainingWidth = limit - width
                let plan = Plan(
                    height: height + tail.height + (tail.count == 0 ? 0 : spacing),
                    count: tail.count + 1, unevenness: tail.unevenness + remainingWidth * remainingWidth, end: index + 1
                )
                if plan.isBetter(than: plans[start], preferShorter: preferShorter) { plans[start] = plan }
            }
        }
        var rows: [Range<Int>] = []
        var start = 0
        while start < cards.count {
            let end = plans[start].end
            rows.append(start..<end)
            start = end
        }
        return (rows, plans[0].height)
    }

    private func rowIndex(containing card: Int) -> Int? {
        rows.firstIndex { $0.contains(card) }
    }

    // Rows are measured down from the scroll content's top. AppKit screen coordinates run upwards.
    func aliasEditorFrame(size: CGSize, selected: Int, scrollOffset: CGFloat) -> CGRect {
        guard let row = rowIndex(containing: selected) else { return frame }
        let top = frame.maxY - rowBounds[row].lowerBound + scrollOffset
        let bottom = top - cards[selected].height
        let below = bottom - spacing - size.height
        let above = top + spacing
        // Use the footer when editing the last row, leaving compact pickers unobscured.
        let preferBelow = (row == rows.indices.last && below >= area.minY) || bottom - area.minY >= area.maxY - top
        let x = frame.midX + center(of: selected, in: rows[row]) - size.width / 2
        let y = preferBelow ? below : above
        return CGRect(
            x: max(area.minX, min(x, area.maxX - size.width)),
            y: max(area.minY, min(y, area.maxY - size.height)), width: size.width, height: size.height)
    }

    func adjacentCard(from selected: Int, rowOffset: Int) -> Int? {
        guard let row = rowIndex(containing: selected), rows.indices.contains(row + rowOffset) else { return nil }
        let targetRow = rows[row + rowOffset]
        let x = center(of: selected, in: rows[row])
        return targetRow.min { abs(center(of: $0, in: targetRow) - x) < abs(center(of: $1, in: targetRow) - x) }
    }

    func initialVisibleRows(around selected: Int) -> Range<Int> {
        guard requiresScrolling else { return rows.indices }
        guard let row = rowIndex(containing: selected) else { return 0..<0 }
        let height = max(1, frame.height - footerHeight)
        let top = max(0, rowBounds[row].upperBound - height)
        return visibleRows(in: top..<(top + height))
    }

    func isVisible(_ index: Int, in viewport: Range<CGFloat>) -> Bool {
        guard let row = rowIndex(containing: index) else { return false }
        let top = rowBounds[row].lowerBound
        return (top..<(top + cards[index].height)).overlaps(viewport)
    }

    func visibleRows(in viewport: Range<CGFloat>) -> Range<Int> {
        guard !viewport.isEmpty, let first = rowBounds.firstIndex(where: { $0.overlaps(viewport) }) else { return 0..<0 }
        let end = rowBounds[first...].firstIndex { $0.lowerBound >= viewport.upperBound } ?? rows.count
        return first..<end
    }

    func adjacentPreviewIndices(to visible: Range<Int>) -> [Int] {
        guard !visible.isEmpty else { return [] }
        return [visible.lowerBound - 1, visible.upperBound].filter { rows.indices.contains($0) }.flatMap { rows[$0] }
    }

    private func center(of card: Int, in row: Range<Int>) -> CGFloat {
        let rowWidth = cards[row].reduce(0) { $0 + $1.width } + CGFloat(row.count - 1) * spacing
        let leadingWidth = cards[row.lowerBound..<card].reduce(0) { $0 + $1.width } + CGFloat(card - row.lowerBound) * spacing
        return leadingWidth + cards[card].width / 2 - rowWidth / 2
    }
}
