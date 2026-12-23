import Foundation
import LoomCore

final class ClientBadges {
    private static let labels = ["icon.scam": "Mark.Scam", "icon.fake": "Mark.Fake"]

    private unowned let app: ClientApp
    private var made: [String: (screen: Screen, size: CGSize)] = [:]

    init(_ app: ClientApp) { self.app = app }

    func attach(_ screen: Screen) { Self.labels.keys.forEach { screen.images.natural[$0] = badge($0)?.size } }

    func draw(_ name: String, _ canvas: Canvas, _ rect: CGRect) -> Bool {
        guard let badge = badge(name)?.screen else { return false }
        var inner = canvas
        inner.t = Affine.translation(Double(rect.minX), Double(rect.minY)).then(canvas.t)
        badge.frame(rect.size, scale: Screen.scale, time: 0, on: inner)
        return true
    }

    private func badge(_ name: String) -> (screen: Screen, size: CGSize)? {
        guard let label = Self.labels[name] else { return nil }
        let key = "\(name) \(Screen.theme ?? "")"
        if let known = made[key] { return known }
        guard let screen = try? app.screen("theme.text-badge", background: Self.clear, state: ["label": .string(app.strings.localized(label)), "kind": "warning"], libraries: { _ in }) else { return nil }
        screen.type.palette.apply(tokens: [["badgeInk": "palette.redUI", "badgeFill": .string(Self.clear)]])
        screen.frame(CGSize(width: 200, height: 16), scale: Screen.scale, time: 0)
        var width = 0.0
        screen.root.forEachDescendant { if $0.kind == .text { width = Double($0.frame.width) } }
        let badge = (screen, CGSize(width: width.rounded(.up) + 8, height: 16))
        made[key] = badge
        return badge
    }

    private static let clear = "#00000000"
}
