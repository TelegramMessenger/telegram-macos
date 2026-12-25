import Foundation
import PackagePlugin

@main struct ProfileMusicSourcePlugin: BuildToolPlugin {
    private func parentDirectory(of path: String) -> String {
        var trimmed = path
        while trimmed.count > 1, trimmed.hasSuffix("/") || trimmed.hasSuffix("\\") {
            trimmed.removeLast()
        }
        guard let slash = trimmed.lastIndex(where: { $0 == "/" || $0 == "\\" }) else { return trimmed }
        return slash == trimmed.startIndex ? String(trimmed[...slash]) : String(trimmed[..<slash])
    }

    private func joining(_ base: String, _ parts: [String]) -> String {
        #if os(Windows)
        let separator = "\\"
        #else
        let separator = "/"
        #endif
        var result = base
        for part in parts {
            if !result.hasSuffix("/") && !result.hasSuffix("\\") { result += separator }
            result += part
        }
        return result
    }

    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        let components = ["submodules", "telegram-ios", "submodules", "TelegramUI", "Components", "PeerInfo",
                          "ProfileMusicAnalysis", "Sources", "ProfileMusicAnalysis.swift"]
        let root = context.package.directory.string
        let alias = Path(joining(root, ["ProfileMusicAnalysis", "ProfileMusicAnalysis.swift"]))
        let source = Path(joining(parentDirectory(of: parentDirectory(of: root)), components))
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
