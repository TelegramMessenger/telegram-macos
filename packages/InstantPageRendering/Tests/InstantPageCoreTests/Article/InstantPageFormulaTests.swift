import TelegramCore
import XCTest
@testable import InstantPageCore

private final class SampleFormula: EngineCustomMedia, InstantPageFormula {
    let id: EngineMedia.Id? = nil
    let peerIds: [EnginePeer.Id] = []
    let latex: String

    init(latex: String) {
        self.latex = latex
    }

    init(decoder: EnginePostboxDecoder) {
        self.latex = decoder.decodeStringForKey("latex", orElse: "")
    }

    func encode(_ encoder: EnginePostboxEncoder) {
        encoder.encodeString(latex, forKey: "latex")
    }

    func isEqual(to other: EngineRawMedia) -> Bool {
        self === other as AnyObject
    }

    func isSemanticallyEqual(to other: EngineRawMedia) -> Bool {
        isEqual(to: other)
    }
}

final class InstantPageFormulaTests: XCTestCase {
    func testLatexIsReadOnlyFromFormulas() {
        XCTAssertEqual(instantPageFormulaLatex(in: .custom(SampleFormula(latex: "x^2"))), "x^2")
        XCTAssertEqual(instantPageFormulaLatex(in: .custom(SampleFormula(latex: ""))), "")
        XCTAssertNil(instantPageFormulaLatex(in: .image(TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []))))
        XCTAssertNil(instantPageFormulaLatex(in: nil))
    }
}
