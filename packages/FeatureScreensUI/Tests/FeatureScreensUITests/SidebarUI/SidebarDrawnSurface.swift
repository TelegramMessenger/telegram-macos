import Foundation
import LoomApp; import LoomCore
import LoomUI
import XCTest

#if os(macOS)
extension XCTestCase {
    func drawSidebarPictures() {}
}
#else
extension XCTestCase {
    func drawSidebarPictures() {
        LoomView.makeSurface = { SidebarDrawnSurface($0) }
        addTeardownBlock { LoomView.makeSurface = nil }
    }
}

private final class SidebarDrawnSurface: LoomViewSurface {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            CGSize(width: min(maxWidth, CGFloat(element.textRuns.string.utf16.count) * 6), height: 14)
        }
        func imageSize(_ element: Element) -> CGSize { CGSize(width: 36, height: 30) }
    }

    let session: LoomLayoutSession
    var inputCaptureHint: String?
    private var theme: LoomTheme

    init(_ request: LoomViewSurfaceRequest) {
        theme = request.context.theme
        session = LoomLayoutSession(document: request.document, state: request.state, measurer: Measurer(), environment: request.environment,
                                    libraries: request.context.libraries, trust: request.trust)
    }

    func wear(_ theme: LoomTheme) { self.theme = theme }

    func picture(in area: CGRect, scale: CGFloat) -> LoomPixelImage? {
        guard let color = theme.colorOrNil(.token("accent")) else { return nil }
        var drawing = LoomPictureDrawing(size: area.size, scale: scale)
        drawing.fill(CGRect(origin: .zero, size: area.size), color)
        return drawing.image()
    }
}
#endif
