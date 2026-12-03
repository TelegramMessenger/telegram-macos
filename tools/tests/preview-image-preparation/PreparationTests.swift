import Foundation
import XCTest
import SwiftSignalKit

__PENDING__

enum PreviewOptions: Equatable { case media, file }
let prepareQueue = Queue(name: "PreviewImagePreparationTests")
var probeHandler: (([URL]) -> [PreviewOptions])!
func takeSenderOptions(for urls: [URL]) -> [PreviewOptions] { probeHandler(urls) }
func isPreviewPlaceholder(_ media: Int) -> Bool { media == 1 }
final class Button { var isEnabled = true }
final class View { let sendButton = Button() }
final class Controller {
    var senderOptionsCache: (key: [String], value: [PreviewOptions])?
    let senderOptionsDisposable = MetaDisposable()
    var senderOptionsPending = false
    let pendingActions = PreviewSenderPendingActions()
    var sent = false
    var urls: [URL]
    let genericView = View()
    func getMedias() -> [Int] { [] }
    init(urls: [URL]) { self.urls = urls }
    deinit { senderOptionsDisposable.dispose() }
__PREPARATION__
}

final class PreparationTests: XCTestCase {
    private var directory: URL!
    private var file: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TMPDIR"]!).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        file = directory.appendingPathComponent("photo.png")
        try Data([1]).write(to: file)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    func testColdProbeRunsOffMainAndWarmOptionsStayCached() {
        let completed = expectation(description: "cold result")
        var probes = 0
        probeHandler = { _ in
            XCTAssertFalse(Thread.isMainThread)
            probes += 1
            return [.media]
        }
        let controller = Controller(urls: [file])
        controller.prepareSenderOptions([file]) { value in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(value, [.media])
            XCTAssertFalse(controller.senderOptionsPending)
            XCTAssertTrue(controller.genericView.sendButton.isEnabled)
            completed.fulfill()
        }
        XCTAssertTrue(controller.senderOptionsPending)
        XCTAssertFalse(controller.genericView.sendButton.isEnabled)
        wait(for: [completed], timeout: 2)
        var returned = false
        controller.prepareSenderOptions([file]) { value in
            XCTAssertEqual(value, [.media])
            returned = true
        }
        XCTAssertTrue(returned)
        XCTAssertEqual(probes, 1)
    }

    func testReplacementDropsLateResult() throws {
        let started = expectation(description: "first probe")
        let completed = expectation(description: "replacement result")
        let stale = expectation(description: "stale result")
        stale.isInverted = true
        let release = DispatchSemaphore(value: 0)
        let first = file!
        let second = directory.appendingPathComponent("new.png")
        try Data([2]).write(to: second)
        probeHandler = { urls in
            if urls == [first] {
                started.fulfill()
                XCTAssertEqual(release.wait(timeout: .now() + 2), .success)
                return [.file]
            }
            return [.media]
        }
        let controller = Controller(urls: [first])
        controller.prepareSenderOptions([first]) { _ in stale.fulfill() }
        wait(for: [started], timeout: 2)
        controller.urls = [second]
        controller.prepareSenderOptions([second]) { value in
            XCTAssertEqual(value, [.media])
            completed.fulfill()
        }
        release.signal()
        wait(for: [completed, stale], timeout: 0.2)
        XCTAssertEqual(controller.cachedSenderOptions([second]), [.media])
    }

    func testClosedControllerRejectsPendingResult() {
        let started = expectation(description: "probe started")
        let completed = expectation(description: "closed result")
        completed.isInverted = true
        let release = DispatchSemaphore(value: 0)
        probeHandler = { _ in
            started.fulfill()
            XCTAssertEqual(release.wait(timeout: .now() + 2), .success)
            return [.media]
        }
        let controller = Controller(urls: [file])
        controller.prepareSenderOptions([file]) { _ in completed.fulfill() }
        wait(for: [started], timeout: 2)
        controller.pendingActions.close()
        release.signal()
        wait(for: [completed], timeout: 0.2)
        XCTAssertNil(controller.senderOptionsCache)
    }

    func testChangedFileIsReprobedBeforePublication() {
        let completed = expectation(description: "fresh file result")
        var probes = 0
        probeHandler = { urls in
            probes += 1
            if probes == 1 {
                try! Data([3, 4, 5]).write(to: urls[0])
                return [.file]
            }
            return [.media]
        }
        let controller = Controller(urls: [file])
        controller.prepareSenderOptions([file]) { value in
            XCTAssertEqual(value, [.media])
            completed.fulfill()
        }
        wait(for: [completed], timeout: 2)
        XCTAssertEqual(probes, 2)
    }
}
