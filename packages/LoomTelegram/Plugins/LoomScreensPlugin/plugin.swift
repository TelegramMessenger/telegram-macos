import Foundation
import PackagePlugin

@main
struct LoomScreensPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        let tool = try context.tool(named: "loom-screens").path
        var commands: [Command] = []
        for name in ["Icons", "Loom"] {
            let folder = target.directory.appending(name), manager = FileManager.default
            guard manager.fileExists(atPath: folder.string) else { continue }
            let output = context.pluginWorkDirectory.appending(name)
            let icons = name == "Icons"
            let files = try icons ? manager.contentsOfDirectory(atPath: folder.string) : manager.subpathsOfDirectory(atPath: folder.string)
            let names = files.filter { icons ? $0.hasSuffix(".svg") : !$0.hasPrefix(".") && !$0.contains("/.") && !$0.hasSuffix(".loomb") }
            var inputs = [folder, tool] + names.sorted().map { folder.appending($0) }
            var arguments = [folder.string, output.string]
            if icons {
                arguments.insert("--icons", at: 0)
            } else {
                guard let resources = resourcesDirectory(context.package) else { throw MissingLoomTelegramResources() }
                let libraries = resources.appending("TelegramLibraries.json")
                let bridge = resources.appending("..", "..", "..", "..", "..", "rust", "app", "build", "libloom_bridge.dylib")
                if manager.fileExists(atPath: bridge.string) { inputs.append(bridge) }
                arguments += [context.pluginWorkDirectory.appending("cache").string, libraries.string]
                inputs += [resources.appending("prelude.loom"), resources.appending("contracts.json"), libraries]
                for group in ["families", "modules"] {
                    let directory = resources.appending(group)
                    let files = try manager.contentsOfDirectory(atPath: directory.string).filter { $0.hasSuffix(".loom") }
                    inputs += [directory] + files.sorted().map { directory.appending($0) }
                }
            }
            commands.append(.buildCommand(displayName: "Compiling \(icons ? "icons" : "Loom screens") of \(target.name)", executable: tool,
                                          arguments: arguments, environment: ProcessInfo.processInfo.environment.filter { $0.key == "LOOM_SWIFT_COMPILER" },
                                          inputFiles: inputs, outputFiles: [output]))
        }
        return commands
    }

    private func resourcesDirectory(_ package: Package) -> Path? {
        var queue = [package], seen = Set<String>()
        while !queue.isEmpty {
            let next = queue.removeFirst()
            guard seen.insert(next.id).inserted else { continue }
            let resources = next.directory.appending("Sources", "LoomTelegram", "Resources")
            if FileManager.default.fileExists(atPath: resources.string) { return resources }
            queue.append(contentsOf: next.dependencies.map(\.package))
        }
        return nil
    }

    private struct MissingLoomTelegramResources: Error, CustomStringConvertible {
        var description: String { "LoomScreensPlugin could not locate LoomTelegram's resources" }
    }
}
