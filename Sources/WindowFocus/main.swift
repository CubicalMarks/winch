import AppKit
import CoreGraphics
import ApplicationServices
import Foundation

func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(
        element, name as CFString, &value
    ) == .success else { return nil }

    return value as? T
}

func frame(_ window: AXUIElement) -> CGRect? {
    guard
        let position: AXValue = attribute(window, kAXPositionAttribute),
        let size: AXValue = attribute(window, kAXSizeAttribute)
    else { return nil }

    var p = CGPoint.zero
    var s = CGSize.zero

    guard
        AXValueGetValue(position, .cgPoint, &p),
        AXValueGetValue(size, .cgSize, &s)
    else { return nil }

    return CGRect(origin: p, size: s)
}

func activeDisplayBounds() -> [CGRect] {
    var count: UInt32 = 0
    guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else {
        return []
    }

    var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
    guard CGGetActiveDisplayList(UInt32(displays.count), &displays, &count) == .success else {
        return []
    }

    return displays.prefix(Int(count)).map(CGDisplayBounds)
}

func visibleWindows() -> [Window] {
    guard let list = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements],
        kCGNullWindowID
    ) as? [[String: Any]] else { return [] }

    return list.compactMap { info in
        guard
            let layer = info[kCGWindowLayer as String] as? Int,
            layer == 0,
            let pid = info[kCGWindowOwnerPID as String] as? pid_t,
            let id = info[kCGWindowNumber as String] as? CGWindowID,
            let bounds = info[kCGWindowBounds as String] as? NSDictionary,
            let rect = CGRect(dictionaryRepresentation: bounds)
        else { return nil }

        guard rect.width > 50, rect.height > 50 else {
            return nil
        }

        return Window(pid: pid, frame: rect, id: id)
    }
}

@_silgen_name("_AXUIElementGetWindow")
func AXUIElementGetWindow(
    _ element: AXUIElement,
    _ identifier: UnsafeMutablePointer<CGWindowID>
) -> AXError

func windowID(_ window: AXUIElement) -> CGWindowID? {
    var id: CGWindowID = 0
    return AXUIElementGetWindow(window, &id) == .success ? id : nil
}

func matchingWindow(_ target: Window) -> AXUIElement? {
    let app = AXUIElementCreateApplication(target.pid)

    guard let windows: [AXUIElement] = attribute(
        app, kAXWindowsAttribute
    ) else { return nil }

    return windows.first { windowID($0) == target.id }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

// MARK: - Main
guard let command = WindowCommand(arguments: Array(CommandLine.arguments.dropFirst())) else {
    fail("""
    Usage: window-focus left|right|up|down
           window-focus move left|right|up|down [-step POINTS] [-force]
           window-focus increase|decrease horizontal|vertical [-step POINTS]
    """)
}

guard AXIsProcessTrusted() else {
    FileHandle.standardError.write(Data("Accessibility permission required.\n".utf8))
    exit(1)
}

guard let activeApp = NSWorkspace.shared.frontmostApplication else {
    exit(1)
}

let activeElement = AXUIElementCreateApplication(
    activeApp.processIdentifier
)

let focusedWindow: AXUIElement? = attribute(
    activeElement, kAXFocusedWindowAttribute
)

switch command {
case .move(let move):
    guard let focusedWindow else { fail("No focused window to move.") }
    withWindowGeometryLock {
        moveWindow(focusedWindow, using: move, in: activeElement)
    }
case .resize(let resize):
    guard let focusedWindow else { fail("No focused window to resize.") }
    withWindowGeometryLock {
        resizeWindow(focusedWindow, using: resize, in: activeElement)
    }
case .focus(let direction):
    let sourceFrame: CGRect

    if let window = focusedWindow, let rect = frame(window) {
        sourceFrame = rect
    } else {
        let point = CGEvent(source: nil)?.location ?? .zero
        sourceFrame = CGRect(origin: point, size: .zero)
    }

    let candidates = rankedCandidates(
        in: visibleWindows(),
        from: sourceFrame,
        toward: direction,
        focusedWindowID: focusedWindow.flatMap(windowID),
        displays: activeDisplayBounds()
    )

    for candidate in candidates {
        guard let window = matchingWindow(candidate) else {
            continue
        }

        if let focusedWindow, CFEqual(window, focusedWindow) {
            continue
        }

        if candidate.pid != activeApp.processIdentifier {
            NSRunningApplication(
                processIdentifier: candidate.pid
            )?.activate(options: [])
        }

        AXUIElementPerformAction(
            window, kAXRaiseAction as CFString
        )

        AXUIElementSetAttributeValue(
            window,
            kAXMainAttribute as CFString,
            kCFBooleanTrue
        )

        AXUIElementSetAttributeValue(
            window,
            kAXFocusedAttribute as CFString,
            kCFBooleanTrue
        )

        break
    }
}
