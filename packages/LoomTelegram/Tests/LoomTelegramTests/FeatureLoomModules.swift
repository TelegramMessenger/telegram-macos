import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI

func featureLoomFile(_ path: String) -> URL {
    var root = URL(fileURLWithPath: #filePath)
    for _ in 0..<4 { root.deleteLastPathComponent() }
    return root.appendingPathComponent(path)
}

func compileFeatureLoom(_ source: String, file: URL?, libraries: LoomLibraries, trust: LoomTrust = .app) throws -> Document {
    let modules = file.map { LoomScreenBuild.moduleFiles(root: $0.deletingLastPathComponent()) }
    let sourceID = file?.standardizedFileURL.resolvingSymlinksInPath().path
    return try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: trust, modules: modules, sourceID: sourceID)
}

func compileFeatureLoom(_ file: URL, libraries: LoomLibraries, trust: LoomTrust = .app) throws -> Document {
    try compileFeatureLoom(String(contentsOf: file, encoding: .utf8), file: file, libraries: libraries, trust: trust)
}
