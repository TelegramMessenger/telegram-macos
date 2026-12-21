import Foundation

let paths = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
let output = paths[0]
let definitions = try paths.dropFirst().map { input in
    let type = input.deletingPathExtension().lastPathComponent
    let html = try String(contentsOf: input, encoding: .utf8)
    return "extension \(type) {\n    static let html = \(String(reflecting: html))\n}\n"
}
try definitions.joined(separator: "\n").write(to: output, atomically: true, encoding: .utf8)
