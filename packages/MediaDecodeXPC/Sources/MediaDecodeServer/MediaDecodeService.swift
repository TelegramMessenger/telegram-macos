import Foundation
import IsolatedXPC
import MacVideoPixels
import MediaDecodeFFmpeg
import MediaDecodeTransport
import MediaDecodeXPC
import PlatformServices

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
        let answer = autoreleasepool { perform(command, file: request.attachments.files.first, isCancelled: isCancelled) }
        return .success(IsolatedMessage(answer.reply.data, attachments: IsolatedAttachments(surfaces: answer.surface.map { [$0] } ?? [])))
    }

    func facts(_ command: MediaDecodeCommand, file: FileHandle) -> MediaDecodeAnswer? {
        switch command {
        case let .timing(fragment): return MediaDecodeAnswer(facts: MediaDecodeTimingProbe.read(file: file, fragment: fragment))
        case let .metadata(fileExtension):
            return MediaDecodeMetadataProbe.read(file: file, fileExtension: fileExtension).map { MediaDecodeAnswer(MediaDecodeReply(.facts, values: $0.values, title: $0.title, performer: $0.performer)) }
        default: return nil
        }
    }
}

public extension MediaDecodeTimingProbe {
    static func read(file: FileHandle, fragment: Bool) -> [Int64]? {
        if fragment, let facts = fragmentValues(file.fileDescriptor) { return facts }
        var timing = MDMediaTiming()
        return MDProbeTiming(file.fileDescriptor, &timing) ? values(timing) : nil
    }

    private static func fragmentValues(_ descriptor: Int32) -> [Int64]? {
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0, info.st_size <= 64 * 1024 * 1024 else { return nil }
        for count in fragmentReads(size: info.st_size) {
            guard let head = MDFileCopyBytes(descriptor, count) as Data? else { return nil }
            if let facts = values(ofFragment: head, size: info.st_size) { return facts }
        }
        return nil
    }
}
