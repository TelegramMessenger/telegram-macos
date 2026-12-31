import Foundation
import LoomApp; import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramTheme

enum EditImageCanvasBadgeStyle: Codable {
    case white
    case black
    case transparent
    case custom

    func next(customColor: EditImageCanvasColor?) -> Self {
        switch self {
        case .white: return .black
        case .black: return .transparent
        case .transparent: return customColor == nil ? .white : .custom
        case .custom: return .white
        }
    }
}

protocol EditImageCanvasBadgeAppearance {
    var style: EditImageCanvasBadgeStyle { get set }
    var customColor: EditImageCanvasColor? { get set }
}

extension EditImageCanvasBadgeAppearance {
    var color: EditImageCanvasColor {
        get { customColor ?? .white }
        set {
            customColor = newValue == .white ? nil : newValue
            style = customColor == nil ? .white : .custom
        }
    }

    mutating func cycleStyle() {
        style = style.next(customColor: customColor)
    }
}

final class EditImageCanvasBadgePlan {
    private struct Artwork {
        let ink: LoomContextInk
        let state: [String: Value]
        let icon: LoomPixelImage?
    }

    private static let recent = Atomic<[(key: [Value], plan: EditImageCanvasBadgePlan)]>(value: [])
    let size: CGSize
    let radius: CGFloat
    let unit: CGFloat
    private let plan: LoomRecord
    private let artwork = Atomic<Artwork?>(value: nil)

    private static var document: Document {
        guard let document = LoomArtwork.document("imagecanvas.badge", bundle: .module) else { preconditionFailure("Missing badge document") }
        return document
    }

    static func measure(_ handler: String, _ arguments: [Value], referenceSize: CGSize? = nil) -> EditImageCanvasBadgePlan {
        let inputs = arguments + (referenceSize.map { [Value.list([.double($0.width), .double($0.height)])] } ?? [])
        let key = [.string(handler)] + inputs
        if let known = recent.with({ $0.first(where: { $0.key == key })?.plan }) { return known }
        let runtime = LoomRule(document: document, libraries: .standard, trust: .app)
        guard case let .record(record)? = runtime.run(handler, inputs, reading: "plan") else { preconditionFailure("Missing badge plan") }
        let plan = EditImageCanvasBadgePlan(record)
        _ = recent.modify { Array($0.suffix(15)) + [(key, plan)] }
        return plan
    }

    private init(_ plan: LoomRecord) {
        self.plan = plan
        size = CGSize(width: plan.dimension("width"), height: plan.dimension("height"))
        unit = plan.dimension("unit")
        radius = plan.dimension("r") * unit
    }

    func image(_ appearance: EditImageCanvasBadgeAppearance, icon: LoomPixelImage?, scale: CGFloat, colorSpace: LoomColorSpace) -> LoomPixelImage? {
        let scale = scale * unit
        func fitted(_ side: CGFloat) -> CGFloat { (max(1, (side * scale).rounded(.down)) - 0.001) / scale }
        let box = CGSize(width: fitted(plan.dimension("w")), height: fitted(plan.dimension("h")))
        let state: [String: Value] = ["plan": .record(plan), "style": .string(String(describing: appearance.style)), "image": .string(icon == nil ? "" : "icon"),
            "ink": .string("#" + appearance.color.hexString), "alpha": .double(appearance.color.alpha), "lightness": .double(appearance.color.lightness),
            "box": [.double(box.width), .double(box.height)]]
        if let known = artwork.with({ $0 }), known.state == state, known.icon === icon { return known.ink.renderedImage(scale: scale, colorSpace: colorSpace) }
        let ink = LoomContextInk(document: Self.document, trust: .app)
        ink.prepare(state: state, size: box, theme: .light, images: icon.map { ["icon": $0] } ?? [:])
        _ = artwork.swap(Artwork(ink: ink, state: state, icon: icon))
        return ink.renderedImage(scale: scale, colorSpace: colorSpace)
    }
}
