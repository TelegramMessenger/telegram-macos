import AppKit
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram
@testable import LoomUI

// Legacy behaviour (S-494), legacy file packages/StoriesUI/Sources/StoriesUI/StoryModalController.swift:
// - Full-window dark-appearance modal with ultraDark backdrop, clear modal container, 0 corner radius, no header bar, title Telegram.StoryModalController (2200-2288, 4278-4323)
// - Four backdrop dismiss zones (leftTop, leftBottom, rightTop, rightBottom) sized around contentRect: hovering any zone lights up the close button; tapping resets reply input when focused, otherwise closes the viewer once (1168-1204, 1320-1326, 1634-1652)
// - Close button at top-right (50x50, hover image highlight, VoiceOver Close): triggers prepareClose + ui.done once (1156-1166, 1659)
// - Previous and next NavigationButtons flanking contentRect (width halfSize, height max(200, h/3), centered vertically): hidden when reactions are open or input is focused; opacity 1 only on hover when hasPrevGroup/hasNextGroup; tapping runs previous()/next() (746-873, 1287-1318, 1629-1632)
// - Adjacent peer Preview inside NavigationButton: shown only when preview slice exists, no overlay (hasModal/hasMenu/hasPopover/inTransition), and halfSize >= 200; aspect-fitted 84.375x150 preview + dark scrim + 40x40 avatar; opacity 1 on hover; VoiceOver "<title>, Story"; tapping runs prevGroup()/nextGroup() (709-873, 1292-1299)
// - Chevron icon (36x36) inside NavigationButton: centered when preview hidden, placed beside preview when visible (prevX + previewW / nextX - 36); opacity 1 on hover of chevron or preview, 0.8 otherwise (784-788, 863-872)
// - Reactions overlay bar positioned centered horizontally at storyBottom - height + 15 when hasReactions (1653-1656, 1872-1891)
// - Likes panel overlay (replaces StoryLikesOverlayControl): full-viewport backdrop with VoiceOver group role & Close custom action, hosting likes picker at storyBottom - height + 15; tapping backdrop or accessibility Close runs closeLikePanel() (681-698, 1661-1663, 1893-1924)
// - Tooltip pill (replaces TooptipView): centered horizontally above storyBottom - 10, max width contentWidth - 20, min height 40, ultraDark backdrop, optional 24x24 animated icon, markdown text with inline "premium" link -> openTooltipLink("premium"), optional "View in Chat" button -> openTooltipChat(entryId), tapping pill runs closeTooltip() (876-1061, 1944-1979)
// - Story deletion confirmation: Delete key (when unfocused and own story) runs requestDelete(); pendingDelete in state triggers ui.confirm("deleteConfirmed", nil, Story.Confirm.Delete, Modal.Delete, true) once per revision; confirming runs confirmDelete(peerId, storyId) (1477-1485, 2850-2879, 4026-4031)
// - Escape key priority chain: (1) isRecording -> stopRecording; (2) isReadingText -> stopReadingText; (3) isInputFocused && hasReactions -> closeReactions(false); (4) isInputFocused -> resetInput; (5) hasReactions -> closeReactions(false); (6) hasLikePanel -> closeLikePanel; (7) otherwise prepareClose + ui.done (4213-4251; duplicate dead inputRecording branch at 4228-4234 omitted)
// - Keyboard shortcuts gated by !isNotMainScreen (passes via ui.pass() when modal/popover/menu is open): Left -> previous, Right -> next, Up -> showViewers on own story (unless overlay modal) or nextGroup on other story (when unfocused or empty input), Down -> prevGroup (when focused or empty input), Delete -> requestDelete (when unfocused & own story), Space -> toggleSpacePause(false) (when unfocused & !hasModal), Space long-hold release -> toggleSpacePause(true), Cmd+R -> startRecordingShortcut (when text empty), Cmd+=/Cmd+- -> zoom("in"/"out"), Cmd+B/I/Shift+U/Shift+P/Shift+X/Backslash/U -> formatInput(...) (3982-4184)
// - Modal external close (`on close()`) runs prepareClose + ui.done idempotently (4301-4315)
// - Native media playback stage (`storyViewer:stage`), 3D cube swipe gestures, StoryInteraction/StoryArguments/ChatInteraction reply & paid-stars & media-area & context-menu pipelines remain in StoryViewerLoomLibrary

final class StoryViewerFlowTests: XCTestCase {
    private final class TooltipStage: LoomNativeControl {
        let view = NSView()

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    private struct Call: Equatable {
        let name: String
        let args: [Value]

        init(_ name: String, _ args: [Value] = []) {
            self.name = name
            self.args = args
        }
    }

