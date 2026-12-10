import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import Translate

public enum NewsLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("news.settings", bundle: .module) { context, arguments in
            guard let model = arguments.native("model", as: NewsFeedModel.self) else { return nil }
            return NewsSettingsLoomLibrary.make(context: context, model: model)
        }
        LoomScreenRegistry.register("news.settings.folders", bundle: .module)
        LoomScreenRegistry.register("news.settings.interests", bundle: .module)
        LoomScreenRegistry.register("news.settings.language", bundle: .module) { _, _ in
            NewsSettingsLoomLibrary.makeLanguages()
        }
        LoomScreenRegistry.register("news.settings.hidden", bundle: .module) { context, arguments in
            guard let model = arguments.native("model", as: NewsFeedModel.self) else { return nil }
            return NewsSettingsLoomLibrary.make(context: context, model: model)
        }
    }
}

enum NewsSettingsLoomLibrary {
    static func settingsRecord(_ settings: EngineFeedSettings) -> Value {
        .record([
            "excludeArchive": .bool(settings.excludeArchive),
            "filterIds": .list(settings.filterIds.map { .int(Int($0)) }),
            "openAdded": .bool(settings.openAdded),
            "translateTo": settings.forYouTranslateToLanguage.map(Value.string) ?? .null,
            "doNotTranslate": .list(settings.forYouDoNotTranslateLanguages.map(Value.string)),
        ])
    }

    static var interfaceLanguage: String {
        Translate.normalizeLanguageCode(appAppearance.language.baseLanguageCode)
    }

    static func languages() -> Value {
        let locale = Locale(identifier: interfaceLanguage)
        let first = interfaceLanguage
        let items = Translate.codes.compactMap { value -> (code: String, title: String)? in
            guard let code = value.code.first else { return nil }
            let title = locale.localizedString(forLanguageCode: code).map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? value.language
            return (code, title)
        }
        let sorted = items.sorted { lhs, rhs in
            if (lhs.code == first) != (rhs.code == first) { return lhs.code == first }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
        return .list(sorted.map { .record(["code": .string($0.code), "title": .string($0.title)]) })
    }

    static func defaultLanguage() -> Value {
        let code = interfaceLanguage
        return .string(Translate.supportedTranslationLanguages.contains(code) ? code : "en")
    }

    static func makeLanguages() -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implement("newsSettings.languages") { _ in languages() }
        libraries.implement("newsSettings.defaultLanguage") { _ in defaultLanguage() }
        return libraries
    }

    static func make(context: any AccountContextProtocol, model: NewsFeedModel) -> LoomLibraries {
        let libraries = makeLanguages()
        register(into: libraries, context: context, model: model)
        return libraries
    }

