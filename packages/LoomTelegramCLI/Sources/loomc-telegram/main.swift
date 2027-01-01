#if canImport(LoomCommandLine)
import LoomCommandLine
#else
import struct LoomTools.LoomHostProfileFile
#endif
import Foundation
import LoomDeveloperClient
import LoomCore
import LoomTelegram

let arguments = Array(CommandLine.arguments.dropFirst())
do {
    switch arguments.first {
    case "contracts" where arguments.count <= 2: try SkinTools.contracts(arguments.count == 2 ? arguments[1] : ".")
    case "skin-report" where arguments.count == 2: try SkinTools.report(arguments[1])
    case "skin-check": exit(SkinTools.check(Array(arguments.dropFirst())))
    case "skin-pages": exit(SkinPages.run(Array(arguments.dropFirst())))
    case "skin-contracts" where arguments == ["skin-contracts", "--markdown"]: print(LoomSkinContracts.markdown())
    case "dev": exit(DeveloperCLI.run(Array(arguments.dropFirst())))
    case "mcp" where arguments.count == 1: DeveloperMCP.serve()
    case "mcp" where arguments.count == 3 && arguments[1] == "--name": DeveloperMCP.serve(name: arguments[2])
    case "mcp": throw SkinError("Usage: loom mcp [--name <name>]")
    case "docs" where arguments == ["docs", "loom-dev-mcp"]:
        print(DeveloperCLI.usage)
        print("Setup, pairing, worked example and security model: docs/loom/tools/loom-dev-mcp.md")
    default:
        #if canImport(LoomCommandLine)
        var profile = LoomHostProfile.telegram
        if arguments.contains("previews") || arguments.contains("loom_previews") {
            let base = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("skins")
            for folder in (try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? [] where FileManager.default.fileExists(atPath: folder.appendingPathComponent("manifest.json").path) {
                profile.previewSkins[folder.lastPathComponent] = { try SkinTools.profile(folder.path) }
            }
        }
        if let path = ProcessInfo.processInfo.environment["LOOM_SKIN_SOURCE"] { profile = try SkinTools.profile(path) }
        let preludeFlags = ["--prelude-telegram", "--host-prelude"]
        LoomCommandLine.main(host: LoomCommandLine.Host(profile: profile, command: "loomc-telegram", overridesFolderName: "Telegram Loom Screens", stringsPath: "Telegram-Mac/en.lproj/Localizable.strings", preludeFlags: preludeFlags))
        #else
        guard arguments.first == "export-profile", let path = arguments.dropFirst().first else {
            FileHandle.standardError.write(Data("Run this command with tools/loom/loom\n".utf8))
            exit(2)
        }
        let profile = try ProcessInfo.processInfo.environment["LOOM_SKIN_SOURCE"].map(SkinTools.profile) ?? .telegram
        try LoomHostProfileFile.write(profile, to: URL(fileURLWithPath: path, isDirectory: true))
        print("\(path): \(profile.name) profile")
        #endif
    }
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
