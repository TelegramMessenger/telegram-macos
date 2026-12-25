import Foundation
import PackagePlugin

@main
struct AppDataPlugin: BuildToolPlugin {
    private func pythonExecutable(context: PluginContext) throws -> Path {
        #if os(Windows)
        let environment = ProcessInfo.processInfo.environment
        if let configured = environment["PYTHON"], !configured.isEmpty, FileManager.default.isExecutableFile(atPath: configured) {
            return Path(configured)
        }
        let pathValue = environment["PATH"] ?? environment["Path"] ?? ""
        for entry in pathValue.split(separator: ";") {
            let folder = String(entry).trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
            guard !folder.isEmpty, !folder.lowercased().contains("\\windowsapps") else { continue }
            for name in ["python3.exe", "python.exe"] {
                let candidate = folder.hasSuffix("\\") || folder.hasSuffix("/") ? folder + name : folder + "\\" + name
                if FileManager.default.isExecutableFile(atPath: candidate) {
                    return Path(candidate)
                }
            }
        }
        return try context.tool(named: "python").path
        #else
        return Path("/usr/bin/python3")
        #endif
    }

    private func parentDirectory(of path: String) -> String {
        var trimmed = path
        while trimmed.count > 1, trimmed.hasSuffix("/") || trimmed.hasSuffix("\\") {
            trimmed.removeLast()
        }
        guard let slash = trimmed.lastIndex(where: { $0 == "/" || $0 == "\\" }) else { return trimmed }
        return slash == trimmed.startIndex ? String(trimmed[...slash]) : String(trimmed[..<slash])
    }

    private func joining(_ base: String, _ parts: String...) -> String {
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
        let packages = parentDirectory(of: context.package.directory.string)
        let tools = joining(parentDirectory(of: packages), "tools")
        let bindings = joining(tools, "loom-bindings")
        let catalog = joining(packages, "LoomTelegram", "Sources", "LoomTelegram", "Resources", "TelegramLibraries.json")
        let output = joining(context.pluginWorkDirectory.string, "AppData.swift")
        let python = try pythonExecutable(context: context)
        return [.buildCommand(displayName: "Generating typed Loom app data bindings", executable: python,
                              arguments: ["-X", "utf8", "-B", bindings, "--app-data", catalog, output],
                              environment: ProcessInfo.processInfo.environment.filter { $0.key.caseInsensitiveCompare("SystemRoot") == .orderedSame },
                              inputFiles: [Path(bindings), Path(joining(tools, "loom_app_data.py")), Path(joining(tools, "l10n_generate.py")), Path(catalog)],
                              outputFiles: [Path(output)])]
    }
}
