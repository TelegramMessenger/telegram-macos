import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class EntertainmentSidebarFlowTests: XCTestCase {
    private let legacyBehaviour = [
        "Watch the selected location until the sidebar is released, with no permission before the first answer.",
        "Deny availability without a selection or a resolvable peer.",
        "Use the peer's send permission for a chat and include thread data for a topic.",
        "Reevaluate the current chat eligibility on navigation, and react to permission changes without duplicate state updates.",
        "Host the same picker across open, close, and reopen, and preserve its animated lifecycle calls.",
        "Close the popover without animation and hide the picker's own tab edge and backdrop before it appears.",
        "Notify the mounted picker when it appears so it can prepare hidden tabs and attach keyboard handlers.",
        "Notify the picker before it disappears so it can suspend panel data and remove handlers.",
        "Restore the floating tab edge and backdrop before the picker finishes disappearing and dismisses its Premium overlay.",
        "Use a transparent pane with a theme-tinted backdrop and clip the picker to the pane's rounded corners.",
    ]

    private final class Flow: LoomRuntimeDelegate {
        struct Call: Equatable {
            let name: String
            let arguments: [Value]

            init(_ name: String, _ arguments: [Value]) {
                self.name = name
                self.arguments = arguments
            }
        }

        var publishPermission: ((Value) -> Void)?
        var sourceArguments: [[Value]] = []
        var sourceCancellations = 0
        var calls: [Call] = []
        var hasPopover = true
        var popoverHidWithoutAnimation = false
        var showsFloatingChrome = true
        var keyboardHandlersInstalled = false
        var premiumOverlayOpen = false

        func libraries() -> LoomLibraries {
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("chats.canSend") { [weak self] args, _, update in
                self?.sourceArguments.append(args)
                self?.publishPermission = update
                return { [weak self] in
                    self?.sourceCancellations += 1
                    self?.publishPermission = nil
                }
            }
            return libraries
        }

        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}

        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
            calls.append(Call(name, args))
            switch name {
            case "prepare":
                popoverHidWithoutAnimation = hasPopover || popoverHidWithoutAnimation
                hasPopover = false
                showsFloatingChrome = false
            case "didAppear": keyboardHandlersInstalled = true
            case "willDisappear": keyboardHandlersInstalled = false
            case "didDisappear":
                showsFloatingChrome = true
                premiumOverlayOpen = false
            default: break
            }
        }

        func runtime() throws -> LoomRuntime {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let file = root.appendingPathComponent("EntertainmentUI/Sources/EntertainmentUI/Loom/entertainment.sidebar.loom")
            let source = try String(contentsOf: file, encoding: .utf8)
            let libraries = libraries()
            let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            let runtime = LoomRuntime(document: try Document(data: compiled.encoded()), libraries: libraries, trust: .app)
            runtime.delegate = self
            runtime.activateSources()
            _ = runtime.flush()
            return runtime
        }
    }

    func testSelectedChatAndThreadPermissionsAndNavigation() throws {
        let flow = Flow()
        let runtime = try flow.runtime()
        XCTAssertEqual(flow.sourceArguments, [[]], legacyBehaviour[0])
        XCTAssertEqual(runtime.activeSubscriptions, 1)

        func checkAvailability(_ eligibleChat: Bool, _ expected: Bool, _ reason: String) {
            XCTAssertTrue(runtime.handle("checkAvailability", [.bool(eligibleChat)]))
            _ = runtime.flush()
            XCTAssertEqual(runtime.value(of: "canShow"), .bool(expected), reason)
        }

        XCTAssertEqual(runtime.value(of: "canSendMessages"), .null, legacyBehaviour[0])
        checkAvailability(true, false, "Awaiting the first permission result")

        let publish = try XCTUnwrap(flow.publishPermission)
        for (location, allowed) in [("no selection", false), ("missing peer", false), ("chat allows sending", true),
                                    ("chat denies sending", false), ("topic allows sending", true), ("topic denies sending", false)] {
            publish(.bool(allowed))
            _ = runtime.flush()
            XCTAssertEqual(runtime.value(of: "canSendMessages"), .bool(allowed), location)
            checkAvailability(true, allowed, location)
            publish(.bool(allowed))
            XCTAssertFalse(runtime.hasPendingChanges, "Duplicate permission result for \(location)")
        }

        publish(.bool(true))
        checkAvailability(true, true, "An eligible chat is open")
        checkAvailability(false, false, "Profile or ineligible chat mode")
        checkAvailability(true, true, "Returned to an eligible chat")
        XCTAssertEqual(flow.sourceArguments, [[]], legacyBehaviour[3])
        XCTAssertTrue(flow.calls.isEmpty)
    }

    func testReleasingTheSidebarCancelsThePermissionWatch() throws {
        let flow = Flow()
        var runtime: LoomRuntime? = try flow.runtime()
        XCTAssertEqual(runtime?.activeSubscriptions, 1)
        runtime = nil
        XCTAssertEqual(flow.sourceCancellations, 1)
        XCTAssertNil(flow.publishPermission)
    }

    private func mountedPicker(in runtime: LoomRuntime) -> Element? {
        var picker: Element?
        runtime.root.forEachDescendant { if $0.style.id == "picker" { picker = $0 } }
        return picker
    }

    func testPickerLifecycleAndReopening() throws {
        let flow = Flow()
        let runtime = try flow.runtime()
        XCTAssertEqual(runtime.document.meta["background"], .string("clear"))
        XCTAssertEqual(runtime.document.meta["acceptsFocus"], .bool(false))
        XCTAssertNil(mountedPicker(in: runtime), "Checking an inactive sidebar cannot mount the floating picker.")
        XCTAssertTrue(flow.calls.isEmpty)
        XCTAssertTrue(runtime.handle("paneWillAppear", [.bool(false)]))
        _ = runtime.flush()
        XCTAssertEqual(flow.calls, [.init("prepare", [])])
        XCTAssertTrue(runtime.handle("paneMounted", [.bool(false)]))

        let size = CGSize(width: 350, height: 552)
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: size)
        let picker = try XCTUnwrap(mountedPicker(in: runtime))
        XCTAssertEqual(picker.kind, .media)
        XCTAssertEqual(picker.style.image, "entertainment:picker")
        XCTAssertEqual(picker.frame, CGRect(origin: .zero, size: size))
        var ancestor = picker.parent
        while let current = ancestor, !current.style.clip { ancestor = current.parent }
        let clip = try XCTUnwrap(ancestor)
        XCTAssertTrue(clip.style.clip, legacyBehaviour[9])
        func radius() -> Double? {
            guard case let .record(fields) = clip.style.corners, fields["curve"] == "continuous" else { return nil }
            return fields["all"]?.asFiniteDouble
        }
        XCTAssertEqual(radius(), 20, legacyBehaviour[9])
        XCTAssertNotEqual(clip.parent?.style.backdrop, .null, legacyBehaviour[9])
        runtime.set("macOS26", .bool(false))
        _ = runtime.flush()
        XCTAssertEqual(radius(), 8, legacyBehaviour[9])
        XCTAssertFalse(flow.hasPopover, legacyBehaviour[5])
        XCTAssertTrue(flow.popoverHidWithoutAnimation, legacyBehaviour[5])
        XCTAssertFalse(flow.showsFloatingChrome, legacyBehaviour[5])
        XCTAssertTrue(runtime.handle("paneDidAppear", [.bool(false)]))
        XCTAssertTrue(flow.keyboardHandlersInstalled, legacyBehaviour[6])
        flow.premiumOverlayOpen = true
        XCTAssertTrue(runtime.handle("paneWillDisappear", [.bool(true)]))
        XCTAssertFalse(flow.keyboardHandlersInstalled, legacyBehaviour[7])
        XCTAssertFalse(flow.showsFloatingChrome)
        XCTAssertTrue(flow.premiumOverlayOpen)
        _ = runtime.flush()
        XCTAssertIdentical(mountedPicker(in: runtime), picker)
        XCTAssertTrue(runtime.handle("paneDidDisappear", [.bool(true)]))
        _ = runtime.flush()
        XCTAssertNil(mountedPicker(in: runtime))
        XCTAssertTrue(flow.showsFloatingChrome, legacyBehaviour[8])
        XCTAssertFalse(flow.premiumOverlayOpen, legacyBehaviour[8])

        XCTAssertTrue(runtime.handle("paneWillAppear", [.bool(true)]))
        XCTAssertTrue(runtime.handle("paneMounted", [.bool(true)]))
        XCTAssertTrue(runtime.handle("paneDidAppear", [.bool(true)]))
        _ = runtime.flush()
        XCTAssertFalse(flow.showsFloatingChrome)
        XCTAssertTrue(flow.keyboardHandlersInstalled)
        XCTAssertNotNil(mountedPicker(in: runtime), legacyBehaviour[4])
        XCTAssertEqual(flow.calls, [
            .init("prepare", []),
            .init("willAppear", [.bool(false)]),
            .init("didAppear", [.bool(false)]),
            .init("willDisappear", [.bool(true)]),
            .init("didDisappear", [.bool(true)]),
            .init("prepare", []),
            .init("willAppear", [.bool(true)]),
            .init("didAppear", [.bool(true)]),
        ], legacyBehaviour[4])
        XCTAssertEqual(flow.sourceArguments, [[]], legacyBehaviour[0])
        XCTAssertEqual(runtime.activeSubscriptions, 1, legacyBehaviour[0])
        XCTAssertEqual(flow.sourceCancellations, 0, legacyBehaviour[0])
    }

    func testFloatingTakeoverDetachesThePickerBeforeTheOldPaneFinishes() throws {
        for disappearing in [false, true] {
            let flow = Flow()
            let runtime = try flow.runtime()
            XCTAssertTrue(runtime.handle("paneWillAppear", [.bool(false)]))
            XCTAssertTrue(runtime.handle("paneMounted", [.bool(false)]))
            XCTAssertTrue(runtime.handle("paneDidAppear", [.bool(false)]))
            _ = runtime.flush()
            XCTAssertNotNil(mountedPicker(in: runtime))

            if disappearing {
                XCTAssertTrue(runtime.handle("paneWillDisappear", [.bool(true)]))
            }
            XCTAssertTrue(runtime.handle("pickerWillFloat"))
            _ = runtime.flush()
            XCTAssertNil(mountedPicker(in: runtime))
            XCTAssertTrue(flow.showsFloatingChrome)
            XCTAssertEqual(Array(flow.calls.suffix(2)), [
                .init("willDisappear", [.bool(disappearing)]),
                .init("didDisappear", [.bool(disappearing)]),
            ])

            let calls = flow.calls
            XCTAssertTrue(runtime.handle("paneDidDisappear", [.bool(true)]))
            XCTAssertEqual(flow.calls, calls)
        }
    }
}
