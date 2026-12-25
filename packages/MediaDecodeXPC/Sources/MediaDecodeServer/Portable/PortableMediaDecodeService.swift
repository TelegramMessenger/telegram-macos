import Foundation
import IsolatedProcess
import MediaDecodeXPC
import PlatformServices

typealias MediaDecodeServerStream = PortableMediaStream

extension MediaDecodeHelperCore {
    static func residentBytes() -> Int { 0 }

    func reclaimMemory() {}

    func run() -> Never { ProcessIsolatedHelper.run(.mediaDecode, work: answer) }

    func answer(_ request: IsolatedHelperRequest, isCancelled _: () -> Bool) -> Result<Data, IsolatedFailureCode> {
        guard let kind = MediaDecodeCommand.Kind(request.operation), let command = MediaDecodePortableCommand(kind, request.payload) else { return .failure(.malformedInput) }
        let answer: MediaDecodeAnswer
        switch command {
        case let .session(command): answer = perform(command)
        case let .probe(id, size, command): answer = start(id, size: size, .probe(command))
        }
        return .success(MediaDecodeFrames.message(answer.reply, answer.surface).data)
    }

    func facts(_: MediaDecodeCommand, file _: FileHandle) -> MediaDecodeAnswer? { nil }
}
