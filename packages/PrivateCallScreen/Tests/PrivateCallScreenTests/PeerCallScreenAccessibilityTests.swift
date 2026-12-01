import AppKit
import XCTest
import TelegramCore
import TGUIKit
import Localization
import CallVideoLayer
@testable import PrivateCallScreen

final class PeerCallScreenAccessibilityTests: XCTestCase {
    private struct Element {
        let role: NSAccessibility.Role
        let label: String
        let value: String
    }

    private let interactiveRoles: Set<NSAccessibility.Role> = [.button, .checkBox, .radioButton, .popUpButton, .menuButton, .slider, .textField, .link]

    override func setUp() {
        super.setUp()
        _ = TestTheme.prepared
        _ = TestStrings.loaded
    }

    private func makeScreen(_ external: ExternalPeerCallState, secretKey: PeerCallState.SecretKeyViewState = .concealed, size: CGSize = CGSize(width: 360, height: 620)) -> (PeerCallScreenView, NSWindow) {
        let frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: true)
        let view = PeerCallScreenView(frame: frame)
        window.contentView = view
        let actions = peerCallActionSpecs(external).map { spec in
            makeAction(type: spec.type, text: spec.type.title, resource: spec.type.resource, active: spec.active, enabled: spec.enabled, interactive: spec.interactive, attract: spec.attract, action: {})
        }
        var state = peerCallState(makeState(external, peer: makeUser(firstName: "Alice"), accountPeer: makeUser(id: 2, firstName: "Me")), applying: external, actions: actions)
        state.secretKeyViewState = secretKey
        let arguments = Arguments(toggleSecretKey: {}, makeAvatar: { _, _ in NSView() }, makeParticipants: { _, _ in NSView() }, openSettings: {}, addMembers: {})
        view.updateState(state, videoViewState: PeerCallVideoViewState(), arguments: arguments, transition: .immediate)
        view.layout()
        return (view, window)
    }

    private func elements(of root: Any) -> [Element] {
        var result: [Element] = []
        func visit(_ node: Any, depth: Int) {
            guard depth < 40, let element = node as? NSAccessibilityProtocol else { return }
            let object = node as AnyObject
            let isElement = object.isAccessibilityElement?() ?? false
            if isElement, let role = object.accessibilityRole?() {
                let label = object.accessibilityLabel?() ?? ""
                let value = (object.accessibilityValue?() as Any?).flatMap { "\($0 ?? "")" } ?? ""
                result.append(Element(role: role, label: label, value: value))
            }
            _ = element
            for child in object.accessibilityChildren?() ?? [] {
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

    func testIncomingCallReadsCallerAndOffersAcceptAndDecline() {
        let (view, window) = makeScreen(makeExternal(.ringing))
        let tree = elements(of: view)
        assertEveryControlIsNamed(tree)
        let buttons = buttonLabels(tree)
        XCTAssertTrue(buttons.contains(strings().voiceOverCommonAccept), "\(buttons)")
        XCTAssertTrue(buttons.contains(strings().voiceOverCommonDecline), "\(buttons)")
        XCTAssertTrue(buttons.contains(strings().voiceOverCommonMute), "\(buttons)")
        XCTAssertFalse(buttons.contains(strings().voiceOverCommonEndCall), "\(buttons)")
        XCTAssertTrue(tree.contains { ($0.label + $0.value).contains("Alice") }, "caller name not read")
        _ = window
    }

    func testOutgoingCallOffersEndCallNotDecline() {
        let (view, window) = makeScreen(makeExternal(.requesting(ringing: true)))
        let tree = elements(of: view)
        assertEveryControlIsNamed(tree)
        let buttons = buttonLabels(tree)
        XCTAssertTrue(buttons.contains(strings().voiceOverCommonEndCall), "\(buttons)")
        XCTAssertFalse(buttons.contains(strings().voiceOverCommonDecline), "\(buttons)")
        _ = window
    }

    func testActiveCallReadsCameraScreenAndMuteState() {
        let (view, window) = makeScreen(makeExternal(.active(startTime: startedSecondsAgo(65), reception: 4, emoji: "😀🐶🚗🍎"), videoState: .inactive(true), isMuted: true))
        let tree = elements(of: view)
        assertEveryControlIsNamed(tree)
        let buttons = buttonLabels(tree)
        XCTAssertTrue(buttons.contains(strings().voiceOverCommonUnmute), "\(buttons)")
        let camera = tree.first { $0.label == strings().voiceOverCommonCamera }
        XCTAssertEqual(camera?.value, strings().voiceOverCommonOff)
        let screen = tree.first { $0.label == strings().voiceOverCommonShareScreen }
        XCTAssertEqual(screen?.value, strings().voiceOverCommonOff)
        _ = window
    }

    func testCaptionWrapsWithPaddingAboveTheMuteNotice() throws {
        let state = makeExternal(.active(startTime: startedSecondsAgo(10), reception: 4, emoji: ""), isMuted: true)
        let (view, window) = makeScreen(state, size: CGSize(width: 720, height: 560))
        let phrase = "Alice: This is a test of live captions on a call with the microphone muted. The full sentence should wrap onto a second line."
        view.setCaptionText(phrase)
        view.layout()

        let card = try XCTUnwrap(view.subviews.compactMap { $0 as? CallCaptionView }.first)
        let notice = try XCTUnwrap(view.subviews.compactMap { $0 as? PeerCallTooltipStatusView }.first)
        XCTAssertFalse(card.isHidden)
        XCTAssertGreaterThan(card.frame.height, 44)
        XCTAssertLessThan(card.frame.maxY, notice.frame.minY)
        XCTAssertTrue(elements(of: view).contains { ($0.label + $0.value).contains(phrase) })

        let scale = 2
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(card.bounds.width) * scale,
            pixelsHigh: Int(card.bounds.height) * scale,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap)?.cgContext)
        context.clear(CGRect(x: 0, y: 0, width: bitmap.pixelsWide, height: bitmap.pixelsHigh))
        context.translateBy(x: 0, y: CGFloat(bitmap.pixelsHigh))
        context.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        card.draw(try XCTUnwrap(card.layer), in: context)
        context.flush()
        let textRows = (0 ..< bitmap.pixelsHigh).filter { y in
            (0 ..< bitmap.pixelsWide).contains { x in
                let alpha = bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0
                return alpha > 0.85
            }
        }
        let topPadding = try XCTUnwrap(textRows.first)
        let bottomPadding = bitmap.pixelsHigh - 1 - (try XCTUnwrap(textRows.last))
        XCTAssertGreaterThan(min(topPadding, bottomPadding), 4)
        XCTAssertLessThanOrEqual(abs(topPadding - bottomPadding), 3)

        view.setCaptionText(String(repeating: phrase + " ", count: 5) + "The newest words stay visible.")
        view.layout()
        let latest = try XCTUnwrap(card.accessibilityValue() as? String)
        XCTAssertTrue(latest.hasSuffix("The newest words stay visible."))
        XCTAssertFalse(latest.contains("…"))
        XCTAssertLessThan(card.frame.maxY, notice.frame.minY)

        view.setCaptionText("")
        view.layout()
        XCTAssertTrue(card.isHidden)
        _ = window
    }

    func testEndedCallOffersRedial() {
        let (view, window) = makeScreen(makeExternal(.terminated(.ended(.busy))))
        let tree = elements(of: view)
        assertEveryControlIsNamed(tree)
        XCTAssertTrue(buttonLabels(tree).contains(PeerCallActionType.redial.title), "\(buttonLabels(tree))")
        _ = window
    }

    func testRevealedEncryptionKeyIsNamed() {
        let (view, window) = makeScreen(makeExternal(.active(startTime: startedSecondsAgo(5), reception: 4, emoji: "😀🐶🚗🍎")), secretKey: .revealed)
        assertEveryControlIsNamed(elements(of: view))
        _ = window
    }
}
