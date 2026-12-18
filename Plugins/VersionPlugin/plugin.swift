import Foundation
import PackagePlugin

@main
struct VersionPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        let root = context.package.directoryURL
        let output = context.pluginWorkDirectoryURL
        // HEAD can change without any Swift source changing.
        return [
            .prebuildCommand(
                displayName: "Read Winch version",
                executable: URL(fileURLWithPath: "/bin/sh"),
                arguments: [root.appending(path: "scripts/version.sh").path, output.appending(path: "BuildVersion.swift").path],
                outputFilesDirectory: output
            )
        ]
    }
}
