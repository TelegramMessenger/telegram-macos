import Foundation
import UpdateDelta

let arguments = CommandLine.arguments
if arguments.count == 5, arguments[1] == "--patch" {
    let files = [arguments[2], arguments[4]].map { [UInt8](FileManager.default.contents(atPath: $0) ?? Data()) }
    var output = Data()
    do {
        var patch = try BinaryPatch(files[1], maximumSize: DeltaLimits().fileBytes)
        try patch.apply(to: files[0]) { bytes, count in output.append(contentsOf: bytes[..<count]) }
        try output.write(to: URL(fileURLWithPath: arguments[3]))
    } catch {
        FileHandle.standardError.write(Data("Corrupt patch\n".utf8))
        exit(1)
    }
} else {
    for path in arguments.dropFirst() {
        print("\(path)\t\(DeltaPaths.isSafeEntryPath(Array(path.utf8)) ? "safe" : "unsafe")")
    }
}
