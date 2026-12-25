import Postbox
import TelegramCore
import XCTest
@testable import InstantPageCore

private final class SampleFormula: Media, InstantPageFormula {
    let id: MediaId? = nil
    let peerIds: [PeerId] = []
    let latex: String

    init(latex: String) {
        self.latex = latex
    }

    init(decoder: PostboxDecoder) {
        self.latex = decoder.decodeStringForKey("latex", orElse: "")
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeString(latex, forKey: "latex")
    }

    func isEqual(to other: Media) -> Bool {
        self === other as AnyObject
    }

    func isSemanticallyEqual(to other: Media) -> Bool {
        isEqual(to: other)
    }
}

final class InstantPageFormulaTests: XCTestCase {
    func testLatexIsReadOnlyFromFormulas() {
        XCTAssertEqual(instantPageFormulaLatex(in: SampleFormula(latex: "x^2")), "x^2")
        XCTAssertEqual(instantPageFormulaLatex(in: SampleFormula(latex: "")), "")
        XCTAssertNil(instantPageFormulaLatex(in: TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])))
        XCTAssertNil(instantPageFormulaLatex(in: nil))
    }
}
