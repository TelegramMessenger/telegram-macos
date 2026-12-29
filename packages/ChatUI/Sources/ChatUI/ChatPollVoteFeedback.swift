import ChatPollRules
import TelegramCore
import InAppSettings
import TelegramUtils
import SceneEffects
import PlatformServices

public enum ChatPollVoteFeedback {
    public static func give(_ poll: TelegramMediaPoll, for id: EngineMessage.Id, interaction: ChatInteraction) {
        Platform.current.haptics.perform(.alignment, performanceTime: .drawCompleted)
        let rules = ChatPollRules(poll)
        guard rules.isQuiz, rules.hasSelected else { return }
        if DeviceSettings.inAppSounds {
            rules.isAnsweredRight ? playSoundEffect(.confetti) : playSoundEffectBeep()
        }
        if rules.isAnsweredRight {
            PlayConfetti(for: interaction.interactionContext.window)
        } else if poll.results.solution != nil {
            interaction.togglePollSolution(id)
        }
    }
}
