import AppAnalytics
import Cocoa
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SelectPeersUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramIconsTheme
import TelegramTheme
import TelegramUtils
import TGUIKit

struct CreateGroupStateResult {
    let title: String
    let picture: String?
    let peerIds: [PeerId]
    let autoremoveTimeout: Int32?
    let username: String?
    let isForum: Bool
}

enum CreateGroupLoomLibrary {
    static func peerIds(_ value: Value) -> [PeerId] {
        guard case let .list(items) = value else { return [] }
        return items.compactMap { Int64($0.text).map(PeerId.init) }
    }

    static func ids(_ peerIds: [PeerId]) -> Value {
        .list(peerIds.map { .string(String($0.toInt64())) })
    }

    static func timerTitle(_ seconds: Int) -> String {
        seconds == 0 ? L.privacySettings.globalTimerNever : timeIntervalString(seconds)
    }

    static func suggestedTitle(me: String?, others: [String]) -> String {
        guard let me, !others.isEmpty else { return "" }
        return me + " & " + others.joined(separator: ", ")
    }

    static func result(_ args: [Value], photo: String?, requires: CreateGroupRequires) -> CreateGroupStateResult {
        let autoremove: Int32? = args[4] == .null ? nil : Int32(args[4].asDouble ?? 0)
        return CreateGroupStateResult(title: args[1].text, picture: photo, peerIds: peerIds(args[3]), autoremoveTimeout: autoremove, username: requires.contains(.username) ? args[5].text : nil, isForum: requires.contains(.forum))
    }

    private final class Holder {
        let flow: AnalyticsFlow<AnalyticsFlows.CreateGroup>
        let picker = MetaDisposable()

        init(flow: AnalyticsFlow<AnalyticsFlows.CreateGroup>) {
            self.flow = flow
        }

        deinit {
            picker.dispose()
        }
    }

    static func make(context: any AccountContextProtocol, peerIds initial: [PeerId], defaultText: String, requires: CreateGroupRequires, create: @escaping (CreateGroupStateResult, @escaping (Bool) -> Void) -> Void) -> (libraries: LoomLibraries, images: LoomImageSource) {
        let channelRequires: CreateChannelRequires = requires.contains(.username) ? [.username] : []
        let screen = CreateChannelLoomLibrary.make(context: context, requires: channelRequires, declarations: [LoomTelegramLibraries.createChannel, LoomTelegramLibraries.groupCreate])
        let libraries = screen.libraries
        let holder = Holder(flow: AnalyticsFlow(engine: context.engine))

        libraries.implementSource("groupCreate.suggestedTitle") { _, _, update in
            guard defaultText.isEmpty, initial.count < 5 else {
                update(.string(""))
                return {}
            }
            let signal = context.account.postbox.transaction { transaction -> String in
                suggestedTitle(me: transaction.getPeer(context.peerId)?.compactDisplayTitle, others: initial.compactMap { transaction.getPeer($0)?.compactDisplayTitle })
            } |> deliverOnMainQueue
            let disposable = signal.start(next: { update(.string($0)) })
            return { disposable.dispose() }
        }

        libraries.implementSource("groupCreate.autoremove") { _, _, update in
            update(.null)
            let disposable = (context.engine.privacy.requestAccountPrivacySettings() |> deliverOnMainQueue).start(next: { privacy in
                let timeout = privacy.messageAutoremoveTimeout
                update(.record(["available": .bool(timeout != nil), "timeout": .int(Int(timeout ?? 0))]))
            })
            return { disposable.dispose() }
        }

        libraries.implement("groupCreate.timerTitle") { args in
            .string(timerTitle(Int(args[0].asDouble ?? 0)))
        }

        libraries.implementAction("groupCreate.step") { args, _ in
            if let step = AnalyticsFlows.CreateGroup.Step(rawValue: args[0].text) {
                holder.flow.step(step)
            }
        }

        libraries.implementAction("groupCreate.addMembers") { args, call in
            let event = args[0].text
            holder.picker.set(selectModalPeers(window: context.window, context: context, title: L.compose.selectUsers, settings: [.contacts, .remote], excludePeerIds: peerIds(args[1])).start(next: { picked in
                call.send(event, [ids(picked)])
            }))
        }

        libraries.implementAction("groupCreate.create") { args, call in
            let event = args[0].text
            var photo: String?
            if !args[2].text.isEmpty, let path = screen.photoPath() {
                let copy = NSTemporaryDirectory() + "tg_group_photo_\(arc4random64()).jpg"
                if (try? FileManager.default.copyItem(atPath: path, toPath: copy)) != nil {
                    photo = copy
                }
            }
            create(result(args, photo: photo, requires: requires)) { ok in
                if ok {
                    holder.flow.finish(.success)
                }
                call.send(event, [.bool(ok)])
            }
        }

        return (libraries, ComposeLoomImages(fallback: screen.images))
    }
}

final class ComposeLoomImages: LoomImageSource {
    private let fallback: LoomImageSource?

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    func handles(_ name: String) -> Bool {
        name == "compose.topics" || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        fallback?.appliesTransforms(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name == "compose.topics" else { return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update) }
        update(theme.icons.profile_group_topics, false)
        return nil
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name == "compose.topics" else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        update(theme.icons.profile_group_topics, false)
        return nil
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }
}

func CreateGroupController(context: any AccountContextProtocol, peerIds: [PeerId], defaultText: String = "", requires: CreateGroupRequires = [], create: @escaping (CreateGroupStateResult, @escaping (Bool) -> Void) -> Void) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = CreateGroupLoomLibrary.make(context: context, peerIds: peerIds, defaultText: defaultText, requires: requires, create: create)
    return LoomScreens.make(.bundled(id: "group.create", bundle: .module), environment: environment, account: context, state: [
        "name": .string(defaultText),
        "peerIds": CreateGroupLoomLibrary.ids(peerIds),
        "requiresUsername": .bool(requires.contains(.username)),
        "requiresForum": .bool(requires.contains(.forum)),
    ], libraries: screen.libraries, images: screen.images)
}
