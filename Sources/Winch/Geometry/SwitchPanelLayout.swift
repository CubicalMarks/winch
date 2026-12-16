import CoreGraphics

struct SwitchPanelLayout {
    struct Card {
        let width: CGFloat
        let height: CGFloat
        let preview: CGSize?
    }

    let padding: CGFloat = 18
    let spacing: CGFloat = 10
    let cardInset: CGFloat = 6
    let titleHeight: CGFloat = 22
    let footerHeight: CGFloat = 31
    let cards: [Card]
    let rows: [Range<Int>]
    let frame: CGRect

    init(area: CGRect, windows: [CGSize], thumbnailWidth: CGFloat?) {
        let screenWidth = max(1, area.width - 2 * padding)
        let availableWidth = thumbnailWidth == nil ? min(screenWidth, 4 * 224 + 3 * spacing + 2 * padding) : screenWidth
        let rowLimit = max(1, availableWidth - 2 * padding)
        let inset = cardInset
        let headerHeight = titleHeight
        if let thumbnailWidth {
            let maxWidth = max(1, min(thumbnailWidth, rowLimit - 2 * inset))
            let maxHeight = max(1, min(maxWidth * 9 / 16, area.height - 4 * padding - footerHeight - headerHeight - 3 * inset))
            cards = windows.map { window in
                let source = window.width > 0 && window.height > 0 ? window : CGSize(width: 16, height: 9)
                let scale = min(maxWidth / source.width, maxHeight / source.height)
                let preview = CGSize(width: source.width * scale, height: source.height * scale)
                return Card(
                    width: min(rowLimit, max(110, preview.width + 2 * inset)),
                    height: headerHeight + preview.height + 3 * inset,
                    preview: preview
                )
            }
        } else {
            cards = windows.map { _ in Card(width: min(224, rowLimit), height: 42, preview: nil) }
        }

        var rows: [Range<Int>] = []
        var rowStart = 0
        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widestRow: CGFloat = 0
        var contentHeight: CGFloat = 0
        for (index, card) in cards.enumerated() {
            if index > rowStart && rowWidth + spacing + card.width > rowLimit {
                rows.append(rowStart..<index)
                widestRow = max(widestRow, rowWidth)
                contentHeight += rowHeight + spacing
                rowStart = index
                rowWidth = 0
                rowHeight = 0
            }
            rowWidth += (index == rowStart ? 0 : spacing) + card.width
            rowHeight = max(rowHeight, card.height)
        }
        if rowStart < cards.count { rows.append(rowStart..<cards.count) }
        self.rows = rows
        let width = min(availableWidth, max(296, max(widestRow, rowWidth) + 2 * padding))
        let height = min(max(1, area.height - 2 * padding), contentHeight + rowHeight + 2 * padding + footerHeight)
        frame = CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height)
    }

    func adjacentCard(from selected: Int, rowOffset: Int) -> Int? {
        guard let row = rows.firstIndex(where: { $0.contains(selected) }), rows.indices.contains(row + rowOffset) else { return nil }
        let targetRow = rows[row + rowOffset]
        let x = center(of: selected, in: rows[row])
        return targetRow.min { abs(center(of: $0, in: targetRow) - x) < abs(center(of: $1, in: targetRow) - x) }
    }

    func initialPreviewIndices(around selected: Int) -> [Int] {
        guard let row = rows.firstIndex(where: { $0.contains(selected) }) else { return [] }
        var space = frame.height - footerHeight - padding
        var indices: [Int] = []
        for visible in rows[row...] {
            indices.append(contentsOf: visible)
            space -= (cards[visible].map(\.height).max() ?? 0) + spacing
            if space <= 0 { break }
        }
        return indices
    }

    private func center(of card: Int, in row: Range<Int>) -> CGFloat {
        let rowWidth = cards[row].reduce(0) { $0 + $1.width } + CGFloat(row.count - 1) * spacing
        let leadingWidth = cards[row.lowerBound..<card].reduce(0) { $0 + $1.width } + CGFloat(card - row.lowerBound) * spacing
        return leadingWidth + cards[card].width / 2 - rowWidth / 2
    }
}
