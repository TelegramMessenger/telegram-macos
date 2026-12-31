import Foundation
import LoomApp; import LoomCore
import LoomUI
import XCTest

func makeChatTestImage(_ size: CGSize, gray: CGFloat? = nil, alpha: CGFloat = 1) throws -> LoomPixelImage {
    var drawing = LoomPictureDrawing(size: size)
    if let gray { drawing.fill(CGRect(origin: .zero, size: size), LoomColor(red: gray, green: gray, blue: gray, alpha: alpha)) }
    return try XCTUnwrap(drawing.image())
}
