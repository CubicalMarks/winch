import CWinch
import Darwin
import Foundation
import Security

package final class LoginSharedMemory {
    package let bytes: UnsafeMutableRawPointer
    private let size: Int

    package static func name(prefix: String) throws -> String {
        var session: SecuritySessionId = 0
        let status = SessionGetInfo(callerSecuritySession, &session, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        let user = String(geteuid(), radix: 16)
        let login = String(session, radix: 16)
        return "/\(prefix)-\(user)-\(login)"
    }

    package init(name: String, size: Int, create: Bool = true) throws {
        let descriptor = winch_open_shared_memory(name, create ? O_CREAT | O_RDWR : O_RDWR)
        guard descriptor >= 0 else { throw Self.posixError() }
        defer { close(descriptor) }

        var info = stat()
        guard fstat(descriptor, &info) == 0 else { throw Self.posixError() }
        // The creation mode doesn't apply when opening an existing name.
        guard info.st_uid == geteuid(), info.st_mode & 0o077 == 0 else { throw POSIXError(.EACCES) }
        if info.st_size == 0 && create {
            guard ftruncate(descriptor, off_t(size)) == 0 else { throw Self.posixError() }
        } else if info.st_size < size {
            // Darwin can report a page-rounded size for a shared memory object.
            throw CocoaError(.fileReadCorruptFile)
        }

        guard let mapping = mmap(nil, size, PROT_READ | PROT_WRITE, MAP_SHARED, descriptor, 0), mapping != MAP_FAILED else {
            throw Self.posixError()
        }
        self.size = size
        bytes = mapping
    }

    deinit {
        munmap(bytes, size)
    }

    private static func posixError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
