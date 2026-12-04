import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramContext
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI

struct PeerInfoLoomPillHost {
    let context: any AccountContextProtocol
    let environment: LoomUIEnvironment
    let scrollTarget: () -> NSView?

    init?(context: any AccountContextProtocol, scrollTarget: @escaping () -> NSView?) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        self.context = context
        self.environment = environment
        self.scrollTarget = scrollTarget
    }
}

struct PeerInfoLoomPillGlass: Equatable {
    let radius: CGFloat
    let tint: NSColor?
    let appearance: LiquidGlassAppearance?
    var shadow: Bool = false
    var tintAlpha: CGFloat? = nil
}

struct PeerInfoLoomPillImage {
    let name: String
    let image: CGImage?
    let frame: NSRect
    var source: String? = nil
}

struct PeerInfoLoomPillText {
    let layout: LoomHostTextLayout?
    let frame: NSRect

    static func measure(_ text: NSAttributedString, width: CGFloat = .greatestFiniteMagnitude,
                        alignment: TextSystem.AttributedTextAlignment = .natural) -> LoomHostTextLayout? {
        TextSystem.shapeAttributedText(text, maxWidth: max(.leastNonzeroMagnitude, width), alignment: alignment, lineLimit: 1)
    }
}

struct PeerInfoLoomPillRecord {
    var data: LoomRecord
    let images: [String: CGImage]
    let texts: [PeerInfoLoomPillText]
}

enum PeerInfoPillLoomLibrary {
    static func make(state: Signal<Value, NoError>, tap: @escaping () -> Void) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.peerActions])
        libraries.implementSource("peerActions.state") { _, _, push in
            let disposable = state.start(next: { push($0) })
            return { disposable.dispose() }
        }
        libraries.implementAction("peerActions.tap") { _, _ in
            tap()
        }
        return libraries
    }

    static func weight(_ font: NSFont) -> String {
        let traits = font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
        let value = (traits?[.weight] as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
        if value >= NSFont.Weight.bold.rawValue - 0.01 {
            return "bold"
        } else if value >= NSFont.Weight.semibold.rawValue - 0.01 {
            return "semibold"
        } else if value >= NSFont.Weight.medium.rawValue - 0.01 {
            return "medium"
        }
        return "regular"
    }

    static func spans(_ string: NSAttributedString) -> [Value] {
        var out: [Value] = []
        let text = string.string as NSString
        string.enumerateAttributes(in: NSRange(location: 0, length: string.length), options: []) { attributes, range, _ in
            var span: LoomRecord = ["text": .string(text.substring(with: range))]
            if let color = attributes[.foregroundColor] as? NSColor {
                span["color"] = .string(PeerInfoLoomRowsItem.hex(color))
            }
            if let font = attributes[.font] as? NSFont {
                span["size"] = .double(Double(font.pointSize))
                span["weight"] = .string(weight(font))
            }
            out.append(.record(span))
        }
        return out
    }

    static func textFields(_ string: NSAttributedString, frame: NSRect, penOffset: CGFloat, id: Int) -> LoomRecord {
        let font = string.attribute(.font, at: 0, effectiveRange: nil) as? NSFont ?? .normal(.text)
        return [
            "id": .int(id),
            "spans": .list(spans(string)),
            "size": .double(Double(font.pointSize)),
            "weight": .string(weight(font)),
            "x": .double(Double(frame.minX + penOffset)),
            "y": .double(Double(frame.minY)),
            "w": .double(Double(frame.width)),
            "h": .double(Double(frame.height)),
        ]
    }

    static func record(size: NSSize, texts: [PeerInfoLoomPillText], images: [PeerInfoLoomPillImage], glass: PeerInfoLoomPillGlass?,
                       fill: NSColor, label: String, outset: CGFloat, radius: CGFloat? = nil, media: [PeerInfoLoomPillImage] = []) -> PeerInfoLoomPillRecord {
        var names: [String: CGImage] = [:]
        let imageRecords: [Value] = images.enumerated().compactMap { index, image in
            let name: String
            if let source = image.source {
                name = source
            } else {
                guard let cgImage = image.image else { return nil }
                name = PeerInfoLoomActionImages.prefix + "pill:" + image.name
                names[name] = cgImage
            }
            return .record([
                "id": .int(index), "name": .string(name),
                "x": .double(Double(image.frame.minX)), "y": .double(Double(image.frame.minY)),
                "w": .double(Double(image.frame.width)), "h": .double(Double(image.frame.height)),
            ])
        }
        let glassValue: Value
        if let glass {
            glassValue = .record([
                "radius": .double(Double(glass.radius)),
                "tint": glass.tint.map(PeerInfoLoomActionsRecord.tint) ?? .string(""),
                "tintAlpha": .double(Double(glass.tintAlpha ?? glass.tint?.alphaComponent ?? 0.2)),
                "appearance": .string(glass.appearance == .forceDark ? "dark" : glass.appearance == .forceLight ? "light" : ""),
                "shadow": .bool(glass.shadow),
            ])
        } else {
            glassValue = .null
        }
        let data: LoomRecord = [
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
            "outset": .double(Double(outset)),
            "images": .list(imageRecords),
            "glass": glassValue,
            "fill": .string(PeerInfoLoomRowsItem.hex(fill)),
            "label": .string(label),
            "radius": .double(Double(radius ?? size.height / 2)),
            "media": .list(media.enumerated().map { index, item in
                .record([
                    "id": .int(index), "name": .string(item.source ?? item.name),
                    "x": .double(Double(item.frame.minX)), "y": .double(Double(item.frame.minY)),
                    "w": .double(Double(item.frame.width)), "h": .double(Double(item.frame.height)),
                ])
            }),
        ]
        return PeerInfoLoomPillRecord(data: data, images: names, texts: texts)
    }
}

