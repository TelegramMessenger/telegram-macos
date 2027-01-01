import Foundation
@_exported import LoomModelPayload
import ModelPreviewPolicy
import PlatformServices

public enum ModelPreviewTrust: UInt32, CaseIterable {
    case standard = 1, plugin = 2

    package static let gltfFormats: Set<String> = ["gltf", "glb"]
    package static let portableFormats = gltfFormats.union(["usdz", "usd", "usda", "usdc", "obj", "stl", "ply"])

    public var limits: ModelPreviewLimits { self == .plugin ? .plugin : .standard }
    package var maximumReplyBytes: Int { limits.maximumReplyBytes }

    package func allows(_ format: String) -> Bool {
        Self.portableFormats.contains(format) && (self == .standard || ModelPreviewLimits.pluginExtensions.contains(format))
    }
}

public extension ModelPreviewLimits {
    var maximumReplyBytes: Int { min(maxPayloadBytes, ModelPreviewAdmission.maximumReplyBytesPerRequest) }
}

package struct ModelPreviewRequest {
    package static let open: UInt16 = 1, upload: UInt16 = 2, download: UInt16 = 3
    package static let messages = IsolatedMessageLimits.channels(maximumMessageBytes: ModelPreviewPages.size + ModelPreviewPages.headerBytes)
    package static let helper: IsolatedHelper = {
        var limits = IsolatedLimits()
        limits.idleTime = 60
        return IsolatedHelper(name: "ModelPreviewService", operations: [], limits: limits, messages: messages)
    }()

    package let trust: ModelPreviewTrust
    package let format: String
    package let count: Int

    package init?(trust: ModelPreviewTrust, format: String, count: Int) {
        guard trust.allows(format), count > 0, count <= trust.limits.maxFileSize else { return nil }
        self.trust = trust
        self.format = format
        self.count = count
    }

    package var encoded: Data {
        var writer = IsolatedWriter()
        writer.put(trust.rawValue)
        writer.put(format)
        writer.put(UInt32(count))
        return writer.data
    }

    package static func read(_ data: Data) -> Self? {
        IsolatedReader.read(data) { reader in
            guard let trust = ModelPreviewTrust(rawValue: try reader.integer()),
                  let request = try Self(trust: trust, format: reader.string(maximum: 4), count: Int(reader.integer(UInt32.self)))
            else { throw IsolatedFailureCode.malformedInput }
            return request
        }
    }
}

package struct ModelPreviewPages {
    package static let size = 1 << 20
    package static let headerBytes = 3 * MemoryLayout<UInt32>.size
    private var bytes = Data()
    package private(set) var total: Int?
    package private(set) var isOverBudget = false
    private let maximum: Int
    private let ticket: ModelPreviewAdmission.Ticket?

    package init(inputCount: Int) {
        maximum = inputCount
        total = inputCount
        ticket = nil
    }

    package init(maximum: Int, ticket: ModelPreviewAdmission.Ticket) {
        self.maximum = maximum
        self.ticket = ticket
    }

    package var received: Int { bytes.count }
    package var complete: Data? { received == total ? bytes : nil }

    package static func page(_ data: Data, at offset: Int) -> Data { page(data.dropFirst(offset).prefix(size), at: offset, of: data.count) }

    package static func page(_ part: Data, at offset: Int, of count: Int) -> Data {
        var writer = IsolatedWriter(capacity: part.count + headerBytes)
        writer.put(UInt32(offset))
        writer.put(UInt32(count))
        writer.put(part)
        return writer.data
    }

    package mutating func append(_ data: Data) -> Bool {
        let page: (Int, Data)? = IsolatedReader.read(data) { reader in
            let offset = Int(try reader.integer(UInt32.self))
            let count = Int(try reader.integer(UInt32.self))
            try reader.check(offset == bytes.count && offset < count && count <= maximum && (total == nil || total == count))
            let part = try reader.slice(maximum: Self.size)
            try reader.check(part.count == min(Self.size, count - offset))
            return (count, part)
        }
        guard let (count, part) = page else { return false }
        if total == nil {
            isOverBudget = ticket?.reserve(count) != true
            guard !isOverBudget else { return false }
            total = count
        }
        if bytes.isEmpty { bytes.reserveCapacity(count) }
        bytes.append(part)
        return true
    }
}
