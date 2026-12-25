import Foundation
import IsolatedProcess
import IsolatedServiceChecks
import PlatformServices
import WidgetRenderContract
import XCTest
@testable import WidgetRenderXPC

private final class Surface: PlatformSurface {
    var frame: CGRect { .zero }
    var isShown: Bool { true }
    var shownOpacity: Float { 1 }
    var fillAlpha: CGFloat { 0 }
    var hasContents: Bool { false }
    var isMoving: Bool { false }
    var parentSurface: PlatformSurface? { nil }
    var childSurfaces: [PlatformSurface] { [] }
}

private final class Host: PlatformRemoteWidgetHost {
    weak var owner: PlatformRemoteWidgetOwner?
    var frame = CGRect(x: 0, y: 0, width: 320, height: 200)
    var isHidden = false
    var alphaValue: CGFloat = 1
    var shown = 0
    let surfaces: PlatformSurface = Surface()

    var windowVisible: Bool { true }
    var viewport: (top: Double, height: Double)? { (top: 0, height: 200) }
    var bounds: CGRect { CGRect(origin: .zero, size: frame.size) }
    var exposedBounds: CGRect { bounds }
    var isConcealed: Bool { false }
    var isFlipped: Bool { true }
    var hostWindow: PlatformWindow? { nil }
    var parentHost: PlatformHost? { nil }
    var subhosts: [PlatformHost] { [] }

    func show(_ surface: PlatformFrameSurface, frame: CGRect, scale: CGFloat) { shown += 1 }
    func clearContent() {}
    func isWithin(_ ancestor: PlatformHost) -> Bool { false }
    func point(_ point: CGPoint, toHost target: PlatformHost?) -> CGPoint { point }
    func point(_ point: CGPoint, fromHost source: PlatformHost?) -> CGPoint { point }
    func rect(_ rect: CGRect, toHost target: PlatformHost?) -> CGRect { rect }
    func rect(_ rect: CGRect, fromHost source: PlatformHost?) -> CGRect { rect }
    func attachSlot(_ slot: PlatformHost, below sibling: PlatformHost?) {}
    func removeFromSuperview() {}
    func deliver(_ event: PlatformInputEvent) {}
    func observeLayout(_ changed: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
}

final class WidgetHelperProcessTests: XCTestCase {
    private var programs: URL!
    private var empty: URL!
    private var services: [IsolatedChannels] = []

    override func setUpWithError() throws {
        programs = try IsolatedHelperFolder.make([WidgetServiceHelper.name: "WidgetServiceProbe"])
        empty = try IsolatedHelperFolder.make([:])
    }

    override func tearDown() {
        services = []
        IsolatedHelperFolder.remove(programs)
        IsolatedHelperFolder.remove(empty)
    }

    private func renderer(theme: String, programs: URL, host: Host) -> RemoteWidgetRenderer {
        let platform = Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: programs))
        let channels = WidgetServiceHelper.channels { platform.isolatedService(WidgetServiceHelper.helper) }
        services.append(channels)
        return RemoteWidgetRenderer(channels: channels, host: host, theme: theme, width: 320, selectsTextByDefault: false)
    }

    private func death(of renderer: RemoteWidgetRenderer, within seconds: TimeInterval, after action: () -> Void = {}) {
        let died = expectation(description: "the renderer learns that its helper is gone")
        renderer.onDied = { _ in died.fulfill() }
        action()
        wait(for: [died], timeout: seconds)
    }

    private func opened(_ renderer: RemoteWidgetRenderer) {
        let answered = expectation(description: "the helper process answers")
        renderer.onDiag = { kind, detail in
            if kind == "probe", detail == "open" { answered.fulfill() }
        }
        wait(for: [answered], timeout: 20)
    }

    func testThereIsNoWidgetRendererWithoutAWidgetService() {
        XCTAssertFalse(RemoteWidgetRenderer.isAvailable)
        XCTAssertNil(RemoteWidgetRenderer(theme: "light", width: 320))
    }

    func testAMissingHelperProgramEndsTheRenderer() {
        let host = Host()
        let renderer = renderer(theme: "light", programs: empty, host: host)
        death(of: renderer, within: 10)
        XCTAssertEqual(renderer.deathReason, "the widget render service stopped")
        XCTAssertEqual(host.shown, 0)
        renderer.destroy()
    }

    func testAKilledHelperEndsTheRendererOnce() throws {
        let host = Host()
        let earlier = Set(HelperProcesses.running(WidgetServiceHelper.name))
        let renderer = renderer(theme: "light", programs: programs, host: host)
        opened(renderer)
        XCTAssertNil(renderer.deathReason)
        let helper = try XCTUnwrap(HelperProcesses.running(WidgetServiceHelper.name).first { !earlier.contains($0) })
        death(of: renderer, within: 10) { XCTAssertTrue(HelperProcesses.end(helper)) }
        XCTAssertEqual(renderer.deathReason, "the widget render service stopped")
        XCTAssertEqual(host.shown, 0)
        renderer.send("{}")
        renderer.destroy()
    }

    func testAHelperThatExitsWhileOpeningEndsTheRenderer() {
        let renderer = renderer(theme: "crash", programs: programs, host: Host())
        death(of: renderer, within: 20)
        XCTAssertEqual(renderer.deathReason, "the widget render service stopped")
        renderer.destroy()
    }

    func testAHelperThatDoesNotAnswerIsGivenUp() {
        let renderer = renderer(theme: "silent", programs: programs, host: Host())
        death(of: renderer, within: WidgetRenderXPCInterface.openTimeout + 10)
        XCTAssertEqual(renderer.deathReason, "the widget render service did not answer")
        renderer.destroy()
    }
}
