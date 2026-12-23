import Foundation
import InputDataUI
import LoomCore
import Colors
import LoomUI

extension QrStudioColor {
    var platformColor: PlatformColor { PlatformColor(red: self.r, green: self.g, blue: self.b, alpha: 1.0) }
}

func qrStudioUsernameFont(size: CGFloat, weight: LoomFontWeight) -> LoomFont {
    if #available(macOS 10.15, *) {
        let base = LoomFont.systemFont(ofSize: size, weight: weight)
        return base.designed("rounded", size: size)
    }
    return LoomFont.named(weight == .heavy ? ".SFCompactRounded-Heavy" : ".SFCompactRounded-Bold", size: size) ?? LoomFont.systemFont(ofSize: size, weight: weight)
}

private let qrStudioUsernamePlacement = LoomMotionPlan("qr.username", bundle: .module)

private func qrStudioUsernameText(_ username: String, size: CGFloat, color: PlatformColor) -> LoomCoreTextBackend.Label {
    var sign = LoomCoreTextBackend.Label.Span("@", font: qrStudioUsernameFont(size: size, weight: .heavy), color: color.cgColor)
    sign.kern = -0.24
    return LoomCoreTextBackend.Label(spans: [sign, sign.replacingText(username.uppercased(), font: qrStudioUsernameFont(size: size, weight: .bold))])
}

struct QrStudioUsernameHostText {
    struct Identity: Hashable {
        let username: String
        let fontSize: CGFloat
        let color: PlatformColor
    }
    let text: LoomCoreTextBackend.Label
    let layout: LoomHostTextLayout?
    let origin: CGPoint
    let identity: Identity
    var string: String { self.text.string }
}

struct QrStudioUsernameLabel {
    let username: String
    let frame: CGRect
    let fontSize: CGFloat
    let origin: CGPoint
    let placement: LoomRecord

    static func make(username: String, cardSize: CGSize) -> QrStudioUsernameLabel {
        let plan = qrStudioUsernamePlacement("place", .string(username), .double(cardSize.width), .double(cardSize.height), .double(QrStudioCardMetrics.codeSide), .double(System.backingScale))
        func value(_ key: String) -> CGFloat { CGFloat(plan[key]?.asDouble ?? 0) }
        let frame = CGRect(x: 20.0, y: value("y"), width: value("width"), height: value("height"))
        return QrStudioUsernameLabel(username: username, frame: frame, fontSize: value("size"), origin: CGPoint(x: value("x"), y: value("origin")), placement: plan)
    }

    func hostText(color: PlatformColor) -> QrStudioUsernameHostText {
        let text = qrStudioUsernameText(self.username, size: self.fontSize, color: color)
        let layout = text.layout(width: self.frame.width, lineLimit: 1, alignment: .natural)
        let scale = System.backingScale
        let x = (self.origin.x * scale).rounded() / scale
        let y = ((self.frame.minY + self.origin.y - (layout?.origins.first?.y ?? 0.0)) * scale).rounded() / scale
        return QrStudioUsernameHostText(text: text, layout: layout, origin: CGPoint(x: x, y: y), identity: .init(username: self.username, fontSize: self.fontSize, color: color))
    }
}
