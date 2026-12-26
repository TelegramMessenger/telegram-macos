import LottiePlayer

public extension LocalAnimatedSticker {
    var playPolicy: LottiePlayPolicy {
        switch self {
        case .smart_guy, .gift, .keychain, .keyboard_typing, .swap_money, .write_words, .sad,
             .success, .monkey_unsee, .monkey_see, .think_spectacular, .dice_idle, .folder, .dart_idle:
            return .once
        case .premium_gift_3, .premium_gift_6, .premium_gift_12, .show_status_read, .show_status_profile,
             .business_hours, .business_location, .business_quick_reply, .business_chatbot,
             .business_away_message, .business_links, .business_greeting_message, .fragment_username,
             .fragment, .ton_logo, .affiliate_link, .freeze_duck, .topics, .success_saved, .device_mac, .device_windows, .device_linux, .device_ubuntu,
             .device_iphone, .device_ipad, .device_android, .device_chrome, .device_safari, .device_firefox:
            return .onceEnd
        default:
            return .loop
        }
    }
}
