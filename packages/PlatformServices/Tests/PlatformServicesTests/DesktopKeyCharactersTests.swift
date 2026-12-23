import Foundation
import PlatformServices
import XCTest

final class DesktopKeyCharactersTests: XCTestCase {
    private class Host: DesktopInputHost {
        let currentEvent: DesktopInputEvent? = nil
        let mouseLocation = CGPoint.zero
        let pressedMouseButtons = 0
        let keyboardLanguages: [String] = []
        let keyboardLanguage: String? = nil
        let keyboardSelectionDidChange = Notification.Name("DesktopKeyCharactersTests.selection")
        let idleTime: TimeInterval = 0
        func postEvent(_ event: DesktopInputEvent, atStart: Bool) {}
    }

    private final class LayoutHost: Host, DesktopKeyLayoutHost {
        var keyLayouts: [DesktopKeyLayout]
        init(_ keyLayouts: [DesktopKeyLayout]) { self.keyLayouts = keyLayouts }
    }

    private static func layout(_ upper: String, _ middle: String, _ lower: String, extra: [UInt16: String] = [:]) -> DesktopKeyLayout {
        var characters = extra
        for (first, row) in [(16, upper), (30, middle), (44, lower)] as [(UInt16, String)] {
            for (offset, character) in row.enumerated() { characters[first + UInt16(offset)] = String(character) }
        }
        return DesktopKeyLayout { characters[$0] }
    }

    private let russian = DesktopKeyCharactersTests.layout("йцукенгшщзхъ", "фывапролджэ", "ячсмитьбю.")
    private let french = DesktopKeyCharactersTests.layout("azertyuiop", "qsdfghjklmù", "wxcvbn,;:!", extra: [2: "&", 26: ""])
    private let german = DesktopKeyCharactersTests.layout("qwertzuiopü+", "asdfghjklöä", "yxcvbnm,.-")

    private func character(_ keyCode: UInt16, _ layouts: [DesktopKeyLayout]) -> String? {
        DesktopInput(host: LayoutHost(layouts)).latinCharacter(forKeyCode: keyCode)
    }

    func testKeysAreNamedByTheActiveLatinLayout() {
        XCTAssertEqual([12, 13, 0, 46, 18].map { character($0, [french, german]) }, ["a", "z", "q", ",", "&"])
        XCTAssertEqual([16, 6, 41].map { character($0, [german, french]) }, ["z", "y", "ö"])
    }

    func testAnotherScriptFallsBackToTheNextLatinLayout() {
        XCTAssertEqual(character(12, [russian, french]), "a")
        XCTAssertEqual(character(1, [russian, german]), "s")
    }

    func testWithoutALatinLayoutKeysHaveTheirUSNames() {
        for input in [DesktopInput(host: Host()), DesktopInput(host: LayoutHost([])), DesktopInput(host: LayoutHost([russian]))] {
            XCTAssertEqual([0, 6, 12, 29, 41, 42, 50].map { input.latinCharacter(forKeyCode: $0) }, ["a", "z", "q", "0", ";", "\\", "`"])
        }
    }

    func testKeypadDoesNotDependOnTheLayout() {
        for layouts in [[], [french]] {
            XCTAssertEqual([82, 83, 91, 92, 65, 67, 69, 75, 78, 81].map { character($0, layouts) }, ["0", "1", "8", "9", ".", "*", "+", "/", "-", "="])
        }
    }

    func testKeysThatTypeNothingHaveNoCharacter() {
        for code: UInt16 in [36, 48, 49, 51, 53, 54, 55, 63, 76, 122, 128, .max] { XCTAssertNil(character(code, [german]), "\(code)") }
        XCTAssertNil(character(33, [french]))
        for text in ["\u{1b}", " ", "\n", "ab"] {
            XCTAssertNil(character(18, [Self.layout("qwertyuiop", "asdfghjkl", "zxcvbnm", extra: [2: text])]))
        }
    }

    func testLayoutChangesAreSeen() {
        let host = LayoutHost([german])
        let input = DesktopInput(host: host)
        XCTAssertEqual(input.latinCharacter(forKeyCode: 16), "z")
        host.keyLayouts = [french, german]
        XCTAssertEqual(input.latinCharacter(forKeyCode: 16), "y")
    }
}
