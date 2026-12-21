import IOSurface
import WidgetRenderNative
import WidgetRenderXPC

enum WidgetColorMatrix {
    static func validated(_ matrix: [Double]?) -> [Double]? {
        guard let matrix, matrix.count == 9, matrix.allSatisfy({ $0.isFinite && abs($0) <= 4 }) else {
            return nil
        }
        return matrix
    }

    static func apply(_ matrix: [Double], to surface: IOSurface) {
        guard let matrix = validated(matrix), WidgetSurfaceAllocation.acceptable(surface),
              surface.lock(options: [], seed: nil) == KERN_SUCCESS else { return }
        defer { surface.unlock(options: [], seed: nil) }
        let divisor: Int32 = 1024
        let channels = [2, 1, 0]
        var coefficients = [Int16](repeating: 0, count: 16)
        for source in 0 ..< 3 {
            for destination in 0 ..< 3 {
                coefficients[source * 4 + destination] = Int16((matrix[channels[destination] * 3 + channels[source]] * Double(divisor)).rounded())
            }
        }
        coefficients[15] = Int16(divisor)
        _ = WRSurfaceApplyColorMatrix(surface as IOSurfaceRef, coefficients, coefficients.count, divisor)
    }
}
