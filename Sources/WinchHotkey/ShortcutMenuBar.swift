import AppKit
import WinchVersion

extension NSMenu {
    @discardableResult
    fileprivate func add(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
        addItem(withTitle: title, action: action, keyEquivalent: key)
    }
}

extension ShortcutEditor: NSMenuItemValidation {
    func installMenus() {
        let bar = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let menu = NSMenu(title: title)
            bar.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
            return menu
        }
        let app = menu("Winch Shortcuts")
        app.add("About Winch Shortcuts", #selector(about)).target = self
        app.addItem(.separator())
        app.add("Hide Winch Shortcuts", #selector(NSApplication.hide(_:)), "h")
        app.add("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h")
            .keyEquivalentModifierMask = [.command, .option]
        app.add("Show All", #selector(NSApplication.unhideAllApplications(_:)))
        app.addItem(.separator())
        app.add("Quit Winch Shortcuts", #selector(NSApplication.terminate(_:)), "q")

        let file = menu("File")
        file.add("New Shortcut", #selector(addShortcut), "n").target = self
        file.add("Close", #selector(NSWindow.performClose(_:)), "w")
        file.addItem(.separator())
        file.add("Save", #selector(saveFile), "s").target = self
        file.add("Save & Reload", #selector(saveAndReload), "S").target = self
        file.add("Reveal Config in Finder", #selector(reveal)).target = self

        let edit = menu("Edit")
        edit.add("Cut", #selector(NSText.cut(_:)), "x")
        edit.add("Copy", #selector(NSText.copy(_:)), "c")
        edit.add("Paste", #selector(NSText.paste(_:)), "v")
        edit.add("Select All", #selector(NSText.selectAll(_:)), "a")
        edit.addItem(.separator())
        edit.add("Find Shortcut…", #selector(findShortcut), "f").target = self

        menu("Tools").add("Key Inspector", #selector(inspectKeys)).target = self

        let windows = menu("Window")
        windows.add("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
        windows.add("Zoom", #selector(NSWindow.performZoom(_:)))
        windows.addItem(.separator())
        windows.add("Bring All to Front", #selector(NSApplication.arrangeInFront(_:)))

        let help = menu("Help")
        help.add("Winch Help", #selector(openHelp)).target = self

        NSApp.mainMenu = bar
        NSApp.windowsMenu = windows
        NSApp.helpMenu = help
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(about) || item.action == #selector(openHelp) { return true }
        guard draft == nil, NSApp.modalWindow == nil else { return false }
        switch item.action {
        case #selector(saveFile): return document.changed
        case #selector(saveAndReload): return reloadAvailable
        case #selector(reveal): return FileManager.default.fileExists(atPath: document.file.path)
        default: return true
        }
    }

    @objc private func about() {
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Winch Shortcuts", .applicationVersion: WinchVersion.banner("Winch"), .version: "",
        ])
    }

    @objc private func saveFile() { save() }
    @objc private func reveal() { NSWorkspace.shared.activateFileViewerSelecting([document.file]) }
    @objc private func openHelp() {
        NSWorkspace.shared.open(URL(string: "https://winch.terminal.se/docs.html#winch-hotkey")!)
    }

    @objc private func inspectKeys() {
        do { try HotkeyWatch.inspect() } catch { NSAlert(error: error).runModal() }
    }
}
