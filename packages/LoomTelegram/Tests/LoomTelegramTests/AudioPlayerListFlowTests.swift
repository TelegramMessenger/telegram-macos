import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class AudioPlayerListFlowTests: XCTestCase {
    private enum LegacyBehaviour {
        static let playlist = "Open a fixed, headerless playlist. Show the chat, own profile or other profile heading after tracks arrive, show empty when none match, anchor once, and play or pause the selected row."
        static let playback = "Follow the active song through playback, pause and queue completion. Show elapsed and remaining time, play state and buffering. Seek on release."
        static let transport = "Disable unavailable steps. Previous and Next reveal the resulting chat track. Arrow keys step without revealing. Toggle pause, cycle order and repeat, and focus global search with the performer."
        static let profile = "Wait for the saved IDs, show Add to Profile or the linked remove notice for the current file, and update from the saved IDs without a toast."
        static let menu = "Offer the Save to submenu. Add to Profile for an unsaved row, send a copy to Saved Messages, or remove an already-saved row with a destructive action. Show each corresponding notice."
        static let paging = "Load later chat history at the upper edge and earlier history at the lower edge, only while an anchor exists. Request more profile music at the lower edge."
        static let reorder = "Reorder only the account owner's profile music. Persist the moved file and its new predecessor, and display the resulting profile order."
        static let lifetime = "Release the playlist, saved-ID, playback and scroll subscriptions when the sheet closes."
    }

    func testModalAndLiveChatPlaylistIncludingEmptyAndInitialAnchor() throws {
        let flow = try Flow()
        XCTAssertEqual(flow.document.meta["presentation"], "modal", LegacyBehaviour.playlist)
        XCTAssertEqual(flow.document.meta["width"], .int(300))
        XCTAssertEqual(flow.document.meta["height"], .int(500))
        XCTAssertEqual(flow.document.meta["header"], false)
        XCTAssertEqual(flow.document.meta["size"], "fixed")
        XCTAssertEqual(flow.document.meta["analytics"], "media_player.playlist")
        XCTAssertNil(flow.element("one"))

        flow.publishTracks(tracks([], anchor: "", earlier: true, later: true))
        XCTAssertTrue(flow.containsText("Audio.Playlist.Empty"))
        XCTAssertTrue(flow.calls.isEmpty)

        flow.publishTracks(tracks([track("one"), track("two")], earlier: true, later: true))
        XCTAssertEqual(flow.element("playlistHeading")?.style.text, "Audio.Playlist.Separator.Chat")
        XCTAssertNotNil(flow.element("one"))
        XCTAssertNotNil(flow.element("two"))
        XCTAssertEqual(flow.calls, [["audioPlaylist.scrollToTrack", 45, .null]])
        flow.publishTracks(tracks([track("two"), track("three")], anchor: "three", earlier: true, later: true))
        XCTAssertNil(flow.element("one"))
        XCTAssertNotNil(flow.element("three"))
        XCTAssertEqual(flow.calls, [["audioPlaylist.scrollToTrack", 45, .null]])
        try flow.tap("three")
        XCTAssertEqual(flow.calls.last, ["media.playOrPause", "three"])
    }

    func testPlaybackProgressBuffersSeekAndCompletion() throws {
        let flow = try Flow()
        XCTAssertNil(flow.element("progress"))
        flow.publishTracks(tracks([track("one"), track("two")]))
        flow.publishPlayback(playback())
        XCTAssertEqual(flow.element("elapsed")?.style.text, "00:40")
        XCTAssertEqual(flow.element("remaining")?.style.text, "01:20")
        XCTAssertEqual(flow.element("progress")?.style.value, 0.333)
        XCTAssertEqual(flow.element("playPause")?.style.width, 40)
        XCTAssertEqual(flow.element("playPause")?.style.height, 40)
        XCTAssertEqual(flow.element("playPause")?.style.accessibilityLabel, "VoiceOver.Common.Pause")
        let transport = try XCTUnwrap(flow.element("transportIcon"))
        XCTAssertEqual(transport.kind, .media)
        XCTAssertEqual(transport.style.image, "audioPlaylist:playPause")
        XCTAssertEqual(transport.style.accessibilityRole, "none")
        XCTAssertNotNil(flow.element("playedBars.one"))
        guard case let .record(linear)? = flow.element("progress")?.style.linear else { return XCTFail("Missing linear scrubber settings") }
        XCTAssertEqual(linear["ranges"], [[0.2, 0.5]])
        XCTAssertEqual(linear["live"], false)
        XCTAssertNil(flow.element("saveCurrent"))
        try flow.interact("progress", event: .change, arguments: [0.75])
        XCTAssertEqual(flow.calls.last, ["audioPlaylist.seek", 0.75], LegacyBehaviour.playback)
        XCTAssertEqual(flow.element("progress")?.style.value, 0.75)
        flow.publishPlayback(playback(progress: 0.8, playing: false))
        XCTAssertEqual(flow.element("progress")?.style.value, 0.8)
        XCTAssertTrue(flow.element("transportIcon") === transport)
        XCTAssertEqual(flow.element("playPause")?.style.accessibilityLabel, "VoiceOver.Common.Play")
        flow.publishPlayback(.null)
        XCTAssertNil(flow.element("progress"))
        XCTAssertNil(flow.element("transportIcon"))
        XCTAssertNil(flow.element("playedBars.one"))
        XCTAssertNil(flow.element("saveCurrent"))
        XCTAssertNotNil(flow.element("one"))
    }

    func testTransportButtonsAndKeyboardAndArtistSearch() throws {
        let flow = try Flow()
        flow.publishTracks(tracks([track("one"), track("two")]))
        flow.calls.removeAll()
        flow.publishPlayback(playback())
        try flow.tap("previous")
        try flow.tap("next")
        try flow.tap("playPause")
        try flow.tap("order")
        try flow.tap("repeat")
        try flow.tap("artist")
        flow.handle("key", ["left"])
        flow.handle("key", ["right"])
        flow.handle("key", ["delete"])
        XCTAssertEqual(flow.calls, [
            ["audioPlaylist.control", "previous", true], ["audioPlaylist.control", "next", true],
            ["audioPlaylist.control", "playPause", false], ["audioPlaylist.control", "order", false], ["audioPlaylist.control", "repeat", false],
            ["audioPlaylist.searchArtist", "The Artist"], ["audioPlaylist.control", "previous", false], ["audioPlaylist.control", "next", false], ["ui.pass"]
        ], LegacyBehaviour.transport)
        flow.handle("steppedToTrack", ["one"])
        flow.handle("steppedToTrack", ["absent"])
        XCTAssertEqual(flow.calls.last, ["audioPlaylist.scrollToTrack", 20, "one"])
        XCTAssertEqual(flow.calls.count, 10)
        flow.publishPlayback(playback(playing: false, canStep: false, order: "reversed", iteration: "one"))
        XCTAssertTrue(try XCTUnwrap(flow.element("previous")).style.disabled)
        XCTAssertTrue(try XCTUnwrap(flow.element("next")).style.disabled)
        XCTAssertEqual(flow.element("order")?.style.accessibilityValue, "VoiceOver.Common.Reversed")
        XCTAssertEqual(flow.element("repeat")?.style.accessibilityValue, "VoiceOver.Common.RepeatOne")
        try flow.tap("next")
        try flow.tap("previous")
        XCTAssertEqual(flow.calls.count, 10)
        flow.publishPlayback(playback(order: "random", iteration: "circle"))
        XCTAssertEqual(flow.element("order")?.style.accessibilityValue, "VoiceOver.Common.Shuffle")
        XCTAssertEqual(flow.element("repeat")?.style.accessibilityValue, "VoiceOver.Common.RepeatAll")
    }

    func testCurrentTrackSaveAndRemoveFollowSavedIdsWithoutToasts() throws {
        let flow = try Flow()
        flow.publishPlayback(playback())
        flow.publishSaved([])
        try flow.tap("saveCurrent")
        XCTAssertEqual(flow.calls, [["audioPlaylist.setSaved", "101", true, false]], LegacyBehaviour.profile)
        XCTAssertNotNil(flow.element("saveCurrent"))
        flow.publishSaved(["101"])
        XCTAssertNil(flow.element("saveCurrent"))
        XCTAssertNotNil(flow.element("savedNotice"))
        try flow.interact("savedNotice", event: .link, arguments: [""])
        XCTAssertEqual(flow.calls.last, ["audioPlaylist.setSaved", "101", false, false])
        flow.publishSaved([])
        XCTAssertNotNil(flow.element("saveCurrent"))
        flow.publishPlayback(playback(saveId: .null))
        XCTAssertNil(flow.element("saveCurrent"))
        XCTAssertNil(flow.element("savedNotice"))
        XCTAssertEqual(flow.calls.count, 2)
    }

    func testRowMenuSubmenuSavedMessagesAddAndDestructiveRemove() throws {
        let flow = try Flow()
        flow.publishTracks(tracks([track("one"), track("two")]))
        flow.calls.removeAll()
        try flow.interact("one", event: .menu)
        XCTAssertEqual(flow.calls.last, ["ui.menu", "trackPicked", [
            ["title": "Audio.Playlist.Context.SaveTo", "items": [
                ["id": "add", "title": "Audio.Playlist.Context.SaveToProfile"],
                ["id": "send", "title": "Audio.Playlist.Context.SaveToSavedMessages"]
            ]]
        ]])
        flow.handle("trackPicked", ["add"])
        XCTAssertEqual(Array(flow.calls.suffix(2)), [
            ["audioPlaylist.setSaved", "one", true, true], ["ui.toast", "Audio.Playlist.Alert.AddedToProfile"]
        ])
        flow.publishSaved(["101"])
        try flow.interact("one", event: .menu)
        XCTAssertEqual(flow.calls.last, ["ui.menu", "trackPicked", [
            ["title": "Audio.Playlist.Context.SaveTo", "items": [["id": "send", "title": "Audio.Playlist.Context.SaveToSavedMessages"]]],
            ["separator": true],
            ["id": "remove", "title": "Audio.Playlist.Context.RemoveFromProfile", "destructive": true, "lottie": "menu_delete"]
        ]])
        flow.handle("trackPicked", ["send"])
        XCTAssertEqual(Array(flow.calls.suffix(2)), [["audioPlaylist.sendToSelf", "one"], ["ui.toast", "Audio.Playlist.Alert.SavedSuccess"]], LegacyBehaviour.menu)
        flow.handle("trackPicked", ["remove"])
        XCTAssertEqual(Array(flow.calls.suffix(2)), [["audioPlaylist.setSaved", "one", false, true], ["ui.toast", "Audio.Playlist.Alert.RemovedFromProfile"]])
        flow.publishTracks(tracks([track("two")]))
        let before = flow.calls
        flow.handle("trackPicked", ["send"])
        XCTAssertEqual(flow.calls, before)
    }

    func testChatPagingBothWaysAndProfileOnlyPagesAtBottom() throws {
        let flow = try Flow()
        flow.publishTracks(tracks([track("one"), track("two")], earlier: true, later: true))
        flow.calls.removeAll()
        flow.offset(100)
        flow.offset(70)
        XCTAssertTrue(flow.calls.isEmpty)
        flow.offset(10)
        flow.handle("scrollEnd")
        XCTAssertEqual(flow.calls, [["audioPlaylist.page", "top"], ["audioPlaylist.page", "bottom"]], LegacyBehaviour.paging)
        flow.publishTracks(tracks([track("one")]))
        flow.offset(0)
        flow.handle("scrollEnd")
        XCTAssertEqual(flow.calls.count, 2)
        flow.publishTracks(tracks([track("one")], mode: "profile", earlier: true, later: true))
        XCTAssertEqual(flow.element("playlistHeading")?.style.text, "Audio.Playlist.Separator.User")
        flow.offset(10)
        flow.offset(1)
        flow.handle("scrollEnd")
        XCTAssertEqual(flow.calls.count, 3)
        XCTAssertEqual(flow.calls.last, ["audioPlaylist.page", "bottom"])
        XCTAssertTrue(try XCTUnwrap(flow.element("one")).style.moveDisabled)
    }

    func testOwnProfileReorderUsesThePredecessorInTheUpdatedOrder() throws {
        let flow = try Flow()
        let items = [track("one"), track("two"), track("three"), track("four")]
        flow.publishTracks(tracks(items, mode: "own", movable: true))
        flow.calls.removeAll()
        XCTAssertEqual(flow.element("playlistHeading")?.style.text, "Audio.Playlist.Separator.Your")
        XCTAssertFalse(try XCTUnwrap(flow.element("two")).style.moveDisabled)
        flow.handle("reordered", [0, 2])
        flow.handle("reordered", [3, 1])
        flow.handle("reordered", [1, 0])
        flow.handle("reordered", [2, 2])
        flow.handle("reordered", [2, 4])
        flow.handle("reordered", [-1, 0])
        XCTAssertEqual(flow.calls, [["audioPlaylist.move", "one", "three"], ["audioPlaylist.move", "four", "two"], ["audioPlaylist.move", "four", .null]], LegacyBehaviour.reorder)
        XCTAssertEqual(flow.runtime.value(of: "reorderedItems")?.asList?.compactMap { item -> String? in
            if case let .record(record) = item { return record["id"]?.asString }
            return nil
        }, ["four", "two", "three", "one"], LegacyBehaviour.reorder)
        flow.publishTracks(tracks([items[1], items[0], items[2], items[3]], mode: "own", movable: true))
        let firstRow = try XCTUnwrap(flow.element("two"))
        XCTAssertEqual(firstRow.parent?.children.first?.style.id, "two")
        flow.publishTracks(tracks(items, mode: "profile"))
        flow.handle("reordered", [0, 2])
        XCTAssertEqual(flow.calls.count, 3)
    }

    func testSourceSubscriptionsAreDisposedWhenTheRuntimeCloses() throws {
        var flow: Flow? = try Flow()
        let disposed = flow?.disposed
        flow = nil
        XCTAssertEqual(disposed?.value, Set(["audioPlaylist.tracks", "audioPlaylist.playback", "audioPlaylist.savedIds", "audioPlaylist.scrollPosition"]), LegacyBehaviour.lifetime)
    }

    func testProfilePlayerRoutesControlsAndMaintainsProgress() throws {
        let flow = try Flow(documentID: "audio.profileplayer")
        flow.runtime.set("palette", ["top": "#8764e7", "bottom": "#374581", "pattern": "music-pattern:42"])
        flow.publishTracks(tracks([track("one"), track("two")], mode: "profile"))
        let clock: Value = ["duration": 120, "begin": 400, "offset": 40, "speed": 1, "seek": 1]
        flow.publishPlayback(playback(clock: clock))
        flow.publishSaved([])
        XCTAssertEqual(flow.element("title")?.style.text, "One")
        XCTAssertEqual(flow.element("elapsed")?.style.text, "00:40")
        XCTAssertEqual(flow.element("playPause")?.style.accessibilityLabel, "VoiceOver.Common.Pause")
        XCTAssertNotNil(flow.element("equalizer.one"))
        XCTAssertNil(flow.element("equalizer.two"))
        XCTAssertEqual(flow.element("progress")?.style.playback, clock)
        try flow.tap("two")
        XCTAssertEqual(flow.calls.last, ["audioPlaylist.control", "track", "two"])
        try flow.tap("next")
        XCTAssertEqual(flow.calls.last, ["audioPlaylist.control", "next", true])
        try flow.tap("previous")
        XCTAssertEqual(flow.calls.last, ["audioPlaylist.control", "previous", true])
        try flow.tap("shuffle")
        XCTAssertEqual(flow.calls.last, ["audioPlaylist.control", "shuffle", false])
        try flow.tap("repeat")
        XCTAssertEqual(flow.calls.last, ["audioPlaylist.control", "repeat", false])
        try flow.tap("playPause")
        XCTAssertEqual(flow.calls.last, ["audioPlaylist.control", "playPause", false])
        try flow.interact("volume", event: .change, arguments: [0.4])
        XCTAssertEqual(flow.calls.last, ["audioPlaylist.control", "volume", 0.4])
        try flow.interact("progress", event: .change, arguments: [0.75])
        XCTAssertEqual(flow.calls.last, ["audioPlaylist.seek", 0.75])
        XCTAssertEqual(flow.element("progress")?.style.value, 0.75)
        XCTAssertEqual(flow.element("progress")?.style.playback, .null)
        flow.publishPlayback(playback(progress: 0.8, playing: false, order: "random", iteration: "one", trackId: "two"))
        XCTAssertEqual(flow.element("progress")?.style.value, 0.8)
        XCTAssertEqual(flow.element("playPause")?.style.accessibilityLabel, "VoiceOver.Common.Play")
        XCTAssertNil(flow.element("equalizer.one"))
        XCTAssertNotNil(flow.element("equalizer.two"))
        try flow.tap("saveCurrent")
        XCTAssertEqual(flow.calls.last, ["audioPlaylist.setSaved", "101", true, false])
        flow.publishSaved(["101"])
        try flow.tap("saveCurrent")
        XCTAssertEqual(flow.calls.last, ["audioPlaylist.setSaved", "101", false, false])
    }

    func testProfilePerformerSearchTargetsOnlyTheCurrentTrack() throws {
        let flow = try Flow(documentID: "audio.profileplayer")
        let queuedTrack: Value = ["id": "one", "title": "One", "artist": "Queued Artist"]
        flow.publishTracks(tracks([queuedTrack], mode: "profile", anchor: ""))
        flow.publishPlayback(.null)
        XCTAssertEqual(flow.element("artist")?.style.text, "Queued Artist")
        XCTAssertNil(flow.element("artist")?.style.onTap)

        flow.publishPlayback(playback(artist: ""))
        XCTAssertEqual(flow.element("artist")?.style.text, "")
        XCTAssertNil(flow.element("artist")?.style.onTap)

        let performer = String(repeating: "Long performer name ", count: 10)
        flow.publishPlayback(playback(artist: .string(performer)))
        let artist = try XCTUnwrap(flow.element("artist"))
        XCTAssertEqual(artist.style.accessibilityLabel, performer)
        XCTAssertEqual(artist.style.pressOpacity, 0.8)
        try flow.tap("artist")
        XCTAssertEqual(flow.calls, [["audioPlaylist.searchArtist", .string(performer)]])

        flow.publishPlayback(playback(trackId: "two", artist: .string(performer)))
        XCTAssertFalse(artist === flow.element("artist"))
    }

    func testProfilePlayerCollapsesIntoABarAsThePlaylistScrollsAndKeepsItsActions() throws {
        let flow = try Flow(documentID: "audio.profileplayer")
        flow.publishTracks(tracks((0..<12).map { track("t\($0)") }, mode: "profile"))
        flow.publishPlayback(playback())
        flow.publishSaved([])
        flow.calls.removeAll()
        let cover = try XCTUnwrap(flow.element("albumCover"))
        let previous = try XCTUnwrap(flow.element("previous")?.parent)
        let play = try XCTUnwrap(flow.element("playPause")?.parent)
        let next = try XCTUnwrap(flow.element("next")?.parent)
        let secondary = ["volume", "shuffle", "repeat", "progress", "elapsed", "saveCurrent"]

        XCTAssertEqual(cover.style.scale, 1)
        XCTAssertEqual(play.style.offsetY, 0)
        XCTAssertEqual(flow.element("barLabel")?.style.accessibilityRole, "none")
        XCTAssertTrue(flow.hidden("barProgress"))
        for id in secondary { XCTAssertFalse(flow.hidden(id), id) }
        flow.handle("steppedToTrack", ["t3"])
        XCTAssertTrue(flow.calls.isEmpty)

        flow.scroll(172)
        for id in secondary { XCTAssertTrue(flow.hidden(id), id) }
        XCTAssertEqual(play.style.offsetY, -300 * 0.5 / 0.92, accuracy: 0.001)
        XCTAssertLessThan(cover.style.scale, 0.5)
        XCTAssertFalse(flow.hidden("barProgress"))

        flow.scroll(400)
        XCTAssertEqual(cover.style.scale, 0.2442, accuracy: 0.0001)
        XCTAssertEqual(cover.style.offsetX, -113, accuracy: 0.001)
        XCTAssertEqual(cover.style.offsetY, -79, accuracy: 0.001)
        XCTAssertEqual(play.style.scale, 0.6, accuracy: 0.0001)
        XCTAssertEqual(play.style.offsetX, 124, accuracy: 0.001)
        XCTAssertEqual(play.style.offsetY, -300, accuracy: 0.001)
        XCTAssertEqual(previous.style.offsetX, 148.5, accuracy: 0.001)
        XCTAssertEqual(next.style.offsetX, 99.5, accuracy: 0.001)
        XCTAssertEqual(previous.style.scale, 0.72, accuracy: 0.0001)
        XCTAssertEqual(flow.element("playerEdge")?.style.offsetY, -344)
        XCTAssertEqual(flow.element("barProgress")?.style.opacity, 1)
        XCTAssertEqual(flow.element("barTitle")?.style.opacity, 1)
        XCTAssertEqual(flow.element("barLabel")?.style.accessibilityRole, "button")
        XCTAssertEqual(flow.element("title")?.style.accessibilityRole, "none")
        XCTAssertEqual(flow.element("artist")?.style.accessibilityRole, "none")

        try flow.tap("playPause")
        try flow.tap("previous")
        try flow.tap("next")
        try flow.tap("t5")
        flow.handle("steppedToTrack", ["t3"])
        try flow.tap("artist")
        try flow.tap("barLabel")
        try flow.tap("albumCover")
        XCTAssertEqual(flow.calls, [
            ["audioPlaylist.control", "playPause", false], ["audioPlaylist.control", "previous", true], ["audioPlaylist.control", "next", true],
            ["audioPlaylist.control", "track", "t5"], ["audioPlaylist.scrollToTrack", 545, "t3"],
            ["scroll.toOffset", "playlist", 0], ["scroll.toOffset", "playlist", 0], ["scroll.toOffset", "playlist", 0]
        ])

        flow.scroll(-30)
        XCTAssertEqual(cover.style.scale, 1)
        XCTAssertEqual(play.style.offsetX, 0)
        for id in secondary { XCTAssertFalse(flow.hidden(id), id) }
        try flow.tap("artist")
        XCTAssertEqual(flow.calls.last, ["audioPlaylist.searchArtist", "The Artist"])
    }

    private func track(_ id: String) -> Value {
        ["id": .string(id), "saveId": id == "one" ? "101" : "202", "title": .string(id), "subtitle": "02:00 • The Artist", "artwork": ""]
    }

    private func tracks(_ items: [Value], mode: Value = "chat", anchor: Value = "two", movable: Bool = false, earlier: Bool = false, later: Bool = false) -> Value {
        let anchorIndex = items.firstIndex { value in
            guard case let .record(fields) = value else { return false }
            return fields["id"] == anchor
        }
        let indexed = items.enumerated().map { index, value -> Value in
            guard case var .record(fields) = value else { return value }
            fields["index"] = .int(index)
            return .record(fields)
        }
        return ["items": .list(indexed), "mode": mode, "title": "Taylor", "anchor": anchor, "anchorIndex": anchorIndex.map(Value.int) ?? .null, "movable": .bool(movable), "hasEarlier": .bool(earlier), "hasLater": .bool(later)]
    }

    private func playback(progress: Value = 0.333, playing: Bool = true, canStep: Bool = true, order: Value = "normal", iteration: Value = "none", saveId: Value = "101", trackId: Value = "one", clock: Value = .null, artist: Value = "The Artist") -> Value {
        [
            "trackId": trackId, "playing": .bool(playing), "hasBars": true, "title": "One", "artist": artist, "clock": clock,
            "cover": "", "saveId": saveId, "progress": progress, "ranges": [[0.2, 0.5]], "played": "00:40", "remaining": "01:20",
            "canPause": .bool(playing), "previous": .bool(canStep), "next": .bool(canStep), "order": order, "repeat": iteration
        ]
    }

    private final class Disposed {
        var value: Set<String> = []
    }

    private enum Interaction {
        case tap, menu, change, link

        func action(in style: ElementStyle) -> Int32? {
            switch self {
            case .tap: return style.onTap
            case .menu: return style.onMenu
            case .change: return style.onChange
            case .link: return style.onLink
            }
        }
    }

    private final class Flow {
        let document: Document
        let runtime: LoomRuntime
        let disposed = Disposed()
        var calls: [[Value]] = []
        var updates: [String: (Value) -> Void] = [:]

        init(documentID: String = "audio.playerlist") throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("AudioPlayerUI/Sources/AudioPlayerUI/Loom/\(documentID).loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
            runtime.lazyAllowed = false
            for name in ["audioPlaylist.tracks", "audioPlaylist.playback", "audioPlaylist.savedIds", "audioPlaylist.scrollPosition"] {
                libraries.implementSource(name) { [weak self, disposed] args, _, update in
                    if name == "audioPlaylist.scrollPosition" {
                        update(args[0])
                    } else {
                        self?.updates[name] = update
                    }
                    return { disposed.value.insert(name) }
                }
            }
            for name in ["audioPlaylist.scrollToTrack", "audioPlaylist.control", "audioPlaylist.seek", "audioPlaylist.searchArtist", "audioPlaylist.page", "audioPlaylist.setSaved", "audioPlaylist.sendToSelf", "audioPlaylist.move", "media.playOrPause", "scroll.toOffset", "ui.menu", "ui.pass", "ui.toast"] {
                libraries.implementAction(name) { [weak self] args, _ in self?.calls.append([.string(name)] + args) }
            }
            runtime.libraries = libraries
            runtime.activateSources()
            flush()
        }

        func flush() { _ = runtime.flush() }

        func element(_ id: String) -> Element? {
            find(runtime.root) { $0.style.id == id }
        }

        func containsText(_ text: String) -> Bool {
            find(runtime.root) { $0.style.text == text } != nil
        }

        private func find(_ element: Element, where matches: (Element) -> Bool) -> Element? {
            if matches(element) { return element }
            for child in element.children {
                if let found = find(child, where: matches) { return found }
            }
            return nil
        }

        func tap(_ id: String) throws {
            try interact(id, event: .tap)
        }

        func interact(_ id: String, event: Interaction, arguments: [Value] = []) throws {
            let element = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(event.action(in: element.style), id), on: element, arguments: arguments)
            flush()
        }

        func handle(_ name: String, _ args: [Value] = []) {
            XCTAssertTrue(runtime.handle(name, args))
            flush()
        }

        func publishTracks(_ value: Value) { publish("audioPlaylist.tracks", value) }
        func publishPlayback(_ value: Value) { publish("audioPlaylist.playback", value) }
        func publishSaved(_ value: Value) { publish("audioPlaylist.savedIds", value) }

        private func publish(_ name: String, _ value: Value) {
            XCTAssertNotNil(updates[name])
            updates[name]?(value)
            flush()
        }

        func offset(_ value: Value) {
            runtime.set("offset", value)
            flush()
        }

        func scroll(_ value: Value) {
            runtime.set("scrollY", value)
            flush()
        }

        func hidden(_ id: String) -> Bool {
            var current = element(id)
            XCTAssertNotNil(current, id)
            while let element = current {
                if element.style.hidden { return true }
                current = element.parent
            }
            return false
        }
    }
}
