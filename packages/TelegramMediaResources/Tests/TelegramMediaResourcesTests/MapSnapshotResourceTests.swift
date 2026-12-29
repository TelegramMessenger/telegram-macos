import Foundation
import PlatformServices
import SwiftSignalKit
import TelegramCore
@testable import TelegramMediaResources
import XCTest

final class MapSnapshotResourceTests: XCTestCase {
    private let resource = MapSnapshotMediaResource(latitude: 25.2, longitude: 55.27, width: 100, height: 100, zoom: 14)

    func testProjectionAndPaddingDoNotAffectTheCacheKey() throws {
        let request = try XCTUnwrap(resource.snapshotRequest)
        XCTAssertEqual(request.latitude, 25.200776630424613, accuracy: 1e-10)
        XCTAssertEqual(request.longitude, 55.27)
        XCTAssertEqual(request.span, 0.003)
        XCTAssertEqual(request.size, CGSize(width: 101, height: 124))
        XCTAssertEqual(resource.id.stringRepresentation, "map-25.2-55.27-100x100-14")
        let southern = MapSnapshotMediaResource(latitude: -33.9, longitude: 151, width: 640, height: 240, zoom: 15)
        XCTAssertEqual(try XCTUnwrap(southern.snapshotRequest).latitude, -33.89964376649706, accuracy: 1e-10)
    }

    func testInvalidCoordinatesAndSizesNeverStartSnapshot() {
        for (lat, width) in [(90.0, Int32(1)), (-90, 1), (.nan, 1), (0, 0), (0, .max)] {
            let resource = MapSnapshotMediaResource(latitude: lat, longitude: 0, width: width, height: 1, zoom: 15)
            var completed = false
            let disposable = fetchMapSnapshotResource(resource: resource) { _, _ in
                XCTFail("Invalid request reached the provider")
                return PlatformBlockObservation {}
            }.start(next: { _ in XCTFail("Unexpected file") }, completed: { completed = true })
            XCTAssertTrue(completed)
            disposable.dispose()
        }
    }

    func testSynchronousReplyWritesOneJPEGAndIgnoresDuplicates() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        EngineTempBox.initializeShared(basePath: root.path, processType: "tests", launchSpecificId: 1)
        defer { try? FileManager.default.removeItem(at: root) }
        let bytes = Data([0xff, 0xd8, 0xff, 0xd9])
        let fileWritten = expectation(description: "one file")
        let finished = expectation(description: "completed")
        let disposable = fetchMapSnapshotResource(resource: resource) { _, completion in
            completion(bytes)
            completion(Data([0]))
            return PlatformBlockObservation {}
        }.start(next: { value in
            guard case let .tempFile(file) = value else { return XCTFail("Expected a temporary file") }
            defer { EngineTempBox.shared.dispose(file) }
            let url = URL(fileURLWithPath: file.path)
            XCTAssertEqual(url.lastPathComponent, "image.jpg")
            XCTAssertEqual(try? Data(contentsOf: url), bytes)
            fileWritten.fulfill()
        }, completed: { finished.fulfill() })
        wait(for: [fileWritten, finished], timeout: 5, enforceOrder: true)
        disposable.dispose()
    }

    func testSnapshotFailureCompletesWithoutAFile() {
        let finished = expectation(description: "map snapshot failure completes")
        let disposable = fetchMapSnapshotResource(resource: resource) { _, completion in
            DispatchQueue.global().async { completion(nil) }
            return PlatformBlockObservation {}
        }.start(next: { _ in XCTFail("Unexpected file") }, completed: { finished.fulfill() })
        wait(for: [finished], timeout: 5)
        disposable.dispose()
    }

    func testDisposalCancelsOnceAndIgnoresAReentrantCallback() {
        let started = expectation(description: "started")
        let cancelled = expectation(description: "cancelled")
        let disposable = fetchMapSnapshotResource(resource: resource) { _, completion in
            started.fulfill()
            return PlatformBlockObservation {
                completion(nil)
                cancelled.fulfill()
            }
        }.start(next: { _ in XCTFail("Unexpected file") }, completed: { XCTFail("Completed after disposal") })
        wait(for: [started], timeout: 5)
        disposable.dispose()
        disposable.dispose()
        wait(for: [cancelled], timeout: 5)
    }
}
