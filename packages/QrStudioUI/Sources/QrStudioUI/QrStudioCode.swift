import Foundation
import InputDataUI
import LoomApp

private let qrStudioCodeTrace = LoomMotionPlan("qr.code", bundle: .module)

struct QrStudioCode {
    let matrix: QrCodeMatrix
    let rows, shape: Value
    let logoDiameter: CGFloat

    init(matrix: QrCodeMatrix) {
        let rows = Value.list((0 ..< matrix.size).map { y in .list((0 ..< matrix.size).map { .bool(matrix[$0, y]) }) })
        var bands: [Value] = [], logo = 0.0, end = 0
        while end < matrix.size {
            let plan = qrStudioCodeTrace("trace", rows, .double(QrStudioCardMetrics.codeSide), .int(end))
            guard let band = plan["shape"], let next = plan["end"]?.asInt, next > end else { break }
            bands.append(band)
            (logo, end) = (plan["logo"]?.asDouble ?? 0.0, next)
        }
        self.matrix = matrix
        self.rows = rows
        self.shape = .list(bands)
        self.logoDiameter = CGFloat(logo)
    }
}
