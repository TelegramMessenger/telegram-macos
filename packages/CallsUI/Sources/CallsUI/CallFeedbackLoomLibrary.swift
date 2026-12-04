import Cocoa
import TelegramCore
import SwiftSignalKit
import TelegramContext
import InputDataUI
import LoomCore

public enum CallFeedbackLoom {
    public static func install(_ libraries: LoomLibraries) {
        libraries.implementAction("calls.rate") { args, call in
            guard args.count == 5, let view = call.origin as? NSView, let context = LoomScreenController.owner(of: view)?.account as? any AccountContextProtocol else { return }
            guard case let .record(fields) = args[0], let id = fields["id"]?.asInt, let accessHash = fields["accessHash"]?.asInt, let stars = args[1].asInt else { return }
            let callId = CallId(id: Int64(id), accessHash: Int64(accessHash))
            _ = rateCallAndSendLogs(context: context, callId: callId, starsCount: stars, comment: args[2].text, userInitiated: args[3].isTruthy, includeLogs: args[4].isTruthy).start()
        }
    }

    public static func state(callId: CallId, starsCount: Int, userInitiated: Bool, isVideo: Bool) -> [String: Value] {
        return [
            "call": .record(["id": .int(Int(callId.id)), "accessHash": .int(Int(callId.accessHash))]),
            "stars": .int(starsCount),
            "userInitiated": .bool(userInitiated),
            "video": .bool(isVideo),
        ]
    }
}
