import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram

let arguments = CommandLine.arguments
guard arguments.count == 4 else {
    FileHandle.standardError.write(Data("usage: loom-screens <Loom folder> <output folder> <cache folder>\n".utf8))
    exit(2)
}
LoomHostProfile.current = .telegram
let prelude = LoomPrelude.telegram
let tool = Bundle.main.executableURL ?? URL(fileURLWithPath: arguments[0])
let source = URL(fileURLWithPath: arguments[1])
let result = LoomScreenBuild.buildFolder(
    source: source,
    output: URL(fileURLWithPath: arguments[2]),
    cache: URL(fileURLWithPath: arguments[3]),
    identity: LoomScreenBuild.identity(tool: tool, prelude: prelude),
    prelude: { try LoomCompiler.PreparedPrelude(prelude) },
    libraries: { LoomTelegramLibraries.registry() },
    log: { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }
)
print("\(source.path): compiled \(result.compiled.count) of \(result.sources) Loom sources\(result.compiled.isEmpty ? "" : ": " + result.compiled.joined(separator: ", "))")
exit(result.ok ? 0 : 1)
