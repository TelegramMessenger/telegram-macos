import AppKit
import AVFoundation
import CoreGraphics
import XCTest
@testable import CallsUI

final class DesktopCaptureCameraPreviewTests: XCTestCase {
    func testPreviewLayerStaysAliveWhileStopRunningIsQueued() {
        let queueBlocked = DispatchSemaphore(value: 0)
        let releaseQueue = DispatchSemaphore(value: 0)

        DesktopCaptureCameraPreview.queue.async {
            queueBlocked.signal()
            releaseQueue.wait()
        }
        XCTAssertEqual(queueBlocked.wait(timeout: .now() + 5), .success)

        weak var weakLayer: AVCaptureVideoPreviewLayer?
        autoreleasepool {
            let preview = DesktopCaptureCameraPreview(input: nil, isMirrored: false, gravity: .resizeAspect)
            weakLayer = preview.layer
            preview.setRunning(true)
            preview.setRunning(false)
        }

        XCTAssertNotNil(weakLayer)
        releaseQueue.signal()

        let drained = expectation(description: "queue drained")
        DesktopCaptureCameraPreview.queue.async {
            DispatchQueue.main.async {
                drained.fulfill()
            }
        }
        wait(for: [drained], timeout: 5)
        XCTAssertNil(weakLayer)
    }

    func testStopRunningKeepsPreviewLayerAliveAcrossImageQueueTeardown() throws {
        guard CGPreflightScreenCaptureAccess(),
              let input = AVCaptureScreenInput(displayID: CGMainDisplayID()) else {
            throw XCTSkip("Screen capture input unavailable")
        }
        input.minFrameDuration = CMTime(value: 1, timescale: 30)

        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 320, height: 240),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.orderFront(nil)
        defer { window.orderOut(nil) }

        let reachedImageQueueClear = DispatchSemaphore(value: 0)
        let mainFinishedDropping = DispatchSemaphore(value: 0)
        weak var weakLayer: AVCaptureVideoPreviewLayer?
        var observation: NSKeyValueObservation?
        var observedSublayer = false

        autoreleasepool {
            let preview = DesktopCaptureCameraPreview(input: input, isMirrored: false, gravity: .resizeAspect)
            let layer = preview.layer
            weakLayer = layer
            layer.frame = NSRect(x: 0, y: 0, width: 320, height: 240)

            let hostView = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
            hostView.wantsLayer = true
            hostView.layer = layer
            window.contentView?.addSubview(hostView)
            CATransaction.flush()

            preview.setRunning(true)
            let started = DispatchSemaphore(value: 0)
            DesktopCaptureCameraPreview.queue.async {
                started.signal()
            }
            XCTAssertEqual(started.wait(timeout: .now() + 5), .success)

            for _ in 0..<50 {
                if let sublayers = layer.sublayers, sublayers.contains(where: { $0.contents != nil }) {
                    break
                }
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            }

            if let sublayer = layer.sublayers?.first(where: { $0.contents != nil }) {
                observedSublayer = true
                var triggered = false
                observation = sublayer.observe(\.contents, options: [.new]) { _, _ in
                    if !Thread.isMainThread && !triggered {
                        triggered = true
                        reachedImageQueueClear.signal()
                        _ = mainFinishedDropping.wait(timeout: .now() + 0.5)
                    }
                }
            }

            hostView.removeFromSuperview()
            hostView.layer = nil
            CATransaction.flush()

            preview.setRunning(false)
            if observedSublayer {
                XCTAssertEqual(reachedImageQueueClear.wait(timeout: .now() + 5), .success)
                observation?.invalidate()
                observation = nil
            }
        }
        XCTAssertNotNil(weakLayer)
        mainFinishedDropping.signal()

        let stopped = expectation(description: "stopRunning drained")
        DesktopCaptureCameraPreview.queue.async {
            DispatchQueue.main.async {
                stopped.fulfill()
            }
        }
        wait(for: [stopped], timeout: 5)
        XCTAssertTrue(observedSublayer)
        XCTAssertNil(weakLayer)
    }

    func testDeinitStopsRunningPreviewAndKeepsLayerAliveUntilStopped() {
        let queueBlocked = DispatchSemaphore(value: 0)
        let releaseQueue = DispatchSemaphore(value: 0)

        DesktopCaptureCameraPreview.queue.async {
            queueBlocked.signal()
            releaseQueue.wait()
        }
        XCTAssertEqual(queueBlocked.wait(timeout: .now() + 5), .success)

        weak var weakLayer: AVCaptureVideoPreviewLayer?
        autoreleasepool {
            let preview = DesktopCaptureCameraPreview(input: nil, isMirrored: false, gravity: .resizeAspect)
            weakLayer = preview.layer
            preview.setRunning(true)
        }

        XCTAssertNotNil(weakLayer)
        releaseQueue.signal()

        let drained = expectation(description: "deinit stop drained")
        DesktopCaptureCameraPreview.queue.async {
            DispatchQueue.main.async {
                drained.fulfill()
            }
        }
        wait(for: [drained], timeout: 5)
        XCTAssertNil(weakLayer)
    }
}
