import ChatPollRules
import TelegramCore
import InAppSettings
import TelegramUtils
import SceneEffects
import PlatformServices

public enum ChatPollVoteFeedback {
    public static func give(_ poll: TelegramMediaPoll, for id: EngineMessage.Id, interaction: ChatInteraction) {
        Platform.current.haptics.perform(.alignment, performanceTime: .drawCompleted)
        guard poll.isQuiz, poll.results.voters?.contains(where: \.selected) == true else { return }
        let correct = ChatPollRules(poll).isAnsweredRight
        if DeviceSettings.inAppSounds {
            correct ? playSoundEffect(.confetti) : playSoundEffectBeep()
        }
        if correct {
            PlayConfetti(for: interaction.interactionContext.window)
        } else if poll.results.solution != nil {
            interaction.togglePollSolution(id)
        }
    }
}
