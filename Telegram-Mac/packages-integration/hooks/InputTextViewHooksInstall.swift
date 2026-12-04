import Cocoa
import InputView
import LoomUI
import AvatarUI
import InputTextView

func installInputTextViewHooks() {
    InputTextViewHooks.install(InputTextViewHooks(checkSendingAbility: { event in
        return FastSettings.checkSendingAbility(for: event)
    }))
    ChatInputTextLabels.make = { LoomAttributedText(frame: .zero) }
}

extension InlineAvatarLayer: @retroactive InputInlineAvatarLayer {
}

extension LoomAttributedText: @retroactive ChatInputTextLabel {
}
