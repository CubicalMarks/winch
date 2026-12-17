import Testing

@testable import Winch
@testable import WinchCLI

@Test func parsesDesktopDirectionsAndOneBasedPositions() {
    #expect(DesktopCommand(arguments: ["left"])?.selection == .left)
    #expect(DesktopCommand(arguments: ["right"])?.selection == .right)
    #expect(DesktopCommand(arguments: ["1"])?.selection == .number(1))
    #expect(DesktopCommand(arguments: ["10"])?.selection == .number(10))
    for arguments: [String] in [[], ["0"], ["-1"], ["2.5"], ["up"], ["left", "2"]] {
        #expect(DesktopCommand(arguments: arguments[...]) == nil)
    }
}

@Test func desktopSelectionUsesTheDisplayOrderIncludingFullscreenSpaces() {
    let order: [[String: UInt64]] = [["id64": 10, "type": 0], ["id64": 99, "type": 4], ["id64": 20, "type": 0]]
    let middle: [String: Any] = ["Display Identifier": "second", "Current Space": ["id64": UInt64(99)], "Spaces": order]

    #expect(Spaces.destination(for: .left, on: middle) == .init(id: 10, display: "second", steps: -1))
    #expect(Spaces.destination(for: .right, on: middle) == .init(id: 20, display: "second", steps: 1))
    #expect(Spaces.destination(for: .number(2), on: middle) == .init(id: 99, display: "second", steps: 0))
    #expect(Spaces.destination(for: .number(4), on: middle) == nil)

    let first: [String: Any] = ["Display Identifier": "second", "Current Space": ["id64": UInt64(10)], "Spaces": order]
    let last: [String: Any] = ["Display Identifier": "second", "Current Space": ["id64": UInt64(20)], "Spaces": order]
    #expect(Spaces.destination(for: .left, on: first) == nil)
    #expect(Spaces.destination(for: .right, on: last) == nil)
    #expect(Spaces.destination(for: .number(3), on: first) == .init(id: 20, display: "second", steps: 2))
    #expect(Spaces.destination(for: .number(1), on: last) == .init(id: 10, display: "second", steps: -2))
}
