import Foundation
import Cocoa
import TGUIKit
import LoomCore
import LoomUI

private func qrStudioParsePath(_ string: String) -> CGPath {
    let path = CGMutablePath()
    var numbers: [CGFloat] = []
    var command: Character?
    var current = ""

    func flushNumber() {
        if !current.isEmpty, let value = Double(current) {
            numbers.append(CGFloat(value))
        }
        current = ""
    }

    func apply() {
        guard let command = command else {
            return
        }
        switch command {
        case "M":
            var i = 0
            while i + 1 < numbers.count {
                if i == 0 {
                    path.move(to: CGPoint(x: numbers[i], y: numbers[i + 1]))
                } else {
                    path.addLine(to: CGPoint(x: numbers[i], y: numbers[i + 1]))
                }
                i += 2
            }
        case "L":
            var i = 0
            while i + 1 < numbers.count {
                path.addLine(to: CGPoint(x: numbers[i], y: numbers[i + 1]))
                i += 2
            }
        case "C":
            var i = 0
            while i + 5 < numbers.count {
                path.addCurve(to: CGPoint(x: numbers[i + 4], y: numbers[i + 5]), control1: CGPoint(x: numbers[i], y: numbers[i + 1]), control2: CGPoint(x: numbers[i + 2], y: numbers[i + 3]))
                i += 6
            }
        case "Z":
            path.closeSubpath()
        default:
            break
        }
        numbers.removeAll()
    }

    for character in string {
        if character.isLetter {
            flushNumber()
            apply()
            command = character
        } else if character == "-" {
            flushNumber()
            current.append(character)
        } else if character == " " || character == "," {
            flushNumber()
        } else if character == "." && current.contains(".") {
            flushNumber()
            current.append(character)
        } else {
            current.append(character)
        }
    }
    flushNumber()
    apply()
    return path
}

enum QrStudioStarGlyph {
    static let side: CGFloat = 12.0
    private static let starData = "M5.72902 8.83283L3.37965 10.2721C3.13537 10.4217 2.81601 10.345 2.66636 10.1007C2.59327 9.9814 2.57148 9.83762 2.60593 9.70201L2.96961 8.27055C3.10089 7.75382 3.45449 7.32187 3.93512 7.09112L6.49815 5.86056C6.61764 5.80319 6.668 5.65982 6.61063 5.54033C6.56417 5.44356 6.45911 5.38941 6.35334 5.40772L3.50035 5.90164C2.9204 6.00205 2.32567 5.8419 1.87456 5.46386L0.973277 4.70856C0.753702 4.52455 0.724871 4.19737 0.908881 3.9778C0.998378 3.871 1.12707 3.8047 1.26599 3.79383L4.01967 3.57833C4.21421 3.56311 4.38375 3.43999 4.45843 3.25971L5.52076 0.695335C5.6304 0.430662 5.93384 0.304986 6.19851 0.414629C6.3256 0.467277 6.42657 0.568248 6.47922 0.695335L7.54154 3.25971C7.61622 3.43999 7.78576 3.56311 7.9803 3.57833L10.7491 3.79502C11.0347 3.81737 11.2481 4.06702 11.2258 4.35263C11.215 4.49003 11.1501 4.6175 11.0452 4.70691L8.93352 6.50715C8.78486 6.63388 8.72001 6.83338 8.76573 7.02329L9.41492 9.72017C9.48196 9.99869 9.31052 10.2788 9.03199 10.3459C8.89816 10.3781 8.75701 10.3558 8.63962 10.2839L6.27096 8.83283C6.10467 8.73097 5.8953 8.73097 5.72902 8.83283Z"
    private static let slashedData = "M5.52052 0.695024C5.63025 0.430602 5.93372 0.305263 6.19826 0.41475C6.32528 0.467369 6.42684 0.568033 6.47951 0.695024L7.54201 3.25948C7.61673 3.43966 7.78601 3.56262 7.98048 3.57784L10.749 3.79463C11.0345 3.81702 11.2477 4.06682 11.2256 4.35225C11.2149 4.48955 11.1497 4.61734 11.0449 4.70674L8.93361 6.50655C8.78502 6.63322 8.72004 6.8333 8.76564 7.02315L8.77638 7.06905L11.3535 9.6462C11.5487 9.84141 11.5486 10.158 11.3535 10.3532C11.1583 10.5485 10.8418 10.5485 10.6465 10.3532L1.6465 1.35323C1.45137 1.15795 1.45128 0.841412 1.6465 0.646195C1.84173 0.451131 2.15831 0.451121 2.35353 0.646195L4.60744 2.9001L5.52052 0.695024ZM9.26955 10.2106C9.20511 10.2734 9.12597 10.3228 9.03224 10.3454C8.89844 10.3776 8.75703 10.3558 8.63966 10.2839L6.2715 8.83272C6.10536 8.73096 5.89571 8.73111 5.72951 8.83272L3.3799 10.2722C3.13562 10.4218 2.81567 10.3446 2.66603 10.1003C2.59316 9.98108 2.57206 9.8373 2.60646 9.70186L2.96974 8.27022C3.10109 7.75364 3.45504 7.32124 3.93556 7.09053L5.43068 6.37178L9.26955 10.2106ZM4.74416 5.68526L3.50002 5.90108C2.92028 6.00133 2.326 5.84141 1.87502 5.46358L0.973648 4.7087C0.754138 4.52467 0.725205 4.1968 0.909195 3.97725C0.998577 3.87085 1.12711 3.80462 1.26564 3.79366L2.73634 3.67745L4.74416 5.68526Z"
    private static let star = qrStudioParsePath(QrStudioStarGlyph.starData)
    private static let slashed = qrStudioParsePath(QrStudioStarGlyph.slashedData)

