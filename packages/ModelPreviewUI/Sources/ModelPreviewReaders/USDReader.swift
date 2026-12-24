import Foundation
import LoomModelPayload

enum USDReader {
    static func payload(_ bytes: [UInt8], assembly: ModelAssembly) throws -> ModelPreviewPayload {
        var scene = try USDScene(bytes, assembly: assembly)
        return try scene.payload()
    }
}
