import Foundation
import BoundedMemory
import DocumentRecords
import PlatformRasterMac

public enum DocumentPixelBytes {
    static func appendRows(of image: CGImage, rowBytes row: Int, to data: inout Data) -> Bool {
        let stride = image.bytesPerRow, height = image.height
        guard row > 0, height > 0, stride >= row, let source = image.dataProvider?.data, stride <= CFDataGetLength(source) / height,
              let rows = HeapBytes.rows(of: source, sourceRow: stride, rowBytes: row, rows: height, prefix: data) else { return false }
        data = rows
        return true
    }
}

struct DocumentInputRaster {
    var allocate = DocumentLimits.makeSurface

    func request(_ kind: DocumentRequest.Kind, data: Data, input: DocumentInputImage, cancellation: DocumentCancellation) -> DocumentRequest? {
        let plan = input.plan
        guard let surface = allocate(plan.pixels.width, plan.pixels.height, false, plan.bgra),
              !cancellation.isCancelled, plan.accepts(DocumentLimits.surfaceLayout(surface)),
              SurfaceBytes.draw(input.image, in: surface, space: input.space, plan.bgra ? .bgra : .rgba), !cancellation.isCancelled else { return nil }
        return DocumentRequest(kind, data: data, surface: surface)
    }
}