    static func path(slashed: Bool) -> CGPath {
        return slashed ? self.slashed : self.star
    }

    static func loomPath(slashed: Bool) -> String {
        return "M0 0L0 0" + (slashed ? self.slashedData : self.starData) + "M12 12"
    }
}

struct QrStudioPillTexts {
    let free: String
    let removeFee: String
    let permanent: String
    let expiresIn: (String) -> String
}

struct QrStudioPillText {
    let attributed: NSAttributedString
    let layout: LoomHostTextLayout?

    var size: CGSize {
        return self.layout?.size ?? .zero
    }

    init(_ text: String, font: NSFont, color: NSColor?) {
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .kern: -0.24]
        if let color {
            attributes[.foregroundColor] = color
        } else {
            attributes[NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String)] = true
        }
        self.attributed = NSAttributedString(string: text, attributes: attributes)
        self.layout = TextSystem.shapeAttributedText(self.attributed, maxWidth: .greatestFiniteMagnitude, alignment: .natural, lineLimit: 1)
    }

    func draw(at origin: CGPoint, in context: CGContext) {
        guard let layout = self.layout else {
            return
        }
        context.saveGState()
        context.textMatrix = CGAffineTransform(scaleX: 1.0, y: -1.0)
        for (line, lineOrigin) in zip(layout.lines, layout.origins) {
            context.textPosition = CGPoint(x: origin.x + lineOrigin.x, y: origin.y + lineOrigin.y)
            CTLineDraw(line, context)
        }
        context.restoreGState()
    }
}

struct QrStudioPillLabel {
    struct Content: Equatable {
        var slashed: Bool
        var title: String
        var detail: String

        init(slashed: Bool, title: String, detail: String) {
            self.slashed = slashed
            self.title = title
            self.detail = detail
        }

        init(state: QrStudioCodeState, price: Int64, texts: QrStudioPillTexts, time: Double) {
            if !state.removeFee {
                let text = String(format: texts.removeFee, "\(price)")
                let parts = text.components(separatedBy: "\u{2B50}")
                self.init(slashed: false, title: parts[0].trimmingCharacters(in: .whitespaces), detail: parts.dropFirst().joined().trimmingCharacters(in: .whitespaces))
                return
            }
            let detail: String
            if state.expires {
                detail = texts.expiresIn(QrStudioBurn.clock(state.remaining(at: time)))
            } else {
                detail = texts.permanent
            }
            self.init(slashed: true, title: texts.free, detail: detail)
        }
    }

