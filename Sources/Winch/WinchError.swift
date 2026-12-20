package enum WinchError: Error {
    case failure(String)
    case focusChangedBeforeMove

    package init(_ message: String) {
        self = .failure(message)
    }

    package var message: String {
        switch self {
        case .failure(let message): message
        case .focusChangedBeforeMove: "The focused window changed before the move."
        }
    }
}
