import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import PhoneNumberUtils
import ChatHistoryModel
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils
import HiddenChats

struct ChatUserInfoCardContent {
    struct Attribute {
        let name: NSAttributedString
        let value: NSAttributedString
    }

    let title: NSAttributedString
    let footer: NSAttributedString
    let attributes: [Attribute]
    let peerId: PeerId
    let groupsCount: Int

    init(settings: PeerStatusSettings, peer: EnginePeer, commonGroups: GroupsInCommonState?, presentation: TelegramPresentationTheme, context: any AccountContextProtocol) {
        let countries = ChatHistoryUIHooks.shared.currentCountriesConfiguration(context).with { $0 }
        let color = TelegramUtilsHooks.shared.isLite(.blur) ? presentation.colors.text : presentation.chatServiceItemTextColor
        let secondary = color.withAlphaComponent(0.8)
        let groupsCount: Int
        if let commonGroups {
            let visibility = HiddenChatsContext.context(for: context.account).current
            let hiddenCount = commonGroups.peers.filter { !visibility.isVisible($0.peerId) }.count
            groupsCount = max(0, (commonGroups.count ?? 0) - hiddenCount)
        } else {
            groupsCount = 0
        }
        self.groupsCount = groupsCount
        self.peerId = peer.id
        self.title = .initialize(string: peer._asPeer().displayTitle, color: color, font: .medium(.header))
        self.footer = .initialize(string: L.chat.serviceNotOfficial, color: secondary, font: .normal(.text))

        func attribute(_ name: String, _ value: String?) -> Attribute {
            Attribute(name: .initialize(string: name, color: secondary, font: .normal(.text)),
                      value: .initialize(string: value, color: color, font: .medium(.text)))
        }

        var attributes: [Attribute] = []
        if let registrationDate = settings.registrationDate {
            attributes.append(attribute(L.chatEmpty.userInfoRegistration, formatMonthYear(registrationDate, locale: appAppearance.locale)))
        }
        if let phoneCountry = settings.phoneCountry, let country = countries.countries.first(where: { $0.id == phoneCountry }) {
            attributes.append(attribute(L.chatEmpty.userInfoPhoneNumber, emojiFlagForISOCountryCode(phoneCountry) + " " + country.name))
        }
        if groupsCount > 0 {
            attributes.append(attribute(L.chatEmpty.userInfoCommonGroups, L.chat.serviceGroupsInCommon(groupsCount)))
        }
        self.attributes = attributes
    }

    func openCommonGroups(_ interaction: ChatInteraction) {
        guard groupsCount > 0 else { return }
        let origin = interaction.captureAnalyticsContext(sourcePeerId: peerId)
        ChatNavigationHooks.shared.pushGroupsInCommonObserved(interaction.interactionContext, peerId, analyticsContext: origin)
    }
}
