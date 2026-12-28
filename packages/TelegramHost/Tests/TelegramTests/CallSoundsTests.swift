import XCTest

final class CallSoundsTests: XCTestCase {
    func testTheTonesOfCallsLieBesideTheProgram() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/audio")
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { !$0.hasPrefix(".") }
        XCTAssertTrue(names.contains("voip_ringback.caf") && names.contains("opening.m4a"), "the folder is not the one of the tones: \(folder.path)")
        for name in names {
            let file = URL(fileURLWithPath: name)
            let path = Bundle.main.path(forResource: file.deletingPathExtension().lastPathComponent, ofType: file.pathExtension)
            XCTAssertEqual(path.flatMap { FileManager.default.contents(atPath: $0) }, FileManager.default.contents(atPath: folder.appendingPathComponent(name).path), name)
        }
    }
}
