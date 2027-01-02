import XCTest
import InputDataUI
import Localization
import LoomCore
import LoomUI
import TelegramCallsCore
@testable import CallsUI

final class PeerCallLoomBackgroundTests: PeerCallTestCase {
    static let behaviors = [
        "1. The document derives the legacy state index from the raw call facts (conference 3, reconnecting or a weak active signal after 2 s 2, connecting or active 1, else 0) and draws its colour set as the wallpaper gradient at phase 0 over the full window",
        "2. Every call state picks one of the four legacy colour sets",
        "3. A window resize re-lays the gradient out at the new size",
        "4. The background never takes clicks, so the window still drags by its background",
        "5. With Metal (arm64) the document draws the animated meshGradient MetalView over the drawn gradient as a full-window view under the avatar and the videos, with no hosted layer or native view",
    ]


    private func gradientHost(_ call: CallState = makeCall(.reconnecting(startedSecondsAgo(5), 4, Data())), size: NSSize) throws -> PeerCallSurface {
        let host = try XCTUnwrap(PeerCallSurface(environment: environment))
        host.frame = NSRect(origin: .zero, size: size)
        let state = makeState(call, peer: makeUser(firstName: "Alice"))
        let page = try XCTUnwrap(host.pageView)
        host.media.update(state, size: size, animated: false, metal: false)
        page.updateNow()
        return host
    }

    func testDocumentColoursMatchTheLegacyColourSets() throws {
        let cases: [(CallState, Int)] = [
            (makeCall(.ringing), 0),
            (makeCall(.waiting), 0),
            (makeCall(.requesting(true)), 0),
            (makeCall(.connecting(nil)), 1),
            (makeCall(.active(startedSecondsAgo(5), 4, Data())), 1),
            (makeCall(.active(startedSecondsAgo(5), nil, Data())), 1),
            (makeCall(.active(startedSecondsAgo(1), 1, Data())), 1),
            (makeCall(.active(startedSecondsAgo(5), 1, Data())), 2),
            (makeCall(.reconnecting(startedSecondsAgo(5), 4, Data())), 2),
            (makeCall(.terminated(nil, .ended(.busy), false)), 0),
            (makeCall(.ringing, conferenceReference: conferenceMessageId), 3),
        ]
        for (call, index) in cases {
            let host = try gradientHost(call, size: NSSize(width: 720, height: 560))
            let page = try XCTUnwrap(host.pageView)
            XCTAssertEqual(page.rowColor("callAvatarBlob"), legacyCallColors(index)[0], "\(call.state) \(Self.behaviors[0])")
        }
    }

    func testGradientFillsTheWindowAndFollowsResizes() throws {
        let host = try gradientHost(size: NSSize(width: 720, height: 560))
        let page = try XCTUnwrap(host.pageView)
        XCTAssertNotEqual(page.row("callBackground")?["kind"] as? String, "media")
        XCTAssertEqual(page.pageRect(id: "callBackground"), NSRect(x: 0, y: 0, width: 720, height: 560), Self.behaviors[0])
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 640)
        let call = makeCall(.active(startedSecondsAgo(5), 4, Data()))
        host.media.update(makeState(call, peer: makeUser(firstName: "Alice")), size: host.frame.size, animated: false, metal: false)
        page.updateNow()
        XCTAssertEqual(page.pageRect(id: "callBackground"), NSRect(x: 0, y: 0, width: 900, height: 640), Self.behaviors[2])
        XCTAssertNil(page.interactiveRegion(at: NSPoint(x: 100, y: 100)), Self.behaviors[3])
    }

    func testMetalBackgroundIsADocumentMeshOverTheDrawnGradient() throws {
        guard PeerCallMedia.metal else { return }
        let view = try XCTUnwrap(PeerCallSurface(environment: environment, frame: NSRect(x: 0, y: 0, width: 720, height: 560)))
        let call = makeCall(.active(startedSecondsAgo(5), 4, Data()))
        let window = hostCall(view.view, size: view.frame.size)
        defer { window.close() }
        view.update(makeState(call, peer: makeUser(firstName: "Alice")), size: view.frame.size, animated: false)
        let page = try XCTUnwrap(view.pageView)
        page.updateNow()
        XCTAssertNotEqual(page.row("callBackground")?["kind"] as? String, "media", Self.behaviors[4])
        XCTAssertNotEqual(page.row("callMeshGradient")?["kind"] as? String, "media", Self.behaviors[4])
        XCTAssertEqual(page.pageRect(id: "callMeshGradient"), NSRect(x: 0, y: 0, width: 720, height: 560), Self.behaviors[4])
        XCTAssertTrue(page.subviews.filter { !String(describing: type(of: $0)).contains("Raised") }.isEmpty, Self.behaviors[4])
    }
}
