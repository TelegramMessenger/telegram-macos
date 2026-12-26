import Foundation
import PlatformServices
import XCTest

package protocol ScreenSharingChecks: XCTestCase {
    typealias Window = (number: Int, width: Int, title: String?)
    func show(_ windows: [Window], monitor: Bool)
    func onRead(_ check: @escaping () -> Void)
}

package extension ScreenSharingChecks {
    func screen(_ number: Int, _ title: String, width: Int = 1920, height: Int = 1080) -> PlatformShareSource {
        PlatformShareSource(id: "desktop_capturer_screen_\(number)", kind: .screen, title: title, pixelWidth: width, pixelHeight: height)
    }

    func source(_ number: Int, title: String? = nil, width: Int = 800, height: Int = 600) -> PlatformShareSource {
        PlatformShareSource(id: "desktop_capturer_window_\(number)", kind: .window, title: title ?? "Window \(number)", pixelWidth: width, pixelHeight: height)
    }

    func checkSourceChanges(_ sharing: PlatformScreenSharing, readers: @autoclosure () -> [() -> Void], release: Bool = false) throws {
        var lists: [[PlatformShareSource]] = []
        var observation: PlatformObservation? = sharing.observeSources {
            XCTAssertTrue(Thread.isMainThread)
            lists.append($0)
        }
        XCTAssertNotNil(observation)
        XCTAssertEqual(readers().count, 1)
        let read = try XCTUnwrap(readers().first)
        var expected: [[PlatformShareSource]] = []
        func update(_ windows: [Window], monitor: Bool = false, expect list: [PlatformShareSource]? = nil, line: UInt = #line) {
            show(windows, monitor: monitor)
            read()
            let delivered = expectation(description: "The main queue is empty")
            DispatchQueue.main.async { delivered.fulfill() }
            wait(for: [delivered], timeout: 10)
            if let list { expected.append(list) }
            XCTAssertEqual(lists, expected, line: line)
        }
        if release {
            observation = nil
        } else {
            let one: Window = (1, 800, nil), two: Window = (2, 800, nil)
            let three: Window = (3, 800, nil), wide: Window = (2, 1024, nil)
            update([one, two], expect: [source(1), source(2)])
            update([two, one])
            update([three, (2, 800, "Renamed")], expect: [source(2, title: "Renamed"), source(3)])
            update([three, two], expect: [source(2), source(3)])
            update([], expect: [])
            update([one, two], expect: [source(1), source(2)])
            update([wide, one], expect: [source(1), source(2, width: 1024)])
            update([three, wide], expect: [source(2, width: 1024), source(3)])
            update([three, wide], monitor: true, expect: [screen(1, "Screen"), source(2, width: 1024), source(3)])
            show([], monitor: false)
            read()
            observation?.cancel()
        }
        XCTAssertTrue(readers().isEmpty)
        onRead { XCTFail("Read sources after cancellation or release") }
        withExtendedLifetime(observation) { update([]) }
    }

    func checkBackgroundRead(_ sharing: PlatformScreenSharing) {
        show([(1, 800, nil)], monitor: false)
        onRead { XCTAssertFalse(Thread.isMainThread) }
        let delivered = expectation(description: "The list is delivered")
        let observation = sharing.observeSources { [expected = source(1)] in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual($0, [expected])
            delivered.fulfill()
        }
        wait(for: [delivered], timeout: 10)
        observation.cancel()
    }
}
