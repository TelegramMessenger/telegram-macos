import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram

let arguments = CommandLine.arguments
guard arguments.count == 4 || arguments.count == 5 else {
    FileHandle.standardError.write(Data("usage: loom-screens <Loom folder> <output folder> <cache folder> [TelegramLibraries.json]\n".utf8))
    exit(2)
}
let declarationsURL = arguments.count == 5 ? URL(fileURLWithPath: arguments[4]) : LoomTelegramLibraries.bundledCatalogURL
let declarations: String
let catalog: TelegramLibraryCatalog
do {
    declarations = try String(contentsOf: declarationsURL, encoding: .utf8)
    catalog = try TelegramLibraryCatalog(data: Data(declarations.utf8))
} catch {
    FileHandle.standardError.write(Data("\(declarationsURL.path): error: \(error)\n".utf8))
    exit(1)
}
LoomHostProfile.current = .telegram
let prelude = LoomPrelude.telegram
let tool = Bundle.main.executableURL ?? URL(fileURLWithPath: arguments[0])
let source = URL(fileURLWithPath: arguments[1])
let result = LoomScreenBuild.buildFolder(
    source: source,
    output: URL(fileURLWithPath: arguments[2]),
    cache: URL(fileURLWithPath: arguments[3]),
    identity: LoomScreenBuild.identity(tool: tool, prelude: prelude) + ":" + LoomScreenBuild.digest(declarations),
    prelude: { try LoomCompiler.PreparedPrelude(prelude) },
    libraries: { catalog.registry() },
    log: { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }
)
print("\(source.path): compiled \(result.compiled.count) of \(result.sources) Loom sources\(result.compiled.isEmpty ? "" : ": " + result.compiled.joined(separator: ", "))")
exit(result.ok ? 0 : 1)
