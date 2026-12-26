import AppAnalytics
import ChatModeTypes
import InputDataUI
import LoomCore
import TelegramContext

public enum VideoRecorderModal {
    public static var open: (any AccountContextProtocol, [String: Any], @escaping (Value) -> Void) -> LoomPresentable? = { LoomScreens.open("recorder.video", context: $0, native: $1, onResult: $2) }
    private static weak var shown: LoomScreenModal?

    public static var current: LoomScreenModal? { shown }

    public static func present(_ context: any AccountContextProtocol, _ state: ChatRecordingVideoState, _ send: @escaping ([MediaSenderContainer]) -> Void,
                               _ sendRecorded: (([MediaSenderContainer], AnalyticsRecordingRequest?) -> Void)?, _ reset: @escaping () -> Void) -> LoomScreenModal? {
        var native: [String: Any] = ["recording": state, "send": send]
        native["sendRecorded"] = sendRecorded
        let modal = open(context, native) { if $0.asString != "stopped" { reset() } } as? LoomScreenModal
        if let modal { shown = modal }
        return modal
    }

    public static func close() { shown?.close() }
}
