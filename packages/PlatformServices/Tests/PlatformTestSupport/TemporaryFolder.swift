import PlatformServices
import XCTest

public extension XCTestCase {
    func temporaryFolder(_ prefix: String = "") -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(prefix + UUID().uuidString)
        XCTAssertNoThrow(try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true))
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func install(_ platform: PlatformServicing) {
        let usual = Platform.current
        addTeardownBlock { Platform.install(usual) }
        Platform.install(platform)
    }
}
