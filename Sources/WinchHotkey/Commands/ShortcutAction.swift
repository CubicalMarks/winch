import Foundation
import WinchAliases

struct ShortcutAction {
    enum Kind: String, CaseIterable {
        case focus, focusAlias, alias, swap, move, snap, grow, shrink, summon, undo, zen, desktop, switcher
        case close, minimize, restore, raise, fullscreen, hide, unhide, quit
        case shell

        var title: String {
            switch self {
            case .focusAlias: "Focus alias"
            case .alias: "Edit aliases"
            case .switcher: "Switch windows"
            case .desktop: "Switch desktop"
            case .shell: "Shell command"
            case .fullscreen: "Toggle full screen"
            case .zen: "Toggle Zen"
            default: rawValue.capitalized
            }
        }

        var choices: [String] {
            switch self {
            case .focus, .swap: directions + ["last"]
            case .move:
                MoveDestination.allCases.flatMap(\.choices)
            case .snap: directions + ["center", "topLeft", "topRight", "bottomLeft", "bottomRight", "fill"]
            case .grow, .shrink: ["horizontal", "vertical"]
            case .desktop: ["prev", "next", "last"]
            default: []
            }
        }
    }

    static let directions = ["left", "right", "up", "down"]
    static let anchors = ["topLeft", "top", "topRight", "left", "center", "right", "bottomLeft", "bottom", "bottomRight"]

    var directory = ""
    private var resizeAlias: String?
    private var holdFirst = false
    var kind: Kind
    var choice: String
    var aliasName = ""
    var step = ""
    var anchor = ""
    var gap = ""
    var visibleOnly = false
    var smart = false
    var cycle = false
    var smooth = false
    var scope = "current"
    var hold = ""
    var reverse = false
    var shell = ""

    var resize: Bool { kind == .grow || kind == .shrink }
    var usesStep: Bool { resize || (kind == .move && Self.directions.contains(choice)) }
    var usesSmooth: Bool { resize || [.move, .swap, .snap, .summon, .undo].contains(kind) && !choice.hasPrefix("desktop ") }
    var usesVisibleOnly: Bool { kind == .focus && choice == "last" }
    var usesSmart: Bool { kind == .snap && Self.directions.contains(choice) }
    var usesCycle: Bool { usesSmart || (kind == .snap && choice == "center") }

    var valid: Bool {
        if kind == .shell { return !shell.trimmingCharacters(in: .whitespaces).isEmpty && !shell.contains(where: \.isNewline) }
        if kind == .focusAlias { return AliasName.valid(aliasName) }
        let choices = kind.choices
        if !choices.isEmpty && !choices.contains(choice) { return false }
        if resize && !anchor.isEmpty && !Self.anchors.contains(anchor) { return false }
        if usesStep && !step.isEmpty && (Int(step) ?? 0) <= 0 { return false }
        if kind == .snap && !gap.isEmpty && (Int(gap) ?? -1) < 0 { return false }
        return true
    }

    var command: String {
        if kind == .shell { return shell }
        if kind == .alias { return directory + "winch alias -prompt" }
        if kind == .focusAlias { return directory + "winch focus -alias " + aliasName }
        var words = [directory + "winch", resizeAlias ?? kind.rawValue]
        if kind == .switcher {
            words = [directory + "winch-switch"]
            if scope != "current" { words.append("-desktop=" + scope) }
            if !hold.isEmpty { words.append("-hold=" + hold) }
            if holdFirst && words.count == 3 { words.swapAt(1, 2) }
            if reverse { words.append("-reverse") }
        }
        if !choice.isEmpty { words.append(choice) }
        if usesStep && !step.isEmpty { words += ["-step", step] }
        if resize && !anchor.isEmpty { words += ["-anchor", anchor] }
        if usesVisibleOnly && visibleOnly { words.append("-visible") }
        if usesSmart && smart { words.append("-smart") }
        if usesCycle && cycle { words.append("-cycle") }
        if kind == .snap && !gap.isEmpty { words += ["-gap", gap] }
        if usesSmooth && smooth { words.append("-smooth") }
        return words.joined(separator: " ")
    }

    init(_ kind: Kind = .focus) {
        self.kind = kind
        choice = kind.choices.first ?? ""
    }

