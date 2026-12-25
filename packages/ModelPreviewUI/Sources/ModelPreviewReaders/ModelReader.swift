import Foundation
import LoomModelPayload

public enum ModelReader {
    public static let formats: Set<String> = ["usdz", "usd", "usda", "usdc", "obj", "stl", "ply"]

    public static func payload(from data: Data, format: String, limits: ModelPreviewLimits = .standard,
                               resources: ModelReaderResources = ModelReaderResources()) throws -> ModelPreviewPayload {
        guard formats.contains(format) else { throw ModelReaderError.unsupportedFormat }
        guard Int64(data.count) <= limits.maxFileSize else { throw ModelReaderError.tooLarge }
        guard !data.isEmpty else { throw ModelReaderError.emptyModel }
        let bytes = [UInt8](data)
        var assembly = ModelAssembly(limits: limits, resources: resources)
        switch format {
        case "obj": try OBJReader.read(bytes, into: &assembly)
        case "stl": try STLReader.read(bytes, into: &assembly)
        case "ply": try PLYReader.read(bytes, into: &assembly)
        default: return try USDReader.payload(bytes, assembly: assembly)
        }
        return try assembly.payload()
    }
}
