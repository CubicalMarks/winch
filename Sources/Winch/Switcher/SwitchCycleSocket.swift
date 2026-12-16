import Darwin
import Foundation

// The lock covers both the picker and its socket. A later owner can remove the
// socket if the previous owner was interrupted before cleanup.
@MainActor
func withSwitcherLaunch(
    hold: SwitchHold?,
    lockPath path: String? = lockPath(named: "winch-switch.lock"),
    run: (SwitchCycleSocket?) throws(WinchError) -> Void
) throws(WinchError) {
    guard let path else { throw WinchError("Could not locate the Winch switcher lock.") }
    let socketPath = path + ".sock"
    guard let descriptor = try acquireSwitcherLock(at: path) else {
        if let hold { SwitchCycleSocket.send(hold, to: socketPath) }
        return
    }
    defer { close(descriptor) }
    let socket = try hold.map { (hold) throws(WinchError) in
        try SwitchCycleSocket(path: socketPath, hold: hold)
    }
    defer { socket?.discard() }
    try run(socket)
}

struct SwitchCycleSocket {
    private let path: String
    private let descriptor: Int32
    private let hold: SwitchHold

    init(path: String, hold: SwitchHold) throws(WinchError) {
        guard var address = Self.address(for: path) else { throw WinchError("The Winch switcher socket path is too long.") }
        let descriptor = socket(AF_UNIX, SOCK_DGRAM, 0)
        guard descriptor >= 0 else { throw WinchError("Could not open the Winch switcher socket.") }
        unlink(path)
        let status = Self.withAddress(&address) { bind(descriptor, $0, $1) }
        guard status == 0 else {
            close(descriptor)
            throw WinchError("Could not bind the Winch switcher socket.")
        }
        self.path = path
        self.descriptor = descriptor
        self.hold = hold
    }

    func discard() {
        close(descriptor)
        unlink(path)
    }

    func drain() -> Int {
        var cycles = 0
        var message: UInt8 = 0
        while recv(descriptor, &message, 1, MSG_DONTWAIT) == 1 {
            if message == hold.rawValue { cycles += 1 }
        }
        return cycles
    }

    static func send(_ hold: SwitchHold, to path: String) {
        guard var address = address(for: path) else { return }
        let descriptor = socket(AF_UNIX, SOCK_DGRAM, 0)
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        let clock = ContinuousClock()
        let deadline = clock.now + .milliseconds(300)
        var message = hold.rawValue
        repeat {
            let sent = withAddress(&address) { sendto(descriptor, &message, 1, MSG_DONTWAIT, $0, $1) }
            if sent == 1 { return }
            // A second hotkey invocation can arrive between lock acquisition and bind.
            guard [ENOENT, ECONNREFUSED, EAGAIN, ENOBUFS, EINTR].contains(errno) else { return }
            Thread.sleep(forTimeInterval: 0.005)
        } while clock.now < deadline
    }

    private static func address(for path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        let pathBytes = path.utf8CString
        guard pathBytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { bytes in
            pathBytes.withUnsafeBytes { bytes.copyBytes(from: $0) }
        }
        return address
    }

    private static func withAddress<T>(_ address: inout sockaddr_un, _ use: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { use($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }
}
