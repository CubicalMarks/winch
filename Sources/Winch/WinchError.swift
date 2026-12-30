package enum WinchError: Error, Equatable {
    case failure(String)
    case desktopMoveBlocked(String)
    case focusChangedBeforeMove
    case inaccessibleTarget
    case windowNotShown
    case noPreviousWindow
    case windowGone
    case windowLockBusy

    package init(_ message: String) {
        self = .failure(message)
    }

    package var message: String {
        switch self {
        case .noPreviousWindow: "No previous window is available in focus history."
        case .windowNotShown, .windowGone: "Window unavailable."
        case .inaccessibleTarget: "Window unavailable to Accessibility. Switch to its Space first."
        case .windowLockBusy: "Another Winch command is in progress."
        case .failure(let message), .desktopMoveBlocked(let message): message
        case .focusChangedBeforeMove: "The focused window changed before the move."
        }
    }
}
