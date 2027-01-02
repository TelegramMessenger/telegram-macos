import XCTest
@testable import FeatureScreensUI

final class PasscodeStrengthEstimateTests: XCTestCase {
    func testEmptyPasscodeHasNoStrength() {
        XCTAssertEqual(PasscodeStrengthEstimator.level(""), 0)
    }

    func testRepeatedAndSequentialCharactersAreWeak() {
        for passcode in ["111111", "aaaaaa", "abcdef", "123456"] {
            XCTAssertEqual(PasscodeStrengthEstimator.level(passcode), 1, passcode)
        }
    }

    func testCommonWordsAndSubstitutionsStayWeak() {
        for passcode in ["password", "p@ssw0rd", "пароль", "iloveyou2024"] {
            XCTAssertEqual(PasscodeStrengthEstimator.level(passcode), 1, passcode)
        }
    }

    func testKeyboardAndCyrillicSequencesAreWeak() {
        for passcode in ["qwerty", "zxcvbn", "йцукен"] {
            XCTAssertEqual(PasscodeStrengthEstimator.level(passcode), 1, passcode)
        }
    }

    func testDatesAndMixedSimplePatternsAreWeak() {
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
        for passcode in ["Tr9$kla", "N7v%zqwx", "RedSun42!"] {
            XCTAssertEqual(PasscodeStrengthEstimator.level(passcode), 2, passcode)
        }
    }

    func testLongOrHighEntropyPasscodesAreStrong() {
        for passcode in ["Aa1!Bb2@Cc3#", "X7$kQ9#zL2^mV4&p", "correct horse battery staple"] {
            XCTAssertEqual(PasscodeStrengthEstimator.level(passcode), 3, passcode)
        }
    }
}
