package struct WinchError: Error {
    package let message: String

    package init(_ message: String) {
        self.message = message
    }
}
