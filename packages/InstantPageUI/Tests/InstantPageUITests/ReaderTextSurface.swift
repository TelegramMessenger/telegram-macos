import Foundation
@testable import LoomCore
import LoomUI
import XCTest

#if os(macOS)
extension XCTestCase {
    func layOutReaderText() {}
}
#else
extension XCTestCase {
    func layOutReaderText() {
        LoomView.makeSurface = { ReaderTextSurface($0) }
        addTeardownBlock { LoomView.makeSurface = nil }
    }
}

private final class ReaderTextSurface: LoomViewSurface {
    private final class Lines {
        let text: String, perLine: Int
        init(_ text: String, perLine: Int) { (self.text, self.perLine) = (text, perLine) }
    }

    private final class Measurer: TextMeasurer {
        var measuresMedia: LoomNativeControlMeasure?

        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            let text = element.textRuns.string, count = text.utf16.count
            let perLine = max(1, Int(min(maxWidth, 100_000) / glyph.width))
            element.textLayout = Lines(text, perLine: perLine)
            return CGSize(width: CGFloat(min(count, perLine)) * glyph.width, height: CGFloat(max(1, (count + perLine - 1) / perLine)) * glyph.height)
        }

        func imageSize(_ element: Element) -> CGSize { .zero }
        func measureControl(_ element: Element, maxWidth: CGFloat) -> CGSize? { element.kind == .media ? measuresMedia?(element, maxWidth) : nil }
    }

    private static let glyph = CGSize(width: 6, height: 16)

    let session: LoomLayoutSession
    var inputCaptureHint: String?
    private let measurer = Measurer()

    var measuresMedia: LoomNativeControlMeasure? {
        get { measurer.measuresMedia }
        set { measurer.measuresMedia = newValue }
    }

    init(_ request: LoomViewSurfaceRequest) {
        let libraries = LoomLibraries().merged(with: request.context.libraries)
        libraries.implementAction("scroll.to") { arguments, call in
            guard let view = call.origin as? LoomView, let request = LoomScrollRequest.parseScrollTo(arguments) else { return }
            Self.perform(request, in: view)
        }
        session = LoomLayoutSession(document: request.document, state: request.state, measurer: measurer, environment: request.environment,
                                    libraries: libraries, trust: request.trust, visibleRowsOnly: request.context.virtualizesLists)
    }

    private static func perform(_ request: LoomScrollRequest, in view: LoomView) {
        view.updateNow()
        for _ in 0 ..< 3 {
            guard request.resolveTarget(in: view.runtime, find: { view.element(id: $0) }, onRealized: { _ in view.updateNow() }) != nil else { return }
            view.updateNow()
            guard let end = request.destination(in: view.runtime) else { return }
            view.scroll(end.scroll, toOffset: end.offset, animated: false)
            view.updateNow()
        }
    }

    func wear(_ theme: LoomTheme) {}
    func textMeasurer(_ theme: LoomTheme) -> TextMeasurer? { Measurer() }

    func placedText(_ element: Element, revealed: Bool, by measurer: TextMeasurer) -> LoomShownText? {
        guard let lines = element.textLayout as? Lines else { return nil }
        let glyph = Self.glyph
        return LoomShownText(string: lines.text, glyphs: (0 ..< lines.text.utf16.count).map {
            let line = $0 / lines.perLine, origin = CGPoint(x: CGFloat($0 % lines.perLine) * glyph.width, y: CGFloat(line) * glyph.height)
            return LoomShownText.Glyph(range: NSRange(location: $0, length: 1), rect: CGRect(origin: origin, size: glyph), line: line)
        })
    }
}
#endif
