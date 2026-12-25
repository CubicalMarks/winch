import Foundation
import Testing

@testable import Winch
@testable import WinchCLI

private let usable = CGRect(x: -1601, y: -225, width: 1601, height: 901)
private let original = CGRect(x: -1500, y: -200, width: 800, height: 600)

@Test func geometryUsesLocalEdgesAndTheNewSize() throws {
    let command = try #require(GeometryCommand(["-right", "20", "-bottom", "10%", "-w", "25%", "-h", "300"]))
    let frame = command.frame(from: original, in: usable)
    #expect(frame == CGRect(x: -420, y: 286, width: 400, height: 300))
    let partial = try #require(GeometryCommand(["-w", "80%"]))
    #expect(partial.frame(from: original, in: usable) == CGRect(x: -1500, y: -200, width: 1281, height: 600))
    let points = try #require(GeometryCommand(["-x", "101", "-y", "25", "-w", "800", "-h", "600"]))
    #expect(points.frame(from: original, in: usable) == original)
}

@Test func geometryRoundsSharedEdgesFromEitherSide() throws {
    let first = try #require(GeometryCommand(["-x", "0", "-y", "0", "-w", "50%", "-h", "50%"]))
    let last = try #require(GeometryCommand(["-right", "0", "-bottom", "0", "-w", "50%", "-h", "50%"]))
    let middle = try #require(GeometryCommand(["-x", "33.333%", "-w", "33.333%"]))
    let odd = CGRect(x: 0, y: 0, width: 1003, height: 1003)
    let fractional = try #require(GeometryCommand(["-x", "33.3%", "-w", "16.7%", "-bottom", "33.3%", "-h", "16.7%"]))
    let tile = fractional.frame(from: original, in: odd)
    #expect(tile.maxX == 502 && tile.minY == 502)
    for bounds in [usable, CGRect(x: 1500, y: 40, width: 1200, height: 800)] {
        let a = first.frame(from: original, in: bounds)
        let b = last.frame(from: original, in: bounds)
        #expect(a.maxX == b.minX && a.maxY == b.minY)
        #expect(a.origin == bounds.origin && b.maxX == bounds.maxX && b.maxY == bounds.maxY)
        #expect(middle.frame(from: original, in: bounds).maxX == bounds.minX + (bounds.width * 0.66666).rounded())
    }
}

@Test func geometryConstrainsOnlyRequestedAxesUnlessForced() throws {
    let clipped = try #require(GeometryCommand(["-x", "-20", "-bottom", "-5", "-w", "150%"]))
    #expect(clipped.frame(from: original, in: usable) == CGRect(x: -1601, y: 76, width: 1601, height: 600))
    let forced = try #require(GeometryCommand(["-x", "-20", "-bottom", "-5", "-force"]))
    #expect(forced.frame(from: original, in: usable) == CGRect(x: -1621, y: 81, width: 800, height: 600))
}

@Test func geometryValidatesBeforeResolvingTargets() throws {
    for flags in [
        ["-w", "0"], ["-h", "-1%"], ["-w", "NaN"], ["-x", "1e4"], ["-x", "10%%"], ["-w", "1.2.3"], ["-w", "3", "-w", "4"],
        ["-x", "1", "-right", "2"], ["-bottom", "2", "-y", "3"], ["-smooth"], ["-force"],
        ["-print", "-header"], ["-json", "-print"], ["-header", "-json"],
    ] {
        #expect(throws: WinchError.self) { try WindowPipeline(arguments: ["geometry", "-focused"] + flags) }
    }
    let pipeline = try WindowPipeline(arguments: ["geometry", "-id", "77", "-h", "50%", "-smooth", "120", "-header"])
    #expect(pipeline.ids == [77] && pipeline.smoothMilliseconds == 120)
    let row = GeometryCommand.Row(id: 77, x: 0, y: -2.5, w: 800, h: 600, display: 2)
    #expect(row.tsv == "77\t0\t-2.5\t800\t600\t2")
}

@Test func topologyPreservesMissionControlPositionsAndSharedSpaces() throws {
    let list: [String: Any] = [
        "Current Space": ["id64": UInt64(40)],
        "Spaces": [
            ["id64": UInt64(10) as Any, "type": 0], ["id64": UInt64(40) as Any, "type": 4], ["id64": UInt64(70) as Any, "type": 2],
        ],
    ]
    let rows = try Spaces.rows(in: list, display: 2)
    #expect(rows.map(\.type) == ["regular", "fullscreen", "other"])
    #expect(rows.filter(\.active).map(\.desktop) == [2])
    #expect(rows.allSatisfy { $0.display == 2 && !$0.shared })
    let shared = try Spaces.rows(in: list, display: nil)
    #expect(try WindowQuery.json(shared[0]).contains("\"display\":null"))
    #expect(throws: WinchError.self) { try Spaces.rows(in: [:], display: 1) }
    let active = Spaces.activeDesktops(in: [nil, list, [:]], shared: false)
    #expect(active.map { $0?.id } == [nil, 40, nil])

    #expect(TopologyCommand(["desktops", "-display", "2", "-header"])?.display == 2)
    #expect(TopologyCommand(["displays", "-display", "2"]) == nil)
    #expect(TopologyCommand(["desktops", "-json", "-header"]) == nil)
}
