import Foundation
import CoreImage
import CoreVideo
import IOSurface
import Vision
import DocumentXPC
import DocumentNative
import BoundedMemory

@available(macOS 14.0, *)
enum DocumentSubjectLifting {
    private static let context = CIContext(options: nil)

    static func lift(image: CGImage, point: CGPoint?, register: (([VNRequest]) -> Void)? = nil) -> (subject: DocumentSubject, surface: IOSurface)?? {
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
        let width = CVPixelBufferGetWidth(mask)
        let height = CVPixelBufferGetHeight(mask)
        guard width > 0, height > 0 else {
            return all
        }
        let x = min(width - 1, max(0, Int(point.x * CGFloat(width))))
        let y = min(height - 1, max(0, Int((1 - point.y) * CGFloat(height))))
        let label = Int(document_pixel_buffer_byte(mask, y, x))
        if label > 0, all.contains(label) {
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
        let rowBytes = width * 4
        guard let pixels = DocumentPixelBytes.render(prefix: Data(), width: width, height: height, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue, draw: { bitmap in
            bitmap.draw(full, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }), pixels.count == rowBytes * height else {
            return nil
        }
        let source = pixels as NSData

        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1
        var line = [UInt8](repeating: 0, count: rowBytes)
        for row in 0 ..< height {
            source.getBytes(&line, range: NSRange(location: row * rowBytes, length: rowBytes))
            var rowHasAlpha = false
            for column in 0 ..< width where line[column * 4 + 3] > 8 {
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
        guard SurfaceBytes.writeRows(pixels, from: minY * rowBytes + minX * 4, sourceRow: rowBytes, rowBytes: cropWidth * 4, rows: cropHeight, to: surface, at: 0, targetRow: surface.bytesPerRow) else {
            return nil
        }
        let rect = CGRect(x: CGFloat(minX) / CGFloat(width), y: 1 - CGFloat(maxY + 1) / CGFloat(height), width: CGFloat(cropWidth) / CGFloat(width), height: CGFloat(cropHeight) / CGFloat(height))
        return .some((DocumentSubject(width: cropWidth, height: cropHeight, rect: rect), surface))
    }
}
