import AppKit
import XCTest
import TelegramCore
import LoomAppKit; import PlatformLoom; import FoundationUtils; import Colors
import InputDataUI
import Localization
import LoomCore
import LoomUI
import TelegramCallsCore
@testable import CallVideoLayer
@testable import CallsUI

final class PeerCallScreenAccessibilityTests: PeerCallTestCase {
    private struct Element {
        let role: NSAccessibility.Role
        let label: String
        let value: String
        let enabled: Bool
        let node: AnyObject
    }

    private let interactiveRoles: Set<NSAccessibility.Role> = [.button, .checkBox, .radioButton, .popUpButton, .menuButton, .slider, .textField, .link]
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func flushPages(in root: NSView) {
        if let page = root as? any LoomPageView { page.updateNow() }
        for subview in root.subviews { flushPages(in: subview) }
    }

    private func makeScreen(
        _ call: CallState,
        emoji: String? = nil,
        revealsKey: Bool = false,
        largeVideo: Bool = false,
        onAction: ((PeerCallCommand) -> Void)? = nil,
        onSettings: (() -> Void)? = nil,
        onInvite: (() -> Void)? = nil
    ) -> (PeerCallSurface, NSWindow) {
        let window = NSWindow(contentRect: NSMakeRect(0, 0, 360, 620), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        windows.append(window)
        let view = PeerCallSurface(environment: environment, frame: NSMakeRect(0, 0, 360, 620))!
        let state = makeState(largeVideo ? call.withRemoteVideoActive() : call, peer: makeUser(firstName: "Alice"), accountPeer: makeUser(id: 2, firstName: "Me"), emoji: emoji)
        view.media.perform = { command in
            switch command {
            case .settings: onSettings?()
            case .invite: onInvite?()
            default: onAction?(command)
            }
        }
        if largeVideo {
            let incoming = CallVideoPictures(frames: .never())
            incoming.videoMetrics = .init(resolution: CGSize(width: 1280, height: 720), rotationAngle: 0, followsDeviceOrientation: false, sourceId: 0)
            view.incoming = incoming
            if case .active = call.videoState {
                let outgoing = CallVideoPictures(frames: .never())
                outgoing.videoMetrics = incoming.videoMetrics
                view.outgoing = outgoing
            }
        }
        window.contentView = view.view
        view.update(state, size: view.frame.size, animated: false)
        if revealsKey { view.pageView?.handleTaking("windowKey", [.string("space")]) }
        flushPages(in: view.view)
        return (view, window)
    }

    private func elements(of root: Any) -> [Element] {
        var result: [Element] = []
        func visit(_ node: Any, depth: Int) {
            guard depth < 40, let element = node as? NSAccessibilityProtocol else { return }
            let object = node as AnyObject
            if element.isAccessibilityElement(), let role = element.accessibilityRole() {
                let label = element.accessibilityLabel() ?? ""
                let value = element.accessibilityValue().map { "\($0)" } ?? ""
                let enabled = element.isAccessibilityEnabled()
                result.append(Element(role: role, label: label, value: value, enabled: enabled, node: object))
            }
            for child in element.accessibilityChildren() ?? [] {
                visit(child, depth: depth + 1)
            }
        }
        visit(root, depth: 0)
        return result
    }

    private func assertEveryControlIsNamed(_ elements: [Element], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(elements.isEmpty, "no accessibility elements", file: file, line: line)
        for element in elements {
            if interactiveRoles.contains(element.role) || element.role == .image {
                XCTAssertFalse(element.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "unnamed \(element.role.rawValue)", file: file, line: line)
            }
            if element.role == .staticText {
                XCTAssertFalse((element.label + element.value).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "empty text", file: file, line: line)
            }
        }
    }

    private func buttonLabels(_ elements: [Element]) -> [String] {
        return elements.filter { $0.role == .button }.map { $0.label }
    }

    private func button(_ label: String, in elements: [Element]) -> Element? {
        return elements.first { $0.role == .button && $0.label == label }
    }

    func testIncomingCallReadsCallerAndOffersAcceptAndDecline() {
        var actions: [PeerCallCommand] = []
        let (view, _) = makeScreen(makeCall(.ringing), onAction: { actions.append($0) })
        XCTAssertEqual(view.subviews.filter { $0 === view.view }.count, 1)
        let tree = elements(of: view.view)
        assertEveryControlIsNamed(tree)
        let buttons = buttonLabels(tree)
        XCTAssertTrue(buttons.contains(L.voiceOver.commonAccept), "\(buttons)")
        XCTAssertTrue(buttons.contains(L.voiceOver.commonDecline), "\(buttons)")
        XCTAssertTrue(buttons.contains(L.voiceOver.commonMute), "\(buttons)")
        XCTAssertFalse(buttons.contains(L.voiceOver.commonEndCall), "\(buttons)")
        for name in [L.voiceOver.commonAccept, L.voiceOver.commonDecline] {
            XCTAssertEqual((button(name, in: tree)?.node as? NSAccessibilityElement)?.accessibilityPerformPress(), true)
        }
        XCTAssertEqual(actions, [.accept, .end])
        XCTAssertEqual(button(L.voiceOver.commonSettings, in: tree)?.enabled, false)
        XCTAssertEqual(button(L.voiceOver.commonInvite, in: tree)?.enabled, false)
        XCTAssertTrue(tree.contains { ($0.label + $0.value).contains("Alice") }, "caller name not read")
    }

    func testOutgoingCallOffersEndCallNotDecline() {
        let (view, _) = makeScreen(makeCall(.requesting(true)))
        let tree = elements(of: view.view)
        assertEveryControlIsNamed(tree)
        let buttons = buttonLabels(tree)
        XCTAssertTrue(buttons.contains(L.voiceOver.commonEndCall), "\(buttons)")
        XCTAssertFalse(buttons.contains(L.voiceOver.commonDecline), "\(buttons)")
    }

    func testActiveCallReadsCameraScreenAndMuteStateAndInvokesActions() {
        var actions: [PeerCallCommand] = []
        var settings = 0
        var invite = 0
        let (view, _) = makeScreen(
            makeCall(.active(startedSecondsAgo(65), 4, Data()), videoState: .inactive(true), isMuted: true),
            emoji: "😀🐶🚗🍎",
            largeVideo: true,
            onAction: { actions.append($0) },
            onSettings: { settings += 1 },
            onInvite: { invite += 1 }
        )
        let tree = elements(of: view.view)
        let surface = view
        assertEveryControlIsNamed(tree)
        let buttons = buttonLabels(tree)
        XCTAssertTrue(buttons.contains(L.voiceOver.commonUnmute), "\(buttons)")
        let camera = button(L.voiceOver.commonCamera, in: tree)
        XCTAssertEqual(camera?.value, L.voiceOver.commonOff)
        let screen = button(L.voiceOver.commonShareScreen, in: tree)
        XCTAssertEqual(screen?.value, L.voiceOver.commonOff)
        XCTAssertEqual(button(L.voiceOver.commonSettings, in: tree)?.enabled, true)
        XCTAssertEqual(button(L.voiceOver.commonInvite, in: tree)?.enabled, true)

        XCTAssertEqual((button(L.voiceOver.commonUnmute, in: tree)?.node as? NSAccessibilityElement)?.accessibilityPerformPress(), true)
        XCTAssertEqual((button(L.voiceOver.commonSettings, in: tree)?.node as? NSAccessibilityElement)?.accessibilityPerformPress(), true)
        XCTAssertEqual((button(L.voiceOver.commonInvite, in: tree)?.node as? NSAccessibilityElement)?.accessibilityPerformPress(), true)
        XCTAssertEqual((button("😀 🐶 🚗 🍎", in: tree)?.node as? NSAccessibilityElement)?.accessibilityPerformPress(), true)
        XCTAssertEqual(actions, [.mute])
        XCTAssertEqual(settings, 1)
        XCTAssertEqual(invite, 1)
        XCTAssertEqual(surface.keyShown, true)
    }

    func testVideoPreviewIsNamedAndCanBeExpanded() throws {
        let call = makeCall(.active(startedSecondsAgo(1), 4, Data()), videoState: .active(true))
        let (view, _) = makeScreen(call, largeVideo: true)
        let loom = try XCTUnwrap(view.pageView)
        let tree = elements(of: loom)
        assertEveryControlIsNamed(tree)
        let preview = try XCTUnwrap(button(L.voiceOver.commonExpand, in: tree))
        XCTAssertEqual(preview.value, L.voiceOver.commonVideo)
        XCTAssertEqual((preview.node as? NSAccessibilityElement)?.accessibilityPerformPress(), true)
        loom.updateNow()
        XCTAssertEqual(loom.pageRect(id: "video_v2")?.width, 360)
    }

    func testEndedCallOffersRedial() {
        let (view, _) = makeScreen(makeCall(.terminated(nil, .ended(.busy), false)))
        let tree = elements(of: view.view)
        assertEveryControlIsNamed(tree)
        XCTAssertTrue(buttonLabels(tree).contains(L.call.recall), "\(buttonLabels(tree))")
    }

    func testRevealedEncryptionKeyIsNamed() {
        let (view, _) = makeScreen(makeCall(.active(startedSecondsAgo(5), 4, Data())), emoji: "😀🐶🚗🍎", revealsKey: true)
        let tree = elements(of: view.view)
        assertEveryControlIsNamed(tree)
        let buttons = buttonLabels(tree)
        XCTAssertTrue(buttons.contains(L.voiceOver.commonHide), "\(buttons)")
        XCTAssertTrue(buttons.contains(L.modal.ok), "\(buttons)")
        XCTAssertTrue(buttons.contains("😀 🐶 🚗 🍎"), "\(buttons)")
    }

    func testConferenceParticipantsPillReadsCountAndHidesTopButtons() {
        let call = makeCall(.ringing, participants: [makeUser(id: 401, firstName: "Bob"), makeUser(id: 402, firstName: "Carol")], conferenceReference: conferenceMessageId)
        let (view, _) = makeScreen(call)
        let tree = elements(of: view.view)
        assertEveryControlIsNamed(tree)
        let buttons = buttonLabels(tree)
        XCTAssertFalse(buttons.contains(L.voiceOver.commonSettings))
        XCTAssertFalse(buttons.contains(L.voiceOver.commonInvite))
        XCTAssertTrue(tree.contains { $0.role == .staticText && ($0.label + $0.value).contains(L.chat.groupCallMembers(2)) })
    }
}
