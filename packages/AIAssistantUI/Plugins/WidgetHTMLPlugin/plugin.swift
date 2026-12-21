import Foundation
import PackagePlugin

@main
struct WidgetHTMLPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        let directory = target.directory.appending("WidgetHTML")
        let inputs = try FileManager.default.contentsOfDirectory(atPath: directory.string)
            .filter { $0.hasSuffix(".html") }
            .sorted()
            .map { directory.appending($0) }
        let compiler = try context.tool(named: "WidgetHTMLCompiler")
        let output = context.pluginWorkDirectory.appending("WidgetHTML.swift")
        return [
            .buildCommand(
                displayName: "Embedding assistant widget HTML",
                executable: compiler.path,
                arguments: [output.string] + inputs.map(\.string),
                inputFiles: [directory] + inputs,
                outputFiles: [output]
            ),
        ]
    }
}