    private final class Flow {
        private final class Sink {
            var calls: [Call] = []
            var updateState: ((Value) -> Void)?
        }

        let runtime: LoomRuntime
        private let sink = Sink()
        var calls: [Call] {
            get { sink.calls }
            set { sink.calls = newValue }
        }

        init(loadBundled: Bool = false) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let url = root.appendingPathComponent("StoriesUI/Sources/StoriesUI/Loom/stories.viewer")
            let libraries = LoomTelegramLibraries.registry()
            let document: Document
            if loadBundled {
                document = try Document(data: try LoomScreenBuild.binary(at: url.appendingPathExtension("loomb"), profile: .telegram))
            } else {
                document = try Document(data: LoomCompiler.compile(
                    String(contentsOf: url.appendingPathExtension("loom"), encoding: .utf8),
                    prelude: LoomPrelude.telegram,
                    libraries: libraries,
                    trust: .app
                ).encoded())
            }

            let sink = self.sink
            libraries.implementSource("storyViewer.state") { _, _, update in
                sink.updateState = update
                return {}
            }
            let viewerActions = [
                "previous", "next", "prevGroup", "nextGroup", "resetInput",
                "closeReactions", "closeLikePanel", "closeTooltip", "releaseTooltip", "openTooltipChat",
                "openTooltipLink", "stopRecording", "stopReadingText", "requestDelete",
                "showDeleteConfirmation", "confirmDelete", "showViewers", "toggleSpacePause",
                "startRecordingShortcut", "zoom", "formatInput", "prepareClose"
            ]
            for action in viewerActions {
                libraries.implementAction("storyViewer." + action) { args, _ in
                    sink.calls.append(Call(action, args))
                }
            }
            for uiAction in ["done", "pass"] {
                libraries.implementAction("ui." + uiAction) { args, _ in
                    sink.calls.append(Call("ui." + uiAction, args))
                }
            }

            runtime = LoomRuntime(document: document, lazy: false, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        func publish(_ overrides: [String: Value] = [:]) {
            var state: [String: Value] = [
                "ready": .bool(true),
                "viewportWidth": .double(900),
                "viewportHeight": .double(700),
                "contentX": .double(270),
                "contentY": .double(20),
                "contentWidth": .double(360),
                "contentHeight": .double(700),
                "storyBottom": .double(610),
                "hasNextGroup": .bool(true),
                "hasPrevGroup": .bool(true),
                "hasNextSlice": .bool(true),
                "hasPrevSlice": .bool(true),
                "hasOverlay": .bool(false),
                "inTransition": .bool(false),
                "isNotMainScreen": .bool(false),
                "hasModal": .bool(false),
                "hasOverlayModal": .bool(false),
                "hasReactions": .bool(false),
                "reactionsWidth": .double(0),
                "reactionsHeight": .double(0),
                "hasLikePanel": .bool(false),
                "likesWidth": .double(0),
                "likesHeight": .double(0),
                "isInputFocused": .bool(false),
                "isTextEmpty": .bool(true),
                "isReadingText": .bool(false),
                "isRecording": .bool(false),
                "isPaused": .bool(false),
                "isOwnStory": .bool(false),
                "hasInput": .bool(true),
                "isLiveStream": .bool(false),
                "prevPreview": .null,
                "nextPreview": .null,
                "tooltip": .null,
                "tooltipDismissal": .null,
                "pendingDelete": .null,
            ]
            for (k, v) in overrides { state[k] = v }
            sink.updateState?(.record(state))
            _ = runtime.flush()
        }

        func element(_ id: String) -> Element? {
            _ = runtime.flush()
            var found: Element?
            runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
            return found
        }

        func tap(_ id: String) throws {
            let e = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(e.style.onTap, id), on: e)
            _ = runtime.flush()
        }

        func hover(_ id: String, hovering: Bool) throws {
            let e = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(e.style.onHover, id), on: e, arguments: [.bool(hovering)])
            _ = runtime.flush()
        }

        func link(_ id: String, url: String) throws {
            let e = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(e.style.onLink, id), on: e, arguments: [.string(url)])
            _ = runtime.flush()
        }

