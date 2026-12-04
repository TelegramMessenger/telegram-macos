import LoomCore
import SwiftSignalKit

public typealias EditImageDrawTouch = Int
public typealias EditImageCanvasEntity = Int

final class EditImageFixtureSession {
    let editState: Atomic<EditedImageData>
    var settings = EditControllerSettings.plain
    var didApplyInitialSettings = false
    var elementsHidden = false
    var canCutOut = false
    var doneString: String?
    var isExporting = false
    var stateListener: ((Value) -> Void)?

    init(_ data: EditedImageData) {
        editState = Atomic(value: data)
    }
}
