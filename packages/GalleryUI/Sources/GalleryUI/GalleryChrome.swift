import Foundation
import InputDataUI
import LoomCore

struct GalleryChrome {
    let fields: LoomRecord

    init(tokens: Value = LoomSkinHost.chatTokens) {
        let id = "gallery.chrome"
        let evaluator = LoomDocumentEvaluator(id: id, document: try? LoomScreenSource.bundled(id: id, bundle: .module).bundledDocument(), trust: .app)
        if case let .record(result)? = evaluator.value("measure", [tokens], slot: "chrome") {
            fields = result
        } else {
            fields = [:]
        }
    }

    var height: CGFloat { CGFloat(fields["height"]?.asFiniteDouble ?? 0) }
    var bottom: CGFloat { CGFloat(fields["bottom"]?.asFiniteDouble ?? 0) }
    var fade: Double { fields["fade"]?.asFiniteDouble ?? 0 }
    var white: CGFloat { CGFloat(fields["white"]?.asFiniteDouble ?? 0) }
    var alpha: CGFloat { CGFloat(fields["alpha"]?.asFiniteDouble ?? 0) }
}
