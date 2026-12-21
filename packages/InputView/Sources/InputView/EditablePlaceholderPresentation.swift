import CoreGraphics
import Foundation
import LoomCore
import QuartzCore

final class EditablePlaceholderPresentation {
    struct Motion {
        let slide: CGFloat
        let duration: Double
        let fade: CAMediaTimingFunctionName
        let position: CAMediaTimingFunctionName
    }

    struct Visibility {
        let showsPlaceholder: Bool
        let motion: Motion?
    }

    static let document = EditableLoom.document("input.editable.placeholder")
    private let runtime: LoomRuntime

    init?() {
        guard let document = Self.document else { return nil }
        runtime = LoomRuntime(document: document, trust: .app)
    }

    func visibility(hasPlaceholder: Bool, textLength: Int, mounted: Bool, animated: Bool, rightToLeft: Bool, immediate: Bool = false) -> Visibility? {
        runtime.handle("content", [.bool(hasPlaceholder), .int(textLength), .bool(mounted), .bool(animated), .bool(rightToLeft), .bool(immediate)])
        guard case let .record(presentation)? = runtime.value(of: "presentation") else { return nil }
        let motion: Motion?
        if case let .record(values)? = presentation["motion"],
           let slide = values["slide"]?.asFiniteDouble, let duration = values["duration"]?.asFiniteDouble,
           let fade = values["fade"]?.asString, let position = values["position"]?.asString {
            motion = Motion(slide: CGFloat(slide), duration: duration,
                            fade: CAMediaTimingFunctionName(rawValue: fade), position: CAMediaTimingFunctionName(rawValue: position))
        } else {
            motion = nil
        }
        return Visibility(showsPlaceholder: presentation["visible"]?.isTruthy == true, motion: motion)
    }

    func origin(viewport: CGSize, documentHeight: CGFloat, textSize: CGSize, lineLimit: Int32, rightToLeft: Bool, caret: Bool) -> CGPoint? {
        runtime.handle("place", [.double(Double(viewport.width)), .double(Double(viewport.height)), .double(Double(documentHeight)),
                                 .double(Double(textSize.width)), .double(Double(textSize.height)), .int(Int(lineLimit)), .bool(rightToLeft), .bool(caret)])
        guard case let .record(position)? = runtime.value(of: "position"),
              let x = position["x"]?.asFiniteDouble, let y = position["y"]?.asFiniteDouble else { return nil }
        return CGPoint(x: x, y: y)
    }
}