enum PeerInfoPhotoEditLoomLibrary {
    static func record(dimension: CGFloat, radius: CGFloat, progress: Float?, upload: String?) -> Value {
        .record([
            "size": .double(Double(dimension)),
            "radius": .double(Double(radius)),
            "progress": progress.map { .double(Double($0)) } ?? .null,
            "upload": .string(upload ?? ""),
        ])
    }
}

enum PeerInfoTooltipLoomLibrary {
    static let horizontalInset: CGFloat = 11
    static let verticalInset: CGFloat = 3
    static let cornerRadius: CGFloat = 10
    static let arrowSize = NSMakeSize(18, 7)
    static let anchorSpacing: CGFloat = 3
    static let sideInset: CGFloat = 10
    static let shimmerWidth: CGFloat = 60

    static func size(text: NSSize) -> NSSize {
        NSMakeSize(text.width + horizontalInset * 2, text.height + verticalInset * 2 + arrowSize.height)
    }

    static func placement(size: NSSize, anchor: NSRect, containerWidth: CGFloat, flipped: Bool) -> NSPoint {
        let x = min(max(sideInset, anchor.midX - size.width / 2), containerWidth - size.width - sideInset)
        let y = flipped ? anchor.minY - anchorSpacing - size.height : anchor.maxY + anchorSpacing
        return NSMakePoint(x, y)
    }

    static func outline(size: NSSize, arrowX: CGFloat) -> CGPath {
        let arrow = arrowSize
        let width = size.width
        let height = size.height - arrow.height
        let radius = min(cornerRadius, height / 2)
        let tip = min(max(arrowX, radius + arrow.width / 2), width - radius - arrow.width / 2)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: radius, y: 0))
        path.addLine(to: CGPoint(x: width - radius, y: 0))
        path.addArc(tangent1End: CGPoint(x: width, y: 0), tangent2End: CGPoint(x: width, y: radius), radius: radius)
        path.addLine(to: CGPoint(x: width, y: height - radius))
        path.addArc(tangent1End: CGPoint(x: width, y: height), tangent2End: CGPoint(x: width - radius, y: height), radius: radius)
        path.addLine(to: CGPoint(x: tip + arrow.width / 2, y: height))
        path.addLine(to: CGPoint(x: tip + 1.4, y: height + arrow.height - 0.8))
        path.addQuadCurve(to: CGPoint(x: tip - 1.4, y: height + arrow.height - 0.8), control: CGPoint(x: tip, y: height + arrow.height + 0.4))
        path.addLine(to: CGPoint(x: tip - arrow.width / 2, y: height))
        path.addLine(to: CGPoint(x: radius, y: height))
        path.addArc(tangent1End: CGPoint(x: 0, y: height), tangent2End: CGPoint(x: 0, y: height - radius), radius: radius)
        path.addLine(to: CGPoint(x: 0, y: radius))
        path.addArc(tangent1End: CGPoint(x: 0, y: 0), tangent2End: CGPoint(x: radius, y: 0), radius: radius)
        path.closeSubpath()
        return path
    }

    static func svg(_ path: CGPath, size: NSSize) -> String {
        func n(_ value: CGFloat) -> String {
            String(format: "%.3f", Double(value))
        }
        var out = "M0 0 L0 0 M\(n(size.width)) \(n(size.height)) L\(n(size.width)) \(n(size.height))"
        path.applyWithBlock { element in
            let e = element.pointee
            switch e.type {
            case .moveToPoint:
                out += " M\(n(e.points[0].x)) \(n(e.points[0].y))"
            case .addLineToPoint:
                out += " L\(n(e.points[0].x)) \(n(e.points[0].y))"
            case .addQuadCurveToPoint:
                out += " Q\(n(e.points[0].x)) \(n(e.points[0].y)) \(n(e.points[1].x)) \(n(e.points[1].y))"
            case .addCurveToPoint:
                out += " C\(n(e.points[0].x)) \(n(e.points[0].y)) \(n(e.points[1].x)) \(n(e.points[1].y)) \(n(e.points[2].x)) \(n(e.points[2].y))"
            case .closeSubpath:
                out += " Z"
            @unknown default:
                break
            }
        }
        return out
    }

    static func strokeMask(path: CGPath, size: NSSize, scale: CGFloat) -> CGImage? {
        let width = Int(ceil(size.width * scale))
        let height = Int(ceil(size.height * scale))
        guard width > 0, height > 0, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        context.addPath(path)
        context.clip()
        context.addPath(path)
        context.setLineWidth(3)
        context.setStrokeColor(NSColor.black.cgColor)
        context.strokePath()
        return context.makeImage()
    }

    static func textRecord(_ text: NSAttributedString, layout: LoomHostTextLayout?) -> Value {
        guard let layout else { return .null }
        let frame = NSRect(origin: NSPoint(x: horizontalInset, y: verticalInset), size: layout.size)
        var fields = PeerInfoPillLoomLibrary.textFields(text, frame: frame, penOffset: layout.origins.first?.x ?? 0, id: 0)
        fields["label"] = .string(text.string)
        return .record(fields)
    }

    static func record(size: NSSize, path: CGPath, fill: NSColor, mask: String, text: Value) -> Value {
        return .record([
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
            "path": .string(svg(path, size: size)),
            "fill": .string(PeerInfoLoomRowsItem.hex(fill)),
            "mask": .string(mask),
            "text": text,
            "band": .double(Double(shimmerWidth)),
        ])
    }
}
