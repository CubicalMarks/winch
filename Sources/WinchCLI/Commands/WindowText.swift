import Foundation

/// A higher score sorts first. Only fuzzy matching changes window order.
struct WindowText {
    enum Mode: String {
        case exact = "-exact"
        case regex = "-regex"
        case fuzzy = "-fuzzy"
    }

    private let match: (String) -> Int?

    init(_ text: String, mode: Mode?) throws {
        switch mode {
        case nil:
            match = { $0.range(of: text, options: .caseInsensitive) == nil ? nil : 0 }
        case .exact:
            match = { $0.caseInsensitiveCompare(text) == .orderedSame ? 0 : nil }
        case .regex:
            let regex = try NSRegularExpression(pattern: text, options: .caseInsensitive)
            match = { value in
                regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) == nil ? nil : 0
            }
        case .fuzzy:
            let needle = text.folding(options: .caseInsensitive, locale: nil)
            match = { Self.fuzzyScore(needle, in: $0.folding(options: .caseInsensitive, locale: nil)) }
        }
    }

    func score(_ value: String?) -> Int? {
        value.flatMap(match)
    }

    private static func fuzzyScore(_ needle: String, in value: String) -> Int? {
        let exactScore = 400
        let prefixScore = 300
        let substringScore = 200
        let scatteredScore = 100
        let bonusWeight = 50
        let maxGapPenalty = scatteredScore - 1

        if value == needle { return exactScore }
        if value.hasPrefix(needle) { return prefixScore }
        if value.contains(needle) { return substringScore }

        // Scan left to right, rewarding consecutive letters and word starts.
        var remaining = needle[...]
        var previous: Character?
        var consecutive = false
        var bonus = 0
        var gaps = 0
        for letter in value {
            if letter == remaining.first {
                if consecutive { bonus += 1 }
                if previous?.isLetter != true && previous?.isNumber != true { bonus += 1 }
                remaining.removeFirst()
                if remaining.isEmpty {
                    return scatteredScore + bonusWeight * bonus / needle.count - min(gaps, maxGapPenalty)
                }
                consecutive = true
            } else {
                if remaining.startIndex != needle.startIndex { gaps += 1 }
                consecutive = false
            }
            previous = letter
        }
        return nil
    }
}
