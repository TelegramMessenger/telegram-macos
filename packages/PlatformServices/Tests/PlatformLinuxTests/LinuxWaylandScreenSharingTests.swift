@testable import PlatformLinux
import PlatformServices
import XCTest

final class LinuxWaylandScreenSharingTests: XCTestCase {
    private final class Bus: PortalScreenCastBus {
        var reply: (UInt32?) -> Void = { _ in }
        func availableSourceTypes(reply: @escaping (UInt32?) -> Void) { self.reply = reply }
    }

    func testTheOneSourceOfTheEngineIsOfferedAsThePortalAnswers() {
        let bus = Bus(), sharing = LinuxWaylandScreenSharing(bus: bus)
        XCTAssertEqual(sharing.sources(), [])
        for (answer, title) in [(3, "Screen or window"), (nil, nil), (1 | 4, "Screen"), (4, nil), (2, "Screen or window"), (0, nil)] as [(UInt32?, String?)] {
            bus.reply(answer)
            XCTAssertEqual(sharing.sources(), title.map { [PlatformShareSource(id: "desktop_capturer_pipewire", kind: .screen, title: $0, pixelWidth: 0, pixelHeight: 0)] } ?? [])
        }
    }

    func testAnOpenListHearsOfALateAnswer() {
        var read: () -> Void = {}
        let bus = Bus(), sharing = LinuxWaylandScreenSharing(bus: bus) { read = $0; return PlatformBlockObservation {} }, heard = expectation(description: "The answer is heard")
        let observation = sharing.observeSources { if $0.map(\.title) == ["Screen"] { heard.fulfill() } }
        read()
        bus.reply(1)
        read()
        wait(for: [heard], timeout: 10)
        observation.cancel()
    }

    func testOnlyAWaylandSessionWithItsSocketIsOne() {
        XCTAssertTrue(LinuxWaylandScreenSharing.isWaylandSession(["XDG_SESSION_TYPE": "wayland", "WAYLAND_DISPLAY": "wayland-0"]))
        XCTAssertTrue(LinuxWaylandScreenSharing.isWaylandSession(["WAYLAND_DISPLAY": "wayland-0"]))
        for other in [["XDG_SESSION_TYPE": "wayland"], ["XDG_SESSION_TYPE": "wayland", "WAYLAND_DISPLAY": ""], ["XDG_SESSION_TYPE": "x11", "WAYLAND_DISPLAY": "wayland-0", "DISPLAY": ":0"], [:]] { XCTAssertFalse(LinuxWaylandScreenSharing.isWaylandSession(other)) }
    }
}
