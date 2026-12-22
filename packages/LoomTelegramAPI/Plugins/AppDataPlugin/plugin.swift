import PackagePlugin

@main
struct AppDataPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        let packages = context.package.directory.removingLastComponent()
        let tools = packages.removingLastComponent().appending("tools")
        let bindings = tools.appending("loom-bindings")
        let catalog = packages.appending("LoomTelegram", "Sources", "LoomTelegram", "Resources", "TelegramLibraries.json")
        let output = context.pluginWorkDirectory.appending("AppData.swift")
        return [.buildCommand(displayName: "Generating typed Loom app data bindings", executable: Path("/usr/bin/python3"),
                              arguments: ["-B", bindings.string, "--app-data", catalog.string, output.string],
                              inputFiles: [bindings, tools.appending("loom_app_data.py"), tools.appending("l10n_generate.py"), catalog], outputFiles: [output])]
    }
}