    static func register(into libraries: LoomLibraries, context: any AccountContextProtocol, model: NewsFeedModel) {
        libraries.implement("newsSettings.languages") { _ in languages() }
        libraries.implement("newsSettings.defaultLanguage") { _ in defaultLanguage() }
        let service = model.feedService
        let current = Atomic<EngineFeedSettings>(value: .default)

        libraries.implementSource("newsSettings.state") { _, _, update in
            let disposable = (service.feedSettings() |> deliverOnMainQueue).start(next: { settings in
                let value = settings ?? .default
                _ = current.swap(value)
                update(settingsRecord(value))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("newsSettings.folders") { _, _, update in
            let disposable = (context.engine.peers.updatedChatListFilters() |> deliverOnMainQueue).start(next: { filters in
                update(.list(filters.compactMap { filter -> Value? in
                    guard case let .filter(id, title, _, _) = filter else { return nil }
                    return .record(["id": .int(Int(id)), "title": .string(title.text)])
                }))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("newsSettings.interests") { _, _, update in
            let latest = Atomic<EngineInterestCategories?>(value: nil)
            let refresh = MetaDisposable()
            var attempts = 0
            func load() {
                attempts += 1
                let wait = attempts == 1 ? 0 : Double(attempts) * 1.5
                refresh.set((service.refreshInterestCategories() |> delay(wait, queue: Queue.mainQueue()) |> deliverOnMainQueue).start(completed: {
                    guard latest.with({ $0 }) == nil else { return }
                    if attempts < 3 {
                        load()
                    } else {
                        update(.record(["loaded": .bool(true), "failed": .bool(true), "categories": .list([])]))
                    }
                }))
            }
            load()
            let disposable = (service.interestCategories() |> deliverOnMainQueue).start(next: { interests in
                _ = latest.swap(interests)
                guard let interests else {
                    return
                }
                let selected = Set(interests.selectedIds)
                update(.record([
                    "loaded": .bool(true),
                    "failed": .bool(false),
                    "categories": .list(interests.categories.map { category in
                        .record(["id": .int(Int(category.id)), "title": .string(category.title), "emoji": .string(category.emoji ?? ""), "selected": .bool(selected.contains(category.id))])
                    }),
                ]))
            })
            return {
                disposable.dispose()
                refresh.dispose()
            }
        }
        libraries.implementSource("newsSettings.hiddenChannels") { args, _, update in
            guard case let .record(request)? = args.first, let attempt = request["attempt"]?.asInt else { return {} }
            let query = request["query"]?.asString ?? ""
            let offset = request["offset"]?.asString ?? ""
            let disposable = (service.hiddenChannels(query: query.isEmpty ? nil : query, offset: offset, limit: 50) |> deliverOnMainQueue).start(next: { page in
                update(.record([
                    "attempt": .int(attempt),
                    "items": .list(page.items.map { item in
                        .record([
                            "peerId": .int(Int(item.peer.id.toInt64())),
                            "title": .string(item.peer._asPeer().displayTitle),
                            "avatar": .string(LoomPeerAvatars.name(item.peer.id)),
                            "status": .string(item.peer.addressName.map { "@\($0)" } ?? ""),
                        ])
                    }),
                    "nextOffset": page.nextOffset.map(Value.string) ?? .null,
                    "count": .int(Int(page.count)),
                    "failed": .bool(false),
                ]))
            }, error: { _ in
                update(.record(["attempt": .int(attempt), "items": .list([]), "nextOffset": .null, "count": .int(0), "failed": .bool(true)]))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("newsSettings.setArchive") { args, _ in
            guard let include = args.first?.isTruthy else { return }
            model.addedFeed?.updateSources(EngineFeedSourcesSettings(excludeArchive: !include, filterIds: nil))
        }
        libraries.implementAction("newsSettings.setFolders") { args, _ in
            guard let ids = args.first?.asList else { return }
            let settings = current.with { $0 }
            model.addedFeed?.updateSources(EngineFeedSourcesSettings(excludeArchive: settings.excludeArchive, filterIds: ids.compactMap { $0.asInt.map(Int32.init(clamping:)) }))
        }
        libraries.implementAction("newsSettings.setTranslation") { args, _ in
            let language = args.first?.asString
            let exceptions = (args.count > 1 ? args[1].asList : nil)?.compactMap(\.asString) ?? []
            service.setForYouTranslation(language: language, exceptions: exceptions)
        }
        libraries.implementAction("newsSettings.setChannelHidden") { args, call in
            guard args.count == 2, let raw = args[0].asInt else { return }
            let hidden = args[1].isTruthy
            let peerId = PeerId(Int64(raw))
            let view = call.origin as? LoomView
            _ = (service.setChannelHidden(peerId: peerId, hidden: hidden) |> deliverOnMainQueue).start(error: { error in
                view?.handle("hiddenResult", [.int(raw), .bool(hidden), .string(error == .hiddenChannelsLimit ? "limit" : "generic")])
            }, completed: {
                if !hidden {
                    model.forYouFeed?.restoreChannel(peerId)
                }
                view?.handle("hiddenResult", [.int(raw), .bool(hidden), .null])
            })
        }
        libraries.implementSource("newsSettings.view") { _, _, update in
            let disposable = (model.statePromise.get() |> map { state in state.hasReader ? state.readerMode : state.displayMode } |> distinctUntilChanged |> deliverOnMainQueue).start(next: { mode in
                update(.int(mode.rawValue))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("newsSettings.setView") { args, _ in
            guard let raw = args.first?.asInt, let mode = NewsDisplayMode(rawValue: raw) else { return }
            if model.stateValue.with({ $0.hasReader }) {
                model.setReaderMode(mode)
            } else {
                model.changeDisplayMode(mode)
            }
        }
        libraries.implementAction("newsSettings.setInterests") { args, _ in
            guard let ids = args.first?.asList else { return }
            _ = service.setInterestCategories(ids: ids.compactMap { $0.asInt.map(Int32.init(clamping:)) }).start()
        }
    }
}
