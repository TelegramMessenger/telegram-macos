import TelegramHelpers
import ChatHistoryModel
import HiddenChats
import LoomCore
import Postbox
import TelegramContext
import TelegramHelpers
import TelegramTheme
import TelegramUtils

struct ChatUserInfoCardContent {
    let facts: Value
    let theme: TelegramPresentationTheme
    let peerId: PeerId

    init?(entry: ChatHistoryEntry, interaction: ChatInteraction) {
        guard case let .userInfo(settings, peer, groups, _, _, theme) = entry else { return nil }
        let context = interaction.interactionContext
        let countries = currentCountries.with { $0 }
        let country = settings.phoneCountry.flatMap { code in countries.countries.first { $0.id == code } }
        let visibility = HiddenChatsContext.context(for: context.account).current
        let hidden = groups?.peers.filter { !visibility.isVisible($0.peerId) }.count ?? 0
        facts = .record([
            "title": .string(peer._asPeer().displayTitle), "locale": .string(appAppearance.locale.identifier),
            "registration": settings.registrationDate.map(Value.string) ?? .null,
            "code": settings.phoneCountry.map(Value.string) ?? .null, "country": country.map { .string($0.name) } ?? .null,
            "groups": .int(Int(groups?.count ?? 0)), "hidden": .int(hidden)
        ])
        self.peerId = peer.id
        self.theme = theme
    }

    func openCommonGroups(_ interaction: ChatInteraction) {
        let origin = interaction.captureAnalyticsContext(sourcePeerId: peerId)
        ChatNavigationHooks.shared.pushGroupsInCommonObserved(interaction.interactionContext, peerId, analyticsContext: origin)
    }
}
