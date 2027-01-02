import CoreGraphics
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Winch

let switchPreviewMatte = CGColor(gray: 0.10, alpha: 1)

// The switcher lock serializes access across processes. Images have their own
// bounded region so they cannot evict Winch's focus and geometry history.
final class SharedSwitchPreviewCache {
    private struct Header {
        var captured: TimeInterval = 0
        var appLaunch: TimeInterval = 0
        var pid: pid_t = 0
        var window: CGWindowID = 0

        func matches(_ identity: WindowIdentity) -> Bool {
            pid == identity.pid && window == identity.id && appLaunch == identity.launchedAt.timeIntervalSinceReferenceDate
        }

        var identity: WindowIdentity {
            WindowIdentity(pid: pid, id: window, launchedAt: Date(timeIntervalSinceReferenceDate: appLaunch))
        }
    }

    private static let freshnessInterval: TimeInterval = 2
    static let capacity = 64
    static let imageLimit = 256 * 1024
    private static let legacyCapacity = 24
    // The aligned length is a separate commit field.
    private static let stateOffset = MemoryLayout<UInt32>.size
    private static let headerOffset = MemoryLayout<Header>.alignment
    private static let bytesOffset = headerOffset + MemoryLayout<Header>.stride
    private static let slotSize = bytesOffset + imageLimit
    private let mapping: LoginSharedMemory

    static func openForLoginSession() throws -> SharedSwitchPreviewCache {
        try SharedSwitchPreviewCache(
            name: LoginSharedMemory.name(prefix: "winchp2"), legacyName: LoginSharedMemory.name(prefix: "winchp1")
        )
    }

    init(name: String, legacyName: String? = nil) throws {
        mapping = try LoginSharedMemory(name: name, size: Self.slotSize * Self.capacity)
        let now = Date()
        removeInvalid(now: now)
        if let legacyName {
            migrate(from: legacyName, now: now)
        }
    }

    struct Entry {
        let data: Data
        // Preserve the original JPEG tags in shared memory.
        enum State: UInt32 {
            case fresh = 1
            case provisional = 2
            case stale = 3
        }
        let provisional: Bool
        let fresh: Bool
    }

    func entry(for identity: WindowIdentity) -> Entry? {
        entries(for: [identity])[identity]
    }

    func entries(for identities: Set<WindowIdentity>, now: Date = Date()) -> [WindowIdentity: Entry] {
        var remaining = identities
        var images: [WindowIdentity: Entry] = [:]
        guard !remaining.isEmpty else { return images }
        for index in 0..<Self.capacity {
            let slot = pointer(to: index)
            let length = slot.load(as: UInt32.self)
            guard length > 0, let state = storedState(in: slot) else { continue }
            let header = slot.load(fromByteOffset: Self.headerOffset, as: Header.self)
            let identity = header.identity
            guard isValid(header, length: length, now: now), remaining.remove(identity) != nil else { continue }
            images[identity] = Entry(
                data: Data(bytes: slot.advanced(by: Self.bytesOffset), count: Int(length)), provisional: state == .provisional,
                fresh: state != .stale && now.timeIntervalSinceReferenceDate - header.captured < Self.freshnessInterval)
            if remaining.isEmpty { break }
        }
        return images
    }

    // Keep the image while hidden, but refresh it on the next visible opening.
    func markForRefresh(_ identities: Set<WindowIdentity>) {
        guard !identities.isEmpty else { return }
        for index in 0..<Self.capacity {
            let slot = pointer(to: index)
            guard slot.load(as: UInt32.self) > 0, storedState(in: slot) == .fresh,
                identities.contains(slot.load(fromByteOffset: Self.headerOffset, as: Header.self).identity)
            else { continue }
            slot.storeBytes(of: Entry.State.stale.rawValue, toByteOffset: Self.stateOffset, as: UInt32.self)
        }
    }

    func save(_ data: Data, for identity: WindowIdentity, provisional: Bool = false, now: Date = Date()) {
        store(data, for: identity, captured: now, now: now, state: provisional ? .provisional : .fresh)
    }

