import CoreImage
import Foundation
import LoomCore

public enum LoomQRMatrix {
    public static func make(_ payload: String, scale: CGFloat, correction: String = "Q") -> Value {
        guard !payload.isEmpty,
              let data = payload.data(using: .isoLatin1, allowLossyConversion: false),
              let filter = CIFilter(name: "CIQRCodeGenerator") else {
            return .null
        }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue(correction, forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else {
            return .null
        }
        let size = Int(output.extent.width)
        let renderer = CIContext(options: [CIContextOption.useSoftwareRenderer: NSNumber(value: true)])
        guard size > 0,
              let image = renderer.createCGImage(output, from: output.extent, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()),
              image.width == size, image.height == size, image.bitsPerPixel == 32,
              let bytes = image.dataProvider?.data as Data?, bytes.count >= image.bytesPerRow * size else {
            return .null
        }
        let pixels = [UInt8](bytes)
        let bytesPerRow = image.bytesPerRow
        let rows: [Value] = (0 ..< size).map { y in
            .list((0 ..< size).map { x in .int(pixels[y * bytesPerRow + x * 4] < 255 ? 1 : 0) })
        }
        return .record(["size": .int(size), "rows": .list(rows), "scale": .double(Double(scale))])
    }
}
