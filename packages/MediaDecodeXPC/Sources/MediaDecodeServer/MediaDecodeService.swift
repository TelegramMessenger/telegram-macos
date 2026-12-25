import Foundation
import IsolatedXPC
import MacVideoPixels
import MediaDecodeFFmpeg
import MediaDecodeXPC
import PlatformServices

typealias MediaDecodeServerStream = MediaDecodeHelperStream

extension MediaDecodeHelperCore {
    private static let isWarm: Bool = {
        (MDDecoderPrewarm()?.takeRetainedValue()).flatMap { MacVideoPixels($0).surface }.map { MediaDecodeLimits.validSurface($0.frame) } ?? false
    }()

    static func residentBytes() -> Int { Int(clamping: MDDecoderResidentBytes()) }

    func reclaimMemory() { MDDecoderReclaimMemory() }

    func run() -> Never { XPCIsolatedHelper.run(.mediaDecode, holdsTransaction: true, messageWork: answer) }

    func answer(_ request: IsolatedHelperRequest, isCancelled: () -> Bool) -> Result<IsolatedMessage, IsolatedFailureCode> {
        guard let kind = MediaDecodeCommand.Kind(request.operation), let command = MediaDecodeCommand(kind, request.payload) else { return .failure(.malformedInput) }
        guard command != .warmUp || Self.isWarm else { return .failure(.internalError) }
        let answer = autoreleasepool { perform(command, file: request.attachments.files.first) }
        return .success(IsolatedMessage(answer.reply.data, attachments: IsolatedAttachments(surfaces: answer.surface.map { [$0] } ?? [])))
    }

    func facts(_ command: MediaDecodeCommand, file: FileHandle) -> MediaDecodeAnswer? {
        switch command {
        case let .timing(fragment): return MediaDecodeTimingProbe.read(file: file, fragment: fragment).map { MediaDecodeAnswer(MediaDecodeReply(.facts, values: $0)) }
        case let .metadata(fileExtension):
            return MediaDecodeMetadataProbe.read(file: file, fileExtension: fileExtension).map { MediaDecodeAnswer(MediaDecodeReply(.facts, values: $0.values, title: $0.title, performer: $0.performer)) }
        default: return nil
        }
    }
}
