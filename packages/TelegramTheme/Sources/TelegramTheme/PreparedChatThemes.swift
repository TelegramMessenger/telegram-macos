import Foundation
import TelegramCore
import ThemeSettings
import SwiftSignalKit

private let chatThemePreparationQueue = Queue(name: "ChatThemePreparation", qos: .userInitiated)

private final class ChatThemeCatalog {
    private struct PreparedTheme {
        var source: ObjectIdentifier?
        weak var value: TelegramPresentationTheme?
    }

    let themes: [TelegramTheme]
    private lazy var prepared = Array(repeating: PreparedTheme(), count: themes.count)

    init(_ themes: [TelegramTheme]) {
        self.themes = themes
    }

    func prepare(at index: Int, settings: TelegramThemeSettings, presentation: TelegramPresentationTheme, wallpaper: ThemeWallpaper) -> TelegramPresentationTheme {
        guard type(of: presentation) == TelegramPresentationTheme.self else {
            return presentation.withUpdatedColors(settings.palette, wallpaper: wallpaper)
        }
        let key = ObjectIdentifier(settings)
        let previous = prepared[index]
        let palette = (previous.source == key ? previous.value?.colors : nil) ?? settings.palette
        let result = presentation.withUpdatedColors(palette, wallpaper: wallpaper)
        prepared[index] = PreparedTheme(source: key, value: result)
        return result
    }
}

private func chatThemeInputs(_ presentation: Signal<TelegramPresentationTheme, NoError>, _ themes: Signal<[TelegramTheme], NoError>) -> Signal<(TelegramPresentationTheme, ChatThemeCatalog), NoError> {
    Signal { subscriber in
        var current: TelegramPresentationTheme?
        var catalog: ChatThemeCatalog?
        var completed = 0
        func finish() {
            Queue.mainQueue().async {
                completed += 1
                if completed == 2 {
                    subscriber.putCompletion()
                }
            }
        }

        let subscriptions = DisposableSet()
        subscriptions.add((presentation |> distinctUntilChanged).start(next: { value in
            Queue.mainQueue().async {
                current = value
                if let catalog {
                    subscriber.putNext((value, catalog))
                }
            }
        }, completed: finish))
        subscriptions.add((themes |> distinctUntilChanged).start(next: { value in
            Queue.mainQueue().async {
                let updated = ChatThemeCatalog(value)
                catalog = updated
                if let current {
                    subscriber.putNext((current, updated))
                }
            }
        }, completed: finish))
        return subscriptions
    }
}

private func queuedThemeInput<T>(_ value: T, on queue: Queue) -> Signal<T, NoError> {
    Signal { subscriber in
        queue.async {
            subscriber.putNext(value)
            subscriber.putCompletion()
        }
        return EmptyDisposable
    }
}

public func preparedChatThemes(presentation: Signal<TelegramPresentationTheme, NoError>, themes: Signal<[TelegramTheme], NoError>, cacheWallpaper: @escaping (Wallpaper) -> Signal<Wallpaper, NoError>) -> Signal<[(ChatTheme, TelegramPresentationTheme)], NoError> {
    return preparedChatThemes(presentation: presentation, themes: themes, cacheWallpaper: cacheWallpaper, queue: chatThemePreparationQueue)
}

func preparedChatThemes(presentation: Signal<TelegramPresentationTheme, NoError>, themes: Signal<[TelegramTheme], NoError>, cacheWallpaper: @escaping (Wallpaper) -> Signal<Wallpaper, NoError>, queue: Queue) -> Signal<[(ChatTheme, TelegramPresentationTheme)], NoError> {
    return chatThemeInputs(presentation, themes) |> mapToSignal { presentation, catalog in
        if catalog.themes.isEmpty {
            return queuedThemeInput([], on: queue) |> deliverOnMainQueue
        }
        return queuedThemeInput((), on: queue) |> mapToSignal {
            var signals: [Signal<(ChatTheme, TelegramPresentationTheme), NoError>] = []
            signals.reserveCapacity(catalog.themes.count)
            for (index, theme) in catalog.themes.enumerated() {
                if let settings = theme.effectiveSettings(isDark: presentation.dark), let emoji = theme.emoticon {
                    func prepare(_ wallpaper: ThemeWallpaper) -> (ChatTheme, TelegramPresentationTheme) {
                        let result = catalog.prepare(at: index, settings: settings, presentation: presentation, wallpaper: wallpaper)
                        return (.emoticon(emoji), result)
                    }
                    if let value = settings.wallpaper?.uiWallpaper(nil) {
                        signals.append(cacheWallpaper(value) |> deliverOn(queue) |> map { cached in
                            prepare(ThemeWallpaper(wallpaper: cached, associated: nil))
                        })
                    } else {
                        signals.append(Signal<ThemeWallpaper, NoError>.single(presentation.wallpaper) |> map(prepare))
                    }
                }
            }
            return combineLatest(signals)
        } |> deliverOnMainQueue
    }
}
