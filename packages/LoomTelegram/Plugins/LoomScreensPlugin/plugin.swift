import Foundation
import PackagePlugin

@main
struct LoomScreensPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        let folder = target.directory.appending("Loom")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.string) else { return [] }
        let inputs = names.filter { !$0.hasPrefix(".") && !$0.hasSuffix(".loomb") }.sorted().map { folder.appending($0) }
        let prelude = preludeFile(context.package).map { [$0] } ?? []
        let tool = try context.tool(named: "loom-screens")
        let output = context.pluginWorkDirectory.appending("Loom")
        let cache = context.pluginWorkDirectory.appending("cache")
        return [
            .buildCommand(
                displayName: "Compiling Loom screens of \(target.name)",
                executable: tool.path,
                arguments: [folder.string, output.string, cache.string],
                inputFiles: [folder] + inputs + prelude + [tool.path],
                outputFiles: [output]
            ),
        ]
    }

    private func preludeFile(_ package: Package) -> Path? {
        var queue = [package]
        var seen = Set<String>()
        while !queue.isEmpty {
            let next = queue.removeFirst()
            guard seen.insert(next.id).inserted else { continue }
            if next.id == "loomtelegram" || next.displayName == "LoomTelegram" {
                let file = next.directory.appending("Sources", "LoomTelegram", "Resources", "prelude.loom")
                return FileManager.default.fileExists(atPath: file.string) ? file : nil
            }
            queue.append(contentsOf: next.dependencies.map(\.package))
        }
        return nil
    }
}
