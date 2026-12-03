import Foundation
import XCTest

private enum MenuKey {
    case cmdr
}

private enum MenuState {
    case on
}

private final class ContextMenuItem {
    let title: String
    let handler: () -> Void
    var submenu: ContextMenu?

    init(_ title: String, handler: @escaping () -> Void = {}, keyEquivalent: MenuKey? = nil, state: MenuState? = nil) {
        self.title = title
        self.handler = handler
    }
}

private final class ContextMenu {
    var items: [ContextMenuItem] = []
    func addItem(_ item: ContextMenuItem) { items.append(item) }
}

private enum ChatDictationPunctuation {
    static var automatic = true
}

private enum ChatDictationShortcut {
    static func menuItem() -> ContextMenuItem { ContextMenuItem("Shortcut") }
}

private struct MenuStrings {
    let chatVoiceTranscriptionAutomaticPunctuation = "Punctuation"
    let chatInputDictationStart = "Start Dictation"
    func chatVoiceTranscriptionLanguage(_ language: String) -> String { "Language: " + language }
}

private func strings() -> MenuStrings { MenuStrings() }

private final class MenuChat {
    struct Presentation {
        var recordingState: Bool?
    }
    struct PeerId {
        let namespace: Int
    }
    init(namespace: Int = 0) {
        self.peerId = PeerId(namespace: namespace)
    }
    let peerId: PeerId
    var presentation = Presentation()
    private(set) var starts = 0
    func startDictation() { starts += 1 }
}

private final class DictationMenuHarness {
    static var isLiveDictationSupported = true
    let chatInteraction: MenuChat? = MenuChat()
    var isActive = false
    func languageSubmenu() -> (ContextMenu, String)? { (ContextMenu(), "English") }

    __LANGUAGE_MENU__
}

private enum Namespaces {
    enum Peer {
        static let SecretChat = 1
    }
}

private func permitsVoicePreupload(dictate: Bool, namespace: Int) -> Bool {
    let chatInteraction = MenuChat(namespace: namespace)
    return __VOICE_PREUPLOAD__
}

__PCM_DECIMATOR__

final class DictationLanguageMenusTests: XCTestCase {
    func testIdleLiveMenuStartsDictationAndOffersTheShortcut() throws {
        let harness = DictationMenuHarness()
        let menu = try XCTUnwrap(harness.languageMenu())
        XCTAssertEqual(menu.items.map(\.title), ["Start Dictation", "Shortcut"])
        menu.items.first?.handler()
        XCTAssertEqual(harness.chatInteraction?.starts, 1)
    }

    func testActiveLiveMenuDoesNotOfferSystemLanguageOrPunctuation() throws {
        let harness = DictationMenuHarness()
        harness.isActive = true
        let menu = try XCTUnwrap(harness.languageMenu())
        XCTAssertEqual(menu.items.map(\.title), ["Shortcut"])
    }

    func testRecordedMenuOffersOnlyLanguageAndPunctuation() throws {
        let harness = DictationMenuHarness()
        let initial = ChatDictationPunctuation.automatic
        defer { ChatDictationPunctuation.automatic = initial }
        let menu = try XCTUnwrap(harness.languageMenu(recordedAudio: true))
        XCTAssertEqual(menu.items.map(\.title), ["Language: English", "Punctuation"])
        XCTAssertNotNil(menu.items.first?.submenu)
        menu.items.last?.handler()
        XCTAssertEqual(ChatDictationPunctuation.automatic, !initial)
    }

    func testFreshDictationAndSecretRecordingsDoNotPreupload() {
        XCTAssertFalse(permitsVoicePreupload(dictate: true, namespace: 0))
        XCTAssertFalse(permitsVoicePreupload(dictate: true, namespace: Namespaces.Peer.SecretChat))
        XCTAssertFalse(permitsVoicePreupload(dictate: false, namespace: Namespaces.Peer.SecretChat))
        XCTAssertTrue(permitsVoicePreupload(dictate: false, namespace: 0))
    }

    func testPCMDecimationPreservesIncompleteGroupsAcrossPackets() {
        var decimator = ChatDictationPCMDecimator()
        var received: [Float] = []
        for packet in [[Int16(32_767), 0], [-32_767, -16_384, 0], [16_384, 8_192, 8_192, 8_192], [1]] {
            packet.withUnsafeBufferPointer { buffer in
                decimator.append(buffer) { received.append($0) }
            }
        }
        XCTAssertEqual(received, [0, 0, 0.25])
    }
}