    // Only offer controls if they reproduce the entire original command.
    init(command: String) {
        self.init(.shell)
        shell = command
        var words = command.components(separatedBy: " ")[...]
        guard let program = words.popFirst() else { return }
        let executable = (program as NSString).lastPathComponent
        guard executable == "winch" || executable == "winch-switch" else { return }
        if program != executable {
            guard program.hasPrefix("~/") || program.hasPrefix("/"),
                program.dropFirst().allSatisfy({ $0.isLetter || $0.isNumber || "/-._".contains($0) })
            else { return }
            directory = String(program.dropLast(executable.count))
        }
        if executable == "winch-switch" {
            kind = .switcher
            holdFirst = words.first?.hasPrefix("-hold=") == true
        } else {
            guard let verb = words.popFirst() else { return }
            switch verb {
            case "focus" where words.first == "-alias":
                kind = .focusAlias
                words.removeFirst()
                aliasName = words.popFirst() ?? ""
            case "increase", "decrease":
                kind = verb == "increase" ? .grow : .shrink
                resizeAlias = verb
            default:
                guard let action = Kind(rawValue: verb), action != .switcher, action != .shell else { return }
                kind = action
            }
        }
        if !kind.choices.isEmpty {
            let count = kind == .move && ["edge", "desktop", "display"].contains(words.first ?? "") ? 2 : 1
            choice = words.prefix(count).joined(separator: " ")
            words = words.dropFirst(count)
        }
        while let word = words.popFirst() {
            switch word {
            case "-visible": visibleOnly = true
            case "-smart": smart = true
            case "-smooth": smooth = true
            case "-cycle": cycle = true
            case "-reverse": reverse = true
            case "-gap": gap = words.popFirst() ?? ""
            case "-step": step = words.popFirst() ?? ""
            case "-anchor": anchor = words.popFirst() ?? ""
            case "-desktop=all": scope = "all"
            case "-desktop=screen": scope = "screen"
            case "-hold=cmd": hold = "cmd"
            case "-hold=option": hold = "option"
            default: break
            }
        }
        if !valid || self.command != command {
            self.init(.shell)
            shell = command
        }
    }
}

enum MoveDestination: String, CaseIterable {
    case step, edge, display, desktop

    init(choice: String) {
        self = choice.split(separator: " ").first.flatMap { Self(rawValue: String($0)) } ?? .step
    }

    var choices: [String] {
        switch self {
        case .step: ShortcutAction.directions + ["center"]
        case .desktop: ["desktop prev", "desktop next"]
        case .edge, .display: ShortcutAction.directions.map { rawValue + " " + $0 }
        }
    }

    func switching(from choice: String) -> String {
        if choices.contains(choice) { return choice }
        let direction = choice.split(separator: " ").last
        if self == .desktop { return direction == "right" ? "desktop next" : "desktop prev" }
        let target: Substring = direction == "next" ? "right" : direction ?? ""
        return choices.first { $0.split(separator: " ").last == target } ?? choices[0]
    }
}

func friendly(_ value: String) -> String {
    value.replacingOccurrences(of: "Left", with: " Left").replacingOccurrences(of: "Right", with: " Right")
        .replacingOccurrences(of: "prev", with: "previous").capitalized
}

extension ShortcutAction {
    var title: String {
        if kind == .shell { return shell }
        if kind == .focusAlias { return "Focus · " + aliasName }
        return kind.title + (choice.isEmpty ? "" : " · " + friendly(choice))
    }

    var summary: String {
        let details = details
        return details.isEmpty ? title : title + " · " + details
    }

    var details: String {
        var parts = [String]()
        if kind == .switcher {
            parts.append(scope == "all" ? "All Spaces" : scope == "screen" ? "Current screen" : "Active Spaces")
            if !hold.isEmpty { parts.append(hold == "cmd" ? "Hold Command" : "Hold Option") }
            if reverse { parts.append("Reverse") }
        }
        if usesStep { parts.append((step.isEmpty ? "10" : step) + " pt") }
        if resize && !anchor.isEmpty { parts.append(friendly(anchor) + " anchor") }
        if kind == .snap && !gap.isEmpty { parts.append(gap + " pt gap") }
        if usesVisibleOnly && visibleOnly { parts.append("Visible desktops only") }
        if usesSmart && smart { parts.append("Smart fit") }
        if usesCycle && cycle { parts.append("Cycle sizes") }
        if usesSmooth && smooth { parts.append("Smooth") }
        return parts.joined(separator: "  ·  ")
    }
}

extension ShortcutAction.Kind {
    var symbol: String {
        switch self {
        case .focus: "scope"
        case .focusAlias: "tag"
        case .alias: "tag.fill"
        case .swap: "arrow.left.arrow.right"
        case .move: "arrow.up.and.down.and.arrow.left.and.right"
        case .snap: "rectangle.split.2x1"
        case .grow: "arrow.up.left.and.arrow.down.right"
        case .shrink: "arrow.down.right.and.arrow.up.left"
        case .summon: "cursorarrow"
        case .undo: "arrow.uturn.backward"
        case .zen: "moon"
        case .desktop: "desktopcomputer"
        case .switcher: "macwindow.on.rectangle"
        case .close: "xmark.circle"
        case .minimize: "minus.circle"
        case .restore: "plus.circle"
        case .raise: "square.2.layers.3d.top.filled"
        case .fullscreen: "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left"
        case .hide: "eye.slash"
        case .unhide: "eye"
        case .quit: "power"
        case .shell: "terminal"
        }
    }
}
