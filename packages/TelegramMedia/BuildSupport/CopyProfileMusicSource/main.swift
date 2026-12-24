import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let arguments = CommandLine.arguments
guard arguments.count == 5 else { fail("Invalid ProfileMusicAnalysis copy arguments") }
do {
    let files = FileManager.default
    let alias = arguments[1]
    let link: String
    switch try files.attributesOfItem(atPath: alias)[.type] as? FileAttributeType {
    case .typeSymbolicLink:
        link = try files.destinationOfSymbolicLink(atPath: alias).replacingOccurrences(of: "\\", with: "/")
    case .typeRegular:
        link = try String(contentsOfFile: alias, encoding: .utf8)
    default:
        fail("Unexpected ProfileMusicAnalysis source link type")
    }
    guard link == arguments[2] else { fail("Unexpected ProfileMusicAnalysis source link destination") }
    try Data(contentsOf: URL(fileURLWithPath: arguments[3])).write(to: URL(fileURLWithPath: arguments[4]))
} catch {
    fail(error.localizedDescription)
}
