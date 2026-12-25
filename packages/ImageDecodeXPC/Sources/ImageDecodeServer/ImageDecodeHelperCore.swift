import Foundation
import ImageDecodeCore
import ImageDecodeTransport
import IsolatedXPC
import PlatformServices

public enum ImageDecodeService {
    public static func run() -> Never { XPCIsolatedHelper.run(.imageDecode, messageWork: ImageDecodeHelperCore().answer) }

    public static func headless() -> IsolatedService { HeadlessIsolatedHelpers.service(.imageDecode, messageWork: ImageDecodeHelperCore().answer) }
}

final class ImageDecodeHelperCore {
    private let admission = ImageDecodeServiceAdmission()
    private let owner = UUID()
    private let sources = SourceSessions()

    func answer(_ request: IsolatedHelperRequest, isCancelled: () -> Bool) -> Result<IsolatedMessage, IsolatedFailureCode> {
        ImageDecodeOperation(request.operation) == .warmUp ? .success(IsolatedMessage(Data())) : decode(request.message)
    }

    func decode(_ message: IsolatedMessage) -> Result<IsolatedMessage, IsolatedFailureCode> {
        autoreleasepool {
            guard let decode = ImageDecodeRequest(message), let options = DecodeOptions(decode) else { return .failure(.malformedInput) }
            sources.end(decode.endedSessions)
            guard let ticket = admission.reserve(owner: owner, bytes: options.inputBytes(decode.source)) else { return .failure(.resourceLimit) }
            defer { ticket.release() }
            let session = decode.session == 0 ? nil : sources.session(decode.session)
            var output: ImageDecodeServiceAdmission.Ticket?
            let reply = ImageDecodeEngine.decode(decode.source, options: options, session: session, retainOutput: { output = $0 })
            return withExtendedLifetime(output) { reply.map(\.message) }
        }
    }
}

typealias SourceSessions = ImageDecodeSourceSessions<ImageDecodeEngine.Source, DecodeOptions>

extension ImageDecodeSourceSessions where Source == ImageDecodeEngine.Source, Options == DecodeOptions {
    convenience init() { self.init { ImageDecodeEngine.SourceSession() } }
}
