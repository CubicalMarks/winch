import CoreGraphics
import Foundation
import Winch

struct TopologyCommand {
    let desktops: Bool
    var json = false
    var header = false
    var display: Int?

    init?(_ arguments: [String]) {
        desktops = arguments.first == "desktops"
        var args = arguments.dropFirst()
        while let option = args.popFirst() {
            switch option {
            case "-header" where !header && !json: header = true
            case "-json" where !header && !json: json = true
            case "-display" where desktops && display == nil:
                guard let token = args.popFirst(), let number = Int(token), number > 0 else { return nil }
                display = number
            default: return nil
            }
        }
    }

    struct Row: Encodable {
        let display: Int
        let id: UInt32
        let frame, usable: WindowInfo.Frame
        let main: Bool
        let pointer, focused: Bool?
        let desktop: Int?
        let desktopId: UInt64?

        func encode(to encoder: Encoder) throws {
            enum Key: CodingKey { case display, id, frame, usable, main, pointer, focused, desktop, desktopId }
            var row = encoder.container(keyedBy: Key.self)
            try row.encode(display, forKey: .display)
            try row.encode(id, forKey: .id)
            try row.encode(frame, forKey: .frame)
            try row.encode(usable, forKey: .usable)
            try row.encode(main, forKey: .main)
            try row.encode(pointer, forKey: .pointer)
            try row.encode(focused, forKey: .focused)
            try row.encode(desktop, forKey: .desktop)
            try row.encode(desktopId, forKey: .desktopId)
        }

        var tsv: String {
            func flag(_ value: Bool?) -> String { value.map { $0 ? "1" : "0" } ?? "-" }
            let rect = [usable.x, usable.y, usable.width, usable.height].map(pointText)
            return ([String(display)] + rect + [flag(main), flag(pointer), flag(focused), desktop.map(String.init) ?? "-"]).joined(
                separator: "\t")
        }
    }

    @MainActor
    func run(spaces: Spaces?, accessibility: (Bool) -> Bool) throws(WinchError) {
        if desktops {
            guard let spaces else { throw WinchError("Space information is unavailable.") }
            let rows = try spaces.desktops(display: display)
            if json {
                print(try WindowQuery.json(rows))
                return
            }
            if header { print("display\tdesktop\tid\tactive\ttype") }
            for row in rows {
                print("\(row.display.map(String.init) ?? "shared")\t\(row.desktop)\t\(row.id)\t\(row.active ? 1 : 0)\t\(row.type)")
            }
            return
        }
        let screens = try Desktop.numberedDisplays()
        let locations = try? spaces?.desktops(displayIDs: screens.map(\.id))
        let pointer = CGEvent(source: nil)?.location
        let focus =
            accessibility(false) ? Desktop()?.focusedWindow?.frame.flatMap { displayIndex(for: $0, in: screens.map(\.bounds)) } : nil
        let rows = screens.enumerated().map { index, screen in
            let active = locations?.first { $0.active && ($0.shared || $0.display == index + 1) }
            return Row(
                display: index + 1, id: screen.id, frame: .init(screen.bounds), usable: .init(screen.usable),
                main: screen.id == CGMainDisplayID(),
                pointer: pointer.map { screen.bounds.contains($0) }, focused: focus.map { $0 == index }, desktop: active?.desktop,
                desktopId: active?.id)
        }
        if json {
            print(try WindowQuery.json(rows))
            return
        }
        if header { print("display\tx\ty\tw\th\tmain\tpointer\tfocused\tdesktop") }
        for row in rows { print(row.tsv) }
    }
}
