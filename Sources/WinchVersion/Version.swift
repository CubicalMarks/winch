package enum WinchVersion {
    package static func banner(_ tool: String) -> String {
        #if WINCH_RELEASE
            return "\(tool) \(baseVersion)"
        #else
            return "\(tool) \(developmentVersion)"
        #endif
    }
}
