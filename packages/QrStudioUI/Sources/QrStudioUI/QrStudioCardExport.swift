import Foundation
import LoomCore

struct QrStudioCardState {
    let size: CGSize
    let ink: QrStudioColor
    let username: QrStudioUsernameLabel?

    func ink(code: QrStudioCode?, plane: String) -> [String: Value] {
        [
            "height": .double(self.size.height), "ink": .string(self.ink.hex),
            "shape": code?.shape ?? .list([]), "logo": .double(Double(code?.logoDiameter ?? 0.0)), "line": self.username.map { .record($0.placement) } ?? .null, "plane": .string(plane),
        ]
    }
}