        func a11yAction(_ id: String, index: Int = 0) throws {
            let e = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(e.style.onAccessibilityAction, id), on: e, arguments: [.int(index)])
            _ = runtime.flush()
        }
    }

    private func samplePreview(peerId: String = "42", title: String = "Alice") -> Value {
        .record([
            "peerId": .string(peerId),
            "title": .string(title),
            "avatar": .string("peer:" + peerId),
            "mediaKey": .string("media:prev-" + peerId),
        ])
    }

    func testBackdropZonesHoverCloseAndDismissBehavior() throws {
        let flow = try Flow()
        XCTAssertEqual(flow.runtime.document.meta["presentation"], .string("modal"))
        XCTAssertEqual(flow.runtime.document.meta["size"], .string("fixed"))
        XCTAssertEqual(flow.runtime.document.meta["header"], .bool(false))
        XCTAssertEqual(flow.runtime.document.meta["modalBackground"], .string("clear"))
        XCTAssertEqual(flow.runtime.document.meta["analytics"], .string("stories.viewer"))

        flow.publish(["isInputFocused": .bool(true)])
        XCTAssertNotNil(flow.element("stage"))
        XCTAssertNotNil(flow.element("leftTop"))
        XCTAssertNotNil(flow.element("leftBottom"))
        XCTAssertNotNil(flow.element("rightTop"))
        XCTAssertNotNil(flow.element("rightBottom"))

        try flow.hover("leftTop", hovering: true)
        XCTAssertEqual(flow.runtime.value(of: "hoveredZone"), .string("leftTop"))
        try flow.tap("leftTop")
        XCTAssertEqual(flow.calls, [Call("resetInput")])

        try flow.hover("leftTop", hovering: false)
        XCTAssertEqual(flow.runtime.value(of: "hoveredZone"), .string(""))

        flow.publish(["isInputFocused": .bool(false)])
        try flow.tap("rightBottom")
        try flow.tap("close")
        XCTAssertEqual(flow.calls, [Call("resetInput"), Call("prepareClose"), Call("ui.done")])
    }

    func testNavigationButtonsPreviewsAndNarrowHiding() throws {
        let flow = try Flow()
        let prev = samplePreview(peerId: "11", title: "Bob")
        let next = samplePreview(peerId: "22", title: "Carol")
        flow.publish(["prevPreview": prev, "nextPreview": next])

        let prevButton = try XCTUnwrap(flow.element("prevButton"))
        let nextButton = try XCTUnwrap(flow.element("nextButton"))
        XCTAssertEqual(prevButton.style.opacity, 0)
        XCTAssertEqual(nextButton.style.opacity, 0)
        XCTAssertNotNil(flow.element("prevPreview"))
        XCTAssertNotNil(flow.element("nextPreview"))

        try flow.hover("prevButton", hovering: true)
        XCTAssertEqual(flow.element("prevButton")?.style.opacity, 1)
        try flow.hover("prevButton", hovering: false)
        try flow.hover("prevPreview", hovering: true)
        XCTAssertEqual(flow.element("prevButton")?.style.opacity, 1)
        XCTAssertEqual(flow.element("prevPreview")?.style.opacity, 1)
        XCTAssertEqual(flow.element("prevChevron")?.style.opacity, 1)
        try flow.hover("prevPreview", hovering: false)
        try flow.hover("prevChevron", hovering: true)
        XCTAssertEqual(flow.element("prevButton")?.style.opacity, 1)
        XCTAssertEqual(flow.element("prevPreview")?.style.opacity, 0)
        XCTAssertEqual(flow.element("prevChevron")?.style.opacity, 1)

        try flow.tap("prevButton")
        try flow.tap("nextButton")
        try flow.tap("prevPreview")
        try flow.tap("nextPreview")
        XCTAssertEqual(flow.calls, [Call("previous"), Call("next"), Call("prevGroup"), Call("nextGroup")])

        flow.publish(["prevPreview": prev, "nextPreview": next, "hasOverlay": .bool(true)])
        XCTAssertNil(flow.element("prevPreview"))
        XCTAssertNil(flow.element("nextPreview"))

        flow.publish(["prevPreview": prev, "nextPreview": next, "viewportWidth": .double(560), "contentWidth": .double(360)])
        XCTAssertNil(flow.element("prevPreview"))
        XCTAssertNil(flow.element("nextPreview"))

        flow.publish(["hasReactions": .bool(true)])
        XCTAssertNil(flow.element("prevButton"))
        XCTAssertNil(flow.element("nextButton"))

        flow.publish(["hasReactions": .bool(false), "isInputFocused": .bool(true)])
        XCTAssertNil(flow.element("prevButton"))
        XCTAssertNil(flow.element("nextButton"))
    }

    func testPointerUsesPaintedNavigationAndDismissLocations() throws {
        let flow = try Flow()
        let view = LoomView(document: flow.runtime.document, frame: NSRect(x: 0, y: 0, width: 900, height: 700), trust: .app)
        view.runtime.libraries = flow.runtime.libraries
        view.runtime.activateSources()
        flow.publish(["prevPreview": samplePreview(), "nextPreview": samplePreview()])
        view.updateNow()

        func event(_ type: NSEvent.EventType, at point: CGPoint, clickCount: Int = 0) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: clickCount, pressure: 0))
        }

        func click(_ point: CGPoint) throws {
            view.mouseDown(with: try event(.leftMouseDown, at: point, clickCount: 1))
            view.mouseUp(with: try event(.leftMouseUp, at: point, clickCount: 1))
            view.updateNow()
        }

        let navTargets = [
            (CGPoint(x: 134, y: 350), "prevButton", "prevPreview", "prevGroup"),
            (CGPoint(x: 194, y: 350), "prevButton", "prevChevron", "previous"),
            (CGPoint(x: 764, y: 350), "nextButton", "nextPreview", "nextGroup"),
            (CGPoint(x: 704, y: 350), "nextButton", "nextChevron", "next")
        ]
        for (point, button, child, action) in navTargets {
            view.mouseMoved(with: try event(.mouseMoved, at: point))
            view.updateNow()
            XCTAssertEqual(view.element(id: button)?.style.opacity, 1, button)
            XCTAssertEqual(view.element(id: child)?.style.opacity, 1, child)
            try click(point)
            XCTAssertEqual(flow.calls.last, Call(action))
        }

        flow.publish(["isInputFocused": .bool(true)])
        view.updateNow()
        let backdropPoint = CGPoint(x: 875, y: 625)
        try click(backdropPoint)
        XCTAssertEqual(flow.calls.last, Call("resetInput"))

        try click(CGPoint(x: 875, y: 25))
        XCTAssertEqual(Array(flow.calls.suffix(2)), [Call("prepareClose"), Call("ui.done")])
    }

    func testReactionsOverlayLikesOverlayAndTooltipInteractions() throws {
        let flow = try Flow()
        flow.publish([
            "hasReactions": .bool(true),
            "reactionsWidth": .double(260),
            "reactionsHeight": .double(56),
            "hasLikePanel": .bool(true),
            "likesWidth": .double(260),
            "likesHeight": .double(56),
            "tooltip": .record([
                "revision": .int(1),
                "kind": .string("custom"), "argument": .string("Subscribe to [Telegram Premium](premium)"),
                "icon": .string("storyViewer:tooltipIcon:1"),
                "hasButton": .bool(true),
                "entryId": .string("99"),
                "maxWidth": .double(340),
            ])
        ])

        XCTAssertNotNil(flow.element("reactionsOverlay"))
        XCTAssertNotNil(flow.element("likesOverlay"))
        XCTAssertNotNil(flow.element("likesPanel"))
        XCTAssertNotNil(flow.element("tooltip.1"))
        XCTAssertNotNil(flow.element("tooltipIcon"))
        XCTAssertNotNil(flow.element("tooltipButton"))

        try flow.tap("likesOverlay")
        try flow.a11yAction("likesOverlay", index: 0)
        try flow.link("tooltipText", url: "premium")
        try flow.tap("tooltipButton")
        try flow.tap("tooltipClose")

        XCTAssertEqual(flow.calls, [
            Call("closeLikePanel"),
            Call("closeLikePanel"),
            Call("openTooltipLink", [.string("premium")]),
            Call("openTooltipChat", [.string("99")]),
            Call("closeTooltip"),
        ])

        flow.publish([
            "tooltip": .record([
                "revision": .int(2),
                "kind": .string("custom"), "argument": .string("Copied to clipboard."),
                "icon": .string(""),
                "hasButton": .bool(false),
                "entryId": .string("99"),
                "maxWidth": .double(340),
            ])
        ])
        XCTAssertNotNil(flow.element("tooltip.2"))
        XCTAssertNil(flow.element("tooltipIcon"))
        XCTAssertNil(flow.element("tooltipButton"))
    }

    func testBundledTooltipPaintPointerAndVoiceOverAboveTheNativePlayer() throws {
        let flow = try Flow(loadBundled: true)
        let stage = TooltipStage()
        let frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        let view = LoomView(document: flow.runtime.document, frame: frame, media: { element, _ in
            element.style.image == "storyViewer:stage" ? stage : nil
        }, trust: .app)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = view
        view.runtime.libraries = flow.runtime.libraries
        view.runtime.activateSources()
        flow.publish(["tooltip": .record([
            "revision": .int(1),
            "kind": .string("custom"), "argument": .string("[Story sent.](premium)"),
            "icon": .string(""),
            "hasButton": .bool(true),
            "entryId": .string("99"),
            "maxWidth": .double(340),
        ])])
        view.updateNow()

        let raised = try XCTUnwrap(view.raisedView)
        let pill = try XCTUnwrap(view.element(id: "tooltip.1"))
        let layer = try XCTUnwrap(pill.renderObject as? CALayer)
        XCTAssertTrue(stage.view.superview === view)
        XCTAssertTrue(view.subviews.last === raised)
        XCTAssertTrue(Renderer.reaches(layer, raised.content))

        func hit(_ point: CGPoint) -> NSView? {
            view.hitTest(view.convert(point, to: view.superview))
        }

        func click(_ point: CGPoint) throws {
            XCTAssertTrue(hit(point) === view)
            func event(_ kind: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: view.convert(point, to: nil),
                    modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            }
            view.mouseDown(with: try event(.leftMouseDown))
            view.mouseUp(with: try event(.leftMouseUp))
        }

        let button = try XCTUnwrap(view.element(id: "tooltipButton"))
        let text = try XCTUnwrap(view.element(id: "tooltipText"))
        let close = try XCTUnwrap(view.element(id: "tooltipClose"))
        let pillFrame = view.rect(of: pill)
        let buttonFrame = view.rect(of: button)
        let textFrame = view.rect(of: text)
        XCTAssertEqual(view.rect(of: close), pillFrame)
        XCTAssertTrue(hit(CGPoint(x: pillFrame.midX, y: pillFrame.minY - 20)) === stage.view)
        try click(CGPoint(x: buttonFrame.midX, y: buttonFrame.midY))
        try click(CGPoint(x: textFrame.midX, y: textFrame.midY))
        try click(CGPoint(x: pillFrame.minX + 10, y: pillFrame.midY))

        let accessibility = (view.accessibilityChildren() ?? []).compactMap { $0 as? LoomAccessibilityElement }
        for (element, role): (Element, NSAccessibility.Role) in [(button, .button), (text, .link), (close, .button)] {
            let node = try XCTUnwrap(accessibility.first(where: { $0.element === element }))
            XCTAssertEqual(node.accessibilityRole(), role)
            XCTAssertTrue(node.accessibilityPerformPress())
        }
        let calls = [Call("openTooltipChat", [.string("99")]), Call("openTooltipLink", [.string("premium")]), Call("closeTooltip")]
        XCTAssertEqual(flow.calls, calls + calls)

        flow.publish(["tooltipDismissal": .record([
            "revision": .int(1), "shrinks": .bool(false), "pivotX": .double(0), "pivotY": .double(0),
        ])])
        view.updateNow()
        let departing = (view.accessibilityChildren() ?? []).compactMap { $0 as? LoomAccessibilityElement }
        XCTAssertFalse(departing.contains { $0.element === button || $0.element === text || $0.element === close })
    }

    func testTooltipEntranceFadesAndMovesUpOverTheBetaTiming() throws {
        let flow = try Flow()
        let view = LoomView(document: flow.runtime.document, frame: NSRect(x: 0, y: 0, width: 900, height: 700), trust: .app)
        view.runtime.libraries = flow.runtime.libraries
        view.runtime.activateSources()
        view.updateNow()

        func showTooltip(revision: Int) {
            flow.publish(["tooltip": .record([
                "revision": .int(revision),
                "kind": .string("custom"), "argument": .string("Copied to clipboard."),
                "icon": .string(""),
                "hasButton": .bool(false),
                "entryId": .string("99"),
                "maxWidth": .double(340),
            ])])
            view.updateNow()
        }

        showTooltip(revision: 1)
        let layer = try XCTUnwrap(view.element(id: "tooltip.1")?.renderObject as? CALayer)
        let slide = try XCTUnwrap(view.element(id: "tooltipSlide.1")?.renderObject as? CALayer)
        let easeOut = CAMediaTimingFunction(name: .easeOut)
        for (layer, key, keyPath, values) in [
            (layer, "loom.kf.opacity", "opacity", [0.0, 1.0]),
            (slide, "loom.kf.y", "transform.translation.y", [20.0, 0.0]),
        ] {
            let animation = try XCTUnwrap(layer.animation(forKey: key) as? CAKeyframeAnimation)
            XCTAssertEqual(animation.keyPath, keyPath)
            XCTAssertEqual(animation.duration, 0.2)
            XCTAssertEqual((animation.values as? [NSNumber])?.map(\.doubleValue), values)
            let timing = try XCTUnwrap(animation.timingFunctions?.first)
            for index in 0...3 {
                var actual = [Float](repeating: 0, count: 2)
                var expected = [Float](repeating: 0, count: 2)
                timing.getControlPoint(at: index, values: &actual)
                easeOut.getControlPoint(at: index, values: &expected)
                XCTAssertEqual(actual, expected)
            }
            layer.removeAnimation(forKey: key)
        }

        showTooltip(revision: 1)
        XCTAssertNil(layer.animation(forKey: "loom.kf.opacity"))
        showTooltip(revision: 2)
        XCTAssertNil(view.element(id: "tooltip.1"))
        let nextLayer = try XCTUnwrap(view.element(id: "tooltip.2")?.renderObject as? CALayer)
        XCTAssertNotNil(nextLayer.animation(forKey: "loom.kf.opacity"))
    }

    func testTooltipReplacementKeepsOutgoingPillAndUsesItsOwnExit() throws {
        let flow = try Flow()
        let view = LoomView(document: flow.runtime.document, frame: NSRect(x: 0, y: 0, width: 900, height: 700), trust: .app)
        view.runtime.libraries = flow.runtime.libraries
        view.runtime.activateSources()
        view.updateNow()

        func tooltip(_ revision: Int) -> Value {
            .record(["revision": .int(revision), "kind": .string("custom"), "argument": .string("[Story saved](premium)"), "icon": .string(""),
                     "hasButton": .bool(true), "entryId": .string("99"), "maxWidth": .int(340)])
        }

        func dismissal(_ revision: Int, shrinks: Bool, pivotX: Double) -> Value {
            .record(["revision": .int(revision), "shrinks": .bool(shrinks), "pivotX": .double(pivotX), "pivotY": .double(0)])
        }

        flow.publish(["tooltip": tooltip(1)])
        view.updateNow()
        let first = try XCTUnwrap(view.element(id: "tooltip.1")?.renderObject as? CALayer)
        let slide = try XCTUnwrap(view.element(id: "tooltipSlide.1")?.renderObject as? CALayer)
        XCTAssertTrue(view.isInteractive(try XCTUnwrap(view.element(id: "tooltipButton"))))
        let text = try XCTUnwrap(view.element(id: "tooltipText"))
        let textRect = view.rect(of: text)
        let linkPoint = CGPoint(x: textRect.midX, y: textRect.midY)
        XCTAssertNotNil(view.link(at: linkPoint))

        let replacement = dismissal(1, shrinks: true, pivotX: -0.5)
        flow.publish(["tooltipDismissal": replacement])
        flow.publish(["tooltip": tooltip(2), "tooltipDismissal": replacement])
        XCTAssertNil(view.element(id: "tooltip.2"))
        flow.publish()
        flow.publish(["tooltip": tooltip(3)])
        view.updateNow()
        XCTAssertNil(view.element(id: "tooltip.2"))
        XCTAssertNil(view.element(id: "tooltip.leaving.2"))
        let leaving = try XCTUnwrap(view.element(id: "tooltip.leaving.1"))
        let second = try XCTUnwrap(view.element(id: "tooltip.3")?.renderObject as? CALayer)
        XCTAssertTrue(leaving.renderObject === first)
        XCTAssertTrue(view.element(id: "tooltipSlide.1")?.renderObject === slide)
        XCTAssertNotNil(slide.animation(forKey: "loom.kf.y"))
        XCTAssertNotNil(second.animation(forKey: "loom.kf.opacity"))
        XCTAssertNil(first.animation(forKey: "loom.kf.opacity"))
        XCTAssertEqual(first.opacity, 0)
        XCTAssertEqual(first.transform.m11, 0.01, accuracy: 0.0001)
        XCTAssertEqual(first.transform.m41, -0.495, accuracy: 0.0001)
        XCTAssertEqual(first.animation(forKey: "transform")?.duration, 0.2)
        XCTAssertEqual(first.animation(forKey: "opacity")?.duration, 0.2)
        XCTAssertFalse(view.isInteractive(leaving))
        XCTAssertFalse(view.isInteractive(try XCTUnwrap(view.element(id: "tooltipButton.leaving.1"))))
        let leavingText = try XCTUnwrap(view.element(id: "tooltipText.leaving.1"))
        XCTAssertTrue(leavingText.style.disabled)
        XCTAssertNil(leaving.style.onTap)
        XCTAssertTrue(flow.calls.isEmpty)

        flow.publish(["tooltipDismissal": dismissal(3, shrinks: false, pivotX: 0)])
        view.updateNow()
        XCTAssertTrue(view.element(id: "tooltip.leaving.3")?.renderObject === second)
        XCTAssertEqual(second.animation(forKey: "opacity")?.duration, 0.2)
        XCTAssertNil(second.animation(forKey: "transform"))
        XCTAssertNil(view.element(id: "tooltip.3"))
        XCTAssertNil(view.element(id: "tooltipClose"))
        XCTAssertNil(view.link(at: linkPoint))
        XCTAssertNil(view.textCursor(at: linkPoint))

        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25))
        view.updateNow()
        XCTAssertNotNil(view.element(id: "tooltip.leaving.1"))
        XCTAssertNotNil(view.element(id: "tooltip.leaving.3"))
        XCTAssertTrue(flow.calls.isEmpty)

        XCTAssertTrue(view.runtime.handle("tooltipExitStarted", [.int(1)]))
        XCTAssertTrue(view.runtime.handle("tooltipExitStarted", [.int(3)]))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.35))
        view.updateNow()
        XCTAssertNil(view.element(id: "tooltip.leaving.1"))
        XCTAssertNil(view.element(id: "tooltip.leaving.3"))
        XCTAssertEqual(flow.calls.filter { $0.name == "releaseTooltip" }.compactMap { $0.args.first?.asInt }.sorted(), [1, 3])
    }

    func testDeleteConfirmationAndRevisionDeduplication() throws {
        let flow = try Flow()
        flow.publish(["isOwnStory": .bool(true), "isInputFocused": .bool(false)])

        XCTAssertTrue(flow.runtime.handle("key", [.string("delete")]))
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.calls, [Call("requestDelete")])

        let pending: Value = .record(["revision": .int(1), "peerId": .string("77"), "storyId": .int(501)])
        flow.publish(["isOwnStory": .bool(true), "pendingDelete": pending])
        flow.publish(["isOwnStory": .bool(true), "pendingDelete": pending])
        XCTAssertEqual(flow.calls.filter { $0.name == "showDeleteConfirmation" }.count, 1)
        XCTAssertEqual(flow.calls.last, Call("showDeleteConfirmation", [.string("deleteConfirmed"), .int(1)]))

        let next: Value = .record(["revision": .int(2), "peerId": .string("88"), "storyId": .int(502)])
        flow.publish(["isOwnStory": .bool(true), "pendingDelete": next])
        XCTAssertEqual(flow.calls.last, Call("showDeleteConfirmation", [.string("deleteConfirmed"), .int(2)]))
        XCTAssertTrue(flow.runtime.handle("deleteConfirmed", [.int(1)]))
        _ = flow.runtime.flush()
        XCTAssertFalse(flow.calls.contains { $0.name == "confirmDelete" })

        XCTAssertTrue(flow.runtime.handle("deleteConfirmed", [.int(2)]))
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.calls.last, Call("confirmDelete", [.string("88"), .int(502)]))

        XCTAssertTrue(flow.runtime.handle("deleteConfirmed", [.int(2)]))
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.calls.filter { $0.name == "confirmDelete" }.count, 1)
    }

    func testEscapePriorityChain() throws {
        let flow = try Flow()

        flow.publish(["isRecording": .bool(true), "isReadingText": .bool(true), "isInputFocused": .bool(true), "hasReactions": .bool(true), "hasLikePanel": .bool(true)])
        XCTAssertTrue(flow.runtime.handle("escape"))
        XCTAssertEqual(flow.calls.last, Call("stopRecording"))

        flow.publish(["isRecording": .bool(false), "isReadingText": .bool(true), "isInputFocused": .bool(true), "hasReactions": .bool(true), "hasLikePanel": .bool(true)])
        XCTAssertTrue(flow.runtime.handle("escape"))
        XCTAssertEqual(flow.calls.last, Call("stopReadingText"))

        flow.publish(["isRecording": .bool(false), "isReadingText": .bool(false), "isInputFocused": .bool(true), "hasReactions": .bool(true), "hasLikePanel": .bool(true)])
        XCTAssertTrue(flow.runtime.handle("escape"))
        XCTAssertEqual(flow.calls.last, Call("closeReactions", [.bool(false)]))

        flow.publish(["isRecording": .bool(false), "isReadingText": .bool(false), "isInputFocused": .bool(true), "hasReactions": .bool(false), "hasLikePanel": .bool(true)])
        XCTAssertTrue(flow.runtime.handle("escape"))
        XCTAssertEqual(flow.calls.last, Call("resetInput"))

        flow.publish(["isRecording": .bool(false), "isReadingText": .bool(false), "isInputFocused": .bool(false), "hasReactions": .bool(true), "hasLikePanel": .bool(true)])
        XCTAssertTrue(flow.runtime.handle("escape"))
        XCTAssertEqual(flow.calls.last, Call("closeReactions", [.bool(false)]))

        flow.publish(["isRecording": .bool(false), "isReadingText": .bool(false), "isInputFocused": .bool(false), "hasReactions": .bool(false), "hasLikePanel": .bool(true)])
        XCTAssertTrue(flow.runtime.handle("escape"))
        XCTAssertEqual(flow.calls.last, Call("closeLikePanel"))

        flow.publish(["isRecording": .bool(false), "isReadingText": .bool(false), "isInputFocused": .bool(false), "hasReactions": .bool(false), "hasLikePanel": .bool(false)])
        XCTAssertTrue(flow.runtime.handle("escape"))
        XCTAssertEqual(Array(flow.calls.suffix(2)), [Call("prepareClose"), Call("ui.done")])
    }

    func testKeyboardShortcutsAndGuards() throws {
        let flow = try Flow()

        flow.publish(["isNotMainScreen": .bool(true)])
        XCTAssertTrue(flow.runtime.handle("key", [.string("left")]))
        XCTAssertEqual(flow.calls, [Call("ui.pass")])

        flow.calls.removeAll()
        flow.publish(["isOwnStory": .bool(true), "hasOverlayModal": .bool(false), "isInputFocused": .bool(false), "isTextEmpty": .bool(true)])
        for key in ["left", "right", "up", "down", "space", "spaceUp", "record", "zoomIn", "zoomOut", "formatBold", "formatItalic", "formatUnderline", "formatSpoiler", "formatStrikethrough", "formatClear", "formatUrl"] {
            XCTAssertTrue(flow.runtime.handle("key", [.string(key)]))
        }
        XCTAssertEqual(flow.calls, [
            Call("previous"),
            Call("next"),
            Call("showViewers"),
            Call("prevGroup"),
            Call("ui.pass"),
            Call("toggleSpacePause", [.bool(false)]),
            Call("toggleSpacePause", [.bool(true)]),
            Call("startRecordingShortcut"),
            Call("zoom", [.string("in")]),
            Call("zoom", [.string("out")]),
            Call("formatInput", [.string("bold")]),
            Call("formatInput", [.string("italic")]),
            Call("formatInput", [.string("underline")]),
            Call("formatInput", [.string("spoiler")]),
            Call("formatInput", [.string("strikethrough")]),
            Call("formatInput", [.string("clear")]),
            Call("formatInput", [.string("url")]),
        ])

        flow.calls.removeAll()
        flow.publish(["isOwnStory": .bool(false), "isInputFocused": .bool(false), "isTextEmpty": .bool(false)])
        XCTAssertTrue(flow.runtime.handle("key", [.string("up")]))
        XCTAssertTrue(flow.runtime.handle("key", [.string("down")]))
        XCTAssertTrue(flow.runtime.handle("key", [.string("delete")]))
        XCTAssertTrue(flow.runtime.handle("key", [.string("record")]))
        XCTAssertEqual(flow.calls, [Call("nextGroup"), Call("ui.pass"), Call("ui.pass"), Call("ui.pass"), Call("ui.pass")])

        flow.calls.removeAll()
        flow.publish(["isOwnStory": .bool(true), "hasOverlayModal": .bool(true), "isInputFocused": .bool(true), "isTextEmpty": .bool(false), "hasModal": .bool(true)])
        XCTAssertTrue(flow.runtime.handle("key", [.string("up")]))
        XCTAssertTrue(flow.runtime.handle("key", [.string("down")]))
        XCTAssertTrue(flow.runtime.handle("key", [.string("space")]))
        XCTAssertTrue(flow.runtime.handle("key", [.string("delete")]))
        XCTAssertEqual(flow.calls, [Call("ui.pass"), Call("prevGroup"), Call("ui.pass"), Call("ui.pass"), Call("ui.pass")])
    }

    func testHorizontalArrowKeysPassUntilViewerCanNavigate() throws {
        let flow = try Flow()
        let blockedStates: [[String: Value]] = [
            ["isInputFocused": .bool(true)],
            ["inTransition": .bool(true)],
            ["ready": .bool(false)]
        ]
        for state in blockedStates {
            flow.calls.removeAll()
            flow.publish(state)
            XCTAssertTrue(flow.runtime.handle("key", [.string("left")]))
            XCTAssertTrue(flow.runtime.handle("key", [.string("right")]))
            XCTAssertEqual(flow.calls, [Call("ui.pass"), Call("ui.pass")])
        }

        flow.calls.removeAll()
        flow.publish(["isInputFocused": .bool(true), "hasReactions": .bool(true)])
        XCTAssertTrue(flow.runtime.handle("key", [.string("left")]))
        XCTAssertTrue(flow.runtime.handle("key", [.string("right")]))
        XCTAssertEqual(flow.calls, [Call("previous"), Call("next")])
    }

    func testExternalCloseIsIdempotent() throws {
        let flow = try Flow()
        flow.publish()
        XCTAssertTrue(flow.runtime.handle("close"))
        XCTAssertTrue(flow.runtime.handle("close"))
        XCTAssertEqual(flow.calls, [Call("prepareClose"), Call("ui.done")])
    }
}
