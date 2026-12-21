import InputDataUI
import Postbox
import Foundation
import TelegramContext
import TelegramCore
import TelegramTheme
import LoomCore
import TelegramUtils

public enum StoriesLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("stories.live.starmessage", bundle: .module, requiresAccount: true) { _, args in
            guard let context = args.context, let me = context.myPeer.map(EnginePeer.init),
                  let presentation: TelegramPresentationTheme = args.native("presentation") else { return nil }
            let preview = StoryStreamPreview(context: context, myPeer: me, text: args.state["text"]?.asString ?? "", entities: args.native("entities") ?? [])
            let peer: EnginePeer? = args.native("peer")
            var config = LoomScreenConfiguration(environment: InputDataUIHooks.shared.loomEnvironment(presentation),
                state: preview.initialState(amount: Int64(args.state["amount"]?.asInt ?? 10), peerTitle: peer?._asPeer().displayTitle ?? ""),
                images: preview.images.source, hostTextRegistry: preview.registry, presentation: presentation, onResult: { result in
                    if case let .record(fields) = result, fields["topUp"]?.isTruthy == true, let amount = fields["amount"]?.asInt {
                        StoriesHooks.shared.showStarsTopupPurchase(context, me, Int64(amount), context.window)
                    }
                }, configure: { content in
                    guard let screen = (content as? LoomScreenModal)?.screen else { return }
                    screen.onPublish = { [weak screen] value in
                        if let amount = value.asInt { screen?.set("preview", preview.record(stars: Int64(amount))) }
                    }
                })
            config.buttonTheme = { .init(text: presentation.colors.text, background: presentation.colors.background, listBackground: presentation.colors.background) }
            return config
        }
        LoomScreenRegistry.register("stories.stealthmode", bundle: .module)
        LoomScreenRegistry.registerScreen("stories.viewer", bundle: .module, requiresAccount: true) { _, args in
            guard let context = args.context, let stories = args.native("stories", as: (any StoryContentContext).self) else { return nil }
            return StoryViewerLoomLibrary.Session(context: context, stories: stories, initialId: args.native("initial"), analyticsContext: args.native("analytics")).build()
        }
        LoomScreenRegistry.registerScreen("stories.search_results", bundle: .module, requiresAccount: true) { _, args in
            guard let context = args.context, let source = args.native("source", as: SearchStoryListContext.Source.self),
                  let presentation = args.native("presentation", as: TelegramPresentationTheme.self) else { return nil }
            return storySearchScreen(context: context, source: source, presentation: presentation,
                                     existingsContext: args.native("list"), analyticsContext: args.native("analytics"))
        }
        LoomScreenRegistry.registerScreen("stories.select", bundle: .module, requiresAccount: true) { _, args in
            guard let context = args.context, let folderId = args.native("folderId", as: Int64.self),
                  let peerId = args.native("peerId", as: PeerId.self),
                  let callback = args.native("callback", as: (([EngineStoryItem], [EngineStoryItem]) -> Void).self) else { return nil }
            return storyAlbumScreen(context: context, window: args.native("window") ?? context.window, folderId: folderId,
                                    peerId: peerId, listContext: args.native("list"), albumContext: args.native("album"), callback: callback)
        }
        LoomScreenRegistry.registerScreen("stories.creation", bundle: .module, requiresAccount: true) { _, args in
            guard let context = args.context, let environment = InputDataUIHooks.shared.loomEnvironment(TelegramThemeHooks.shared.darkAppearance()) else { return nil }
            let bundle = StoryCreationSurface.make(context: context, initialSender: args.native("initialSender") ?? "")
            return LoomScreenConfiguration(environment: environment, state: ["session": .string(bundle.key)], libraries: bundle.libraries,
                media: bundle.media, layers: bundle.layers, images: bundle.images, configure: { controller in
                    guard let screen = (controller as? LoomScreenModal)?.screen else { return }
                    screen.onPublish = { [weak screen] in bundle.publish($0, screen?.loomView) }
                    screen.onEvent = { event, values in
                        if event == "viewport", values.count == 2, let width = values[0].asDouble, let height = values[1].asDouble {
                            bundle.resizeViewport(CGSize(width: width, height: height))
                        }
                    }
                })
        }
        LoomScreenRegistry.registerScreen("stories.privacy", bundle: .module, requiresAccount: true) { _, args in
            guard let context = args.context, let reason = args.native("reason", as: StoryPrivacyReason.self),
                  let presentation = args.native("presentation", as: TelegramPresentationTheme.self) else { return nil }
            return storyPostScreen(context: context, presentation: presentation, reason: reason, text: args.native("text"),
                                   initialCaption: args.native("caption"), initialPeriodHours: args.native("period") ?? 24)
        }
        LoomScreenRegistry.registerScreen("stories.viewers", bundle: .module, requiresAccount: true) { _, args in
            guard let context = args.context, let list = args.native("list", as: EngineStoryViewListContext.self),
                  let peerId = args.native("peerId", as: PeerId.self), let story = args.native("story", as: EngineStoryItem.self) else { return nil }
            return storyViewersScreen(context: context, list: list, peerId: peerId, isChannel: args.native("isChannel") ?? false,
                                      story: story, presentation: darkAppearance, analyticsContext: args.native("analyticsContext"))
        }
        AppActions.register(.featurePreloadStoryMedia) { context, info in
            preloadStoryMedia(context: context, info: info)
        }
        AppActions.register(.featureShowStoryCreator) { context, input in
            showStoryCreator(context: context, window: input.0, source: input.1)
        }
        AppActions.register(.featurePushMyStories) { context, _ in
            AppActions.perform(.storiesPushMyStories, context)
        }
        AppActions.register(.featurePushArchivedStories) { context, _ in
            func pushArchive<C: AccountContextProtocol>(_ context: C) {
                StoryMediaSession<C>.push(context: context, peerId: context.peerId, listContext: PeerStoryListContext(account: context.account, peerId: context.peerId, isArchived: true, folderId: nil), standalone: true, isArchived: true)
            }
            pushArchive(context)
        }
    }
}

public enum StoryPrivacyReason {
    case share(StoryContentItem)
    case upload(Media, EnginePeer)
    case create(StoryCreationSubmission)
    case settings(StoryContentItem)
}
