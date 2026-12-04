import Cocoa
import InputView
import LoomUI
import AvatarUI
import InputTextView
import Translate

func installInputTextViewHooks() {
    var hooks = InputTextViewHooks(checkSendingAbility: { event in
        return FastSettings.checkSendingAbility(for: event)
    })
    hooks.detectLanguage = { text in
        return Translate.detectLanguage(for: text)
    }
    InputTextViewHooks.install(hooks)
    ChatInputTextLabels.make = { LoomAttributedText(frame: .zero) }
}

extension InlineAvatarLayer: @retroactive InputInlineAvatarLayer {
}

extension LoomAttributedText: @retroactive ChatInputTextLabel {
}
