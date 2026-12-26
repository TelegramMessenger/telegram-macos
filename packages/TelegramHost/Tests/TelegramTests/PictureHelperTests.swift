import Foundation
import Glibc
import ImageDecodeXPC
import IsolatedProcess
import LoomCore
import OnDeviceSpeech
import PlatformServices
import SwiftSignalKit
import XCTest

final class PictureHelperTests: XCTestCase {
    private static let programs = Bundle.main.bundleURL
    private static let jpeg = Data(base64Encoded: "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoMDAsKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/2wBDAQMEBAUEBQkFBQkUDQsNFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wAARCAAgAEADASIAAhEBAxEB/8QAFwABAQEBAAAAAAAAAAAAAAAAAAgJCv/EABQQAQAAAAAAAAAAAAAAAAAAAAD/xAAZAQEAAwEBAAAAAAAAAAAAAAAABwkKBgj/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwCdAEGLUwAFjAISZjwAGXgDRm9ygAOlsBVY7gAB/9k=")!
    private static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAEAAAAAgCAIAAAAt/+nTAAAAQUlEQVR42u3XwQ0AMAgDsdD9d6ZToFLJtwDyL1Rntho+cPJ5AAAAAAAAAAAAAO+qZHawt38AAAAAAAAAAAAAYGsXIJIFOy+PE98AAAAASUVORK5CYII=")!
    private static let sign = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAQQAAACwAQAAAADBXy1wAAACKklEQVR42u3XPW7bQBAF4CfIgJoAzwcQtBcJJORWKYysARcseSUBLHiNJXiBYTfFgi8FJXudxHIaaV2IFQl+IHbnhxxCnxyGu7iLLyEcXK5ylILGf4n1p2J1FjkuwiVJ/avQUAr9S9inwv9DvCjFvI3GLUenUkjigELM0HOwh2h83IxprRSeDxxLkRHBhGh8XI/HlVJAaLpCTP5zz2ZIMcd1N/aDfN6xb8rdTvP+0HcWc+QwtibPse3avojpNO8Pfe8xR05j6/Ic24GF2IwK6psccwzT2Eru6qdQiNWooKY9iZdF2KFcR0JIm7M4HuSOjZfCEgJeRdosIpYxTdihPwtf/f0MHzWHV6FnuUsW3ot8eBMmd2n4U8S+8ZNwuUsjSzFpG5v+JJaI9V3zTszb2HS2iMblOTbNO+FP3/ebIcXMMI3dIN8Ftt2xFPiFH+khzgzTeFwp7xA4pEI8QRjs2yLSWjngEN6EJK31MuSlRuWUdLy/g+6iggBA0bCc1BOUaBJEqaoASZOJYG1hIr+IMNYWEgUaL+b2+gIASZIXa/36QpJoZrzY+9cXIEDBwCJgFQQBmUG40Nm3EKBAQEaipqBhITrPzXUEJBIiUFbR7YWMAiTQVFOQJGiCCTWFLXdl4geZu40gBIoCoJri3N0UjBUFAMIIsq6gxOVrjI8ydxsBEiYCH670ZsJMpIGqLEgzipcm2OsLiTDZ5dxeX5wmJQNkrCju/5VfSPwGhxnMGiAL0esAAAAASUVORK5CYII=")!

    private var previousPlatform: PlatformServicing?
    private var earlier: Set<pid_t> = []

    override func setUp() {
        super.setUp()
        previousPlatform = Platform.current
        earlier = Set(helpers() + helpers("DocumentRecogni"))
        use(Self.programs)
    }

    override func tearDown() {
        previousPlatform.map(Platform.install)
        super.tearDown()
    }

