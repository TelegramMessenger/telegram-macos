import CaptionText
import LoomCore

let clusterRuler = LoomCaptionRuler(
    offset: { $0.caret(at: $1).primary }, index: { $0.character(at: $1) },
    pen: { $0.pen(flush: $1, width: $2) }, tail: { $0.metrics.descent - $0.metrics.leading }
)
