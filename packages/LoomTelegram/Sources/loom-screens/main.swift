import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram

func logError(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }

let arguments = CommandLine.arguments
if arguments.count == 4, arguments[1] == "--icons" {
    exit(LoomIconTableBuild.run(source: URL(fileURLWithPath: arguments[2]), output: URL(fileURLWithPath: arguments[3])))
}
guard arguments.count == 4 || arguments.count == 5 else {
    logError("usage: loom-screens <Loom folder> <output folder> <cache folder> [TelegramLibraries.json]")
    exit(2)
}
let declarationsURL = arguments.count == 5 ? URL(fileURLWithPath: arguments[4]) : LoomTelegramLibraries.bundledCatalogURL
let declarations: String
let catalog: TelegramLibraryCatalog
do {
    declarations = try String(contentsOf: declarationsURL, encoding: .utf8)
    catalog = try TelegramLibraryCatalog(data: Data(declarations.utf8))
} catch {
    logError("\(declarationsURL.path): error: \(error)")
    exit(1)
}
LoomHostProfile.current = .telegram
let prelude = LoomPrelude.telegram
let tool = Bundle.main.executableURL ?? URL(fileURLWithPath: arguments[0])
let source = URL(fileURLWithPath: arguments[1])
let output = URL(fileURLWithPath: arguments[2])
let result = LoomScreenBuild.buildFolder(
    source: source,
    output: output,
    cache: URL(fileURLWithPath: arguments[3]),
    identity: LoomScreenBuild.identity(tool: tool, prelude: nil) + ":" + LoomScreenBuild.digest(declarations),
    prelude: prelude,
    libraries: { catalog.registry() },
    log: logError
)
let examplesTarget = source.deletingLastPathComponent().lastPathComponent
let examplesVocabulary = LoomScreenExampleVocabulary(
    components: LoomScreenExampleVocabulary.preludeComponents(prelude).union(LoomSyntax.views),
    libraries: Set(catalog.registry().libraries.keys)
)
do {
    let examples = try LoomScreenExamples.build(folder: source, target: examplesTarget, vocabulary: examplesVocabulary)
    try LoomScreenExamples.encode(examples).write(to: output.appendingPathComponent(LoomScreenExampleFile.fileName), options: .atomic)
} catch {
    logError("\(source.path): warning: screen examples were not written: \(error)")
}
print("\(source.path): compiled \(result.compiled.count) of \(result.sources) Loom sources\(result.compiled.isEmpty ? "" : ": " + result.compiled.joined(separator: ", "))")
exit(result.ok ? 0 : 1)
