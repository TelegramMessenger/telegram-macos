import CallParts
import CCallMedia
import Foundation
import IsolatedProcess
import PlatformServices

public enum CallMediaServer {
    public static func run(_ media: CallMedia) -> Never {
        let host = media.host { channel, opening in
            let decoder = call_media_open(media.rawValue, [UInt8](opening), opening.count)
            guard decoder != 0 else { return nil }
            return IsolatedChannel.Handlers(onMessage: { message in
                guard let answer = answer(of: decoder, to: message.body) else { return channel.close() }
                message.reply?(answer)
            }, onEnd: { call_media_close(decoder) })
        }
        ProcessIsolatedHelper.run(media.helper, prepare: call_media_prepare, channels: host) { _, _ in .failure(.unsupportedInput) }
    }

    private static func answer(of decoder: CallMediaID, to question: Data) -> Data? {
        let count = call_media_ask(decoder, [UInt8](question), question.count)
        guard count > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: count)
        return call_media_copy_answer(decoder, &bytes, count) == count ? Data(bytes) : nil
    }
}
