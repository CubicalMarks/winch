package enum AliasName {
    package static let guidance = "Use letters, numbers, dots, underscores or hyphens. No leading hyphen."

    package static func valid(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix("-") && name.allSatisfy { $0.isLetter || $0.isNumber || "._-".contains($0) }
    }
}
