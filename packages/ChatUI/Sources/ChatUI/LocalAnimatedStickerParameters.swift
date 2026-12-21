import LocalAnimations
import TelegramMedia

extension LocalAnimatedSticker {
    public var parameters: ChatAnimatedStickerMediaLayoutParameters {
        let policy: LottiePlayPolicy
        switch self {
        case .brilliant_static, .brilliant_loading, .fly_dollar, .chiken_born, .new_folder, .folder_empty:
            policy = .loop
        case .smart_guy, .gift, .keychain, .keyboard_typing, .swap_money, .write_words, .sad,
             .success, .monkey_unsee, .monkey_see, .think_spectacular, .dice_idle, .folder, .dart_idle:
            policy = .once
        case .premium_gift_3, .premium_gift_6, .premium_gift_12, .show_status_read, .show_status_profile,
             .business_hours, .business_location, .business_quick_reply, .business_chatbot,
             .business_away_message, .business_links, .business_greeting_message, .fragment_username,
             .fragment, .ton_logo, .affiliate_link, .freeze_duck, .topics, .success_saved:
            policy = .onceEnd
        default:
            policy = .loop
        }
        return ChatAnimatedStickerMediaLayoutParameters(playPolicy: policy, media: file)
    }
}
