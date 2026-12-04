import AppAnalytics
import InputDataUI
import LoomCore
import Postbox
import TelegramCore

public enum ChannelAdminLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("channel.admins", bundle: .module) { context, arguments in
            guard let peerId = arguments.native("peerId", as: PeerId.self)
                ?? arguments.state["peerId"]?.asInt.map({ PeerId(Int64($0)) })
                ?? arguments.state["peerId"]?.asString.flatMap(Int64.init).map({ PeerId($0) }) else {
                return nil
            }
            return ChannelAdminsLoomLibrary.make(context: context, peerId: peerId)
        }
        LoomScreenRegistry.register("channel.admin", bundle: .module) { context, arguments in
            guard let peerId = arguments.native("peerId", as: PeerId.self)
                ?? arguments.state["peerId"]?.asInt.map({ PeerId(Int64($0)) })
                ?? arguments.state["peerId"]?.asString.flatMap(Int64.init).map({ PeerId($0) }),
                  let adminId = arguments.native("adminId", as: PeerId.self)
                ?? arguments.state["adminId"]?.asInt.map({ PeerId(Int64($0)) })
                ?? arguments.state["adminId"]?.asString.flatMap(Int64.init).map({ PeerId($0) }) else {
                return nil
            }
            let initialParticipant = arguments.native("initialParticipant", as: ChannelParticipant.self)
            let analyticsContext = arguments.native("analyticsContext", as: AnalyticsContext.self)
            let origin = ChannelAdminLoomLibrary.analytics(context: context, peerId: peerId, adminId: adminId, initialParticipant: initialParticipant, inherited: analyticsContext)
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            let updated = arguments.native("updated", as: ((TelegramChatAdminRights?) -> Void).self) ?? { _ in }
            let upgradedToSupergroup = arguments.native("upgradedToSupergroup", as: ((PeerId, @escaping () -> Void) -> Void).self) ?? { _, _ in }
            return ChannelAdminLoomLibrary.make(
                context: context,
                peerId: peerId,
                adminId: adminId,
                initialParticipant: initialParticipant,
                origin: origin,
                updated: updated,
                upgradedToSupergroup: upgradedToSupergroup
            )
        }
    }
}
