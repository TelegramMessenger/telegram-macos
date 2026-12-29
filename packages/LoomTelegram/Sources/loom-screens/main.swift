import Foundation
import LoomCompiler
import LoomTelegram
import TelegramRust

func logError(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }

let arguments = CommandLine.arguments
if arguments.count == 4, arguments[1] == "--icons" {
    exit(LoomIconTableBuild.run(source: URL(fileURLWithPath: arguments[2]), output: URL(fileURLWithPath: arguments[3])))
}
let batch = arguments.dropFirst().first == "--batch"
guard batch ? arguments.count >= 5 && (arguments.count - 2).isMultiple(of: 3) : (4...5).contains(arguments.count) else {
    logError("usage: loom-screens <source> <output> <cache> [TelegramLibraries.json] | --batch <source> <output> <cache> ...")
    exit(2)
}
let declarationsURL = !batch && arguments.count == 5 ? URL(fileURLWithPath: arguments[4]) : LoomTelegramLibraries.bundledCatalogURL
do {
    let declarations = try String(contentsOf: declarationsURL, encoding: .utf8)
    let catalog = try TelegramLibraryCatalog(data: Data(declarations.utf8))
    let vocabulary = LoomScreenExampleVocabulary(components: LoomScreenExampleVocabulary.preludeComponents(LoomPrelude.telegram).union(LoomSyntax.views), libraries: Set(catalog.registry().libraries.keys))
    let tool = Bundle.main.executableURL ?? URL(fileURLWithPath: arguments[0])
    let identity = LoomScreenBuild.identity(tool: tool, prelude: nil) + ":" + LoomScreenBuild.digest(declarations)
    let resources = declarationsURL.deletingLastPathComponent()
    let bridge = resources.appendingPathComponent("../../../../../rust/app/build/libloom_bridge.dylib").standardizedFileURL
    let settings = ["rust:" + identity + ":" + LoomScreenBuild.identity(tool: bridge, prelude: nil), resources.appendingPathComponent("modules").path, LoomPrelude.telegram, declarations]
    let profile = batch ? Array(settings.joined(separator: "\0").utf8) : []
    var session = batch ? telegram_screen_compiler_open(0, profile, profile.count).object : nil
    var status: Int32 = 0
    for i in stride(from: batch ? 2 : 1, to: arguments.count - 2, by: 3) {
        let source = URL(fileURLWithPath: arguments[i]), output = URL(fileURLWithPath: arguments[i + 1])
        let input = Array(([source.path, output.path, arguments[i + 2]] + (session == nil ? settings : [])).joined(separator: "\0").utf8)
        let answer = telegram_build_screens(session ?? 0, input, input.count).bytes ?? []
        if answer.isEmpty, let handle = session {
            _ = loom_bridge_free(handle)
            session = nil
        }
        let message = answer.isEmpty ? "\(source.path): error: Rust screen compiler failed" : String(decoding: answer.dropFirst(), as: UTF8.self)
        guard answer.first == 1 else { logError(message); status = 1; continue }
        FileHandle.standardOutput.write(Data((message + "\n").utf8))
        do {
            let examples = try LoomScreenExamples.build(folder: source, target: source.deletingLastPathComponent().lastPathComponent, vocabulary: vocabulary)
            try LoomScreenExamples.encode(examples).write(to: output.appendingPathComponent(LoomScreenExampleFile.fileName), options: .atomic)
        } catch { logError("\(source.path): warning: screen examples were not written: \(error)") }
    }
    _ = session.map(loom_bridge_free)
    exit(status)
} catch {
    logError("\(declarationsURL.path): error: \(error)"); exit(1)
}
