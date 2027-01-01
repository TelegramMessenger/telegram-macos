import Foundation
import LoomDeveloperClient
import LoomCore
import LoomTelegram
import struct LoomTools.LoomHostProfileFile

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
        guard arguments.first == "export-profile", let path = arguments.dropFirst().first else {
            FileHandle.standardError.write(Data("Run this command with tools/loom/loom\n".utf8))
            exit(2)
        }
        let profile = try ProcessInfo.processInfo.environment["LOOM_SKIN_SOURCE"].map(SkinTools.profile) ?? .telegram
        try export(profile, to: URL(fileURLWithPath: path, isDirectory: true))
        print("\(path): \(profile.name) profile")
    }
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}

func export(_ profile: LoomHostProfile, to folder: URL) throws {
    try LoomHostProfileFile.write(profile, to: folder)
    let file = folder.appendingPathComponent(LoomHostProfileFile.fileName)
    guard var manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any] else {
        throw SkinError("\(file.path) is not a profile")
    }
    let completion = profile.tooling.completion
    let choices = completion.stringChoices.mapValues { ["values": $0.values, "detail": $0.detail] as [String: Any] }
    var tooling: [String: Any] = ["completion": ["libraryOrder": completion.libraryOrder, "stringChoices": choices] as [String: Any]]
    tooling["fuzzCorpusDirectory"] = profile.tooling.fuzzCorpusDirectory
    manifest["tooling"] = tooling
    try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys]).write(to: file)
}
