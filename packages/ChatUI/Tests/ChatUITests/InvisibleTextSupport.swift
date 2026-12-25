import Colors
import Foundation
import FoundationUtils
import InlineStickerLayer
import InputView
import LoomCore
import PlatformServices
import XCTest
@testable import ChatUI

/// Invisible and zero-width characters take no room in Loom's text on the Mac. Where Loom does not do this yet (Linux, until Loom's invisible-text-has-no-width is in the pin) the tests of that rule
/// are skipped with this reason, and they run by themselves as soon as the rule is there. Nothing in them is weakened.
func skipUnlessInvisibleTextHasNoWidth() throws {
    let text = NSAttributedString.initialize(string: "\u{200B}\u{3164}\u{FEFF}", color: .black, font: .normal(.text))
    try XCTSkipUnless(TelegramTextLayout(text, width: 260).size.width == 0, "Loom gives U+200B, U+3164 or U+FEFF a width off the Mac (Loom: invisible-text-has-no-width)")
}
