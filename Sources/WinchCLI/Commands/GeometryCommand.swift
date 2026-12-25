import Foundation
import Winch

struct GeometryCommand {
    private struct Measure {
        let value: Decimal
        let percent: Bool

        init?(_ token: String) {
            percent = token.hasSuffix("%")
            let number = token.dropLast(percent ? 1 : 0)
            guard number.allSatisfy({ "0123456789.-+".contains($0) }),
                Double(number) != nil, let parsed = Decimal(string: String(number), locale: Locale(identifier: "en_US_POSIX")),
                abs(parsed) <= Decimal(Int32.max)
            else { return nil }
            value = parsed
        }

        func points(_ length: Decimal) -> Decimal { percent ? length * value / 100 : value }
    }

    private struct Axis {
        var near, far, size: Measure?
        var empty: Bool { near == nil && far == nil && size == nil }

        func resolve(offset: CGFloat, length: CGFloat, limit: CGFloat, force: Bool) -> (CGFloat, CGFloat) {
            guard !empty else { return (offset, length) }
            // Keep decimal inputs exact until both edges are known, so e.g. 33.3% + 16.7% meets 50%.
            let span = Decimal(Double(limit))
            let anchor = far.map { span - $0.points(span) } ?? near?.points(span) ?? 0
            let start = NSDecimalNumber(decimal: anchor).doubleValue
            let edge = (near ?? far)?.percent == true ? start.rounded() : start
            var extent = length
            if let size {
                let width = size.points(span)
                if size.percent {
                    let end = far == nil ? anchor + width : anchor - width
                    extent = max(1, abs(NSDecimalNumber(decimal: end).doubleValue.rounded() - edge))
                } else {
                    extent = NSDecimalNumber(decimal: width).doubleValue
                }
            }
            if !force && size != nil { extent = min(extent, limit) }
            let position = far != nil ? edge - extent : near != nil ? edge : offset
            return (force ? position : max(0, min(position, limit - extent)), extent)
        }
    }

    private var horizontal = Axis()
    private var vertical = Axis()
    private var force = false
    private enum Output { case tsv, header, json }
    private var output: Output?
    var query: Bool { horizontal.empty && vertical.empty }

    init?(_ options: ArraySlice<String>) {
        var args = options
        var seen = Set<String>()
        while let flag = args.popFirst() {
            guard seen.insert(flag).inserted else { return nil }
            switch flag {
            case "-force": force = true
            case "-print" where output == nil: output = .tsv
            case "-json" where output == nil: output = .json
            case "-header" where output == nil: output = .header
            default:
                guard let token = args.popFirst(), let measure = Measure(token) else { return nil }
                switch flag {
                case "-x" where horizontal.far == nil: horizontal.near = measure
                case "-right" where horizontal.near == nil: horizontal.far = measure
                case "-y" where vertical.far == nil: vertical.near = measure
                case "-bottom" where vertical.near == nil: vertical.far = measure
                case "-w" where measure.value > 0: horizontal.size = measure
                case "-h" where measure.value > 0: vertical.size = measure
                default: return nil
                }
            }
        }
        guard !(query && force) else { return nil }
    }

    func frame(from original: CGRect, in bounds: CGRect) -> CGRect {
        let (x, w) = horizontal.resolve(offset: original.minX - bounds.minX, length: original.width, limit: bounds.width, force: force)
        let (y, h) = vertical.resolve(offset: original.minY - bounds.minY, length: original.height, limit: bounds.height, force: force)
        return CGRect(x: bounds.minX + x, y: bounds.minY + y, width: w, height: h)
    }

    struct Row: Encodable {
        let id: UInt32
        let x, y, w, h: CGFloat
        let display: Int

        var tsv: String {
            let frame = [x, y, w, h].map(pointText).joined(separator: "\t")
            return "\(id)\t\(frame)\t\(display)"
        }
    }

    @MainActor
    func run(_ pipeline: WindowPipeline, motion: WindowMotion) throws(WinchError) -> Int32 {
        var rows: [Row] = []
        func perform(_ target: Desktop) throws(WinchError) {
            var desktop = target
            desktop.motion = motion
            let applied = query ? nil : try desktop.setGeometry(frame)
            guard query || output != nil else { return }
            let (id, rect, display) = try desktop.geometry(applied)
            rows.append(Row(id: id, x: rect.minX, y: rect.minY, w: rect.width, h: rect.height, display: display))
        }

        let status: Int32
        if pipeline.ids == nil {
            try perform(Desktop.current())
            status = 0
        } else {
            status = try pipeline.runSelected(perform)
        }
        if output == .json {
            if (pipeline.ids?.count ?? 1) != 1 {
                print(try WindowQuery.json(rows))
            } else if let row = rows.first {
                print(try WindowQuery.json(row))
            }
        } else {
            if output == .header { print("id\tx\ty\tw\th\tdisplay") }
            for row in rows { print(row.tsv) }
        }
        return status
    }
}

func pointText(_ value: CGFloat) -> String {
    if let integer = Int(exactly: value) { return String(integer) }
    return String(Double(value))
}
