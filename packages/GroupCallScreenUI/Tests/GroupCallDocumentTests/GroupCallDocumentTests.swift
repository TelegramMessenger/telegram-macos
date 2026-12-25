import Foundation
import LoomDocumentTesting
import XCTest

final class GroupCallDocumentTests: XCTestCase {
    private static let screens = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/GroupCallScreenUI/Loom")

    private static let needAWindow: Set<String> = [
        "voice calls render the title, buttons, invitation, and active and inactive participants",
        "an organizer can open participant actions and invite a peer from the keyboard",
        "Tab leaves a participant without stopping on the button that opens the same menu",
        "the minimum-width video call renders both paused media states and its five action targets",
        "the minimum-width video call renders Message and opens the composer when comments are enabled",
        "a connecting camera and screen share beep while the mic stays disabled",
        "fullscreen video shows its sidebar, speaker shortcut, and presentation controls",
        "Tab skips the hidden Back and Pin buttons on a video",
        "fullscreen controls auto-hide without removing the title or sidebar toggle",
        "pointer activity restarts the idle timer and only key-window motion reveals hidden playback controls",
        "hovering keeps the bar visible and a menu reveals it even when the pointer leaves the video",
        "fullscreen camera coaching keeps the hidden control bar visible until dismissal",
        "a stream waiting for its first frame displays a centered spinner",
        "a stream timeout shows the error alongside the spinner",
        "a playing stream fills the window and opens comments from the left action",
        "a voice conference places its encryption key above participants and invitation actions below them",
        "a fullscreen conference places the compact key in the sidebar",
        "a fullscreen conference moves its key into the video when the sidebar is hidden",
        "floating comments stay above the caption band and the controls",
        "narrow composer places the native editor, action buttons and reactions on their legacy frames",
        "wide composer centers above video controls and reserves space for participants",
        "composer stays centered on the call panel at the sidebar threshold",
        "a sent reaction flies once to the next outgoing message with its file and then lands",
        "the conference key card is as wide as the legacy NSAttributedString size of its title",
        "the caption shows two lines at most: the first speaker's newest lines, then the next speaker's",
        "a single caption line takes the short panel",
        "scrolling the people asks for the next page, opening the call does not",
        "seven reactions frame the strip at the old 8 x 40 + 20 by 60 at the slot origin",
        "the image atlas uses the original offset, pulse endpoints and frame dimensions",
    ]

    private func play(_ screen: String) throws {
        let outcome = try LoomDocumentTesting.play(screen, in: Self.screens, skipping: Self.needAWindow)
        XCTAssertGreaterThan(outcome.count, 0)
        XCTAssertEqual(outcome.failures, [])
    }

    func testTheCallScreenKeepsItsRules() throws { try play("calls.groupcall") }
    func testTheNoticesKeepTheirRules() throws { try play("calls.groupcall.notices") }
    func testTheStatusItemKeepsItsRules() throws { try play("calls.groupcall.statusbar") }
    func testTheSettingsKeepTheirRules() throws { try play("calls.groupsettings") }
    func testTheStreamSetupKeepsItsRules() throws { try play("calls.rtmpstart") }
}
