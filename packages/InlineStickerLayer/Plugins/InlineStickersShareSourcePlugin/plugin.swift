import PackagePlugin
@main
struct InlineStickersShareSourcePlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        let source = Path(context.package.directory.string + "\\Sources\\InlineStickers\\InlineStickersContext.swift")
        let output = Path(context.pluginWorkDirectory.string + "\\InlineStickersContext.swift")
        return [.buildCommand(displayName: "Compile shared inline sticker source", executable: try context.tool(named: "InlineStickersShareCopy").path, arguments: [source.string, output.string], inputFiles: [source], outputFiles: [output])]
    }
}
