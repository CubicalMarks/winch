import Foundation

final class SharedWindowHistory {
    private let record: SharedSessionRecord

    static func regionName() throws -> String {
        try LoginSharedMemory.name(prefix: "winch1")
    }

    static func openForLoginSession() throws -> SharedWindowHistory {
        try SharedWindowHistory(name: regionName())
    }

    init(name: String) throws {
        record = try SharedSessionRecord(name: name)
    }

    func load() -> WindowHistory {
        (try? record.load(WindowHistory.self)) ?? WindowHistory()
    }

    func update<T>(_ change: (inout WindowHistory) throws(WinchError) -> T) throws(WinchError) -> T {
        let original = load()
        var history = original
        let result = try change(&history)
        if history != original {
            do {
                try save(history)
            } catch {
                throw WinchError("Could not save Winch history: \(error.localizedDescription)")
            }
        }
        return result
    }

    func undo(for window: WindowIdentity, restore: (WindowHistory.FrameChange) throws(WinchError) -> WindowHistory.RestoreOutcome)
        throws(WinchError) -> Int
    {
        // Commit skipped entries before reporting an exhausted history or a retryable failure.
        let result: Result<Int, WinchError> = try update { history in
            do throws(WinchError) {
                return .success(try history.undo(for: window, restore: restore))
            } catch {
                return .failure(error)
            }
        }
        return try result.get()
    }

    func save(_ history: WindowHistory) throws {
        try record.save(history)
    }
}

// Callers hold the Winch lock while opening and accessing the region.
final class SharedSessionRecord {
    private static let capacity = 16 * 1024
    private static let lengthSize = MemoryLayout<UInt32>.size
    private static let slotSize = lengthSize + capacity
    private static let regionSize = lengthSize + 2 * slotSize

    private let mapping: LoginSharedMemory
    private var region: UnsafeMutableRawPointer { mapping.bytes }

    init(name: String) throws {
        mapping = try LoginSharedMemory(name: name, size: Self.regionSize)
    }

    func load<Value: Decodable>(_ type: Value.Type) throws -> Value? {
        let published = region.load(as: UInt32.self)
        guard published != 0 else { return nil }
        guard published <= 2 else { throw CocoaError(.fileReadCorruptFile) }

        let slot = pointer(to: published)
        let length = Int(slot.load(as: UInt32.self))
        guard (1...Self.capacity).contains(length) else { throw CocoaError(.fileReadCorruptFile) }
        let data = Data(bytes: slot.advanced(by: Self.lengthSize), count: length)
        return try JSONDecoder().decode(type, from: data)
    }

    func save(_ value: some Encodable) throws {
        let data = try JSONEncoder().encode(value)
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

}
