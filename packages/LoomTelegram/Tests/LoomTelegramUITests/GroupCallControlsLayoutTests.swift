import AppKit
import CoreText
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomTools
import XCTest
@testable import LoomUI

final class GroupCallControlsLayoutTests: XCTestCase {
    private final class HostedIcon: LoomHostedLayer {
        let layer = CALayer()
        var sizes: [CGSize] = []

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
            sizes.append(size)
        }
    }

    private final class HostedIcons {
        var layers: [String: HostedIcon] = [:]
        var created = 0

        lazy var factory: LoomHostedLayerFactory = { [unowned self] element in
            let name = element.style.image
            guard name == "gcSpeakIcon" || name.hasPrefix("gcCallAction:") else { return nil }
            let icon = HostedIcon()
            self.layers[name] = icon
            self.created += 1
            return icon
        }
    }

    private func isDescendant(_ layer: CALayer, of ancestor: CALayer) -> Bool {
        var current = layer.superlayer
        while let candidate = current {
            if candidate === ancestor { return true }
            current = candidate.superlayer
        }
        return false
    }

    private func makeView(scenario name: String, libraries: LoomLibraries = LoomTelegramLibraries.registry(), layers: LoomHostedLayerFactory? = nil) throws -> (LoomView, NSWindow) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("GroupCallScreenUI/Sources/GroupCallScreenUI/Loom/calls.groupcall.loom")
        let scenario = try LoomScenarioFile.load(beside: path).resolve(name)
        let source = try String(contentsOf: path, encoding: .utf8)
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let frame = CGRect(x: 0, y: 0, width: try XCTUnwrap(scenario.width), height: try XCTUnwrap(scenario.height))
        var context = LoomUIContext(theme: .dark, localize: { scenario.strings[$0]?.asString ?? $0 })
        context.libraries = libraries
        let view = LoomView(document: document, context: context, initialState: scenario.state, frame: frame, layers: layers, trust: .app, startsSources: false, rendersInitially: false)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.shapesOffMain = false
        view.updateNow()
        return (view, window)
    }

    private func checkRenderedLabels(_ labels: [(id: String, text: String)], in view: LoomView) throws -> [CGFloat] {
        var previousRightEdge: CGFloat = 0
        return try labels.map { id, text in
            let button = try XCTUnwrap(view.element(id: id))
            let label = try XCTUnwrap(view.element(id: id + "-label"))
            let layer = try XCTUnwrap(label.renderObject as? TextLayer)
            let box = try XCTUnwrap(layer.box)
            XCTAssertTrue(layer.hasGlyphs, id)
            XCTAssertNotNil(layer.superlayer, id)
            XCTAssertEqual(box.string as String, text, id)
            XCTAssertEqual(box.lines.count, 1, id)
            XCTAssertFalse(box.truncated, id)
            XCTAssertEqual(layer.align, .center, id)
            let line = try XCTUnwrap(box.lines.first)
            XCTAssertEqual(CTLineGetStringRange(line).length, text.utf16.count, id)

            let buttonFrame = view.rect(of: button)
            let labelFrame = view.rect(of: label)
            XCTAssertEqual(buttonFrame.size, CGSize(width: 48, height: 48), id)
            XCTAssertEqual(labelFrame.width, 100, id)
            XCTAssertEqual(labelFrame.midX, buttonFrame.midX, id)
            XCTAssertEqual(labelFrame.minY, buttonFrame.maxY + 5, id)

            let lineWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            let leftEdge = labelFrame.midX - lineWidth / 2
            XCTAssertGreaterThanOrEqual(leftEdge, previousRightEdge, id)
            previousRightEdge = labelFrame.midX + lineWidth / 2
            XCTAssertLessThanOrEqual(previousRightEdge, view.bounds.maxX, id)
            return lineWidth
        }
    }

    func testLocalizedVideoLabelsRenderFullyAtMinimumWindowWidth() throws {
        let (view, window) = try makeView(scenario: "localized-video")
        defer { window.close() }
        let widths = try checkRenderedLabels([
            ("video-btn", "kamera"),
            ("screen-btn", "bildschirm"),
            ("message-btn", "nachricht"),
            ("leave-btn", "verlassen"),
        ], in: view)
        XCTAssertGreaterThan(widths[1], 48)
        XCTAssertGreaterThan(widths[2], 48)
    }

    func testEnglishVideoLabelsWithCommentsRenderFullyAtMinimumWindowWidth() throws {
        let (view, window) = try makeView(scenario: "narrow-video-message")
        defer { window.close() }
        _ = try checkRenderedLabels([
            ("video-btn", "video"),
            ("screen-btn", "screen"),
            ("message-btn", "message"),
            ("leave-btn", "leave"),
        ], in: view)
    }

    func testLocalizedVoiceLabelsRenderFullyAtMinimumWindowWidth() throws {
        let (view, window) = try makeView(scenario: "localized-voice")
        defer { window.close() }
        let widths = try checkRenderedLabels([
            ("left-action-btn", "einstellungen"),
            ("leave-btn", "verlassen"),
        ], in: view)
        XCTAssertGreaterThan(widths[0], 48)
    }

    func testTooltipArrowsKeepTheirLegacyAnchors() throws {
        let (voice, voiceWindow) = try makeView(scenario: "live-voice")
        defer { voiceWindow.close() }
        let voiceArrow = voice.rect(of: try XCTUnwrap(voice.element(id: "controls-tooltip-arrow")))
        let speak = voice.rect(of: try XCTUnwrap(voice.element(id: "speak-btn")))
        XCTAssertEqual(voiceArrow.size, CGSize(width: 30, height: 12))
        XCTAssertEqual(voiceArrow.midX, speak.midX)
        XCTAssertLessThan(voiceArrow.maxY, speak.midY)

        let (video, videoWindow) = try makeView(scenario: "video-tooltip")
        defer { videoWindow.close() }
        let videoArrow = video.rect(of: try XCTUnwrap(video.element(id: "controls-tooltip-arrow")))
        let bar = video.rect(of: try XCTUnwrap(video.element(id: "controls-hit-area")))
        XCTAssertEqual(videoArrow.size, CGSize(width: 30, height: 12))
        XCTAssertEqual(videoArrow.minX, bar.minX + 13)
        XCTAssertLessThanOrEqual(videoArrow.maxY, bar.minY)
    }

    func testAutoHiddenControlsIgnoreMouseClicksAndLeaveTheAccessibilityTree() throws {
        let libraries = LoomTelegramLibraries.registry()
        let controlActions = [
            (id: "video-btn", action: "shareVideo", label: "VoiceChat.Video.Stream.Video"),
            (id: "screen-btn", action: "shareScreencast", label: "VoiceOver.Common.ShareScreen"),
            (id: "speak-btn", action: "toggleSpeaker", label: "VoiceOver.Common.Unmute"),
            (id: "message-btn", action: "openSettings", label: "VoiceChat.Settings"),
            (id: "leave-btn", action: "leave", label: "VoiceChat.LeaveGrupCall"),
        ]
        var calls: [String] = []
        for (_, action, _) in controlActions {
            libraries.implementAction("groupCallScreen." + action) { _, _ in calls.append(action) }
        }

        for scenario in ["video-hidden-controls", "video-tooltip"] {
            let (view, window) = try makeView(scenario: scenario, libraries: libraries)
            defer { window.close() }
            for (id, _, _) in controlActions {
                let button = try XCTUnwrap(view.element(id: id))
                let frame = view.rect(of: button)
                let location = view.convert(CGPoint(x: frame.midX, y: frame.midY), to: nil)
                let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: location, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                let up = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: location, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0))
                view.mouseDown(with: down)
                view.mouseUp(with: up)
            }
            let controlIDs = Set(controlActions.map(\.id))
            let accessibilityControls = (view.accessibilityChildren() ?? []).compactMap { $0 as? LoomAccessibilityElement }.filter {
                controlIDs.contains($0.element?.style.id ?? "")
            }
            if scenario == "video-hidden-controls" {
                XCTAssertTrue(calls.isEmpty)
                XCTAssertTrue(accessibilityControls.isEmpty)
            } else {
                XCTAssertEqual(calls, controlActions.map(\.action))
                XCTAssertEqual(accessibilityControls.count, controlActions.count)
                for (id, _, label) in controlActions {
                    let control = try XCTUnwrap(accessibilityControls.first { $0.element?.style.id == id })
                    XCTAssertEqual(control.accessibilityLabel(), label)
                    XCTAssertTrue(control.isAccessibilityEnabled())
                    if id == "video-btn" || id == "screen-btn" {
                        XCTAssertEqual(control.accessibilityValue() as? String, "VoiceOver.Common.Off")
                    }
                }
            }
        }
    }

    func testToolbarIconsAreHostedLayersThatRideTheBar() throws {
        let icons = HostedIcons()
        let (view, window) = try makeView(scenario: "wide-video", layers: icons.factory)
        defer { window.close() }
        let names = ["gcSpeakIcon", "gcCallAction:video", "gcCallAction:screen"]
        XCTAssertEqual(Set(icons.layers.keys), Set(names))
        let bar = try XCTUnwrap(view.element(id: "controls-bar")?.renderObject as? CALayer)
        let owners = ["gcSpeakIcon": "speak-btn", "gcCallAction:video": "video-btn", "gcCallAction:screen": "screen-btn"]
        let sizes = ["gcSpeakIcon": CGSize(width: 80, height: 80), "gcCallAction:video": CGSize(width: 48, height: 48), "gcCallAction:screen": CGSize(width: 48, height: 48)]
        for name in names {
            let icon = try XCTUnwrap(icons.layers[name], name)
            let button = try XCTUnwrap(view.element(id: try XCTUnwrap(owners[name]))?.renderObject as? CALayer, name)
            XCTAssertTrue(isDescendant(icon.layer, of: button), name)
            XCTAssertTrue(isDescendant(icon.layer, of: bar), name)
            XCTAssertEqual(icon.sizes.last, sizes[name], name)
            XCTAssertEqual(icon.layer.frame.size, sizes[name], name)
        }

        let value = try XCTUnwrap(view.runtime.value(of: "data"))
        guard case let .record(record) = value else {
            XCTFail("Missing group call state")
            return
        }
        view.runtime.set("data", .record(record.merging(["controlsHidden": .bool(true)])))
        view.updateNow()
        XCTAssertEqual(bar.opacity, 0)
        for name in names {
            let icon = try XCTUnwrap(icons.layers[name], name)
            XCTAssertTrue(isDescendant(icon.layer, of: bar), name)
        }

        view.runtime.set("data", .record(record))
        view.updateNow()
        XCTAssertEqual(bar.opacity, 1)
        XCTAssertEqual(icons.created, names.count)
    }

    func testTitleSpeakingIndicatorKeepsTheBetaGeometry() throws {
        let (view, window) = try makeView(scenario: "live-voice")
        defer { window.close() }
        let value = try XCTUnwrap(view.runtime.value(of: "data"))
        guard case let .record(record) = value else {
            XCTFail("Missing group call state")
            return
        }
        view.runtime.set("data", .record(record.merging(["speakingNames": .string("Ada")])))
        view.updateNow()
        let icon = view.rect(of: try XCTUnwrap(view.element(id: "title-speaking-icon")))
        let names = view.rect(of: try XCTUnwrap(view.element(id: "title-speaking-names")))
        XCTAssertEqual(icon.size, CGSize(width: 26, height: 20))
        XCTAssertEqual(names.minX, icon.maxX - 2, accuracy: 0.01)
        XCTAssertEqual(icon.midY, names.midY - 3, accuracy: 1)
    }

    func testWindowBackdropIsADrawnGlassPlaneBelowTheNatives() throws {
        let (view, window) = try makeView(scenario: "wide-video")
        defer { window.close() }
        let backdrop = try XCTUnwrap(view.element(id: "window-backdrop"))
        XCTAssertTrue(backdrop.style.belowNatives)
        XCTAssertEqual(view.rect(of: backdrop), view.bounds)
        let below = try XCTUnwrap(view.belowView)
        XCTAssertNotNil(view.renderer.lowered[ObjectIdentifier(backdrop)])
        for id in ["window-glass", "window-tint"] {
            let layer = try XCTUnwrap(view.element(id: id)?.renderObject as? CALayer, id)
            XCTAssertTrue(Renderer.reaches(layer, below.content), id)
            XCTAssertFalse(Renderer.reaches(layer, view.content), id)
        }
        XCTAssertEqual(below.layer?.zPosition, LoomView.belowPlaneZ)
        XCTAssertLessThan(LoomView.belowPlaneZ, -2)

        let glass = try XCTUnwrap(view.element(id: "window-glass"))
        let spec = glass.style.backdrop
        XCTAssertEqual(LoomSurfaceValues.field(spec, "radius")?.asDouble, 0)
        XCTAssertEqual(LoomSurfaceValues.field(spec, "tintAlpha")?.asDouble, 0.5)
        XCTAssertEqual(LoomSurfaceValues.field(spec, "appearance")?.text, "dark")
        XCTAssertEqual(LoomSurfaceValues.field(spec, "customTint")?.isTruthy, true)
        XCTAssertEqual(LoomSurfaceValues.field(spec, "shadow")?.isTruthy, true)
        XCTAssertEqual(LoomSurfaceValues.field(spec, "border")?.isTruthy, true)
        XCTAssertEqual(view.rect(of: glass), view.bounds)
        XCTAssertEqual(view.rect(of: try XCTUnwrap(view.element(id: "window-tint"))), view.bounds)
    }

    func testToolbarIconsStayCenteredDuringLiveResize() throws {
        let icons = HostedIcons()
        let (view, window) = try makeView(scenario: "narrow-video-message", layers: icons.factory)
        defer { window.close() }
        view.structuralAnimation = 0.2

        let data = try XCTUnwrap(view.runtime.value(of: "data"))
        guard case let .record(record) = data else {
            XCTFail("Missing group call state")
            return
        }

        view.viewWillStartLiveResize()
        defer { view.viewDidEndLiveResize() }
        for (width, sidebarHidden, forcedFullscreen) in [
            (426, false, false), (475, false, false), (499, false, false),
            (500, false, false), (545, false, false), (700, false, false),
            (700, true, false), (700, false, false), (540, false, false),
            (500, false, false), (499, false, false), (475, false, false),
            (475, false, true), (475, false, false), (380, false, false),
        ] {
            window.setContentSize(CGSize(width: width, height: 600))
            view.runtime.set("data", .record(record.merging([
                "hideParticipants": .bool(sidebarHidden),
                "isFullScreen": .bool(forcedFullscreen),
            ])))
            view.updateNow()
            XCTAssertEqual(view.bounds.width, CGFloat(width))

            for (name, id) in [("gcCallAction:video", "video-btn"), ("gcCallAction:screen", "screen-btn"), ("gcSpeakIcon", "speak-background")] {
                let icon = try XCTUnwrap(icons.layers[name])
                let button = try XCTUnwrap(view.element(id: id))
                let buttonFrame = view.rect(of: button)
                let painted = icon.layer.convert(CGPoint(x: icon.layer.bounds.midX, y: icon.layer.bounds.midY), to: view.layer)
                let context = "\(id) at \(width) pt, sidebar hidden: \(sidebarHidden), fullscreen: \(forcedFullscreen)"
                XCTAssertEqual(painted.x, buttonFrame.midX, accuracy: 0.5, context)
                XCTAssertEqual(painted.y, buttonFrame.midY, accuracy: 0.5, context)
                XCTAssertNil(icon.layer.animation(forKey: "position"), context)
            }
        }
        XCTAssertEqual(icons.created, 3)
    }
}
