import Foundation
import InputDataUI
import LoomApp
import LoomGeometry

private let qrStudioUsernamePlacement = LoomMotionPlan("qr.username", bundle: .module)

struct QrStudioCardState {
    let size: CGSize
    let ink: QrStudioColor
    let username: String?

    static func usernamePlacement(_ username: String, cardSize: CGSize) -> LoomRecord {
        qrStudioUsernamePlacement("place", .string(username), .double(cardSize.width), .double(cardSize.height), .double(QrStudioCardMetrics.codeSide), .double(System.backingScale))
    }

    func ink(code: QrStudioCode?, plane: String) -> [String: Value] {
        let line: Value = self.username.map { .record(Self.usernamePlacement($0, cardSize: self.size)) } ?? .null
        return [
            "height": .double(self.size.height), "ink": .string(self.ink.hex),
            "shape": code?.shape ?? .list([]), "logo": .double(Double(code?.logoDiameter ?? 0.0)), "line": line, "plane": .string(plane),
        ]
    }
}
