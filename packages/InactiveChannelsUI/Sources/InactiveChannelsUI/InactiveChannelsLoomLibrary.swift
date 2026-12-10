import LockdownDialogs
import AppAnalytics
import Cocoa
import Foundation
import HiddenChatHooks
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramUtils

public extension AppAction where Input == AnalyticsContext, Output == Void {
    static var inactiveChannelsOpenPremium: Self { .init("inactiveChannels.openPremium") }
}

public enum InactiveSource: String {
    case join = "Join.ChannelsTooMuch"
    case create = "Create.ChannelsTooMuch"
    case upgrade = "Upgrade.ChannelsTooMuch"
    case invite = "Invite.ChannelsTooMuch"
}

struct InactiveChannelsPeer: Equatable {
    let peer: EnginePeer
    let lastActivityDate: Int32
}

enum InactiveChannelsLoomLibrary {
    static func make(context: any AccountContextProtocol, analyticsContext: AnalyticsContext?) -> LoomLibraries {
        let channels = combineLatest(
            context.engine.peers.inactiveChannelList() |> delay(0.5, queue: .mainQueue()),
            FeatureHiddenChatsHooks.context(for: context.account).visibility
        )
        |> map { channels, visibility -> [InactiveChannelsPeer]? in
            channels.filter { visibility.isVisible($0.peer.id) }.map {
                InactiveChannelsPeer(peer: $0.peer, lastActivityDate: $0.lastActivityDate)
            }
        }
        return make(context: context, analyticsContext: analyticsContext, channels: channels, isPremium: context.isPremium, premiumIsBlocked: context.premiumIsBlocked)
    }

    static func make(
        context: any AccountContextProtocol,
        analyticsContext: AnalyticsContext?,
        channels: Signal<[InactiveChannelsPeer]?, NoError>,
        isPremium: Bool,
        premiumIsBlocked: Bool
    ) -> LoomLibraries {
        let origin = analyticsContext ?? Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: Analytics.shared.unresolvedContext())
        let avatars = LoomPeerAvatars(account: context.account)
        let libraries = LoomLibraries([LoomTelegramLibraries.inactiveChannels])
        let limits = context.premiumLimits
        var visiblePeers: [String: InactiveChannelsPeer] = [:]
        var leaving = false

        func record(_ rows: [InactiveChannelsPeer]?) -> Value {
            .record([
                "isPremium": .bool(isPremium),
                "premiumIsBlocked": .bool(premiumIsBlocked),
                "freeLimit": .int(Int(limits.channels_limit_default)),
                "premiumLimit": .int(Int(limits.channels_limit_premium)),
                "channels": rows.map { rows in
                    .list(rows.map { row in
                        let peer = row.peer._asPeer()
                        return .record([
                            "id": .string(String(peer.id.toInt64())),
                            "title": .string(peer.displayTitle),
                            "compactTitle": .string(peer.compactDisplayTitle),
                            "activity": inactiveChannelsActivity(row.lastActivityDate),
                            "avatar": .string(LoomPeerAvatars.name(peer.id)),
                        ])
                    })
                } ?? .null,
            ])
        }

        libraries.implementSource("inactiveChannels.state") { _, call, update in
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                screen.images = avatars
            }
            update(record(nil))
            let disposable = origin.preservingPresentation(channels |> deliverOnMainQueue).start(next: { rows in
                let peers = rows ?? []
                visiblePeers = Dictionary(peers.map { (String($0.peer.id.toInt64()), $0) }, uniquingKeysWith: { first, _ in first })
                avatars.update(peers.map { $0.peer._asPeer() })
                update(record(rows))
            })
            return { disposable.dispose() }
        }

        libraries.implementAction("inactiveChannels.upgrade") { _, _ in
            guard !isPremium, !premiumIsBlocked, !leaving else { return }
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            AppActions.perform(.inactiveChannelsOpenPremium, context, origin)
        }

        libraries.implementAction("inactiveChannels.leave") { args, _ in
            guard !leaving, case let .list(ids) = args[0] else { return }
            let peers = ids.compactMap { visiblePeers[$0.text]?.peer }
            guard !peers.isEmpty else { return }
            leaving = true
            let removalContext = peers.reduce(origin) { $0.restricting(peerId: $1.id) }
            let title = args[1].text
            let information = args[2].text
            let action = args[3].text
            DispatchQueue.main.async {
                let presentation = removalContext.beginPresentation()
                defer { presentation.end() }
                confirmLockdownDestructiveAction(for: context.window, title: title, information: information, action: action) { confirmed in
                    guard confirmed else { return }
                    let remove = combineLatest(peers.map { context.engine.peers.removePeerChat(peerId: $0.id, reportChatSpam: false) }) |> ignoreValues
                    let signal = context.engine.peers.ensurePeersAreLocallyAvailable(peers: peers) |> then(remove)
                    _ = removalContext.preservingPresentation(showModalProgress(signal: signal, for: context.window)).start()
                }
            }
        }
        return libraries
    }
}

private func inactiveChannelsActivity(_ timestamp: Int32) -> Value {
    let calendar = Calendar(identifier: .gregorian)
    let activity = calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(timestamp)))
    let now = calendar.startOfDay(for: Date())
    let elapsed = calendar.dateComponents([.year, .month, .day], from: min(activity, now), to: now)
    let years = elapsed.year ?? 0
    let months = elapsed.month ?? 0
    if years > 0 {
        return ["unit": "year", "count": .int(years + (months > 6 ? 1 : 0))]
    }
    if months > 0 {
        return ["unit": "month", "count": .int(months)]
    }
    let weeks = Int((Double(elapsed.day ?? 0) / 7).rounded())
    return ["unit": "week", "count": .int(weeks)]
}

public func showInactiveChannels(context: any AccountContextProtocol, source: InactiveSource) {
    showInactiveChannels(context: context, source: source, analyticsContext: nil)
}

public func showInactiveChannels(context: any AccountContextProtocol, source: InactiveSource, analyticsContext: AnalyticsContext?) {
    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
    let presentation = origin.beginPresentation()
    defer { presentation.end() }
    guard let controller = LoomScreens.modal("channel.inactive", context: context, state: ["reason": .string(source.rawValue)], native: ["analyticsContext": origin]) else { return }
    controller.analyticsContext = origin
    (controller as? LoomModalController)?.screen.analyticsContext = origin
    showModal(with: controller, for: context.window)
}
