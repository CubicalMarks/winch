package enum WinchVersion {
    package static func printInfo(for tool: String, arguments: [String], help: @autoclosure () -> String) -> Bool {
        guard arguments.count == 1, let flag = arguments.first else { return false }
        switch flag {
        case "-version", "--version": print(banner(tool))
        case "-help", "--help", "-h":
            print(banner(tool))
            print(help())
        default: return false
        }
        return true
    }

    package static func banner(_ tool: String) -> String {
        #if WINCH_RELEASE
            return "\(tool) \(baseVersion)"
        #else
            return "\(tool) \(developmentVersion)"
        #endif
    }
}
