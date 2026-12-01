import Foundation
import CoreImage
import CoreVideo
import IOSurface
import Vision
import DocumentXPC

@available(macOS 14.0, *)
public enum DocumentSubjectLifting {
    private static let context = CIContext(options: nil)

    public static func lift(image: CGImage, point: CGPoint?, register: (([VNRequest]) -> Void)? = nil) -> (subject: DocumentSubject, surface: IOSurface)?? {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        let request = VNGenerateForegroundInstanceMaskRequest()
        register?([request])
        defer { register?([]) }
        do {
            try handler.perform([request])
        } catch {
            return .some(nil)
        }
        guard let observation = request.results?.first else {
            return .some(nil)
        }
        let instances = instances(observation, at: point)
        guard !instances.isEmpty, let buffer = try? observation.generateMaskedImage(ofInstances: instances, from: handler, croppedToInstancesExtent: false) else {
            return .some(nil)
        }
        return subject(buffer)
    }

    static func reply(surface: IOSurface, colorSpace: CGColorSpace, point: CGPoint?, register: (([VNRequest]) -> Void)?) -> (metadata: Data, surface: IOSurface?)? {
        guard let image = DocumentSurfaceImage.make(surface, colorSpace: colorSpace) else { return nil }
        switch lift(image: image, point: point, register: register) {
        case .none:
            return nil
        case .some(.none):
            return (Data(), nil)
        case let .some(.some(result)):
            guard let metadata = DocumentWire.encode(result.subject) else { return nil }
            return (metadata, result.surface)
        }
    }

    private static func instances(_ observation: VNInstanceMaskObservation, at point: CGPoint?) -> IndexSet {
        let all = observation.allInstances
        guard let point else {
            return all
        }
        let mask = observation.instanceMask
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(mask, .readOnly)
        }
        guard let base = CVPixelBufferGetBaseAddress(mask) else {
            return all
        }
        let width = CVPixelBufferGetWidth(mask)
        let height = CVPixelBufferGetHeight(mask)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(mask)
        guard width > 0, height > 0 else {
            return all
        }
        let x = min(width - 1, max(0, Int(point.x * CGFloat(width))))
        let y = min(height - 1, max(0, Int((1 - point.y) * CGFloat(height))))
        let label = Int(base.load(fromByteOffset: y * bytesPerRow + x, as: UInt8.self))
        if label != 0, all.contains(label) {
            return IndexSet(integer: label)
        }
        return all
    }

    private static func subject(_ buffer: CVPixelBuffer) -> (subject: DocumentSubject, surface: IOSurface)?? {
        let ciImage = CIImage(cvPixelBuffer: buffer)
        guard let full = context.createCGImage(ciImage, from: ciImage.extent) else {
            return nil
        }
        let width = full.width
        let height = full.height
        guard width > 0, height > 0, DocumentLimits.validPixels(width: width, height: height, bytesPerRow: width * 4), let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            return nil
        }
        let bytesPerRow = width * 4
        guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        bitmap.draw(full, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = bitmap.data else {
            return nil
        }
        let pixels = data.bindMemory(to: UInt8.self, capacity: bitmap.bytesPerRow * height)
        let rowBytes = bitmap.bytesPerRow

        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1
        for row in 0 ..< height {
            let offset = row * rowBytes
            var rowHasAlpha = false
            for column in 0 ..< width where pixels[offset + column * 4 + 3] > 8 {
                rowHasAlpha = true
                minX = min(minX, column)
                maxX = max(maxX, column)
            }
            if rowHasAlpha {
                minY = min(minY, row)
                maxY = max(maxY, row)
            }
        }
        guard maxX >= minX, maxY >= minY else {
            return .some(nil)
        }
        let cropWidth = maxX - minX + 1
        let cropHeight = maxY - minY + 1
        guard let surface = DocumentLimits.makeSurface(width: cropWidth, height: cropHeight, clear: true) else {
            return nil
        }
        let target = surface.baseAddress
        let targetRow = surface.bytesPerRow
        for row in 0 ..< cropHeight {
            memcpy(target.advanced(by: row * targetRow), data.advanced(by: (minY + row) * rowBytes + minX * 4), cropWidth * 4)
        }
        let rect = CGRect(x: CGFloat(minX) / CGFloat(width), y: 1 - CGFloat(maxY + 1) / CGFloat(height), width: CGFloat(cropWidth) / CGFloat(width), height: CGFloat(cropHeight) / CGFloat(height))
        return .some((DocumentSubject(width: cropWidth, height: cropHeight, rect: rect), surface))
    }
}
