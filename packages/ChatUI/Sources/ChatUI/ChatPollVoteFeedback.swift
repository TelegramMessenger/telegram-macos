import Foundation
import ChatPollRules
import TelegramCore
import InAppSettings
import TelegramUtils
import SceneEffects
import PlatformServices

public enum ChatPollVoteFeedback {
    static func selected(in poll: TelegramMediaPoll) -> Set<Data> {
        Set(poll.results.voters?.filter(\.selected).map(\.opaqueIdentifier) ?? [])
    }

    public static func give(_ poll: TelegramMediaPoll, for id: EngineMessage.Id, interaction: ChatInteraction) {
        Platform.current.haptics.perform(.alignment, performanceTime: .drawCompleted)
        guard poll.isQuiz, poll.results.voters?.contains(where: \.selected) == true else { return }
        if ChatPollRules(poll).isAnsweredRight {
            if DeviceSettings.inAppSounds, let url = Bundle.main.url(forResource: "confetti", withExtension: "mp3") {
                Platform.current.sounds.playInterfaceEffect(contentsOf: url)
            }
            PlayConfetti(for: interaction.interactionContext.window)
        } else {
            if DeviceSettings.inAppSounds { Platform.current.sounds.playInterfaceBeep() }
            if poll.results.solution != nil {
                interaction.togglePollSolution(id)
            }
        }
    }
}
