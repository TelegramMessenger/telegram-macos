import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxGlassTests: XCTestCase {
    private final class RecordingSurfaceHandle: LinuxGlassSurfaceHandle {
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

    private final class GroupHandle: LinuxGlassGroupHandle {
        let mergesGhosts: Bool
        init(mergesGhosts: Bool) { self.mergesGhosts = mergesGhosts }
    }

    private final class Host: LinuxGlassHost {
        var isAvailable: Bool
        var descriptors: [LinuxGlassDescriptor] = []
        var groups: [(Bool, Double)] = []
        var recordingChanges: [Bool] = []
        var nextSurface: RecordingSurfaceHandle?

        init(isAvailable: Bool = true) {
            self.isAvailable = isAvailable
        }

        func makeSurface(_ descriptor: LinuxGlassDescriptor) -> LinuxGlassSurfaceHandle? {
            descriptors.append(descriptor)
            let handle = nextSurface ?? RecordingSurfaceHandle(CGFloat(descriptor.cornerRadius))
            nextSurface = nil
            return handle
        }

        func makeGroup(flipped: Bool, spacing: Double) -> LinuxGlassGroupHandle? {
            groups.append((flipped, spacing))
            return GroupHandle(mergesGhosts: false)
        }

        func setRecording(_ active: Bool) {
            recordingChanges.append(active)
        }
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

    private func style(
        cornerRadius: CGFloat = 10,
        tintAlpha: CGFloat = 0,
        forceBlur: Bool = false
    ) -> PlatformGlassStyle {
        PlatformGlassStyle(
            cornerRadius: cornerRadius,
            hasShadow: false,
            hasBorder: true,
            tintAlpha: tintAlpha,
            forceAppearance: .automatic,
            customTint: nil,
            forceBlur: forceBlur,
            background: CGColor(),
            dark: false,
            darkBorder: false
        )
    }

    func testDescriptorSelectsEffectAndClampsValues() {
        let off = LinuxGlassDescriptor(style(cornerRadius: -4, tintAlpha: 1.5, forceBlur: false), blurEnabled: false)
        XCTAssertEqual(off.effect, .none)
        XCTAssertEqual(off.cornerRadius, 0)
        XCTAssertEqual(off.tintAlpha, 1)

        let blur = LinuxGlassDescriptor(style(cornerRadius: 14, tintAlpha: 0, forceBlur: false), blurEnabled: true)
        XCTAssertEqual(blur.effect, .blur)
        XCTAssertEqual(blur.cornerRadius, 14)

        let tinted = LinuxGlassDescriptor(style(cornerRadius: CGFloat.nan, tintAlpha: 0.3, forceBlur: true), blurEnabled: false)
        XCTAssertEqual(tinted.effect, .tintedBlur)
        XCTAssertEqual(tinted.cornerRadius, 0)
        XCTAssertEqual(tinted.tintAlpha, 0.3)
    }

    func testNotificationsSurfaceGroupAndRecordingLifecycle() {
        let center = NotificationCenter()
        let host = Host(isAvailable: false)
        let factory = LinuxGlassFactory(host: host, enabled: true, blurEnabled: true, notificationCenter: center)

        let notifications = Counter()
        let token = center.addObserver(forName: systemLiquidGlassDidChange, object: nil, queue: nil) { _ in
            notifications.increment()
        }
        defer { center.removeObserver(token) }

        factory.enabled = true
        factory.blurEnabled = false
        factory.blurEnabled = false
        XCTAssertEqual(notifications.value, 1)

        XCTAssertNil(factory.makeSurface(style()))
        XCTAssertNil(factory.makeGroup(flipped: false, spacing: 6))

        host.isAvailable = true
        let handle = RecordingSurfaceHandle(8)
        host.nextSurface = handle
        guard let surface = factory.makeSurface(style(cornerRadius: 8)) else {
            return XCTFail("Expected surface")
        }
        surface.cornerRadius = 8
        surface.cornerRadius = -1
        surface.cornerRadius = 16
        surface.stopAnimations()
        XCTAssertEqual(handle.writes, [0, 16])
        XCTAssertEqual(handle.stopCalls, 1)

        let group = factory.makeGroup(flipped: true, spacing: CGFloat.infinity)
        XCTAssertEqual(group?.mergesGhosts, false)
        XCTAssertEqual(host.groups[0].1, 0)

        factory.endRecording()
        factory.beginRecording()
        factory.beginRecording()
        factory.endRecording()
        factory.endRecording()
        factory.endRecording()
        XCTAssertEqual(host.recordingChanges, [true, false])
    }
}
