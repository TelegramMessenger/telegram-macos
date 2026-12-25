import Colors
import Foundation
import FoundationUtils
import InlineStickerLayer
import InputView
import LoomCore
import PlatformServices
import XCTest
@testable import ChatUI

func skipUnlessInvisibleTextHasNoWidth() throws {
    let text = NSAttributedString.initialize(string: "\u{200B}\u{3164}\u{FEFF}", color: .black, font: .normal(.text))
    try XCTSkipUnless(TelegramTextLayout(text, width: 260).size.width == 0, "Loom gives U+200B, U+3164 or U+FEFF a width off the Mac (Loom: invisible-text-has-no-width)")
}
