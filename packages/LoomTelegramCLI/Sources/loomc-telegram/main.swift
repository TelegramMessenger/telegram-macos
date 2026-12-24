#if canImport(LoomCommandLine)
import LoomCommandLine
#else
import LoomTools
#endif
import Foundation
import LoomDeveloperClient
import LoomCore
import LoomTelegram

let arguments = Array(CommandLine.arguments.dropFirst())
var profile = LoomHostProfile.telegram
do {
    switch arguments.first {
    case "contracts" where arguments.count <= 2: try SkinTools.contracts(arguments.count == 2 ? arguments[1] : "."); exit(0)
    case "skin-report" where arguments.count == 2: try SkinTools.report(arguments[1]); exit(0)
    case "skin-check": exit(SkinTools.check(Array(arguments.dropFirst())))
    case "skin-contracts" where arguments == ["skin-contracts", "--markdown"]: print(LoomSkinContracts.markdown()); exit(0)
    default: break
    }
    if arguments.contains("previews") || arguments.contains("loom_previews") {
        let base = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("skins")
        for folder in (try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? [] where FileManager.default.fileExists(atPath: folder.appendingPathComponent("manifest.json").path) {
            profile.previewSkins[folder.lastPathComponent] = { try SkinTools.profile(folder.path) }
        }
    }
    if let path = ProcessInfo.processInfo.environment["LOOM_SKIN_SOURCE"] { profile = try SkinTools.profile(path) }
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
if arguments.first == "dev" { exit(DeveloperCLI.run(Array(arguments.dropFirst()))) }
if arguments.first == "mcp" {
    guard arguments.count == 1 || arguments.count == 3 && arguments[1] == "--name" else {
        FileHandle.standardError.write(Data("Usage: loom mcp [--name <name>]\n".utf8))
        exit(1)
    }
    DeveloperMCP.serve(name: arguments.count == 3 ? arguments[2] : nil)
    exit(0)
}
if arguments == ["docs", "loom-dev-mcp"] {
    print(DeveloperCLI.usage)
    print("Setup, pairing, worked example and security model: docs/loom/tools/loom-dev-mcp.md")
    exit(0)
}
let preludeFlags = ["--prelude-telegram", "--host-prelude"]
#if canImport(LoomCommandLine)
LoomCommandLine.main(host: LoomCommandLine.Host(profile: profile, command: "loomc-telegram", overridesFolderName: "Telegram Loom Screens", stringsPath: "Telegram-Mac/en.lproj/Localizable.strings", preludeFlags: preludeFlags))
#else
LoomPortableCommandLine.main(host: profile, command: "loomc-telegram", preludeFlags: preludeFlags)
#endif