    private func use(_ directory: URL) { Platform.install(Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: directory))) }

    private func helpers(_ name: String = "ImageDecodeServ") -> [pid_t] {
        let tasks = (try? FileManager.default.contentsOfDirectory(atPath: "/proc/self/task")) ?? []
        let children = tasks.flatMap { ((try? String(contentsOfFile: "/proc/self/task/\($0)/children", encoding: .utf8)) ?? "").split(separator: " ").compactMap { pid_t($0) } }
        return children.filter { !earlier.contains($0) && (try? String(contentsOfFile: "/proc/\($0)/comm", encoding: .utf8)) == name + "\n" }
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

    private func read(_ photo: PlatformImage, failsWhenUnavailable: Bool = false) -> (text: [String], codes: [String])? {
        var found: (text: [String], codes: [String])?
        let done = expectation(description: "read")
        let reading = TextRecognizing.recognize(photo, postbox: nil, stableId: nil, failsWhenUnavailable: failsWhenUnavailable).start(next: { result in
            if case let .finish(_, text, codes) = result { found = (text.map(\.text), codes.map(\.payload)) }
        }, error: { _ in done.fulfill() }, completed: { done.fulfill() })
        wait(for: [done], timeout: 60)
        reading.dispose()
        return found
    }

    func testPhotosAreDecodedByTheHelperNextToTheProgram() throws {
        for (name, data, type) in [("jpeg", Self.jpeg, "public.jpeg"), ("png", Self.png, "public.png")] {
            let result = try XCTUnwrap(decode(data), name)
            XCTAssertEqual([result.raster?.width, result.raster?.height], [64, 32], name)
            XCTAssertEqual(result.typeIdentifier, type, name)
        }
        XCTAssertEqual(helpers().count, 1)
    }

    func testTheTextAndTheCodeOfAPhotoAreReadByTheHelperNextToTheProgram() throws {
        let photo = try XCTUnwrap(decode(Self.sign)?.raster)
        let result = try XCTUnwrap(read(photo))
        XCTAssertEqual(result.codes, ["https://telegram.org"])
        let reader = helpers("DocumentRecogni")
        XCTAssertEqual(reader.count, 1)
        let found = read(photo, failsWhenUnavailable: true)
        XCTAssertEqual(helpers("DocumentRecogni"), reader)
        guard let found else {
            XCTAssertTrue(result.text.isEmpty)
            throw XCTSkip("Tesseract 5 or its language data isn't installed")
        }
        XCTAssertEqual(found.codes, result.codes)
        XCTAssertEqual(result.text, found.text)
        let directories = ["/usr/share/tessdata", "/usr/share/tesseract-ocr/5/tessdata", "/usr/share/tesseract/tessdata"]
        try XCTSkipUnless(directories.contains { FileManager.default.fileExists(atPath: $0 + "/eng.traineddata") },
                          "The text fixture needs English language data")
        XCTAssertTrue(found.text.contains("Read this text"), "\(found.text)")
    }

    func testTheObjectUnderAPressIsCutOutByTheHelperNextToTheProgram() throws {
        let width = 240, height = 160, disc = CGRect(x: 130, y: 40, width: 80, height: 80)
        var pixels: [UInt8] = []
        pixels.reserveCapacity(width * height * 4)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let isDisc = hypot(Double(x) + 0.5 - disc.midX, Double(y) + 0.5 - disc.midY) < disc.width / 2
                pixels.append(contentsOf: isDisc ? [30, 40, 210, 255] : [235, 230, 225, 255])
            }
        }
        let photo = try XCTUnwrap(LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: pixels))
        var subject: TextRecognizing.Subject?
        let done = expectation(description: "cut")
        let lifting = TextRecognizing.liftSubject(photo, at: CGPoint(x: disc.midX / Double(width), y: 0.5)).start(next: { subject = $0 }, completed: { done.fulfill() })
        wait(for: [done], timeout: 60)
        lifting.dispose()
        let rect = try XCTUnwrap(subject).rect
        XCTAssertEqual(rect.midX * Double(width), disc.midX, accuracy: 4)
        XCTAssertEqual(rect.width * Double(width), disc.width, accuracy: 8)
        XCTAssertEqual(rect.height * Double(height), disc.height, accuracy: 8)
        XCTAssertNotNil(subject?.stickerData(outline: true))
        XCTAssertEqual(helpers("DocumentRecogni").count, 1)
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
