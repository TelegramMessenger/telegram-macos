import XCTest
@testable import FeatureScreensUI

final class PasscodeStrengthEstimateTests: XCTestCase {
    private func assertBits(_ expected: Double, _ passcode: String, accuracy: Double = 0.000001, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(PasscodeStrengthEstimator.bits(passcode), expected, accuracy: accuracy, file: file, line: line)
    }

    func testEmptyPasscodeHasNoStrength() {
        assertBits(0, "")
        XCTAssertEqual(PasscodeStrengthEstimator.level(""), 0)
    }

    func testRepeatedAndSequentialCharactersAreWeak() {
        assertBits(5.906890595608518, "111111")
        assertBits(7.285402218862248, "aaaaaa")
        assertBits(7.285402218862248, "abcdef")
        assertBits(5.906890595608518, "123456")
        for passcode in ["111111", "aaaaaa", "abcdef", "123456"] {
            XCTAssertEqual(PasscodeStrengthEstimator.level(passcode), 1, passcode)
        }
    }

    func testCommonWordsAndSubstitutionsStayWeak() {
        assertBits(6.491853096329675, "password")
        assertBits(8.491853096329674, "p@ssw0rd")
        assertBits(6.491853096329675, "пароль")
        assertBits(14.1357092861044, "iloveyou2024")
        for passcode in ["password", "p@ssw0rd", "пароль", "iloveyou2024"] {
            XCTAssertEqual(PasscodeStrengthEstimator.level(passcode), 1, passcode)
        }
    }

    func testKeyboardAndCyrillicSequencesAreWeak() {
        assertBits(5.906890595608518, "qwerty")
        assertBits(5.39231742277876, "zxcvbn")
        assertBits(6.169925001442312, "йцукен")
        for passcode in ["qwerty", "zxcvbn", "йцукен"] {
            XCTAssertEqual(PasscodeStrengthEstimator.level(passcode), 1, passcode)
        }
    }

    func testDatesAndMixedSimplePatternsAreWeak() {
        assertBits(7.643856189774724, "2024")
        assertBits(18.477695033333013, "abcABC123")
        assertBits(13.1357092861044, "telegram42")
        XCTAssertEqual(PasscodeStrengthEstimator.level("2024"), 1)
        XCTAssertEqual(PasscodeStrengthEstimator.level("abcABC123"), 1)
        XCTAssertEqual(PasscodeStrengthEstimator.level("telegram42"), 1)
    }

    func testNumericCodesOfUpToEightDigitsAreWeak() {
        for passcode in ["7", "4829", "482915", "7391642", "73916428"] {
            XCTAssertEqual(PasscodeStrengthEstimator.level(passcode), 1, passcode)
        }
    }

    func testUncorrelatedShortPasscodesAreMedium() {
        assertBits(32.868520804951274, "Tr9$kla")
        assertBits(37.568960523092365, "N7v%zqwx")
        assertBits(41.890888617979726, "RedSun42!")
        for passcode in ["Tr9$kla", "N7v%zqwx", "RedSun42!"] {
            XCTAssertEqual(PasscodeStrengthEstimator.level(passcode), 2, passcode)
        }
    }

    func testLongOrHighEntropyPasscodesAreStrong() {
        assertBits(56.30160495158399, "Aa1!Bb2@Cc3#")
        assertBits(75.068806602112, "X7$kQ9#zL2^mV4&p")
        assertBits(132.64417531160274, "correct horse battery staple")
        for passcode in ["Aa1!Bb2@Cc3#", "X7$kQ9#zL2^mV4&p", "correct horse battery staple"] {
            XCTAssertEqual(PasscodeStrengthEstimator.level(passcode), 3, passcode)
        }
    }

    func testAddingCorrelatedCharactersImprovesStrengthLessThanIndependentCharacters() {
        let base = PasscodeStrengthEstimator.bits("qwerty")
        let repeated = PasscodeStrengthEstimator.bits("qwertyqwerty")
        let independent = PasscodeStrengthEstimator.bits("qwertyM9xvtq")
        XCTAssertLessThan(repeated - base, independent - base)
    }
}
