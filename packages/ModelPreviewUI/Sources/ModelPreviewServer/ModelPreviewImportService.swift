import Foundation
import IsolatedXPC
import LoomGLTF
import ModelPreviewCore
import PlatformRasterMac
import PlatformServices

public enum ModelPreviewImportService {
    public static func run() -> Never {
        XPCIsolatedHelper.run(ModelPreviewRequest.helper, holdsTransaction: true, channels: host(), messageWork: { _, _ in .failure(.unsupportedInput) })
    }

    static func host() -> IsolatedChannelHost {
        ModelPreviewGLTF.host { data, format, limits in
            let model = try payload(from: data, format: format, limits: limits)
            _ = try ModelPreviewSummary(model, limits: limits)
            return model
        }
    }

    static func payload(from data: Data, format: String, limits: ModelPreviewLimits) throws -> Data {
        if ModelPreviewTrust.gltfFormats.contains(format) {
            return try GLTFImporter.payload(from: data, options: GLTFImportOptions(limits: limits))
        }
        return try ModelReader.payload(from: data, format: format, limits: limits) { image, side in
            MacRaster.thumbnail(of: image, maximumDimension: side).map { ($0.width, $0.height, $0.pixels) }
        }
    }
}
