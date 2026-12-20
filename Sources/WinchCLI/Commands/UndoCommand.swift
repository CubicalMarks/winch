import Winch

struct UndoCommand: Equatable {
    static let usage = "winch undo [-smooth [MS]]"

    init?(arguments: ArraySlice<String>) {
        guard arguments.isEmpty else { return nil }
    }

    @MainActor
    func run(in desktop: Desktop) throws(WinchError) {
        try desktop.undoTargetWindow()
    }
}
