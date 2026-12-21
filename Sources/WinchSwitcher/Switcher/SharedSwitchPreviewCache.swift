import CoreGraphics
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Winch

let switchPreviewMatte = CGColor(gray: 0.10, alpha: 1)

struct SwitchPreviewMetadata {
    private let titleFingerprint: UInt64
    private let size: CGSize

    init(title: String, size: CGSize) {
        // FNV-1a is stable across switcher launches, unlike Swift's hashValue.
        titleFingerprint = title.utf8.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        self.size = size
    }

    func matches(_ current: Self) -> Bool {
        titleFingerprint == current.titleFingerprint
            && abs(current.size.width - size.width) < size.width * 0.1
            && abs(current.size.height - size.height) < size.height * 0.1
    }
}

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

    static let capacity = 64
    static let imageLimit = 256 * 1024
    private static let legacyCapacity = 24
    // The aligned length is a separate commit field.
    private static let encodingOffset = MemoryLayout<UInt32>.size
    // Keep the existing slot layout and the original tag for regular JPEGs.
    private enum Encoding: UInt32 {
        case jpeg = 1
        case provisionalJPEG = 2
        case titledJPEG = 3
        case jpegWithMetadata = 4
    }
    private static let headerOffset = MemoryLayout<Header>.alignment
    private static let bytesOffset = headerOffset + MemoryLayout<Header>.stride
    private static let slotSize = bytesOffset + imageLimit
    // Reserve the tail of each slot for metadata without changing the existing slot layout.
    private static let metadataOffset = slotSize - MemoryLayout<SwitchPreviewMetadata>.stride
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
        let isFresh: Bool
        let metadata: SwitchPreviewMetadata?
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
            let length = compatibleLength(in: slot)
            guard length > 0 else { continue }
            let header = slot.load(fromByteOffset: Self.headerOffset, as: Header.self)
            let identity = header.identity
            guard isValid(header, length: length, now: now), remaining.remove(identity) != nil else { continue }
            let encoding = Encoding(rawValue: slot.load(fromByteOffset: Self.encodingOffset, as: UInt32.self))
            images[identity] = Entry(
                data: Data(bytes: slot.advanced(by: Self.bytesOffset), count: Int(length)),
                isFresh: encoding != .provisionalJPEG && now.timeIntervalSinceReferenceDate - header.captured < 30,
                metadata: encoding == .jpegWithMetadata
                    ? slot.load(fromByteOffset: Self.metadataOffset, as: SwitchPreviewMetadata.self) : nil)
            if remaining.isEmpty { break }
        }
        return images
    }

    // Keep the image while hidden, but refresh it on the next visible opening.
    func markForRefresh(_ identities: Set<WindowIdentity>) {
        guard !identities.isEmpty else { return }
        for index in 0..<Self.capacity {
            let slot = pointer(to: index)
            guard compatibleLength(in: slot) > 0,
                identities.contains(slot.load(fromByteOffset: Self.headerOffset, as: Header.self).identity)
            else { continue }
            slot.storeBytes(of: Encoding.provisionalJPEG.rawValue, toByteOffset: Self.encodingOffset, as: UInt32.self)
        }
    }

    func save(
        _ data: Data, for identity: WindowIdentity, metadata: SwitchPreviewMetadata? = nil, provisional: Bool = false, now: Date = Date()
    ) {
        store(data, for: identity, captured: now, now: now, metadata: metadata, provisional: provisional)
    }

    private func store(
        _ data: Data, for identity: WindowIdentity, captured: Date, now: Date, metadata: SwitchPreviewMetadata? = nil, provisional: Bool
    ) {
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
        var encoding: Encoding = provisional ? .provisionalJPEG : .jpeg
        if !provisional, let metadata, Self.bytesOffset + data.count <= Self.metadataOffset {
            slot.storeBytes(of: metadata, toByteOffset: Self.metadataOffset, as: SwitchPreviewMetadata.self)
            encoding = .jpegWithMetadata
        }
        slot.storeBytes(of: encoding.rawValue, toByteOffset: Self.encodingOffset, as: UInt32.self)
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
                provisional: true)
        }
        shm_unlink(name)
    }

    private func compatibleLength(in slot: UnsafeRawPointer) -> UInt32 {
        guard Encoding(rawValue: slot.load(fromByteOffset: Self.encodingOffset, as: UInt32.self)) != nil else { return 0 }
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
    return abs(sourceRatio / requestedRatio - 1) < 0.05 ? image : nil
}
