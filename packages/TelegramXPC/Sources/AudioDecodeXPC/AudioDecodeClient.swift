import AudioDecodeCore
import Foundation
import PlatformServices

public final class AudioDecodeClient {
    public static let shared = AudioDecodeClient()

    private let service: () -> IsolatedService

    public init(service: @escaping () -> IsolatedService = { Platform.current.isolatedService(.audioDecode) }) {
        self.service = service
    }

    public func decodeSync(_ data: Data, fileExtension: String, timeout: TimeInterval = 15) throws -> Data {
        guard #available(macOS 10.15, *) else { throw IsolatedServiceError.unavailable }
        guard let request = AudioDecodeRequest(data, fileExtension: fileExtension) else { throw IsolatedServiceError.invalidRequest }
        return try service().submitAndWait(.audioDecode, payload: request.payload, timeout: timeout)
    }
}
