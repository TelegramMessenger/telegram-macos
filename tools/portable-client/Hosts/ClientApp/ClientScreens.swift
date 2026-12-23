import Foundation
import LoomCompiler

enum ClientScreens {
    static func file(_ id: String, in folder: URL) -> URL {
        let compiled = folder.appendingPathComponent(id + ".loomb")
        return FileManager.default.fileExists(atPath: compiled.path) ? compiled : folder.appendingPathComponent(id + ".loom")
    }

    static func compile(_ app: URL) throws {
        let prelude = try Prelude(app.appendingPathComponent("assets/prelude/prelude.loom"))
        let prepared = try LoomCompiler.PreparedPrelude(prelude.text())
        for file in try FileManager.default.contentsOfDirectory(at: app.appendingPathComponent("fixtures"), includingPropertiesForKeys: nil) where file.pathExtension == "loom" {
            try LoomScreenBuild.compile(file: file, prelude: prepared, libraries: prelude.libraries).binary?
                .write(to: file.deletingPathExtension().appendingPathExtension("loomb"))
        }
    }
}
