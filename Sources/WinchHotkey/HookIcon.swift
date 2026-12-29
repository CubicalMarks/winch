import AppKit

extension NSImage {
    static func winchHook() -> NSImage {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: true) { _ in
            let hook = NSBezierPath()
            hook.move(to: NSPoint(x: 1, y: 0))
            hook.line(to: NSPoint(x: 15, y: 0))
            hook.line(to: NSPoint(x: 12, y: 5))
            hook.line(to: NSPoint(x: 10, y: 5))
            hook.line(to: NSPoint(x: 10, y: 6))
            hook.curve(to: NSPoint(x: 14, y: 11.5), controlPoint1: NSPoint(x: 10, y: 7.5), controlPoint2: NSPoint(x: 14, y: 8.5))
            hook.curve(to: NSPoint(x: 2, y: 8.5), controlPoint1: NSPoint(x: 14, y: 17.5), controlPoint2: NSPoint(x: 0, y: 18.5))
            hook.line(to: NSPoint(x: 4, y: 7.5))
            hook.line(to: NSPoint(x: 5, y: 11.5))
            hook.curve(to: NSPoint(x: 10, y: 10.5), controlPoint1: NSPoint(x: 5.5, y: 13.5), controlPoint2: NSPoint(x: 10, y: 12.5))
            hook.line(to: NSPoint(x: 7, y: 6.5))
            hook.line(to: NSPoint(x: 7, y: 5))
            hook.line(to: NSPoint(x: 4, y: 5))
            hook.close()
            NSColor.black.setFill()
            hook.fill()

            // Cut the hazard stripes out of the template.
            for x: CGFloat in [3.5, 8.5] {
                let stripe = NSBezierPath()
                stripe.move(to: NSPoint(x: x, y: 0.8))
                stripe.line(to: NSPoint(x: x + 2, y: 0.8))
                stripe.line(to: NSPoint(x: x + 5.2, y: 4.2))
                stripe.line(to: NSPoint(x: x + 3.2, y: 4.2))
                stripe.close()
                NSGraphicsContext.current?.cgContext.setBlendMode(.clear)
                stripe.fill()
            }
            return true
        }
        image.size = NSSize(width: 15, height: 15)
        image.isTemplate = true
        image.accessibilityDescription = "Winch"
        return image
    }
}
