import Foundation
import PackagePlugin

@main struct ProfileMusicSourcePlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        let components = ["submodules", "telegram-ios", "submodules", "TelegramUI", "Components", "PeerInfo",
                          "ProfileMusicAnalysis", "Sources", "ProfileMusicAnalysis.swift"]
        let root = context.package.directory
        let alias = root.appending("ProfileMusicAnalysis", "ProfileMusicAnalysis.swift")
        let source = root.removingLastComponent().removingLastComponent().appending(components)
        guard FileManager.default.fileExists(atPath: source.string) else {
            Diagnostics.error("Missing ProfileMusicAnalysis source. Initialize submodules/telegram-ios as described in tools/engine/README.md.")
            return []
        }
        let output = context.pluginWorkDirectory.appending("ProfileMusicAnalysis.swift")
        return [.buildCommand(displayName: "Copy ProfileMusicAnalysis from telegram-ios",
            executable: try context.tool(named: "CopyProfileMusicSource").path,
            arguments: [alias.string, "../../../" + components.joined(separator: "/"), source.string, output.string],
            inputFiles: [alias, source], outputFiles: [output])]
    }
}
