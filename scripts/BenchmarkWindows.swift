import AppKit
import Carbon.HIToolbox

// Temporary targets for the opt-in desktop benchmark. Exit when the driver closes stdin.
let app = NSApplication.shared
app.setActivationPolicy(.regular)
app.finishLaunching()
guard CommandLine.arguments.count == 2, let count = Int(CommandLine.arguments[1]), (2...50).contains(count),
    let screen = NSScreen.main?.visibleFrame
else { exit(1) }
var windows: [NSWindow] = []
for index in 0..<count {
    let frame = CGRect(
        x: screen.midX - 330 + CGFloat(index % 6) * 32, y: screen.midY - 240 + CGFloat(index % 5) * 32, width: 520, height: 360)
    let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.title = "Winch benchmark \(index)"
    window.backgroundColor = NSColor(hue: CGFloat(index % 10) / 10, saturation: 0.4, brightness: 0.8, alpha: 1)
    window.isReleasedWhenClosed = false
    window.makeKeyAndOrderFront(nil)
    windows.append(window)
}
app.activate()
print(windows.map { String($0.windowNumber) }.joined(separator: " "))
fflush(stdout)

DispatchQueue.global().async {
    while let line = readLine() {
        let fields = line.split(separator: " ")
        guard fields.count == 2, let pid = pid_t(fields[0]), pid > 0 else { continue }
        let key = CGKeyCode(fields[1] == "tab" ? kVK_Tab : kVK_Escape)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down)
            event?.flags = []
            event?.postToPid(pid)
        }
    }
    exit(0)
}
app.run()
