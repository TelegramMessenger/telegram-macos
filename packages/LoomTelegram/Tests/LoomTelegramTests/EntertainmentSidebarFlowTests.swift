import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

// Legacy behaviour (S-247):
// - EntertainmentSidebarController.swift:89-112: watch globalPeerHandler; no location -> false; .peer -> peer.canSendMessage(false); .thread -> canSendMessage(true, threadData) from getMessageHistoryThreadInfo; missing peer -> false
// - EntertainmentSidebarController.swift:106-111: availabilityUpdated fires only when the permission value changes (distinctUntilChanged + observe("canSendMessages"))
// - EntertainmentSidebarController.swift:76-78: canShow = canSendMessages == true && root controller is a chat that can show the sidebar (checkAvailability(chatEligible))
// - EntertainmentSidebarController.swift:87,157-160: root navigation change re-evaluates availability (host: MainViewController.entertainmentSidebarNavigationChanged)
// - EntertainmentSidebarController.swift:115-118: releasing the sidebar cancels the permission watch
// - EntertainmentSidebarController.swift:128-138: before appearing, hide the floating popover without animation, attach the shared picker, hide its tab edge and glass background, forward viewWillAppear
// - EntertainmentSidebarController.swift:140-148: forward viewDidAppear and viewWillDisappear to the picker
// - EntertainmentSidebarController.swift:150-155: after disappearing, restore the picker's tab edge and glass background and forward viewDidDisappear
// - EntertainmentSidebarController.swift:65,86: pane width 358 and insets top 8, left 0, bottom 8, right 8 (host: EntertainmentSidebarPane)
// - EntertainmentSidebarController.swift:14-31,40-44: transparent pane, theme-tinted glass backdrop, picker clipped to radius 20 (macOS 26) or 8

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

    private final class Flow {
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
            libraries.implementSource("entertainmentSidebar.canSendMessages") { [weak self] args, _, update in
                self?.sourceArguments.append(args)
                self?.publishPermission = update
                return { [weak self] in
                    self?.sourceCancellations += 1
                    self?.publishPermission = nil
                }
            }
            libraries.implementAction("entertainmentSidebar.pickerWillAppear") { [weak self] args, _ in
                self?.calls.append(Call("willAppear", args))
                if self?.hasPopover == true {
                    self?.popoverHidWithoutAnimation = true
                    self?.hasPopover = false
                }
                self?.showsFloatingChrome = false
            }
            libraries.implementAction("entertainmentSidebar.pickerDidAppear") { [weak self] args, _ in
                self?.calls.append(Call("didAppear", args))
                self?.keyboardHandlersInstalled = true
            }
            libraries.implementAction("entertainmentSidebar.pickerWillDisappear") { [weak self] args, _ in
                self?.calls.append(Call("willDisappear", args))
                self?.keyboardHandlersInstalled = false
            }
            libraries.implementAction("entertainmentSidebar.pickerDidDisappear") { [weak self] args, _ in
                self?.calls.append(Call("didDisappear", args))
                self?.showsFloatingChrome = true
                self?.premiumOverlayOpen = false
            }
            return libraries
        }

        func runtime() throws -> LoomRuntime {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let file = root.appendingPathComponent("EntertainmentUI/Sources/EntertainmentUI/Loom/entertainment.sidebar.loom")
            let source = try String(contentsOf: file, encoding: .utf8)
            let libraries = libraries()
            let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            let runtime = LoomRuntime(document: try Document(data: compiled.encoded()), libraries: libraries, trust: .app)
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

    func testPickerLifecycleAndReopening() throws {
        let flow = Flow()
        let runtime = try flow.runtime()
        XCTAssertEqual(runtime.document.meta["background"], .string("clear"))
        XCTAssertEqual(runtime.document.meta["acceptsFocus"], .bool(false))
        let size = CGSize(width: 350, height: 552)
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: size)
        var element: Element?
        runtime.root.forEachDescendant { if $0.style.id == "picker" { element = $0 } }
        let picker = try XCTUnwrap(element)
        XCTAssertEqual(picker.kind, .media)
        XCTAssertEqual(picker.style.image, "entertainment:picker")
        XCTAssertEqual(picker.frame, CGRect(origin: .zero, size: size))
        let clip = try XCTUnwrap(picker.parent)
        XCTAssertTrue(clip.style.clip, legacyBehaviour[9])
        XCTAssertEqual(clip.style.cornerRadius, 20, legacyBehaviour[9])
        XCTAssertNotEqual(clip.parent?.style.backdrop, .null, legacyBehaviour[9])
        runtime.set("cornerRadius", .int(8))
        _ = runtime.flush()
        XCTAssertEqual(clip.style.cornerRadius, 8, legacyBehaviour[9])
        XCTAssertTrue(flow.calls.isEmpty)

        XCTAssertTrue(runtime.handle("paneWillAppear", [.bool(false)]))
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
        XCTAssertTrue(runtime.handle("paneDidDisappear", [.bool(true)]))
        XCTAssertTrue(flow.showsFloatingChrome, legacyBehaviour[8])
        XCTAssertFalse(flow.premiumOverlayOpen, legacyBehaviour[8])

        XCTAssertTrue(runtime.handle("paneWillAppear", [.bool(true)]))
        XCTAssertTrue(runtime.handle("paneDidAppear", [.bool(true)]))
        _ = runtime.flush()
        XCTAssertFalse(flow.showsFloatingChrome)
        XCTAssertTrue(flow.keyboardHandlersInstalled)
        XCTAssertTrue(picker.touched, legacyBehaviour[4])
        XCTAssertEqual(flow.calls, [
            .init("willAppear", [.bool(false)]),
            .init("didAppear", [.bool(false)]),
            .init("willDisappear", [.bool(true)]),
            .init("didDisappear", [.bool(true)]),
            .init("willAppear", [.bool(true)]),
            .init("didAppear", [.bool(true)]),
        ], legacyBehaviour[4])
        XCTAssertEqual(flow.sourceArguments, [[]], legacyBehaviour[0])
        XCTAssertEqual(runtime.activeSubscriptions, 1, legacyBehaviour[0])
        XCTAssertEqual(flow.sourceCancellations, 0, legacyBehaviour[0])
    }
}
