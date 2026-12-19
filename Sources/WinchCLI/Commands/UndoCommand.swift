import Winch

struct UndoCommand: Equatable {
    static let usage = "winch undo"

    init?(arguments: ArraySlice<String>) {
        guard arguments.isEmpty else { return nil }
    }

    @MainActor
    func run(in desktop: Desktop) throws(WinchError) {
        let skipped = try desktop.undoFocusedWindow()
        if skipped > 0 {
            print("Skipped \(skipped) obsolete undo \(skipped == 1 ? "entry" : "entries").")
        }
    }
}
