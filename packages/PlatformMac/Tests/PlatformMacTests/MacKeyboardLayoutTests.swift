import XCTest
@testable import PlatformMac

final class MacKeyboardLayoutTests: XCTestCase {
    private let input: PlatformInput = MacApplication()

    func testKeypadKeysHaveTheSameCharacterInEveryLatinLayout() {
        let keypad: [UInt16: String] = [
            82: "0", 83: "1", 84: "2", 85: "3", 86: "4", 87: "5", 88: "6", 89: "7", 91: "8", 92: "9",
            67: "*", 69: "+", 75: "/", 78: "-", 81: "=",
        ]
        for (code, character) in keypad {
            XCTAssertEqual(input.latinCharacter(forKeyCode: code), character, "\(code)")
        }
    }

    func testLetterKeysStayLatinWhileAnotherScriptIsActive() {
        for code: UInt16 in [1, 2, 4, 17, 35, 37, 38, 40, 45, 46] {
            XCTAssertEqual(input.latinCharacter(forKeyCode: code)?.allSatisfy { $0.isASCII }, true, "\(code)")
        }
    }

    func testTypingLanguagesAreAmongTheKeyboardLanguages() {
        XCTAssertTrue(Set(input.typingLanguages).isSubset(of: Set(input.keyboardLanguages)))
    }

    func testKeysThatTypeNothingHaveNoCharacter() {
        for code: UInt16 in [54, 63, 128, .max] {
            XCTAssertNil(input.latinCharacter(forKeyCode: code), "\(code)")
        }
    }
}
