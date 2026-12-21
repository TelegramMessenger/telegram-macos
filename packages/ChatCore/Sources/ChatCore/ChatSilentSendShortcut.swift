import Cocoa
import Strings
import LoomAppKit; import TelegramTheme

public enum ChatSilentSendShortcut {
    public static let keyEquivalent = "\r"
    public static let modifierFlags: NSEvent.ModifierFlags = [.command, .shift]

    public static func matches(_ event: NSEvent) -> Bool {
        return event.type == .keyDown
            && (event.keyCode == KeyboardKey.Return.rawValue || event.keyCode == KeyboardKey.KeypadEnter.rawValue)
            && event.modifierFlags.intersection([.command, .shift, .option, .control]) == modifierFlags
    }

    public static func isAvailable(for interaction: ChatInteraction) -> Bool {
        let presentation = interaction.presentation
        guard let peer = presentation.peer else {
            return false
        }
        return peer.id != interaction.interactionContext.account.peerId
            && presentation.state == .normal
            && presentation.slowMode?.hasLocked != true
            && presentation.recordingState == nil
            && interaction.voiceTranscriptionStorage.map(ChatCoreHooks.shared.isVoiceTranscriptionActive) != true
    }

    public static func invoke(in items: [ContextMenuItem]?) {
        items?.first(where: {
            $0.keyEquivalent == keyEquivalent && $0.keyEquivalentModifierMask == modifierFlags && $0.isEnabled && !$0.isHidden
        })?.handler?()
    }
}
