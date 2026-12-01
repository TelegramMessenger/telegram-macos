import Foundation
import IOSurface
import Accelerate

enum WidgetColorMatrix {
    static func validated(_ matrix: [Double]?) -> [Double]? {
        guard let matrix, matrix.count == 9, matrix.allSatisfy({ $0.isFinite && abs($0) <= 4 }) else {
            return nil
        }
        return matrix
    }

    static func apply(_ matrix: [Double], to surface: IOSurface) {
        guard matrix.count == 9 else {
            return
        }
        surface.lock(options: [], seed: nil)
        defer { surface.unlock(options: [], seed: nil) }
        let width = surface.width
        let height = surface.height
        let bytesPerRow = surface.bytesPerRow
        guard width > 0, height > 0, bytesPerRow >= width * 4 else {
            return
        }
        let divisor: Int32 = 1024
        let channels = [2, 1, 0]
        var coefficients = [Int16](repeating: 0, count: 16)
        for source in 0 ..< 3 {
            for destination in 0 ..< 3 {
                coefficients[source * 4 + destination] = Int16((matrix[channels[destination] * 3 + channels[source]] * Double(divisor)).rounded())
            }
        }
        coefficients[15] = Int16(divisor)
        var buffer = vImage_Buffer(data: surface.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: bytesPerRow)
        vImageMatrixMultiply_ARGB8888(&buffer, &buffer, coefficients, divisor, nil, nil, vImage_Flags(kvImageNoFlags))
    }
}
