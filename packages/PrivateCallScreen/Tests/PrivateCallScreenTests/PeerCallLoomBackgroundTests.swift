import XCTest
import InputDataUI
import Localization
import LoomCore
import LoomUI
@testable import PrivateCallScreen

final class PeerCallLoomBackgroundTests: PeerCallTestCase {
    static let behaviors = [
        "1. The document derives the legacy state index from the raw call facts (conference 3, reconnecting or a weak active signal after 2 s 2, connecting or active 1, else 0) and draws its colour set as the wallpaper gradient at phase 0 over the full window",
        "2. Every call state picks one of the four legacy colour sets",
        "3. A window resize re-lays the gradient out at the new size",
        "4. The background never takes clicks, so the window still drags by its background",
        "5. With Metal (arm64) the document draws the animated meshGradient MetalView over the drawn gradient as a full-window view under the avatar and the videos, with no hosted layer or native view",
    ]


    private func gradientHost(_ external: ExternalPeerCallState = makeExternal(.reconnecting(startTime: startedSecondsAgo(5), reception: 4, emoji: "")), size: NSSize) throws -> PeerCallSurface {
        let host = try XCTUnwrap(PeerCallSurface(environment: environment))
        host.frame = NSRect(origin: .zero, size: size)
        let state = makeState(external, peer: makeUser(firstName: "Alice"))
        let page = try XCTUnwrap(host.pageView)
        host.media.chrome.update(state, arguments: Arguments(openSettings: {}, addMembers: { _ in }), size: size, animated: false, appearance: PeerCallSurfaceAppearance(metal: false, avatar: ""))
        page.updateNow()
        return host
    }

    func testDocumentColoursMatchTheLegacyColourSets() throws {
        let cases: [(ExternalPeerCallState, Int)] = [
            (makeExternal(.ringing), 0),
            (makeExternal(.waiting), 0),
            (makeExternal(.requesting(ringing: true)), 0),
            (makeExternal(.connecting), 1),
            (makeExternal(.active(startTime: startedSecondsAgo(5), reception: 4, emoji: "")), 1),
            (makeExternal(.active(startTime: startedSecondsAgo(5), reception: nil, emoji: "")), 1),
            (makeExternal(.active(startTime: startedSecondsAgo(1), reception: 1, emoji: "")), 1),
            (makeExternal(.active(startTime: startedSecondsAgo(5), reception: 1, emoji: "")), 2),
            (makeExternal(.reconnecting(startTime: startedSecondsAgo(5), reception: 4, emoji: "")), 2),
            (makeExternal(.terminated(.ended(.busy))), 0),
            (makeExternal(.ringing, conferenceReference: conferenceMessageId), 3),
        ]
        for (external, index) in cases {
            let host = try gradientHost(external, size: NSSize(width: 720, height: 560))
            let page = try XCTUnwrap(host.pageView)
            XCTAssertEqual(page.rowColor("callAvatarBlob"), legacyCallColors(index)[0], "\(external.state) \(Self.behaviors[0])")
        }
    }

    func testGradientFillsTheWindowAndFollowsResizes() throws {
        let host = try gradientHost(size: NSSize(width: 720, height: 560))
        let page = try XCTUnwrap(host.pageView)
        XCTAssertNotEqual(page.row("callBackground")?["kind"] as? String, "media")
        XCTAssertEqual(page.pageRect(id: "callBackground"), NSRect(x: 0, y: 0, width: 720, height: 560), Self.behaviors[0])
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 640)
        let external = makeExternal(.active(startTime: startedSecondsAgo(5), reception: 4, emoji: ""))
        host.media.chrome.update(makeState(external, peer: makeUser(firstName: "Alice")), arguments: Arguments(openSettings: {}, addMembers: { _ in }), size: host.frame.size, animated: false, appearance: PeerCallSurfaceAppearance(metal: false, avatar: ""))
        page.updateNow()
        XCTAssertEqual(page.pageRect(id: "callBackground"), NSRect(x: 0, y: 0, width: 900, height: 640), Self.behaviors[2])
        XCTAssertNil(page.interactiveRegion(at: NSPoint(x: 100, y: 100)), Self.behaviors[3])
    }

    func testMetalBackgroundIsADocumentMeshOverTheDrawnGradient() throws {
        guard PeerCallBackdropMedia.isAvailable else { return }
        let view = PeerCallPresenter(frame: NSRect(x: 0, y: 0, width: 720, height: 560))
        let arguments = Arguments(openSettings: {}, addMembers: { _ in })
        let environment = self.environment
        arguments.loomEnvironment = { environment }
        let external = makeExternal(.active(startTime: startedSecondsAgo(5), reception: 4, emoji: ""))
        view.updateState(makeState(external, peer: makeUser(firstName: "Alice")), videoViewState: PeerCallVideoViewState(), arguments: arguments)
        let window = hostCall(view.loomSurface?.view, size: view.frame.size)
        defer { window.close() }
        view.updateLayout(size: view.frame.size, animated: false)
        let page = try XCTUnwrap(view.loomSurface?.pageView)
        page.updateNow()
        XCTAssertNotEqual(page.row("callBackground")?["kind"] as? String, "media", Self.behaviors[4])
        XCTAssertNotEqual(page.row("callMeshGradient")?["kind"] as? String, "media", Self.behaviors[4])
        XCTAssertEqual(page.pageRect(id: "callMeshGradient"), NSRect(x: 0, y: 0, width: 720, height: 560), Self.behaviors[4])
        XCTAssertTrue(page.subviews.filter { !String(describing: type(of: $0)).contains("Raised") }.isEmpty, Self.behaviors[4])
    }
}
