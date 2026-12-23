import Foundation
import LoomCore
import LoomTelegram
import LoomUI

protocol DocumentFacts: LoomEncodableRecord, Equatable {
    static var document: Document { get }
}

struct DocumentFrame: LoomEncodableRecord, Equatable {
    let x: CGFloat
    let y: CGFloat
    let width: CGFloat
    let height: CGFloat

    init(_ rect: CGRect) {
        x = rect.minX
        y = rect.minY
        width = rect.width
        height = rect.height
    }
}

struct DocumentCaret: DocumentFacts {
    static let document = RichEditorLoom.requiredDocument("rich.editor.caret")

    let frame: DocumentFrame
    let anchor: Int
    let head: Int
    let focused: Bool
    let tableSelected: Bool
    let beat: Int
}

struct DocumentMarkedText: DocumentFacts {
    static let document = RichEditorLoom.requiredDocument("rich.editor.marked-text")

    let segments: [DocumentFrame]
    let viewport: DocumentFrame
}

final class DocumentInk<Facts: DocumentFacts> {
    private let ink = LoomContextInk(document: Facts.document)
    private var prepared: (facts: Facts, size: CGSize, theme: Int)?

    var paint: LoomContextPaint { .prepared(ink) }

    @discardableResult
    func prepare(_ facts: Facts, size: CGSize, theme: LoomTheme) -> LoomContextPaint {
        if prepared?.facts != facts || prepared?.size != size || prepared?.theme != theme.identity {
            prepared = (facts, size, theme.identity)
            ink.prepare(state: ["facts": facts.loomValue], size: size, theme: theme)
        }
        return paint
    }

    func frame(of id: String) -> CGRect? { ink.geometry(of: id)?.frame }
}
