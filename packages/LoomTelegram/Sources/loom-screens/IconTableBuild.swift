import Foundation
import LoomCompiler
import LoomCore

enum LoomIconTableBuild {
    static func run(source: URL, output: URL) -> Int32 {
        var location = source
        do {
            let names = try FileManager.default.contentsOfDirectory(atPath: source.path).filter { $0.hasSuffix(".svg") }.sorted()
            let entries = names.compactMap { file -> LoomVectorTable.Entry? in
                let url = source.appendingPathComponent(file)
                func invalid(_ message: String) -> LoomVectorTable.Entry? {
                    logError("\(url.path): error: \(message)")
                    return nil
                }
                let name = String(file.dropLast(4))
                guard LoomVectorTable.isValidName(name) else { return invalid("icon names use letters, digits, '_', '-' and '.'") }
                do {
                    let text = try String(contentsOf: url, encoding: .utf8)
                    let (vector, warnings) = try LoomSVG.compile(text)
                    if let warning = warnings.first { return invalid(warning) }
                    guard vector.content.width > 0, vector.content.height > 0 else { return invalid("an icon needs a width and a height") }
                    guard let scaling = LoomVectorTable.scaling(ofSVG: text) else { return invalid("\(LoomVectorTable.scalingAttribute) is \"vector\" or \"raster\"") }
                    return .init(name: name, vector: vector, scaling: scaling)
                } catch { return invalid(String(describing: error)) }
            }
            guard entries.count == names.count else { return 1 }
            location = output
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            let data = Data(try LoomVectorTable.encode(entries))
            let target = output.appendingPathComponent("icons.lvt")
            if (try? Data(contentsOf: target)) != data { try data.write(to: target, options: .atomic) }
            print("\(source.path): compiled \(entries.count) icons")
            return 0
        } catch {
            logError("\(location.path): error: \(error)")
            return 1
        }
    }
}
