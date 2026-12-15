import CWinch
import Darwin
import Foundation
import Security

// Callers hold the Winch lock while opening and accessing the region.
final class SharedWindowHistory {
    private static let capacity = 16 * 1024
    private static let lengthSize = MemoryLayout<UInt32>.size
    private static let slotSize = lengthSize + capacity
    private static let regionSize = lengthSize + 2 * slotSize

    private let region: UnsafeMutableRawPointer

    static func openForLoginSession() throws -> SharedWindowHistory {
        var session: SecuritySessionId = 0
        let status = SessionGetInfo(callerSecuritySession, &session, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        let user = String(geteuid(), radix: 16)
        let login = String(session, radix: 16)
        return try SharedWindowHistory(name: "/winch1-\(user)-\(login)")
    }

    init(name: String) throws {
        let descriptor = winch_open_shared_memory(name)
        guard descriptor >= 0 else { throw Self.posixError() }
        defer { close(descriptor) }

        var info = stat()
        guard fstat(descriptor, &info) == 0 else { throw Self.posixError() }
        let size = off_t(Self.regionSize)
        if info.st_size == 0 {
            guard ftruncate(descriptor, size) == 0 else { throw Self.posixError() }
        } else if info.st_size < size {
            // Darwin can report a page-rounded size for a shared memory object.
            throw CocoaError(.fileReadCorruptFile)
        }

        guard let mapping = mmap(nil, Self.regionSize, PROT_READ | PROT_WRITE, MAP_SHARED, descriptor, 0),
              mapping != MAP_FAILED
        else { throw Self.posixError() }
        region = mapping
    }

    deinit {
        munmap(region, Self.regionSize)
    }

    func load() throws -> WindowHistory {
        let published = region.load(as: UInt32.self)
        guard published != 0 else { return WindowHistory() }
        guard published <= 2 else { throw CocoaError(.fileReadCorruptFile) }

        let slot = pointer(to: published)
        let length = Int(slot.load(as: UInt32.self))
        guard (1...Self.capacity).contains(length) else { throw CocoaError(.fileReadCorruptFile) }
        let data = Data(bytes: slot.advanced(by: Self.lengthSize), count: length)
        return try JSONDecoder().decode(WindowHistory.self, from: data)
    }

    func save(_ history: WindowHistory) throws {
        let data = try JSONEncoder().encode(history)
        guard data.count <= Self.capacity else { throw CocoaError(.fileWriteOutOfSpace) }

        // Fill the inactive slot before publishing it so an interrupted write leaves the old history readable.
        let next: UInt32 = region.load(as: UInt32.self) == 1 ? 2 : 1
        let slot = pointer(to: next)
        data.copyBytes(to: slot.advanced(by: Self.lengthSize).assumingMemoryBound(to: UInt8.self), count: data.count)
        slot.storeBytes(of: UInt32(data.count), as: UInt32.self)
        region.storeBytes(of: next, as: UInt32.self)
    }

    private func pointer(to slot: UInt32) -> UnsafeMutableRawPointer {
        region.advanced(by: Self.lengthSize + (Int(slot) - 1) * Self.slotSize)
    }

    private static func posixError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
