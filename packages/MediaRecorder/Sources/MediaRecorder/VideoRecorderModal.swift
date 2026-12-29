import AppAnalytics
import ChatModeTypes
import InputDataUI
import LoomCore
import SwiftSignalKit
import TelegramContext

public enum VideoRecorderModal {
    public typealias Submit = (Signal<[MediaSenderContainer], NoError>, AnalyticsRecordingRequest?) -> Void

    public static var open: (any AccountContextProtocol, [String: Any], @escaping (Value) -> Void) -> LoomPresentable? = { LoomScreens.open("recorder.video", context: $0, native: $1, onResult: $2) }
    private static weak var shown: LoomScreenModal?

    public static var current: LoomScreenModal? { shown }

    public static func present(_ context: any AccountContextProtocol, _ state: ChatRecordingVideoState, _ submit: @escaping Submit, _ reset: @escaping () -> Void) -> LoomScreenModal? {
        let modal = open(context, ["recording": state, "submit": submit]) { if $0.asString != "stopped" { reset() } } as? LoomScreenModal
        if let modal { shown = modal }
        return modal
    }

    public static func close() { shown?.close() }
}
