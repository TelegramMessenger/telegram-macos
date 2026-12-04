import LoomCommandLine
import Foundation
import LoomDeveloperClient
import LoomCore
import LoomTelegram

let arguments = Array(CommandLine.arguments.dropFirst())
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
LoomCommandLine.main(host: LoomCommandLine.Host(profile: .telegram, command: "loomc-telegram", overridesFolderName: "Telegram Loom Screens", stringsPath: "Telegram-Mac/en.lproj/Localizable.strings", preludeFlags: ["--prelude-telegram", "--host-prelude"]))
