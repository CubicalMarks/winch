// Render the Finder background at both standard and Retina resolutions.
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let landscape = NSImage(contentsOfFile: "scripts/dmg-landscape.png")!
let width = 660
let finderBars = 56
let height = 408 + finderBars
let ink = NSColor(srgbRed: 0.063, green: 0.176, blue: 0.129, alpha: 1)
let gold = NSColor(srgbRed: 1, green: 0.655, blue: 0.098, alpha: 1)

func box(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ color: NSColor) {
    color.setFill()
    NSRect(x: x, y: y, width: w, height: h).fill()
}

func text(_ title: String, y: Int, size: CGFloat, weight: NSFont.Weight) {
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: ink,
    ]
    let label = NSAttributedString(string: title, attributes: attributes)
    label.draw(at: NSPoint(x: (CGFloat(width) - label.size().width) / 2, y: CGFloat(y)))
}

func draw() {
    box(0, 0, width, height, NSColor(srgbRed: 0.988, green: 0.984, blue: 0.937, alpha: 1))
    NSGraphicsContext.current?.imageInterpolation = .none
    // Join the outer hills before the transparent valley reaches the bottom of the window.
    let hillWidth = landscape.size.width * 0.4
    for side in 0...1 {
        landscape.draw(
            in: NSRect(x: side * width / 2, y: 0, width: width / 2, height: 146 + finderBars),
            from: NSRect(x: CGFloat(side) * (landscape.size.width - hillWidth), y: 0, width: hillWidth, height: landscape.size.height),
            operation: .sourceOver, fraction: 1)
    }
    NSGraphicsContext.current?.cgContext.translateBy(x: 0, y: CGFloat(finderBars))

    // Lowercase pixel lettering with a terminal cursor.
    let rows = [
        "00000  1  00000  00000  10000",
        "00000  0  00000  00000  10000",
        "10001  1  11110  01111  11110",
        "10001  1  10001  10000  10001",
        "10101  1  10001  10000  10001",
        "10101  1  10001  10000  10001",
        "01010  1  10001  01111  10001",
    ]
    for (row, line) in rows.enumerated() {
        for (column, pixel) in line.enumerated() where pixel == "1" {
            box(225 + column * 6, 365 - row * 6, 8, 8, ink)
        }
    }
    box(413, 329, 24, 8, gold)
    text("Drag Winch to Applications", y: 283, size: 23, weight: .semibold)

    // Leave the two icons and their localized labels to Finder.
    for x in stride(from: 264, through: 284, by: 10) { box(x, 211, 5, 6, ink) }
    box(294, 211, 100, 6, ink)
    for step in 1...4 {
        box(388 - step * 6, 211 + step * 6, 12, 6, ink)
        box(388 - step * 6, 211 - step * 6, 12, 6, ink)
    }
    text("Open Winch to set up your shortcuts in Terminal.", y: 64, size: 15, weight: .medium)
}

for scale in 1...2 {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width * scale, pixelsHigh: height * scale,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    bitmap.size = NSSize(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    let filename = scale == 1 ? "install.png" : "install@2x.png"
    try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(filename))
}
