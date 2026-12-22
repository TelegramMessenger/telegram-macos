import Foundation
import InputDataUI
import LoomCore

private let qrStudioCodeTrace = LoomMotionPlan("qr.code", bundle: .module)

struct QrStudioCode {
    let matrix: QrCodeMatrix
    let shape: Value
    let logoDiameter: CGFloat

    init(matrix: QrCodeMatrix) {
        let rows = (0 ..< matrix.size).map { y in Value.list((0 ..< matrix.size).map { .bool(matrix[$0, y]) }) }
        var bands: [Value] = [], logo = 0.0, end = 0
        while end < matrix.size {
            let plan = qrStudioCodeTrace("trace", .list(rows), .double(QrStudioCardMetrics.codeSide), .int(end))
            guard let band = plan["shape"], let next = plan["end"]?.asInt, next > end else { break }
            bands.append(band)
            (logo, end) = (plan["logo"]?.asDouble ?? 0.0, next)
        }
        self.matrix = matrix
        self.shape = .list(bands)
        self.logoDiameter = CGFloat(logo)
    }
}

enum QrStudioCardMetrics {
    static let width: CGFloat = 300.0
    static let cornerRadius: CGFloat = 40.0
    static let codeSide: CGFloat = 200.0
    static let codeOrigin = CGPoint(x: (width - codeSide) * 0.5, y: 50.0)
    static let pillReserve: CGFloat = 40.0
    static let groupShift: CGFloat = -9.5

    static func height(showsUsername: Bool) -> CGFloat {
        250.0 + (showsUsername ? 69.0 : 50.0)
    }

    static func cardCenterY(screenHeight: CGFloat, showsUsername: Bool) -> CGFloat {
        let cardHeight = self.height(showsUsername: showsUsername)
        return screenHeight / 2.0 + self.groupShift - (cardHeight + self.pillReserve) / 2.0 + cardHeight / 2.0
    }
}
