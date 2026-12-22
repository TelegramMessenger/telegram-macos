import Foundation
import LoomCore

func qrStudioCardGradientColors(_ colors: [QrStudioColor]) -> [QrStudioColor] {
    let dimmed = colors.map { QrStudioColor.mix($0, QrStudioColor(0.0, 0.0, 0.0), 0.3) }
    return dimmed.count == 1 ? [dimmed[0], dimmed[0]] : dimmed
}

struct QrStudioCardState {
    let size: CGSize
    let ink: QrStudioColor
    let fillColors: [QrStudioColor]?
    let username: QrStudioUsernameLabel?

    func ink(code: QrStudioCode?, plane: String) -> [String: Value] {
        let colors = qrStudioCardGradientColors(self.fillColors ?? [])
        return [
            "height": .double(self.size.height), "ink": .string(qrStudioHex(self.ink)), "colors": .list(colors.map { .string(qrStudioHex($0)) }),
            "shape": code?.shape ?? .list([]), "logo": .double(Double(code?.logoDiameter ?? 0.0)), "line": self.username.map { .record($0.placement) } ?? .null, "plane": .string(plane),
        ]
    }
}
