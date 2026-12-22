import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxGlassFactoryTests: XCTestCase {
    private final class Group: PlatformGlassGroup {
        let mergesGhosts: Bool
        init(_ mode: LinuxGlassMode) { mergesGhosts = mode == .glass }
    }

    private final class Surface: PlatformGlassSurface {
        var cornerRadius: CGFloat
        var stopped = false
        init(_ style: PlatformGlassStyle) { cornerRadius = style.cornerRadius }
        func stopAnimations() { stopped = true }
    }

    private final class Host: LinuxGlassHost {
        var modes: [LinuxGlassMode] = []
        var idle: [() -> Void] = []
        var creating: (() -> Void)?
        var fail = false
        func whenIdle(_ work: @escaping () -> Void) { idle.append(work) }
        func makeSurface(_ style: PlatformGlassStyle, mode: LinuxGlassMode) -> PlatformGlassSurface? {
            modes.append(mode)
            return Surface(style)
        }
        func makeGroup(flipped: Bool, spacing: CGFloat, mode: LinuxGlassMode) -> PlatformGlassGroup? {
            modes.append(mode)
            creating?()
            return fail ? nil : Group(mode)
        }
        func advance() {
            guard !idle.isEmpty else { return XCTFail("Expected pending work") }
            idle.removeFirst()()
        }
    }

    func testPreferencesSurviveCompositorRestart() {
        let host = Host(), factory = LinuxGlassFactory(host: host, capability: .glass)
        func draw() { XCTAssertNotNil(factory.makeGroup(flipped: false, spacing: 1)) }
        draw()
        factory.enabled = false
        draw()
        factory.updateCapability(.opaque)
        draw()
        factory.updateCapability(.glass)
        XCTAssertTrue(factory.available)
        XCTAssertFalse(factory.enabled)
        draw()
        factory.blurEnabled = false
        draw()
        XCTAssertEqual(host.modes, [.glass, .blur, .opaque, .blur, .opaque])
    }

    func testOnlyEffectiveChangesNotify() {
        let center = NotificationCenter()
        let factory = LinuxGlassFactory(host: Host(), capability: .opaque, center: center)
        let changes = expectation(description: "capability and preference")
        changes.expectedFulfillmentCount = 2
        changes.assertForOverFulfill = true
        let token = center.addObserver(forName: systemLiquidGlassDidChange, object: nil, queue: nil) { _ in changes.fulfill() }
        defer { center.removeObserver(token) }
        factory.enabled = false
        factory.updateCapability(.glass)
        factory.updateCapability(.glass)
        factory.enabled = true
        factory.enabled = true
        wait(for: [changes], timeout: 1)
    }

    func testDisabledBlurKeepsSettingsQuietButDiscardsPreparedGroups() {
        let center = NotificationCenter(), host = Host()
        let factory = LinuxGlassFactory(host: host, capability: .blur, center: center)
        factory.blurEnabled = false
        let token = center.addObserver(forName: systemLiquidGlassDidChange, object: nil, queue: nil) { _ in
            XCTFail("No effective setting changed")
        }
        defer { center.removeObserver(token) }
        factory.beginRecording()
        XCTAssertNotNil(factory.makeGroup(flipped: true, spacing: 4))
        factory.endRecording()
        host.advance()
        factory.updateCapability(.opaque)
        XCTAssertNotNil(factory.makeGroup(flipped: true, spacing: 4))
        XCTAssertEqual(host.modes, [.opaque, .opaque, .opaque])
        factory.updateCapability(.blur)
        XCTAssertFalse(factory.blurEnabled)
    }

    func testPreparedGroupsMatchBothArgumentsAndAreConsumedOnce() {
        let host = Host(), factory = LinuxGlassFactory(host: host, capability: .blur)
        factory.beginRecording()
        let first = factory.makeGroup(flipped: true, spacing: 4)
        factory.endRecording()
        host.advance()
        XCTAssertNotNil(factory.makeGroup(flipped: false, spacing: 4))
        XCTAssertNotNil(factory.makeGroup(flipped: true, spacing: 5))
        let next = factory.makeGroup(flipped: true, spacing: 4)
        XCTAssertNotNil(next)
        XCTAssertFalse(first === next)
        XCTAssertEqual(host.modes.count, 4)
        XCTAssertNotNil(factory.makeGroup(flipped: true, spacing: 4))
        XCTAssertEqual(host.modes.count, 5)
    }

    func testDuplicateRequestsAndIdleBudget() {
        let host = Host(), factory = LinuxGlassFactory(host: host, capability: .glass)
        factory.beginRecording()
        for _ in 0..<30 { XCTAssertNotNil(factory.makeGroup(flipped: true, spacing: 0)) }
        factory.endRecording()
        factory.endRecording()
        for i in 1...6 {
            XCTAssertEqual(host.idle.count, 1)
            host.advance()
            XCTAssertEqual(host.modes.count, 30 + 4 * i)
        }
        XCTAssertTrue(host.idle.isEmpty)
        let groups = (0..<24).compactMap { _ in factory.makeGroup(flipped: true, spacing: 0) }
        XCTAssertEqual(Set(groups.map { ObjectIdentifier($0) }).count, 24)
        XCTAssertEqual(host.modes.count, 54)
    }

    func testCapabilityChangeDuringPreparationDiscardsStaleGroup() {
        let host = Host(), factory = LinuxGlassFactory(host: host, capability: .glass)
        factory.beginRecording()
        XCTAssertNotNil(factory.makeGroup(flipped: false, spacing: 0))
        factory.endRecording()
        host.creating = { [weak factory] in factory?.updateCapability(.opaque) }
        host.advance()
        XCTAssertEqual(factory.makeGroup(flipped: false, spacing: 0)?.mergesGhosts, false)
        XCTAssertEqual(host.modes, [.glass, .glass, .opaque])
    }

    func testInvalidAndRefusedRequestsNeverSchedule() {
        let host = Host(), factory = LinuxGlassFactory(host: host, capability: .blur)
        host.fail = true
        factory.beginRecording()
        XCTAssertNil(factory.makeGroup(flipped: false, spacing: .nan))
        XCTAssertNil(factory.makeGroup(flipped: false, spacing: .infinity))
        XCTAssertNil(factory.makeGroup(flipped: false, spacing: 1))
        factory.endRecording()
        XCTAssertEqual(host.modes, [.blur])
        XCTAssertTrue(host.idle.isEmpty)
    }
}
