package enum WinchError: Error {
    case failure(String)
    case focusChangedBeforeMove
    case inaccessibleTarget
    case windowNotShown
    case windowGone

    package init(_ message: String) {
        self = .failure(message)
    }

    package var message: String {
        switch self {
        case .windowNotShown, .windowGone: "Window unavailable."
        case .inaccessibleTarget: "Window unavailable to Accessibility. Switch to its Space first."
        case .failure(let message): message
        case .focusChangedBeforeMove: "The focused window changed before the move."
        }
    }
}
