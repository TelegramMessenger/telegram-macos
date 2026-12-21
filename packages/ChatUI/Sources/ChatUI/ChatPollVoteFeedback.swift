import TelegramCore
import Postbox
import InAppSettings
import TelegramUtils
import SceneEffects
import PlatformServices

public enum ChatPollVoteFeedback {
    public static func give(_ message: Message, interaction: ChatInteraction) {
        Platform.current.haptics.perform(.alignment, performanceTime: .drawCompleted)
        guard let poll = message.anyMedia as? TelegramMediaPoll, poll.isQuiz,
              let selected = poll.results.voters?.first(where: { $0.selected }) else { return }
        if selected.isCorrect {
            PlayConfetti(for: interaction.interactionContext.window)
            if FastSettings.inAppSounds {
                playSoundEffect(.confetti)
            }
        } else {
            if FastSettings.inAppSounds {
                playSoundEffectBeep()
            }
            if poll.results.solution != nil {
                interaction.togglePollSolution(message.id)
            }
        }
    }
}