    static let height: CGFloat = 24.0
    static let padding: CGFloat = 12.0
    private static let starSpacing: CGFloat = 3.0
    private static let dotSide: CGFloat = 3.0
    private static let dotSpacing: CGFloat = 5.0

    let content: Content
    let title: QrStudioPillText
    let detail: QrStudioPillText
    let width: CGFloat
    let starOrigin: CGPoint
    let titleOrigin: CGPoint
    let dotOrigin: CGPoint
    let detailOrigin: CGPoint

    init(content: Content, color: NSColor?) {
        let slashed = content.slashed
        let title = QrStudioPillText(content.title, font: slashed ? NSFont.medium(12.0) : NSFont.normal(12.0), color: color)
        let detail = QrStudioPillText(content.detail, font: slashed ? NSFont.digits(12.0, weight: .regular) : NSFont.normal(12.0), color: color)
        let starSide = QrStudioStarGlyph.side
        let spacing = slashed ? QrStudioPillLabel.starSpacing + QrStudioPillLabel.dotSpacing * 2.0 + QrStudioPillLabel.dotSide : QrStudioPillLabel.starSpacing * 2.0
        let contentWidth = starSide + ceil(title.size.width) + spacing + ceil(detail.size.width)
        let width = ceil(contentWidth) + QrStudioPillLabel.padding * 2.0
        let height = QrStudioPillLabel.height
        let midY = height * 0.5

        var x = floor((width - contentWidth) * 0.5)
        var titleOrigin = CGPoint()
        var starOrigin = CGPoint()
        var dotOrigin = CGPoint()
        var detailOrigin = CGPoint()
        let titleY = floorToScreenPixels((height - title.size.height) * 0.5)
        let detailY = floorToScreenPixels((height - detail.size.height) * 0.5)
        if slashed {
            starOrigin = CGPoint(x: x, y: midY - starSide * 0.5)
            x += starSide + QrStudioPillLabel.starSpacing
            titleOrigin = CGPoint(x: x, y: titleY)
            x += title.size.width + QrStudioPillLabel.dotSpacing
            dotOrigin = CGPoint(x: x, y: midY - QrStudioPillLabel.dotSide * 0.5)
            x += QrStudioPillLabel.dotSide + QrStudioPillLabel.dotSpacing
            detailOrigin = CGPoint(x: x, y: detailY)
        } else {
            titleOrigin = CGPoint(x: x, y: titleY)
            x += title.size.width + QrStudioPillLabel.starSpacing
            starOrigin = CGPoint(x: x, y: midY - starSide * 0.5)
            x += starSide + QrStudioPillLabel.starSpacing
            detailOrigin = CGPoint(x: x, y: detailY)
        }

        self.content = content
        self.title = title
        self.detail = detail
        self.width = width
        self.starOrigin = starOrigin
        self.titleOrigin = titleOrigin
        self.dotOrigin = dotOrigin
        self.detailOrigin = detailOrigin
    }

    func draw(in context: CGContext, color: CGColor) {
        context.saveGState()
        context.setFillColor(color)
        context.translateBy(x: self.starOrigin.x, y: self.starOrigin.y)
        context.addPath(QrStudioStarGlyph.path(slashed: self.content.slashed))
        context.drawPath(using: .eoFill)
        context.restoreGState()
        context.setFillColor(color)
        self.title.draw(at: self.titleOrigin, in: context)
        if self.content.slashed {
            context.saveGState()
            context.setFillColor(color.copy(alpha: color.alpha * 0.5) ?? color)
            context.fillEllipse(in: CGRect(origin: self.dotOrigin, size: CGSize(width: QrStudioPillLabel.dotSide, height: QrStudioPillLabel.dotSide)))
            context.restoreGState()
        }
        self.detail.draw(at: self.detailOrigin, in: context)
    }
}
