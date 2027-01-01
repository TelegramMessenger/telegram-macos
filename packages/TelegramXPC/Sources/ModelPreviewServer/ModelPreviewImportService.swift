import Foundation
import IsolatedXPC
import ModelPreviewCore
import PlatformRasterMac
import PlatformServices

public enum ModelPreviewImportService {
    public static func run() -> Never {
        XPCIsolatedHelper.run(ModelPreviewRequest.helper, holdsTransaction: true, channels: host(), messageWork: { _, _ in .failure(.unsupportedInput) })
    }

    static func host() -> IsolatedChannelHost {
        ModelPreviewGLTF.host { try payload(from: $0, format: $1, limits: $2) }
    }

    static func payload(from data: Data, format: String, limits: ModelPreviewLimits) throws -> Data {
        try ModelPreviewGLTF.payload(from: data, format: format, limits: limits) { image, side in
            MacRaster.thumbnail(of: image, maximumDimension: side).map { ($0.width, $0.height, $0.pixels) }
        }
    }
}
