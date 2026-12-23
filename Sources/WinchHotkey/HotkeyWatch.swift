import AppKit
import Carbon
import SwiftUI

struct WatchedKeys {
    private let quitOnControlC: Bool

    init(quitOnControlC: Bool = false) {
        self.quitOnControlC = quitOnControlC
    }

    enum Action: Equatable {
        case pass, consume, finish
        case show(String)
    }

    mutating func inspect(_ type: CGEventType, key: Hotkey, isRepeat: Bool = false) -> Action {
        let code = key.keyCode
        switch type {
        case .flagsChanged:
            modifiersChanged(key.modifiers)
            return .pass
        case .keyDown:
            guard !isRepeat else { return .consume }
            if code == kVK_Escape && key.modifiers.isEmpty { return .finish }
            if quitOnControlC && code == kVK_ANSI_C && key.modifiers == .maskControl { return .finish }
            keyDown(key)
            return .show("\(key.hexCode)\t\(key.binding)")
        case .keyUp:
            keyUp(code)
            return .consume
        default:
            return .pass
        }
    }

    private(set) var held: CGEventFlags = []
    private(set) var key: Hotkey?
    private(set) var pressed = false

    mutating func modifiersChanged(_ flags: CGEventFlags) {
        if !flags.subtracting(held).isEmpty && !pressed { key = nil }
        held = flags
    }

    mutating func keyDown(_ value: Hotkey) {
        held = value.modifiers
        key = value
        pressed = true
    }

    mutating func keyUp(_ code: CGKeyCode) {
        if key?.keyCode == code { pressed = false }
    }
}

final class HotkeyWatch: NSWindow {
    private var keys = WatchedKeys()
    private let host = NSHostingView(rootView: KeyInspector(keys: WatchedKeys()))

    override var canBecomeKey: Bool { true }

    static func run() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        try inspect(reportKeys: true)
    }

    static func inspect(reportKeys: Bool = false) throws {
        let app = NSApplication.shared
        let window = HotkeyWatch(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 200),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.setAccessibilityLabel("Winch key inspector")
        window.contentView = window.host
        window.center()
        let listener = HotkeyListener { type, key, isRepeat in
            guard window.isKeyWindow, app.isActive, type != .leftMouseDown else { return false }
            let action = window.keys.inspect(type, key: key, isRepeat: isRepeat)
            window.host.rootView = KeyInspector(keys: window.keys)
            return handle(action, reportKeys: reportKeys) { window.close() }
        }
        try listener.run {
            app.activate()
            app.runModal(for: window)
        }
    }

    private static func handle(_ action: WatchedKeys.Action, reportKeys: Bool = true, finish: () -> Void) -> Bool {
        switch action {
        case .pass: return false
        case .consume: break
        case .finish: finish()
        case .show(let line):
            guard reportKeys else { return true }
            print(line)
            fflush(stdout)
        }
        return true
    }

    static func runInTerminal() throws {
        guard isatty(STDIN_FILENO) == 1, tcgetpgrp(STDIN_FILENO) == getpgrp(),
            let terminal = NSWorkspace.shared.frontmostApplication, isAncestor(terminal.processIdentifier)
        else { throw HotkeyError("Run -watch-cli in a focused local terminal.") }

        guard HotkeyPermission.accessibility.granted else { throw HotkeyPermission.accessibility }
        guard let window = TerminalWindow(pid: terminal.processIdentifier) else {
            throw HotkeyError("Could not identify the focused terminal window.")
        }

        var keys = WatchedKeys(quitOnControlC: true)
        let listener = HotkeyListener { type, key, isRepeat in
            guard type != .leftMouseDown, terminal.isActive, tcgetpgrp(STDIN_FILENO) == getpgrp(), window.isFocused else {
                CFRunLoopStop(CFRunLoopGetCurrent())
                return false
            }
            return handle(keys.inspect(type, key: key, isRepeat: isRepeat)) { CFRunLoopStop(CFRunLoopGetCurrent()) }
        }
        try listener.run {
            fputs("Press a shortcut. Escape or Control–C to finish.\n", stderr)
            CFRunLoopRun()
        }
    }

    // Only attach to the terminal that launched us, never an unrelated frontmost app.
    static func isAncestor(_ pid: pid_t, startingAt parentPID: pid_t = getppid()) -> Bool {
        var parent = parentPID
        while parent > 1 {
            if parent == pid { return true }
            // The full BSD info request fails for the root-owned login process.
            var info = proc_bsdshortinfo()
            let size = Int32(MemoryLayout.size(ofValue: info))
            guard proc_pidinfo(parent, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { return false }
            parent = pid_t(info.pbsi_ppid)
        }
        return false
    }

    override func resignKey() {
        keys = WatchedKeys()
        host.rootView = KeyInspector(keys: keys)
        super.resignKey()
    }

    override func close() {
        NSApp.stopModal()
        super.close()
    }
}

