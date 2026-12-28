import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import TelegramRust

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
let source = URL(fileURLWithPath: arguments[1]), output = URL(fileURLWithPath: arguments[2])
LoomHostProfile.current = .telegram
let prelude = LoomPrelude.telegram
do {
    let declarations = try String(contentsOf: declarationsURL, encoding: .utf8)
    let catalog = try TelegramLibraryCatalog(data: Data(declarations.utf8))
    let tool = Bundle.main.executableURL ?? URL(fileURLWithPath: arguments[0])
    let identity = LoomScreenBuild.identity(tool: tool, prelude: nil) + ":" + LoomScreenBuild.digest(declarations)
    if ProcessInfo.processInfo.environment["LOOM_SWIFT_COMPILER"] == "1" {
        let result = LoomScreenBuild.buildFolder(source: source, output: output, cache: URL(fileURLWithPath: arguments[3]), identity: identity, prelude: prelude, libraries: { catalog.registry() }, log: logError)
        guard result.ok else { exit(1) }
        print("\(source.path): compiled \(result.compiled.count) of \(result.sources) Loom sources\(result.compiled.isEmpty ? "" : ": " + result.compiled.joined(separator: ", "))")
    } else {
        let resources = declarationsURL.deletingLastPathComponent()
        let bridge = resources.appendingPathComponent("../../../../../rust/app/build/libloom_bridge.dylib").standardizedFileURL
        let compiler = "rust:" + identity + ":" + LoomScreenBuild.identity(tool: bridge, prelude: nil)
        let input = Array([source.path, output.path, arguments[3], compiler, resources.appendingPathComponent("modules").path, prelude, declarations].joined(separator: "\0").utf8)
        guard let answer = telegram_build_screens(0, input, input.count).bytes, let status = answer.first else {
            logError("\(source.path): error: Rust screen compiler failed"); exit(1)
        }
        let message = String(decoding: answer.dropFirst(), as: UTF8.self)
        guard status == 1 else { logError(message); exit(1) }
        print(message)
    }
    let vocabulary = LoomScreenExampleVocabulary(components: LoomScreenExampleVocabulary.preludeComponents(prelude).union(LoomSyntax.views), libraries: Set(catalog.registry().libraries.keys))
    do {
        let examples = try LoomScreenExamples.build(folder: source, target: source.deletingLastPathComponent().lastPathComponent, vocabulary: vocabulary)
        try LoomScreenExamples.encode(examples).write(to: output.appendingPathComponent(LoomScreenExampleFile.fileName), options: .atomic)
    } catch { logError("\(source.path): warning: screen examples were not written: \(error)") }
} catch {
    logError("\(declarationsURL.path): error: \(error)"); exit(1)
}
