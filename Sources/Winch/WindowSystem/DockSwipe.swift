import CoreGraphics
import Foundation

extension SkyLight {
    // From macOS 27 the Dock reads an attached HID swipe, with velocity on release.
    // Field layout and scrolling direction: github.com/AprilNEA/OpenLogi/pull/1703
    func hidSwipe(next: Bool, natural: Bool) -> (CGEvent, CGEvent)? {
        typealias Create = @convention(c) (CFAllocator?, UInt32, UInt64, UInt32) -> Unmanaged<CFTypeRef>?
        typealias SetInteger = @convention(c) (CFTypeRef, UInt32, Int) -> Void
        typealias SetDouble = @convention(c) (CFTypeRef, UInt32, Double) -> Void
        typealias Append = @convention(c) (CFTypeRef, CFTypeRef, UInt32) -> Void
        typealias Attach = @convention(c) (CGEvent, CFTypeRef) -> Void
        guard let create = symbol("IOHIDEventCreate", Create.self),
            let setInteger = symbol("IOHIDEventSetIntegerValue", SetInteger.self),
            let setDouble = symbol("IOHIDEventSetDoubleValue", SetDouble.self),
            let append = symbol("IOHIDEventAppendEvent", Append.self),
            let attach = symbol("SLEventSetIOHIDEvent", Attach.self),
            let type = CGEventField(rawValue: 55)
        else { return nil }

        let direction: Double = next == natural ? -1 : 1
        // One 16.16 fixed-point step keeps direction without drawing a full slide.
        // Release velocity drives the switch.
        let minimumProgress = 1.0 / 65_536.0
        let swipe: UInt32 = 23
        let velocity: UInt32 = 9
        func event(phase: UInt32) -> CGEvent? {
            guard let event = CGEvent(source: nil),
                let hid = create(nil, swipe, 0, phase << 24)?.takeRetainedValue()
            else { return nil }
            setInteger(hid, swipe << 16 | 1, 1)  // horizontal
            setInteger(hid, swipe << 16 | 5, 3)  // primary Dock gesture
            setDouble(hid, swipe << 16 | 2, direction * minimumProgress)
            if phase == 4 {
                guard let speed = create(nil, velocity, 0, 0)?.takeRetainedValue() else { return nil }
                setDouble(speed, velocity << 16, direction * 9_999)
                setDouble(speed, velocity << 16 | 1, direction * 9_999)
                append(hid, speed, 0)
            }
            event.flags = []
            event.setIntegerValueField(type, value: 30)
            attach(event, hid)
            return event
        }
        guard let began = event(phase: 1), let ended = event(phase: 4) else { return nil }
        return (began, ended)
    }
}
