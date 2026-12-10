import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 4, let repetitions = Int(arguments[3]), repetitions > 0 else {
    fatalError("Usage: HLSPartFile INITIALIZATION SEGMENT REPETITIONS")
}
let initialization = try Data(contentsOf: URL(fileURLWithPath: arguments[1]))
let segment = try Data(contentsOf: URL(fileURLWithPath: arguments[2]))
let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
defer { try? FileManager.default.removeItem(at: directory) }
let part = directory.appendingPathComponent("part.mp4")
for index in 0 ..< repetitions {
    if index > 0 { try FileManager.default.removeItem(at: part) }
    try writeHLSNativePart(initialization: initialization, segment: segment, to: part)
}
let handle = try FileHandle(forReadingFrom: part)
defer { handle.closeFile() }
for expected in [initialization, segment] {
    var offset = expected.startIndex
    while offset < expected.endIndex {
        let end = offset + min(65536, expected.endIndex - offset)
        precondition(handle.readData(ofLength: end - offset) == expected.subdata(in: offset ..< end))
        offset = end
    }
}
precondition(handle.readData(ofLength: 1).isEmpty)
let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
precondition(names == [part.lastPathComponent])
print("verified \(repetitions) writes of \(initialization.count + segment.count) bytes")
