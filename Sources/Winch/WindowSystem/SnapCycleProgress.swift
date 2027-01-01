import CoreGraphics
import Foundation

// Keep the serialized snap settings in the shared history format.
package struct SnapSettings: Codable, Equatable {
    package enum Placement: String, Codable {
        case left, center, right, up, down, topLeft, topRight, bottomLeft, bottomRight, fill

        package var opposite: Self? {
            switch self {
            case .left: .right
            case .right: .left
            case .up: .down
            case .down: .up
            default: nil
            }
        }
    }

    package enum Cycle: String, Codable {
        case all, thirds, fourths
    }

    package enum Fraction: Int, Codable {
        // Twelfths give the complementary fractions a common split coordinate.
        case quarter = 3
        case third = 4
        case half = 6
        case twoThirds = 8
        case threeQuarters = 9

        private static let unitsPerWhole = 12

        package var complement: Self? { Self(rawValue: Self.unitsPerWhole - rawValue) }

        package func points(in length: CGFloat, complemented: Bool = false) -> CGFloat {
            let units = complemented ? Self.unitsPerWhole - rawValue : rawValue
            return (length * CGFloat(units) / CGFloat(Self.unitsPerWhole)).rounded(.down)
        }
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
    package let fraction: SnapSettings.Fraction
    package let applied: CGRect

    package let desktopID: UInt64?
    package let snappedAt: Date?

    package init(
        window: WindowIdentity, command: SnapSettings, bounds: CGRect, fraction: SnapSettings.Fraction, applied: CGRect,
        desktopID: UInt64? = nil, now: Date = Date()
    ) {
        self.window = window
        self.command = command
        self.bounds = bounds
        self.fraction = fraction
        self.applied = applied
        self.desktopID = desktopID
        snappedAt = desktopID == nil ? nil : now
    }
}
