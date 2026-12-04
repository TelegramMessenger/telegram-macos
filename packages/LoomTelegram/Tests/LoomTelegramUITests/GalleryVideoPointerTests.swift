import AppKit
import LoomCore
import LoomTelegram
import LoomUI
import XCTest
import LoomCompiler

private final class GalleryVideoRetinaWindow: NSWindow {
    override var backingScaleFactor: CGFloat { 2 }
}

final class GalleryVideoPointerTests: XCTestCase {
    func testCompactClockUsesControlWidthForPreviewAndInsetTrackForSeek() throws {
        _ = NSApplication.shared
        let packages = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let asset = packages.appendingPathComponent("GalleryUI/Sources/GalleryUI/Loom/gallery.video.loomb")
        let document = try Document(data: try LoomScreenBuild.binary(at: asset, profile: .telegram))
        let slot = try XCTUnwrap(document.state.first(where: { $0.name == "data" }))
        guard case let .record(defaults) = slot.initial else { return XCTFail("Missing playback state") }
        var data = Dictionary(uniqueKeysWithValues: defaults.map { ($0.0, $0.1) })
        var updateState: ((Value) -> Void)?
        var seeks: [Double] = []
        var hover: Double?
        var live: Double?
        var hoverCleared = false
        let libraries = LoomLibraries([LoomTelegramLibraries.galleryVideo, LoomTelegramLibraries.ui])
        libraries.implementSource("galleryVideo.state") { _, _, update in
            updateState = update
            update(.record(data))
            return { updateState = nil }
        }
        libraries.implementAction("galleryVideo.seek") { arguments, _ in
            if let target = arguments.first?.asDouble { seeks.append(target) }
        }
        libraries.implementAction("galleryVideo.scrub") { arguments, _ in
            guard arguments.count == 2 else { return }
            if arguments[1].isTruthy {
                live = arguments[0].asDouble
            } else {
                hover = arguments[0].asDouble
            }
        }
        libraries.implementAction("galleryVideo.scrubEnd") { arguments, _ in
            if arguments.first?.isTruthy == false { hoverCleared = true }
        }
        var context = LoomUIContext(theme: .dark, localize: { $0 })
        context.libraries = libraries
        let bounds = CGRect(x: 0, y: 0, width: 260, height: 300)
        let view = LoomView(document: document, context: context, initialState: ["viewWidth": 260, "viewHeight": 300],
                            frame: bounds, trust: .app)
        view.acceptsFocus = false
        let window = GalleryVideoRetinaWindow(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = view
        view.adoptBacking(of: window)
        defer { window.orderOut(nil) }

        func clock(_ text: String, width: Int) -> Value {
            .record(["width": .int(width), "spans": .list([.record(["text": .string(text)])])])
        }

        func run(timestamp: Double, duration: Double, elapsed: Value, total: Value,
                 expectedProgress: CGRect, durationFrameWidth: CGFloat, durationTextWidth: CGFloat,
                 fractionalPreviewTimes: [Int]) throws {
            data["timestamp"] = .double(timestamp)
            data["duration"] = .double(duration)
            data["elapsedClock"] = elapsed
            data["durationClock"] = total
            updateState?(.record(data))
            view.updateNow()

            let progress = view.rect(of: try XCTUnwrap(view.element(id: "progress")))
            XCTAssertEqual(progress, expectedProgress)
            let label = try XCTUnwrap(view.element(id: "duration"))
            let text = try XCTUnwrap(view.element(id: "durationText"))
            XCTAssertEqual(view.rect(of: label).width, durationFrameWidth)
            XCTAssertTrue(try XCTUnwrap(label.renderObject as? CALayer).masksToBounds)
            XCTAssertEqual(view.rect(of: text).width, durationTextWidth)

            func mouse(_ type: NSEvent.EventType, localX: CGFloat) throws -> NSEvent {
                let point = view.convert(CGPoint(x: progress.minX + localX, y: progress.midY), to: nil)
                return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            }
            let samples = [CGFloat(0), 1, floor(progress.width / 2), progress.width - 1, progress.width]
            for x in samples {
                hover = nil
                hoverCleared = false
                view.mouseMoved(with: try mouse(.mouseMoved, localX: x))
                if x == progress.width {
                    XCTAssertNil(hover, "The right edge is outside the hover region")
                    XCTAssertTrue(hoverCleared)
                } else {
                    let fraction = try XCTUnwrap(hover, "Missing hover at \(x)")
                    XCTAssertEqual(fraction, Double(x / progress.width), accuracy: 0.000001)
                }
            }

            for (cursor, expectedTime) in zip([CGFloat(109.5), 145.5], fractionalPreviewTimes) {
                let localX = cursor - progress.minX
                hover = nil
                view.mouseMoved(with: try mouse(.mouseMoved, localX: localX))
                let fraction = try XCTUnwrap(hover)
                XCTAssertEqual(fraction, Double(localX / progress.width), accuracy: 1e-15)
                XCTAssertEqual(Int((fraction * duration).rounded()), expectedTime)
                data["previewVisible"] = .bool(true)
                data["previewFraction"] = .double(fraction)
                data["previewTime"] = .int(expectedTime)
                data["previewWidth"] = .int(100)
                data["previewHeight"] = .int(56)
                updateState?(.record(data))
                view.updateNow()
                let preview = try XCTUnwrap(view.element(id: "previewCard"))
                XCTAssertEqual(view.rect(of: preview).minX, cursor - 50, accuracy: 1e-12)
                XCTAssertEqual(try XCTUnwrap(preview.renderObject as? CALayer).frame.minX, cursor - 50)
                live = nil
                seeks.removeAll()
                view.mouseDown(with: try mouse(.leftMouseDown, localX: progress.width / 2))
                view.mouseDragged(with: try mouse(.leftMouseDragged, localX: localX))
                XCTAssertEqual(try XCTUnwrap(live), fraction, accuracy: 1e-15)
                XCTAssertTrue(seeks.isEmpty)
                view.mouseUp(with: try mouse(.leftMouseUp, localX: localX))
                let seekFraction = Double(Float((localX - 4.5) / (progress.width - 9)))
                XCTAssertEqual(seeks, [seekFraction * duration])
            }

            for x in samples {
                seeks.removeAll()
                live = nil
                view.mouseDown(with: try mouse(.leftMouseDown, localX: floor(progress.width / 2)))
                view.mouseDragged(with: try mouse(.leftMouseDragged, localX: x))
                let fraction = try XCTUnwrap(live, "Missing live preview at \(x)")
                XCTAssertEqual(fraction, Double(x / progress.width), accuracy: 0.000001)
                XCTAssertTrue(seeks.isEmpty)
                view.mouseUp(with: try mouse(.leftMouseUp, localX: x))
                let seekFraction = min(max((x - 4.5) / (progress.width - 9), 0), 1)
                XCTAssertEqual(seeks.count, 1)
                XCTAssertEqual(try XCTUnwrap(seeks.first), Double(seekFraction) * duration, accuracy: 0.001)
            }
        }

        try run(timestamp: 62, duration: 180, elapsed: clock("01:02", width: 31), total: clock("03:00", width: 33),
                expectedProgress: CGRect(x: 83, y: 247, width: 92, height: 12), durationFrameWidth: 33, durationTextWidth: 33,
                fractionalPreviewTimes: [52, 122])
        try run(timestamp: 3723, duration: 7265, elapsed: clock("1:02:03", width: 41), total: clock("2:01:05", width: 41),
                expectedProgress: CGRect(x: 93, y: 247, width: 75, height: 12), durationFrameWidth: 40, durationTextWidth: 41,
                fractionalPreviewTimes: [1598, 5086])
    }
}
