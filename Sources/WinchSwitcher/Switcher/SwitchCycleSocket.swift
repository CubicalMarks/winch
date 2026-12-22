import Darwin
import Foundation
import Winch

// The lock covers the picker and focus handoff. The socket accepts repeats only
// until the picker commits or dismisses its selection.
@MainActor
func withSwitcherLaunch(
    hold: SwitchHold?, reverse: Bool = false,
    lockPath path: String? = lockPath(named: "winch-switch.lock"),
    run: (SwitchCycleSocket?) throws(WinchError) -> Void
) throws(WinchError) {
    guard let path else { throw WinchError("Could not locate the Winch switcher lock.") }
    let socketPath = path + ".sock"
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(2)
    repeat {
        if let descriptor = try acquireSwitcherLock(at: path) {
            defer { close(descriptor) }
            let socket = try hold.map { (hold) throws(WinchError) in
                try SwitchCycleSocket(path: socketPath, hold: hold)
            }
            defer { socket?.finish() }
            try run(socket)
            return
        }
        guard let hold else { return }
        if SwitchCycleSocket.send(hold, reverse: reverse, to: socketPath) { return }
        Thread.sleep(forTimeInterval: 0.005)
    } while clock.now < deadline
    throw WinchError("The previous Winch switch did not finish in time.")
}

@MainActor
final class SwitchCycleSocket {
    private let path: String
    private var descriptor: Int32?
    private let hold: SwitchHold
    private var readSource: DispatchSourceRead?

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

    func monitor(_ onReadable: @escaping @MainActor () -> Void) {
        guard let descriptor, readSource == nil else { return }
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { onReadable() } }
        // The source must stop using the descriptor before it can be closed.
        source.setCancelHandler { close(descriptor) }
        readSource = source
        source.activate()
    }

    @discardableResult
    func finish() -> Int {
        guard let descriptor else { return 0 }
        // Stop accepting new presses before reading the ones already queued.
        unlink(path)
        let cycles = drain()
        self.descriptor = nil
        if let source = readSource {
            source.cancel()
            readSource = nil
        } else {
            close(descriptor)
        }
        return cycles
    }

    func drain() -> Int {
        guard let descriptor else { return 0 }
        var cycles = 0
        var message: Int8 = 0
        while recv(descriptor, &message, 1, MSG_DONTWAIT) == 1 {
            if message == hold.rawValue { cycles += 1 }
            if message == -hold.rawValue { cycles -= 1 }
        }
        return cycles
    }

    static func send(_ hold: SwitchHold, reverse: Bool = false, to path: String) -> Bool {
        guard var address = address(for: path) else { return false }
        let descriptor = socket(AF_UNIX, SOCK_DGRAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        // The sign carries direction. The magnitude identifies the held modifier.
        var message = reverse ? -hold.rawValue : hold.rawValue
        return withAddress(&address) { sendto(descriptor, &message, 1, MSG_DONTWAIT, $0, $1) } == 1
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

func acquireSwitcherLock(at path: String) throws(WinchError) -> Int32? {
    let descriptor = open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
    guard descriptor >= 0 else { throw WinchError("Could not open the Winch switcher lock.") }
    if flock(descriptor, LOCK_EX | LOCK_NB) == 0 { return descriptor }
    let alreadyOpen = errno == EWOULDBLOCK
    close(descriptor)
    if alreadyOpen { return nil }
    throw WinchError("Could not acquire the Winch switcher lock.")
}
