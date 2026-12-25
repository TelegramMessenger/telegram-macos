package enum MiniAppAnswer {
    package typealias Event = (name: String, data: String)

    package enum ShareFailure: String {
        case declined = "USER_DECLINED", notSent = "MESSAGE_SEND_FAILED", unknown = "UNKNOWN_ERROR"
    }

    package static func unsupported(_ request: String) -> Event? {
        switch request {
        case "web_app_check_home_screen": return ("home_screen_checked", #"{"status":"unsupported"}"#)
        case "web_app_add_to_home_screen": return failed("home_screen")
        case "web_app_start_accelerometer", "web_app_stop_accelerometer": return failed("accelerometer")
        case "web_app_start_gyroscope", "web_app_stop_gyroscope": return failed("gyroscope")
        case "web_app_start_device_orientation", "web_app_stop_device_orientation": return failed("device_orientation")
        case "web_app_open_scan_qr_popup": return ("scan_qr_popup_closed", "{}")
        default: return nil
        }
    }

    private static func failed(_ feature: String) -> Event { (feature + "_failed", #"{"error":"UNSUPPORTED"}"#) }
}

package struct MiniAppVisibility {
    private var isVisible = true

    package init() {}

    package mutating func update(hasWindow: Bool, isMinimized: Bool) -> MiniAppAnswer.Event? {
        let isVisible = hasWindow && !isMinimized
        guard isVisible != self.isVisible else { return nil }
        self.isVisible = isVisible
        return ("visibility_changed", #"{"is_visible":\#(isVisible)}"#)
    }
}
