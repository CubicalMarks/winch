import CoreGraphics

// Keep the serialized snap settings in the shared history format.
package struct SnapSettings: Codable, Equatable {
    package enum Placement: String, Codable {
        case left, center, right, up, down, topLeft, topRight, bottomLeft, bottomRight, fill
    }

    package enum Cycle: String, Codable {
        case all, thirds, fourths
    }

    package let placement: Placement
    package let cycle: Cycle?
    package let gap: Int

    // Older shared histories have no width override.
    private let fillWidth: Bool?
    package var fillsWidth: Bool { fillWidth == true }

    package init(placement: Placement, cycle: Cycle?, gap: Int, fillWidth: Bool = false) {
        self.placement = placement
        self.cycle = cycle
        self.gap = gap
        self.fillWidth = fillWidth ? true : nil
    }
}

package struct SnapCycleProgress: Codable, Equatable {
    package let window: WindowIdentity
    package let command: SnapSettings
    package let bounds: CGRect
    package let requested: CGRect
    package let applied: CGRect

    package init(window: WindowIdentity, command: SnapSettings, bounds: CGRect, requested: CGRect, applied: CGRect) {
        self.window = window
        self.command = command
        self.bounds = bounds
        self.requested = requested
        self.applied = applied
    }
}
