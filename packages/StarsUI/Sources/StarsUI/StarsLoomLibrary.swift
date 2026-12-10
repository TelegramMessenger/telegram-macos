import Cocoa
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramMediaUtils
import TelegramUtils
import TGUIKit
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import SceneEffects
import TelegramTheme

public enum StarsLoomLibrary {
    public static func install(_ libraries: LoomLibraries) {
        libraries.implementSource("stars.recommendedApps") { _, call, update in
            guard let context = screen(call)?.account as? any AccountContextProtocol else { return {} }
            let disposable = (context.engine.peers.recommendedAppPeerIds() |> deliverOnMainQueue).start(next: { ids in
                update(.list((ids ?? []).map { .string(String($0.toInt64())) }))
            })
            return { disposable.dispose() }
        }
        libraries.implement("stars.promoAppParts") { args in
            let markdown = LoomMarkdown.parse(args.first?.text ?? "", bold: false)
            let text = markdown.string as NSString
            var parts: [Value] = []
            var start = 0
            for (range, target) in markdown.links {
                if range.location > start {
                    parts.append(.record(["text": .string(text.substring(with: NSRange(location: start, length: range.location - start)))]))
                }
                parts.append(.record(["text": .string(text.substring(with: range)), "target": .string(target)]))
                start = range.upperBound
            }
            if start < text.length {
                parts.append(.record(["text": .string(text.substring(from: start))]))
            }
            return .list(parts)
        }
        libraries.implementAction("stars.openAppExamples") { _, call in
            guard let context = screen(call)?.account as? any AccountContextProtocol else { return }
            LoomScreens.open("stars.app_examples", context: context, presentation: .modal)
        }
        libraries.implementAction("stars.openRecommendedApp") { args, call in
            guard let screen = screen(call), let context = screen.account as? any AccountContextProtocol,
                  let id = args.first?.asString.flatMap(Int64.init) else { return }
            let request = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: PeerId(id)))
            _ = (request |> deliverOnMainQueue).startStandalone(next: { [weak screen] peer in
                guard screen?.view.window != nil, let peer else { return }
                AppActions.perform(.starsOpenMiniApp, context, peer)
            })
        }
    }

    public static func make(context: any AccountContextProtocol, subscription: Star_Subscription, tableText: LoomHostText? = nil) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.stars])
        libraries.implement("stars.subscriptionDate") { args in
            guard let seconds = args.first?.asInt.flatMap(Int32.init(exactly:)) else { return .null }
            let medium = args.dropFirst().first?.isTruthy == true
            return .string(medium ? stringForMediumDate(timestamp: seconds) : stringForFullDate(timestamp: seconds))
        }
        libraries.implement("stars.subscriptionTable") { args in
            subscriptionTable(args, registry: tableText)
        }
        libraries.implementSource("stars.subscription") { [weak context] _, call, update in
            guard let context, let screen = screen(call) else { return {} }
            let account = context.account
            let peer = subscription.peer._asPeer()
            let previousImages = screen.images
            let avatars = LoomPeerAvatars(account: account, fallback: previousImages)
            avatars.update([peer])
            screen.images = avatars
            let images = screen.images
            let status: String
            let refulfil: Bool
            switch subscription.state {
            case let .active(value):
                status = "active"
                refulfil = value
            case let .cancelled(value):
                status = "cancelled"
                refulfil = value
            case .expired:
                status = "expired"
                refulfil = false
            }
            let subscriptionValue: [String: Value] = [
                "peerTitle": .string(String(decoding: peer.displayTitle.utf16.prefix(400_000), as: UTF16.self)),
                "bot": .bool(peer.isBot),
                "avatar": .string(LoomPeerAvatars.name(peer.id)),
                "title": subscription.native.title.map(Value.string) ?? .null,
                "amount": .int(Int(subscription.amount.value)),
                "amountNanos": .int(Int(subscription.amount.nanos)),
                "date": .int(Int(subscription.date)),
                "renewDate": .int(Int(subscription.renewDate)),
                "status": .string(status),
                "refulfil": .bool(refulfil),
                "inviteHash": subscription.native.inviteHash.map(Value.string) ?? .null,
            ]
            update(.record(subscriptionValue))
            var lastAppearance = appAppearance
            var revision = 0
            let appearance = (appearanceSignal |> deliverOnMainQueue).startStrict(next: { appearance in
                guard appearance != lastAppearance else { return }
                lastAppearance = appearance
                revision += 1
                var updated = subscriptionValue
                updated["layoutRevision"] = .int(revision)
                update(.record(updated))
            })
            return { [weak screen] in
                appearance.dispose()
                if screen?.images === images {
                    screen?.images = previousImages
                }
            }
        }
        libraries.implementAction("stars.openSubscriptionChat") { [weak context] _, _ in
            guard let context else { return }
            AppActions.perform(.starsOpenChat, context, (subscription.peer.id, nil))
        }
        libraries.implementAction("stars.setSubscriptionCancelled") { [weak context] args, _ in
            guard let cancelled = args.first else { return }
            context?.starsSubscriptionsContext.updateSubscription(id: subscription.id, cancel: cancelled.isTruthy)
        }
        libraries.implementAction("stars.fulfilSubscription") { [weak context] _, _ in
            guard let context else { return }
            _ = context.engine.payments.fulfillStarsSubscription(peerId: context.peerId, subscriptionId: subscription.id).startStandalone()
        }
        libraries.implementAction("stars.renewSubscription") { [weak context] _, call in
            guard let context, let hash = subscription.native.inviteHash, !hash.isEmpty else { return }
            weak var window = (call.origin as? NSView)?.window as? Window
            AppActions.perform(.starsOpenInviteHash, context, (hash, { _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    AppActions.perform(.starsOpenChat, context, (subscription.peer.id, nil))
                    if let window {
                        closeAllModals(window: window)
                    }
                }
            }))
        }
        return libraries
    }

    public static func subscriptionPresentation(_ subscription: Star_Subscription) -> [String: Value] {
        if subscription.state == .expired, subscription.native.inviteHash?.isEmpty != false {
            return ["button": .null]
        }
        return [:]
    }

    private static func subscriptionTable(_ args: [Value], registry: LoomHostText? = nil) -> Value {
        guard args.count == 2, case let .list(rows) = args[0], let width = args[1].asDouble else { return .null }
        let colors = theme.colors
        func layout(_ text: String, width: CGFloat, peer: Bool = false) -> LoomHostTextLayout? {
            let font: NSFont = peer ? .medium(.text) : .normal(.text)
            let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: peer ? colors.accentIcon : colors.text])
            return TextSystem.shapeAttributedText(attributed, maxWidth: max(1, width), alignment: .natural, lineLimit: peer ? 1 : nil)
        }

        func register(_ layout: LoomHostTextLayout?, id: String) {
            guard let registry else { return }
            if let layout {
                registry.register(id, layout.withFixedColors())
            } else {
                registry.unregister(id)
            }
        }

        func hostedSpans(_ id: String) -> Value {
            guard let entry = registry?.entry(id) else { return .null }
            return .list([.record([
                "text": .string(entry.layout.string as String),
                "host": .string(id),
                "gen": .int(Int(entry.generation))
            ])])
        }

        let fields = rows.compactMap { row -> LoomRecord? in
            guard case let .record(fields) = row else { return nil }
            return fields
        }
        let labels = fields.map { layout($0["label"]?.text ?? "", width: width / 1.5 - 40) }
        let column = (labels.compactMap { $0?.size.width }.max() ?? 0) + 20
        let values = fields.map { fields in
            let peer = fields["id"]?.text == "peer"
            let valueWidth = width - 40 - column - 20 - (peer ? 25 : 0)
            return layout(fields["value"]?.text ?? "", width: valueWidth, peer: peer)
        }
        let details = zip(fields, zip(labels, values))
        for (fields, text) in details {
            let id = fields["id"]?.text ?? ""
            register(text.0, id: "label." + id)
            register(text.1, id: "value." + id)
        }
        let measured: [Value] = details.map { fields, text in
            let id = fields["id"]?.text ?? ""
            let (label, value) = text
            return .record([
                "labelHeight": .double(Double(label?.size.height ?? 0)),
                "valueHeight": .double(Double(value?.size.height ?? 0)),
                "labelSpans": hostedSpans("label." + id),
                "valueSpans": hostedSpans("value." + id)
            ])
        }
        return .record(["column": .double(column), "rows": .list(measured)])
    }

    public static func promoMedia(_ element: Element, _ changed: @escaping (Value) -> Void) -> LoomNativeControl? {
        guard element.style.image == "scene:goldenStar" else { return nil }
        return StarsSceneView(scene: .goldenStar, star: .shown, background: .token("card"), placement: .fit, interactive: true, size: element.frame.size)
    }

    private static func screen(_ call: LoomCall) -> LoomScreenController? {
        (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }
    }
}
