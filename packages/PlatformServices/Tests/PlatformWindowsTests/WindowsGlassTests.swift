import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsGlassTests: XCTestCase {
    private final class RecordingSurfaceHandle: WindowsGlassSurfaceHandle {
        private var value: CGFloat
        var writes: [CGFloat] = []
        var stopCalls = 0

        init(_ value: CGFloat) {
            self.value = value
        }

        var cornerRadius: CGFloat {
            get { value }
            set {
                value = newValue
                writes.append(newValue)
            }
        }

        func stopAnimations() {
            stopCalls += 1
        }
    }

    private final class GroupHandle: WindowsGlassGroupHandle {
        let mergesGhosts: Bool
        init(mergesGhosts: Bool) { self.mergesGhosts = mergesGhosts }
    }

    private final class Host: WindowsGlassHost {
        var isAvailable: Bool
        var descriptors: [WindowsGlassDescriptor] = []
        var groups: [(Bool, Double)] = []
        var recordingChanges: [Bool] = []
        var nextSurface: RecordingSurfaceHandle?
        var mergesGhosts = true

        init(isAvailable: Bool = true) {
            self.isAvailable = isAvailable
        }

        func makeSurface(_ descriptor: WindowsGlassDescriptor) -> WindowsGlassSurfaceHandle? {
            descriptors.append(descriptor)
            let handle = nextSurface ?? RecordingSurfaceHandle(CGFloat(descriptor.cornerRadius))
            nextSurface = nil
            return handle
        }

        func makeGroup(flipped: Bool, spacing: Double) -> WindowsGlassGroupHandle? {
            groups.append((flipped, spacing))
            return GroupHandle(mergesGhosts: mergesGhosts)
        }

        func setRecording(_ active: Bool) {
            recordingChanges.append(active)
        }
    }

    private func style(
        cornerRadius: CGFloat = 12,
        tintAlpha: CGFloat = 0,
        forceBlur: Bool = false
    ) -> PlatformGlassStyle {
        PlatformGlassStyle(
            cornerRadius: cornerRadius,
            hasShadow: true,
            hasBorder: true,
            tintAlpha: tintAlpha,
            forceAppearance: .forceDark,
            customTint: nil,
            forceBlur: forceBlur,
            background: PlatformColor(red: 0, green: 0, blue: 0),
            dark: true,
            darkBorder: true
        )
    }

    func testDescriptorSelectsMaterialAndClampsValues() {
        let off = WindowsGlassDescriptor(style(cornerRadius: -5, tintAlpha: 2.0, forceBlur: false), blurEnabled: false)
        XCTAssertEqual(off.material, .none)
        XCTAssertEqual(off.cornerRadius, 0)
        XCTAssertEqual(off.tintAlpha, 1)

        let mica = WindowsGlassDescriptor(style(cornerRadius: 16, tintAlpha: 0, forceBlur: false), blurEnabled: true)
        XCTAssertEqual(mica.material, .mica)
        XCTAssertEqual(mica.cornerRadius, 16)

        let forcedAcrylic = WindowsGlassDescriptor(style(cornerRadius: CGFloat.nan, tintAlpha: 0.4, forceBlur: true), blurEnabled: false)
        XCTAssertEqual(forcedAcrylic.material, .acrylic)
        XCTAssertEqual(forcedAcrylic.cornerRadius, 0)
        XCTAssertEqual(forcedAcrylic.tintAlpha, 0.4)
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var storage = 0

        func increment() {
            lock.lock()
            storage += 1
            lock.unlock()
        }

        var value: Int {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
    }

    func testPostsChangeNotificationOnlyOnRealUpdates() {
        let center = NotificationCenter()
        let host = Host()
        let factory = WindowsGlassFactory(host: host, enabled: true, blurEnabled: true, notificationCenter: center)

        let notifications = Counter()
        let token = center.addObserver(forName: systemLiquidGlassDidChange, object: nil, queue: nil) { _ in
            notifications.increment()
        }
        defer { center.removeObserver(token) }

        factory.enabled = true
        factory.blurEnabled = true
        XCTAssertEqual(notifications.value, 0)

        factory.enabled = false
        factory.enabled = false
        XCTAssertEqual(notifications.value, 1)

        factory.blurEnabled = false
        XCTAssertEqual(notifications.value, 2)
    }

    func testSurfaceAndGroupRespectAvailabilityAndClampCornerRadius() {
        let host = Host(isAvailable: false)
        let factory = WindowsGlassFactory(host: host)

        XCTAssertNil(factory.makeSurface(style()))
        XCTAssertNil(factory.makeGroup(flipped: true, spacing: 8))

        host.isAvailable = true
        factory.enabled = false
        XCTAssertNil(factory.makeSurface(style()))
        XCTAssertNil(factory.makeGroup(flipped: true, spacing: 8))

        factory.enabled = true
        let handle = RecordingSurfaceHandle(10)
        host.nextSurface = handle
        guard let surface = factory.makeSurface(style(cornerRadius: 10)) else {
            return XCTFail("Expected surface")
        }
        surface.cornerRadius = 10
        surface.cornerRadius = -3
        surface.cornerRadius = 20
        surface.cornerRadius = 20
        surface.stopAnimations()

        XCTAssertEqual(handle.writes, [0, 20])
        XCTAssertEqual(handle.stopCalls, 1)

        let group = factory.makeGroup(flipped: true, spacing: CGFloat.infinity)
        XCTAssertEqual(group?.mergesGhosts, true)
        XCTAssertEqual(host.groups.count, 1)
        XCTAssertEqual(host.groups[0].1, 0)
    }

    func testRecordingDepthIsBalancedAndClamped() {
        let host = Host()
        let factory = WindowsGlassFactory(host: host)

        factory.endRecording()
        XCTAssertTrue(host.recordingChanges.isEmpty)
        XCTAssertFalse(factory.isRecording)

        factory.beginRecording()
        factory.beginRecording()
        XCTAssertTrue(factory.isRecording)
        XCTAssertEqual(host.recordingChanges, [true])

        factory.endRecording()
        XCTAssertTrue(factory.isRecording)
        XCTAssertEqual(host.recordingChanges, [true])

        factory.endRecording()
        XCTAssertFalse(factory.isRecording)
        XCTAssertEqual(host.recordingChanges, [true, false])

        factory.endRecording()
        XCTAssertEqual(host.recordingChanges, [true, false])
    }
}
