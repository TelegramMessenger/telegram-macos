import Foundation
import Glibc
import ImageDecodeXPC
import IsolatedProcess
import PlatformServices
import XCTest

final class PictureHelperTests: XCTestCase {
    private static let programs = Bundle.main.bundleURL
    private static let jpeg = Data(base64Encoded: "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoMDAsKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/2wBDAQMEBAUEBQkFBQkUDQsNFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wAARCAAgAEADASIAAhEBAxEB/8QAFwABAQEBAAAAAAAAAAAAAAAAAAgJCv/EABQQAQAAAAAAAAAAAAAAAAAAAAD/xAAZAQEAAwEBAAAAAAAAAAAAAAAABwkKBgj/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwCdAEGLUwAFjAISZjwAGXgDRm9ygAOlsBVY7gAB/9k=")!
    private static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAEAAAAAgCAIAAAAt/+nTAAAAQUlEQVR42u3XwQ0AMAgDsdD9d6ZToFLJtwDyL1Rntho+cPJ5AAAAAAAAAAAAAO+qZHawt38AAAAAAAAAAAAAYGsXIJIFOy+PE98AAAAASUVORK5CYII=")!

    private var previousPlatform: PlatformServicing?
    private var earlier: Set<pid_t> = []

    override func setUp() {
        super.setUp()
        previousPlatform = Platform.current
        earlier = Set(helpers())
        use(Self.programs)
    }

    override func tearDown() {
        previousPlatform.map(Platform.install)
        super.tearDown()
    }

    private func use(_ directory: URL) { Platform.install(Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: directory))) }

    private func helpers() -> [pid_t] {
        let tasks = (try? FileManager.default.contentsOfDirectory(atPath: "/proc/self/task")) ?? []
        let children = tasks.flatMap { ((try? String(contentsOfFile: "/proc/self/task/\($0)/children", encoding: .utf8)) ?? "").split(separator: " ").compactMap { pid_t($0) } }
        return children.filter { !earlier.contains($0) && (try? String(contentsOfFile: "/proc/\($0)/comm", encoding: .utf8)) == "ImageDecodeServ\n" }
    }

    private func decode(_ data: Data) -> ImageDecodeResult? {
        var result: ImageDecodeResult?
        let done = expectation(description: "decoded")
        DispatchQueue.global().async {
            result = ImageDecodeClient(cachesResults: false).decodeSynchronously(data)
            done.fulfill()
        }
        wait(for: [done], timeout: 60)
        return result
    }

    func testPhotosAreDecodedByTheHelperNextToTheProgram() throws {
        for (name, data, type) in [("jpeg", Self.jpeg, "public.jpeg"), ("png", Self.png, "public.png")] {
            let result = try XCTUnwrap(decode(data), name)
            XCTAssertEqual([result.raster?.width, result.raster?.height], [64, 32], name)
            XCTAssertEqual(result.typeIdentifier, type, name)
        }
        XCTAssertEqual(helpers().count, 1)
    }

    func testWithoutTheHelperNothingIsDecodedInTheProgram() throws {
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("no-helper-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: empty) }
        use(empty)
        let started = Date()
        XCTAssertNil(decode(Self.jpeg))
        XCTAssertNil(decode(Self.png))
        XCTAssertLessThan(Date().timeIntervalSince(started), 20)
        XCTAssertEqual(helpers().count, 0)
        use(Self.programs)
        XCTAssertNotNil(decode(Self.jpeg))
    }

    func testADamagedPictureGivesNothingAndAKilledHelperIsReplaced() throws {
        XCTAssertNotNil(decode(Self.jpeg))
        let process = try XCTUnwrap(helpers().first)
        for damaged in [Data(Self.jpeg.prefix(Self.jpeg.count / 2)), Data("not a picture".utf8), Data(repeating: 0xff, count: 4096)] {
            XCTAssertNil(decode(damaged))
        }
        XCTAssertEqual(helpers(), [process])
        XCTAssertEqual(kill(process, SIGKILL), 0)
        var arrived = false
        for _ in 0 ..< 10 where !arrived { arrived = decode(Self.png) != nil }
        XCTAssertTrue(arrived)
        XCTAssertNotEqual(helpers().first, process)
    }
}