extension Hotkey {
    static let symbols = [
        "ctrl": "⌃", "alt": "⌥", "shift": "⇧", "cmd": "⌘", "fn": "fn",
        "left": "←", "right": "→", "up": "↑", "down": "↓", "tab": "⇥",
        "leftbracket": "[", "rightbracket": "]", "backslash": "\\", "slash": "/", "semicolon": ";",
        "equal": "=", "minus": "−", "comma": ",", "period": ".", "quote": "'", "grave": "`",
        "delete": "⌦", "pageup": "⇞", "pagedown": "⇟", "home": "↖", "end": "↘",
        "backspace": "⌫", "return": "↩", "escape": "⎋", "space": "Space",
    ]

    static func keycap(_ name: String) -> String {
        symbols[name] ?? (name.hasPrefix("0x") ? name : name.uppercased())
    }

    var display: String {
        (Self.modifierNames(modifiers) + [keyName]).map { Self.symbols[$0] ?? $0.uppercased() }.joined(separator: " ")
    }
}

private struct KeyInspector: View {
    let keys: WatchedKeys
    @State private var copied = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 19)
        VStack(spacing: 0) {
            HStack {
                Label("Key inspector", systemImage: "keyboard")
                Spacer()
                Button {
                    NSApp.keyWindow?.close()
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 16))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
                .help("Close (Esc)")
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.secondary)
            Group {
                if keys.held.isEmpty && keys.key == nil {
                    Text("Press a key or shortcut").font(.system(size: 19, weight: .medium))
                } else {
                    Keycaps(key: keys.key, held: keys.held, pressed: keys.pressed)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: keys.pressed)
            Divider()
            HStack(spacing: 10) {
                if let key = keys.key {
                    Text(key.hexCode).foregroundStyle(.secondary)
                    Text(key.binding).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    Button {
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.setString(key.binding, forType: .string)
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .contentTransition(.symbolEffect(.replace))
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: copied)
                            .frame(width: 20)
                    }
                    .buttonStyle(.plain)
                    .task(id: copied) {
                        guard copied else { return }
                        try? await Task.sleep(for: .seconds(1))
                        if !Task.isCancelled { copied = false }
                    }
                    .help(copied ? "Copied" : "Copy binding")
                    .accessibilityLabel("Copy binding")
                } else {
                    Text("Hold modifiers to see them here").foregroundStyle(.secondary)
                    Spacer()
                    Text("Esc to close").foregroundStyle(.secondary)
                }
            }
            .font(keys.key == nil ? .system(size: 12) : .system(size: 13, design: .monospaced))
            .frame(height: 18)
            .padding(.top, 14)
        }
        .onChange(of: keys.key) { copied = false }
        .padding(20)
        .background(.regularMaterial, in: shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.15), lineWidth: 1).allowsHitTesting(false))
        .clipShape(shape)
    }

}

struct Keycaps: View {
    let key: Hotkey?
    var held: CGEventFlags = []
    var pressed = false
    var scale: CGFloat = 1

    var body: some View {
        let active = Hotkey.modifierNames(held)
        let modifiers = key.map { Hotkey.modifierNames($0.modifiers) } ?? active
        HStack(spacing: 8 * scale) {
            ForEach(modifiers, id: \.self) { name in Keycap(name: name, active: active.contains(name), scale: scale) }
            if let key { Keycap(name: key.keyName, active: pressed, scale: scale) }
        }
    }
}

private struct Keycap: View {
    let name: String
    let active: Bool
    let scale: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12 * scale)
        let accent = Color(nsColor: .controlAccentColor)
        Text(Hotkey.keycap(name))
            .font(.system(size: 27 * scale, weight: .medium, design: .rounded))
            .lineLimit(1).minimumScaleFactor(0.46)
            .padding(.horizontal, 8 * scale)
            .frame(minWidth: 54 * scale).frame(height: 56 * scale)
            .background((active ? accent : .primary).opacity(active ? 0.28 : 0.09), in: shape)
            .overlay(shape.strokeBorder(active ? accent : .primary.opacity(0.24), lineWidth: 1.5 * scale))
            .offset(y: active ? 2 : 0)
            .accessibilityLabel(name)
    }
}