    private func store(_ data: Data, for identity: WindowIdentity, captured: Date, now: Date, state: Entry.State) {
        guard (1...Self.imageLimit).contains(data.count) else { return }
        var replacement = 0
        var oldest: TimeInterval = .infinity
        for index in 0..<Self.capacity {
            let slot = pointer(to: index)
            let header = slot.load(fromByteOffset: Self.headerOffset, as: Header.self)
            let length = compatibleLength(in: slot)
            if length > 0 && header.matches(identity) {
                if header.captured > captured.timeIntervalSinceReferenceDate { return }
                replacement = index
                break
            }
            let ageOrder = isValid(header, length: length, now: now) ? header.captured : -.infinity
            if ageOrder < oldest {
                replacement = index
                oldest = ageOrder
            }
        }
        let slot = pointer(to: replacement)
        clear(slot)
        data.copyBytes(to: slot.advanced(by: Self.bytesOffset).assumingMemoryBound(to: UInt8.self), count: data.count)
        slot.storeBytes(
            of: Header(
                captured: captured.timeIntervalSinceReferenceDate, appLaunch: identity.launchedAt.timeIntervalSinceReferenceDate,
                pid: identity.pid, window: identity.id
            ), toByteOffset: Self.headerOffset, as: Header.self
        )
        slot.storeBytes(of: state.rawValue, toByteOffset: Self.stateOffset, as: UInt32.self)
        // A process killed before publishing the byte count leaves an empty slot.
        slot.storeBytes(of: UInt32(data.count), as: UInt32.self)
    }

    private func migrate(from name: String, now: Date) {
        // Darwin allocates an existing shared-memory region only once.
        guard let legacy = try? LoginSharedMemory(name: name, size: Self.slotSize * Self.legacyCapacity, create: false) else { return }
        for index in 0..<Self.legacyCapacity {
            let slot = legacy.bytes.advanced(by: Self.slotSize * index)
            let header = slot.load(fromByteOffset: Self.headerOffset, as: Header.self)
            let length = compatibleLength(in: slot)
            guard isValid(header, length: length, now: now) else { continue }
            let data = Data(bytes: slot.advanced(by: Self.bytesOffset), count: Int(length))
            store(
                data, for: header.identity, captured: Date(timeIntervalSinceReferenceDate: header.captured), now: now,
                state: .provisional)
        }
        shm_unlink(name)
    }

    private func storedState(in slot: UnsafeRawPointer) -> Entry.State? {
        Entry.State(rawValue: slot.load(fromByteOffset: Self.stateOffset, as: UInt32.self))
    }

    private func compatibleLength(in slot: UnsafeRawPointer) -> UInt32 {
        guard storedState(in: slot) != nil else { return 0 }
        return slot.load(as: UInt32.self)
    }

    private func isValid(_ header: Header, length: UInt32, now: Date) -> Bool {
        // Capture time orders eviction within the login session. Valid entries never age out.
        (1...UInt32(Self.imageLimit)).contains(length) && header.captured.isFinite && header.captured <= now.timeIntervalSinceReferenceDate
    }

    private func removeInvalid(now: Date) {
        for index in 0..<Self.capacity {
            let slot = pointer(to: index)
            let header = slot.load(fromByteOffset: Self.headerOffset, as: Header.self)
            let length = slot.load(as: UInt32.self)
            guard length > 0, !isValid(header, length: compatibleLength(in: slot), now: now) else { continue }
            clear(slot)
        }
    }

    private func clear(_ slot: UnsafeMutableRawPointer) {
        let length = min(Int(slot.load(as: UInt32.self)), Self.imageLimit)
        slot.storeBytes(of: UInt32(0), as: UInt32.self)
        memset(slot.advanced(by: Self.bytesOffset), 0, length)
    }

    private func pointer(to index: Int) -> UnsafeMutableRawPointer {
        mapping.bytes.advanced(by: Self.slotSize * index)
    }
}

func encodeSwitchPreview(_ image: CGImage) -> Data? {
    let data = NSMutableData()
    guard let output = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
    let options: [CFString: Any] = [
        kCGImageDestinationLossyCompressionQuality: 0.8,
        kCGImageDestinationBackgroundColor: switchPreviewMatte,
    ]
    CGImageDestinationAddImage(output, image, options as CFDictionary)
    guard CGImageDestinationFinalize(output) else { return nil }
    return data as Data
}

func decodeSwitchPreview(_ data: Data, fitting size: CGSize) -> CGImage? {
    let options = [kCGImageSourceShouldCache: false] as CFDictionary
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
        let image = CGImageSourceCreateImageAtIndex(source, 0, options)
    else { return nil }
    let sourceRatio = CGFloat(image.width) / CGFloat(image.height)
    let requestedRatio = size.width / size.height
    let aspectRatioTolerance: CGFloat = 0.05
    return abs(sourceRatio / requestedRatio - 1) < aspectRatioTolerance ? image : nil
}
