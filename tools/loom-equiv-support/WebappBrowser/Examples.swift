import AppKit
import LoomCore
import LoomTelegram
@testable import WebappBrowserFixture

func webappBrowserExamples() -> [ScreenExample] {
    typealias Tab = BrowserTabData
    let longName = String(repeating: "Long bot name ", count: 32)
    let rtl = FixtureDomain.strings[3]
    let bot = Peer(displayTitle: longName, id: PeerId(value: 9_007_199_254_740_993))
    let verified = Peer(displayTitle: rtl, id: PeerId(value: -123), emojiStatus: 1, verificationIconFileId: 2, isVerified: true, isPremium: true)
    let article = Tab(data: .instantView, external: .init(title: rtl, url: "https://example.org/a%20b?x=1#section", isSite: true, isBackButton: true))
    let game = Tab(data: .game, external: .init(subtitle: rtl, isLoading: true, needConfirmation: true))
    let website = Tab(data: .tonsite("https://example.org/"), external: .init(url: "https://example.org/", isSite: true, backgroundColor: .white))

    func example(_ name: String, _ tabs: [Tab], selected: Int? = 0, fullscreen: Bool = false) -> ScreenExample {
        var tabs = tabs
        for index in tabs.indices {
            if case .instantView = tabs[index].data {
                tabs[index].unique = .instantView(index)
            } else {
                tabs[index].unique = .tab(index)
            }
            tabs[index].selected = index == selected
        }
        let snapshot = FixtureSession.Snapshot(tabs: tabs, fullscreen: fullscreen, shakeId: "t1", shakeSeq: 2,
                                               pageReadyIds: Set(tabs.dropFirst().map { $0.unique.key }))
        return ScreenExample(name: name, events: ["requestClose": ["unknown", true], "key": ["cmd0"], "reload": []],
                             observedSlots: ["morePulse", "pendingCloseId"], makeLibrary: { _ in
            let libraries = LoomLibraries([LoomTelegramLibraries.webBrowser])
            libraries.implementSource("webBrowser.state") { _, _, update in
                update(FixtureSession().makeRecord(snapshot))
                return {}
            }
            return libraries
        })
    }

    let tabs = [article, game, website, Tab(data: .mainapp(bot, 0)), Tab(data: .straight(verified, 0, "", 0))]
    var examples = [
        example("Empty browser", []),
        example("No selected tab", [article, website], selected: nil),
        example("Fullscreen confirmed close", [game, article], fullscreen: true),
        example("Untitled article", [Tab(data: .instantView)]),
        example("Empty article title", [Tab(data: .instantView, external: .init(title: ""))]),
        example("Title matches host", [Tab(data: .tonsite("https://example.org/"), external: .init(title: "example.org", url: "https://example.org/path"))]),
        example("Explicit subtitle and URL", [Tab(data: .game, external: .init(title: "", subtitle: longName, url: "https://example.org"))]),
        example("Invalid site URL", [Tab(data: .tonsite("http://[invalid"), external: .init(url: "http://[invalid"))]),
        example("Relative site URL", [Tab(data: .tonsite("relative"), external: .init(url: "relative"))]),
        example("Empty URL host", [Tab(data: .instantView, external: .init(url: "file:///tmp/file"))]),
        example("Host match after a grapheme boundary", [Tab(data: .instantView, external: .init(url: "http://%D8%80/path%D8%80"))]),
        example("Host ends with an escaped slash", [Tab(data: .instantView, external: .init(url: "https://host%2F"))]),
        example("Loading tab", [Tab(data: .mainapp(verified, 0), loadingState: .loading)]),
        example("Request failed", [Tab(data: .game, external: .init(isLoading: true), loadingState: .error)]),
        example("Page failed while loading", [Tab(data: .game, external: .init(error: 1), loadingState: .loading)]),
        example("Favicon with translucent background", [Tab(data: .tonsite("https://example.org"), external: .init(title: "", isSite: true, favicon: NSImage(), backgroundColor: NSColor(srgbRed: 0.3, green: 0.2, blue: 0.1, alpha: 0.5)))]),
        example("Transparent page background", [Tab(data: .game, external: .init(backgroundColor: .clear))]),
        example("Alpha rounds to opaque", [Tab(data: .game, external: .init(backgroundColor: NSColor(srgbRed: 0.5, green: 0, blue: 1, alpha: 0.999)))]),
        example("Native peer differs from title peer", [Tab(data: .simple(bot, 0, 0, 0), external: .init(title: "Ignored", peer: verified))]),
    ]
    for index in tabs.indices {
        examples.append(example("Selected tab \(index)", tabs, selected: index))
    }
    let badges = [
        Peer(displayTitle: "Verified", emojiStatus: 1, isVerified: true, isScam: true, isFake: true),
        Peer(displayTitle: "Scam", emojiStatus: 1, verificationIconFileId: 2, isScam: true, isFake: true),
        Peer(displayTitle: "Fake", isFake: true, isPremium: true),
        Peer(displayTitle: "Premium", isPremium: true),
        Peer(displayTitle: "Verification only", verificationIconFileId: 2),
    ]
    for peer in badges {
        examples.append(example(peer.displayTitle, [Tab(data: .webapp(peer, 0, 0, 0, 0, 0, 0, 0))]))
    }
    return examples
}
