import TelegramCore
import InAppSettings
import TelegramUtils
import SceneEffects
import PlatformServices

public enum ChatPollVoteFeedback {
    public static func give(_ poll: TelegramMediaPoll, for id: EngineMessage.Id, interaction: ChatInteraction) {
        Platform.current.haptics.perform(.alignment, performanceTime: .drawCompleted)
        guard poll.isQuiz, let selected = poll.results.voters?.first(where: { $0.selected }) else { return }
        if selected.isCorrect {
            PlayConfetti(for: interaction.interactionContext.window)
            if DeviceSettings.inAppSounds {
                playSoundEffect(.confetti)
            }
        } else {
            if DeviceSettings.inAppSounds {
                playSoundEffectBeep()
            }
            if poll.results.solution != nil {
                interaction.togglePollSolution(id)
            }
        }
    }
}
