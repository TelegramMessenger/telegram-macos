import AccountTestSupport
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import ChatExport
#if os(Windows)
import WinSDK

private let PATH_MAX = MAX_PATH
#endif

final class ChatExportRunTests: XCTestCase {
    private let own = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)), ada = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))
    private var folder = URL(fileURLWithPath: "/")
    private var storage: Postbox?

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("chat-export-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: saved, withIntermediateDirectories: true)
        storage = try OfflineAccount.database(at: folder.appendingPathComponent("postbox").path)
        let people = [user(own, "Alex", "Sample"), user(ada, "Ada", "Park")]
        _ = try read(postbox.transaction { $0.updatePeersInternal(people) { $1 } })
    }

    override func tearDown() {
        if let box = storage?.mediaBox { for storage in [box.storageBox, box.cacheStorageBox] { _ = try? read(storage.totalSize()) } }
        storage = nil
        Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: folder) }
    }

    private var postbox: Postbox { storage! }
    private var saved: URL { folder.appendingPathComponent("saved") }
    private var staging: URL { folder.appendingPathComponent("staging") }

    private func user(_ id: PeerId, _ first: String, _ last: String) -> TelegramUser {
        TelegramUser(id: id, accessHash: nil, firstName: first, lastName: last, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
                     backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func read<T>(_ signal: Signal<T, NoError>) throws -> T {
        let ready = expectation(description: "value")
        var value: T?
        let request = (signal |> take(1) |> deliverOnMainQueue).start(next: { value = $0; ready.fulfill() })
        defer { request.dispose() }
        wait(for: [ready], timeout: 20)
        return try XCTUnwrap(value)
    }

    private func add(_ id: Int32, _ text: String, from author: PeerId? = nil, at time: Int32? = nil, flags: StoreMessageFlags = [], _ attributes: [MessageAttribute] = [], _ media: [Media] = []) throws {
        let message = StoreMessage(id: MessageId(peerId: ada, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: time ?? 1_000_000 + id * 60,
                                   flags: flags.union(author == own ? [] : .Incoming), tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: author ?? ada, text: text, attributes: attributes, media: media)
        _ = try read(postbox.transaction { transaction in
            _ = transaction.addMessages([message], location: .UpperHistoryBlock)
            transaction.closeHistoryRange(peerId: self.ada, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
        })
    }

    private func context(keepsCancelled: Bool = false, stagingRoot: URL? = nil, history: ((PeerId, MessageHistoryAnchorIndex, Int) -> Signal<MessageHistoryView, NoError>)? = nil) -> ChatExportContext {
        let postbox = postbox
        return ChatExportContext(peerId: own, postbox: postbox, stagingRoot: stagingRoot ?? staging, keepsCancelled: keepsCancelled,
                                 colors: { ExportThemeColors(background: "#fff", text: "#000", secondaryText: "#888", accent: "#00f", link: "#00f", surface: "#eee", border: "#ddd") },
                                 title: { ($0 as? TelegramUser).map { [$0.firstName, $0.lastName].compactMap { $0 }.joined(separator: " ") } ?? "" }, fileExtension: { $0 == "image/jpeg" ? "jpg" : nil }, serviceText: { _ in ("Service", []) },
                                 refresh: { _ in .single(true) }, find: { peer, time in postbox.transaction { $0.findClosestMessageIdByTimestamp(peerId: peer, timestamp: time) } }, history: history ?? { peer, anchor, count in
            let start: HistoryViewInputAnchor
            switch anchor {
            case .lowerBound: start = .lowerBound
            case .upperBound: start = .upperBound
            case let .message(index): start = .index(index)
            }
            return postbox.aroundMessageHistoryViewForLocation(.peer(peerId: peer, threadId: nil), anchor: start, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: count, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [],
                                                               tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .not(Namespaces.Message.allNonRegular), orderStatistics: []) |> map { $0.0 }
        }, status: { _, file in postbox.mediaBox.resourceStatus(file.resource) }, saved: { _ in })
    }

    private func settings(_ media: ChatExportMediaTypes = .all, from: Int32? = nil, until: Int32? = nil, encrypted: Bool = false) -> ChatExportSettings {
        ChatExportSettings(mediaTypes: media, sizeLimit: .max, path: saved.path, fromTimestamp: from, untilTimestamp: until, encrypted: encrypted)
    }

    private func export(_ context: ChatExportContext, _ settings: ChatExportSettings, password: String? = nil, title: String = "Ada Park") throws -> ExportUpdate {
        try read(exportChatToHtml(context: context, peerId: ada, peerTitle: title, settings: settings, password: password) |> filter { update in
            switch update {
            case .completed, .failed: return true
            case .progress, .encrypting: return false
            }
        })
    }

    private var names: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: saved.path)) ?? []).sorted() }
    private func page(_ name: String = "ChatExport_Ada Park") throws -> String { try String(contentsOf: saved.appendingPathComponent(name).appendingPathComponent("messages.html"), encoding: .utf8) }

    func testAnExportOfAllChatsLoadsTheRestOfTheChatListFirst() throws {
        let postbox = postbox, groups = [PeerGroupId.root, Namespaces.PeerGroup.archive]
        func hole(_ time: Int32) -> ChatListHole { ChatListHole(index: MessageIndex(id: MessageId(peerId: ada, namespace: Namespaces.Message.Cloud, id: 1), timestamp: time)) }
        XCTAssertFalse(loadWholeChatList(postbox, timeout: 0.5, isCancelled: { false }))
        XCTAssertFalse(loadWholeChatList(postbox, isCancelled: { true }))
        let server = postbox.chatListHolesView().start(next: { view in
            for entry in view.entries {
                let next = min(entry.hole.index.timestamp, 3) - 1
                _ = (postbox.transaction { $0.replaceChatListHole(groupId: entry.groupId, index: entry.hole.index, hole: next > 0 ? hole(next) : nil) } |> delay(0.4, queue: .concurrentDefaultQueue())).start()
            }
        })
        defer { server.dispose() }
        XCTAssertTrue(loadWholeChatList(postbox, timeout: 1, isCancelled: { false }))
        XCTAssertEqual(try read(postbox.transaction { transaction in groups.flatMap(transaction.allChatListHoles) }), [])
    }

    func testAPageHoldsTheTextsTheirFormatAndTheFiles() throws {
        let photo = LocalFileMediaResource(fileId: 5), picture = Data(repeating: 3, count: 2_000)
        postbox.mediaBox.storeResourceData(photo.id, data: picture, synchronous: true)
        try add(1, "Morning <b> & co")
        try add(2, "read the docs", from: own, [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 9 ..< 13, type: .TextUrl(url: "https://example.com/a?b=1&c=2"))])])
        try add(3, "a view", [], [TelegramMediaImage(imageId: MediaId(namespace: 0, id: 5), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 40, height: 30), resource: photo, progressiveSizes: [], immediateThumbnailData: nil)],
                                                     immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])])
        XCTAssertEqual(try export(context(), settings()), .completed(saved.appendingPathComponent("ChatExport_Ada Park", isDirectory: true).appendingPathComponent("messages.html"), encrypted: false))
        let page = try page()
        XCTAssertTrue(page.contains("Morning &lt;b&gt; &amp; co"))
        XCTAssertTrue(page.contains("href=\"https://example.com/a?b=1&amp;c=2\""))
        XCTAssertLessThan(try XCTUnwrap(page.range(of: "Morning")).lowerBound, try XCTUnwrap(page.range(of: "a view")).lowerBound)
        XCTAssertFalse(page.contains("{{"))
        let photos = try FileManager.default.subpathsOfDirectory(atPath: saved.path).filter { $0.contains("/photos/") }
        XCTAssertTrue(try photos.contains { try Data(contentsOf: saved.appendingPathComponent($0)) == picture }, "\(photos)")
    }

    func testNamesTextsAndLinksOfOtherPeopleStayTextAndFilesStayInTheFolder() throws {
        let glued = ["\u{301}", "\u{338}", "\u{200D}", "\u{FE0F}"].flatMap { ["\"\($0) onmouseover=alert(1) x=\"\($0)", "'\($0));alert(1)//", "<\($0)img src=x>&\($0)"] }
        let names = ["plain\nname", "../../x", "..", "/etc/passwd", "..\\..\\x", "a/../b", "<img src=x onerror=alert(1)>", "\"><script>alert(1)</script>", "it's \"so\"\r\nand so", "\u{1F600}", String(repeating: "long", count: 100), "50% #1 {{title}}"] + glued
        let links = ["https://example.com/", "javascript:alert(1)//", "javascript:\u{E33}=alert(1)//", " java\tscript:\u{FF9E}=alert(1)//", "data:text/html,", "vbscript:\u{301}"]
        var id: Int32 = 0, usual: Set<String> = [], contents: Set<Data> = []
        for (index, name) in names.enumerated() {
            let author = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(Int64(10 + index))), person = user(author, name, name)
            _ = try read(postbox.transaction { $0.updatePeersInternal([person]) { $1 } })
            let resource = LocalFileMediaResource(fileId: Int64(100 + index)), content = Data("file \(index)".utf8)
            postbox.mediaBox.storeResourceData(resource.id, data: content, synchronous: true)
            contents.insert(content)
            let file = TelegramMediaFile(fileId: MediaId(namespace: 0, id: Int64(100 + index)), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "text/plain", size: Int64(content.count),
                                         attributes: [.FileName(fileName: name)], alternativeRepresentations: [])
            func add(_ attributes: [MessageAttribute], _ media: [Media] = []) throws { id += 1; try self.add(id, name, from: author, attributes, media) }
            try add([AuthorSignatureMessageAttribute(signature: name)], [file])
            for type in links.map({ MessageTextEntityType.TextUrl(url: $0 + name) }) + [.Url, .Email, .PhoneNumber, .Mention, .Hashtag, .BotCommand, .Pre(language: name), .Code] {
                try add([TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< (name as NSString).length, type: type)])])
            }
            if index == 0 {
                _ = try export(context(), settings(), title: name)
                usual = Set(StartTag.all(in: try page("ChatExport_plain_name")).flatMap(\.shape))
            }
        }
        for name in names {
            let before = Set(self.names)
            guard case let .completed(url, _, false) = try export(context(), settings(name == names[1] ? .all : []), title: name) else { return XCTFail(name) }
            let folder = url.deletingLastPathComponent()
            XCTAssertEqual(Set(self.names).subtracting(before), [folder.lastPathComponent])
            let tags = StartTag.all(in: try String(contentsOf: url, encoding: .utf8))
            XCTAssertEqual(Set(tags.flatMap(\.shape)).subtracting(usual), [], name)
            var files: Set<Data> = []
            for link in tags.flatMap({ [$0.attributes["href"], $0.attributes["src"]].compactMap { $0 } }) where !link.hasPrefix("#") {
                if let scheme = link.unicodeScalars.firstIndex(of: ":").map({ String(link[..<$0]) }) { XCTAssertTrue(["http", "https", "mailto", "tel"].contains(scheme), link); continue }
                let target = folder.appendingPathComponent(try XCTUnwrap(link.removingPercentEncoding)).standardizedFileURL
                XCTAssertTrue(target.path.hasPrefix(folder.standardizedFileURL.path + "/"), link)
                files.insert(try Data(contentsOf: target))
            }
            XCTAssertEqual(files.isSuperset(of: contents), name == names[1], name)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: self.folder.path).filter { $0 != "postbox" && $0 != "staging" }, ["saved"])
    }

    func testAProtectedMessageIsLeftOut() throws {
        try add(1, "open")
        try add(2, "secret plan", flags: .CopyProtected)
        _ = try export(context(), settings())
        XCTAssertTrue(try page().contains("open"))
        XCTAssertFalse(try page().contains("secret plan"))
    }

    func testOnlyTheChosenDaysAreSavedAcrossPages() throws {
        for id in 1 ... 230 { try add(Int32(id), "note \(id).", at: 1_000_000 + Int32(id) * 100) }
        var range = settings(from: 1_000_000 + 50 * 100, until: 1_000_000 + 220 * 100)
        _ = try export(context(), range)
        let page = try page()
        for (id, isSaved) in [(49, false), (50, true), (151, true), (219, true), (220, false)] { XCTAssertEqual(page.contains("note \(id)."), isSaved, "\(id)") }
        range.lastMessages = 120
        let ids = try messages(context(), range).map { $0["id"] as? Int }
        XCTAssertEqual(ids, Array(100 ..< 220))
    }

    func testASecondExportTakesAnotherNameAndACancelledOneRemovesOnlyItself() throws {
        try add(1, "hello")
        _ = try export(context(), settings())
        _ = try export(context(), settings())
        XCTAssertEqual(names, ["ChatExport_Ada Park", "ChatExport_Ada Park_2"])
        for (keeps, left) in [(false, ["ChatExport_Ada Park", "ChatExport_Ada Park_2"]), (true, ["ChatExport_Ada Park", "ChatExport_Ada Park_2", "ChatExport_Ada Park_3"])] {
            let started = expectation(description: "history asked"), done = expectation(description: "stopped"), page = ValuePromise<Bool>()
            started.assertForOverFulfill = false
            let whole = context(keepsCancelled: keeps), slow = context(keepsCancelled: keeps) { peer, anchor, count in
                started.fulfill()
                return page.get() |> take(1) |> mapToSignal { _ in whole.history(peer, anchor, count) }
            }
            let run = exportChatToHtml(context: slow, peerId: ada, peerTitle: "Ada Park", settings: settings()).start(completed: { done.fulfill() })
            wait(for: [started], timeout: 20)
            run.dispose()
            page.set(true)
            let settled = Date(timeIntervalSinceNow: 20)
            while names != left, Date() < settled { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
            XCTAssertEqual(names, left)
            done.fulfill()
            wait(for: [done], timeout: 1)
        }
    }

    func testAnEncryptedExportHoldsNeitherTheTextNorThePassword() throws {
        try add(1, "the harbour at noon")
        guard case let .completed(url, _, true) = try export(context(), settings(encrypted: true), password: "correct horse battery") else { return XCTFail("not encrypted") }
        let root = url.path.hasPrefix(saved.path) ? saved : url, files = try FileManager.default.subpathsOfDirectory(atPath: root.path).map { root.appendingPathComponent($0) }.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
        XCTAssertGreaterThan(files.count, 1)
        for file in files {
            let data = try Data(contentsOf: file)
            for text in ["harbour", "Ada Park", "correct horse"] { XCTAssertNil(data.range(of: Data(text.utf8)), "\(text) in \(file.lastPathComponent)") }
        }
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: staging.path))?.filter { !$0.hasPrefix(".") } ?? [], [])
    }

    func testTheReasonOfAFailureIsReported() throws {
        try add(1, "hello")
        XCTAssertEqual(try export(context(history: { _, _, _ in .complete() }), settings()), .failed(ExportFailure(.history)))
        XCTAssertEqual(try export(context(), settings(encrypted: true)), .failed(ExportFailure(.password)))
    }

    private func messages(_ context: ChatExportContext, _ settings: ChatExportSettings) throws -> [[String: Any]] {
        var saved: [[String: Any]] = []
        let run = ChatExportRun(context: context, peerId: ada, peerTitle: "Ada Park", settings: settings, cancelled: Atomic(value: false), outputURL: self.saved.appendingPathComponent("json"),
                                format: .json, jsonSink: { saved.append($0) }, emit: { _ in })
        XCTAssertTrue(run.run(isVerified: true))
        XCTAssertTrue(JSONSerialization.isValidJSONObject(saved))
        return saved
    }

    private func stored(_ id: Int64, _ size: Int) -> LocalFileMediaResource {
        let resource = LocalFileMediaResource(fileId: id)
        postbox.mediaBox.storeResourceData(resource.id, data: Data(repeating: UInt8(id), count: size), synchronous: true)
        return resource
    }

    private func photo(_ id: Int64) -> TelegramMediaImage {
        TelegramMediaImage(imageId: MediaId(namespace: 0, id: id), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 40, height: 30), resource: stored(id, 200), progressiveSizes: [], immediateThumbnailData: nil)],
                           immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func video(_ id: Int64, _ size: Int, flags: TelegramMediaVideoFlags = [], _ attributes: [TelegramMediaFileAttribute] = []) -> TelegramMediaFile {
        let preview = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 40, height: 30), resource: stored(id + 100, 50), progressiveSizes: [], immediateThumbnailData: nil)
        return TelegramMediaFile(fileId: MediaId(namespace: 0, id: id), partialReference: nil, resource: stored(id, size), previewRepresentations: [preview], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: Int64(size),
                                 attributes: [.Video(duration: 5, size: PixelDimensions(width: 40, height: 30), flags: flags, preloadSize: nil, coverTime: nil, videoCodec: nil)] + attributes, alternativeRepresentations: [])
    }

    private func caption(_ text: String, _ credit: String = "") -> InstantPageCaption { InstantPageCaption(text: .plain(text), credit: credit.isEmpty ? .empty : .plain(credit)) }

    private func page(_ blocks: [InstantPageBlock], _ media: [Media] = [], isComplete: Bool = true) -> InstantPage {
        InstantPage(blocks: blocks, media: Dictionary(uniqueKeysWithValues: media.map { ($0.id!, EngineMedia($0)) }), isComplete: isComplete, rtl: false, url: "", views: nil)
    }

    func testEveryKindOfReactionIsSaved() throws {
        let emoji = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 77), partialReference: nil, resource: stored(77, 10), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                                      mimeType: "image/webp", size: 10, attributes: [.CustomEmoji(isPremium: false, isSingleColor: false, alt: "<\u{1F98A}>", packReference: nil)], alternativeRepresentations: [])
        _ = try read(postbox.transaction { $0.storeMediaIfNotPresent(media: emoji) })
        let reactions = [(MessageReaction.Reaction.builtin("\u{1F44D}"), 3), (.custom(77), 2), (.custom(78), 1), (.stars, 50)].map { MessageReaction(value: $0.0, count: Int32($0.1), chosenOrder: nil) }
        try add(1, "liked", [ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: reactions, recentPeers: [], topPeers: [])])
        _ = try export(context(), settings())
        let page = try page()
        for (text, count) in [("\u{1F44D}", 3), ("&lt;\u{1F98A}&gt;", 2), ("\u{1F44B}", 1), ("\u{2B50}", 50)] {
            XCTAssertTrue(page.contains("<span class=\"emoji\">\(text)</span><span class=\"count\">\(count)</span>"), text)
        }
        let message = try messages(context(), settings())[0]
        for key in ["forwarded_from", "via_bot", "signature", "reply_to_message_id", "reply_to_peer_id", "edited"] {
            XCTAssertNil(message[key], key)
        }
        let saved = message["reactions"] as? NSArray
        XCTAssertEqual(saved, [["type": "emoji", "emoji": "\u{1F44D}", "count": 3], ["type": "custom_emoji", "document_id": 77, "count": 2], ["type": "custom_emoji", "document_id": 78, "count": 1], ["type": "paid", "count": 50]])
    }

    func testAPollKeepsItsVotes() throws {
        let options = ["<b>Soup", "Rice", "Fish"].enumerated().map { TelegramMediaPollOption(text: $1, entities: [], opaqueIdentifier: Data([UInt8($0)]), date: nil, addedBy: nil) }
        func poll(_ id: Int64, _ voters: [TelegramMediaPollOptionVoters]?, _ total: Int32?) -> TelegramMediaPoll {
            TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: id), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Lunch?", textEntities: [], options: options, correctAnswers: nil,
                              results: TelegramMediaPollResults(voters: voters, totalVoters: total, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false),
                              isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
        }
        let voters = [(2, 1, false), (0, 4, true)].map { TelegramMediaPollOptionVoters(selected: $0.2, opaqueIdentifier: Data([UInt8($0.0)]), count: Int32($0.1), isCorrect: false) }
        try add(1, "", [], [poll(1, voters, 5)])
        try add(2, "", [], [poll(2, nil, 5)])
        try add(3, "", [], [poll(3, nil, nil)])
        _ = try export(context(), settings())
        let page = try page()
        XCTAssertTrue(page.contains("""
        <div class="answer">- &lt;b&gt;Soup <span class="details">4 votes, chosen vote</span></div>
        <div class="answer">- Rice</div>
        <div class="answer">- Fish <span class="details">1 vote</span></div>
        <div class="total details">5 votes</div>
        """))
        XCTAssertTrue(page.contains("<div class=\"answer\">- Fish</div>\n<div class=\"total details\">5 votes</div>"))
        XCTAssertTrue(page.contains("<div class=\"answer\">- Fish</div>\n<div class=\"total details\"></div>"))
        let saved = try messages(context(), settings()).map { $0["poll"] as? NSDictionary }
        XCTAssertEqual(saved[0], ["question": "Lunch?", "closed": false, "total_voters": 5, "answers": [["text": "<b>Soup", "voters": 4, "chosen": true], ["text": "Rice", "voters": 0, "chosen": false], ["text": "Fish", "voters": 1, "chosen": false]]])
        let plain: [[String: String]] = [["text": "<b>Soup"], ["text": "Rice"], ["text": "Fish"]]
        XCTAssertEqual(saved[1], ["question": "Lunch?", "closed": false, "total_voters": 5, "answers": plain])
        XCTAssertEqual(saved[2], ["question": "Lunch?", "closed": false, "answers": plain])
    }

    func testAVideoThatIsNotSavedSaysSo() throws {
        try add(1, "", [], [video(5, 900)])
        try add(2, "", [], [video(6, 900, flags: .instantRoundVideo)])
        try add(3, "", [], [video(7, 900, [.Animated])])
        try add(4, "", [], [video(8, 100)])
        var small = settings()
        small.sizeLimit = 500
        _ = try export(context(), small)
        let page = try page(), note = "Not included, change data exporting settings to download."
        XCTAssertEqual(page.components(separatedBy: note).count, 4)
        XCTAssertEqual(page.components(separatedBy: "class=\"video_play\"").count, 2)
        XCTAssertFalse(page.contains("gif_play"))
        for title in ["Video", "Video message", "GIF"] { XCTAssertTrue(page.contains("<div class=\"title bold\">\(title)</div>"), title) }
        XCTAssertEqual(page.components(separatedBy: "<div class=\"description\">0:05</div>").count, 3)
        for link in StartTag.all(in: page).compactMap({ $0.attributes["href"] }) { XCTAssertFalse(link.contains("thumb"), link) }
    }

    private func finished(_ context: ChatExportContext, _ settings: ChatExportSettings, title: String = "Ada Park") throws -> ExportUpdate {
        let done = expectation(description: "finished"), last = Atomic<ExportUpdate?>(value: nil)
        let run = exportChatToHtml(context: context, peerId: ada, peerTitle: title, settings: settings, password: "correct horse battery").start(next: { _ = last.swap($0) }, completed: { done.fulfill() })
        defer { run.dispose() }
        wait(for: [done], timeout: 60)
        return try XCTUnwrap(last.with { $0 })
    }

    func testAnExportStopsWhenAFileCannotBeSaved() throws {
        let manager = FileManager.default, staging = staging
        let document = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 9), partialReference: nil, resource: stored(9, 700), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "text/plain", size: 700,
                                         attributes: [.FileName(fileName: "notes.txt")], alternativeRepresentations: [])
        try add(1, "", [], [photo(5)])
        try add(2, "", [], [video(6, 900)])
        try add(3, "", [], [document])
        try add(4, "the last one")
        for blocked in ["photos", "video_files", "thumbs", "files"] {
            for encrypted in [false, true] {
                let whole = context(), known = names
                let result = try finished(context { peer, anchor, count in
                    let root = encrypted ? (try? manager.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil))?.first { $0.lastPathComponent.hasPrefix("staging-") } : self.saved
                    if let root, let name = (try? manager.contentsOfDirectory(atPath: root.path))?.first(where: { $0.hasPrefix("ChatExport") && (encrypted || !known.contains($0)) }) {
                        try? Data().write(to: root.appendingPathComponent(name).appendingPathComponent(blocked))
                    }
                    return whole.history(peer, anchor, count)
                }, settings(encrypted: encrypted))
                guard case let .failed(failure) = result else { XCTFail("\(blocked) \(encrypted) \(result)"); continue }
                XCTAssertEqual(failure.kind, .files, blocked)
                XCTAssertFalse(try XCTUnwrap(failure.detail).isEmpty, blocked)
                XCTAssertEqual(names.count, known.count + (encrypted ? 0 : 1), blocked)
            }
        }
        guard case .completed = try finished(context(), settings()) else { return XCTFail("not saved") }
    }

    func testAnAccountExportStopsAtTheChatThatCannotBeWritten() throws {
        let person = TelegramUser(id: ada, accessHash: .personal(1), firstName: "Ada", lastName: "Park", username: nil, phone: nil, photo: photo(40).representations, botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil,
                                  nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        _ = try read(postbox.transaction { $0.updatePeersInternal([person]) { $1 } })
        try add(1, "only a text")
        try add(2, "", [], [video(41, 300)])
        for (index, format) in [ExportFormat.html, .json, .both].enumerated() {
            for blocked in ["nothing", "photos", "video_files"] {
                let folder = saved.appendingPathComponent("\(blocked)-\(index)")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data().write(to: folder.appendingPathComponent(blocked))
                var failures = ExportFailures(), state = ExportState(kind: .account, downloadsMedia: true)
                let run = ChatExportRun(context: context(), peerId: ada, peerTitle: "Ada Park", settings: settings(), cancelled: Atomic(value: false), outputURL: folder, format: format, jsonSink: { _ in }, emit: { if case let .failed(reason) = $0 { failures.add(reason, peerId: 2) } })
                XCTAssertEqual(run.run(isVerified: true), blocked == "nothing", blocked)
                XCTAssertEqual(failures.fatal?.kind, blocked == "nothing" ? nil : .files, blocked)
                XCTAssertEqual(state.apply(failures.result(folder, writeError: nil)).first, .finish(success: blocked == "nothing"), blocked)
                XCTAssertEqual(state.result == nil, blocked != "nothing", blocked)
            }
        }
    }

    func testANameThatTheDiskRefusesDoesNotEndTheExport() throws {
        var deep = saved
        while deep.path.utf8.count + 220 < Int(PATH_MAX) { deep.appendPathComponent(String(repeating: "d", count: min(100, Int(PATH_MAX) - 220 - deep.path.utf8.count))) }
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        let long = String(repeating: "long", count: 60)
        for (index, (root, title, name)) in [(deep, long, "notes"), (deep, "Ada", long), (deep, long, long), (saved, "a\u{378}b", "notes"), (saved, "Ada", "a\u{378}b"), (saved, "a\u{FFFF}b", "a\u{1FAFF}b"), (saved, "a\u{0}b", "a\u{0}b")].enumerated() {
            let size = 700 + index, id = Int64(50 + index)
            try add(1, "", [], [TelegramMediaFile(fileId: MediaId(namespace: 0, id: id), partialReference: nil, resource: stored(id, size), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "text/plain", size: Int64(size),
                                                  attributes: [.FileName(fileName: name + ".txt")], alternativeRepresentations: [])])
            let known = Set(try FileManager.default.contentsOfDirectory(atPath: root.path))
            for encrypted in [false, true] {
                let place = ChatExportSettings(mediaTypes: .all, sizeLimit: .max, path: (encrypted ? saved : root).path, encrypted: encrypted)
                let result = try finished(context(stagingRoot: root == deep ? deep : nil), place, title: title)
                guard case let .completed(url, _, _) = result else { XCTFail("\(index) \(encrypted) \(result)"); continue }
                guard !encrypted else { continue }
                let folder = url.deletingLastPathComponent(), page = try String(contentsOf: url, encoding: .utf8)
                XCTAssertFalse(known.contains(folder.lastPathComponent))
                let files = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("files").path)
                XCTAssertEqual(files.count, 1, "\(index) \(files)")
                XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("files").appendingPathComponent(files[0])).count, size)
                XCTAssertTrue(files[0].hasSuffix(".txt"))
                XCTAssertTrue(page.contains("href=\"\(ExportHTMLAssets.localHref("files/" + files[0]))\""), "\(index) \(files)")
                XCTAssertFalse(page.contains("Unavailable"))
            }
        }
    }

    func testOnlyAFileThatCannotBeWrittenIsAnError() throws {
        let source = folder.appendingPathComponent("source"), content = Data(repeating: 4, count: 3_000)
        try content.write(to: source)
        func data(_ url: URL) -> MediaResourceData { MediaResourceData(path: url.path, offset: 0, size: 3_000, complete: true) }
        let files = ExportFileSaver()
        XCTAssertTrue(files.save(data(source), to: saved.appendingPathComponent("a")))
        XCTAssertEqual(try Data(contentsOf: saved.appendingPathComponent("a")), content)
        XCTAssertFalse(files.save(data(folder.appendingPathComponent("gone")), to: saved.appendingPathComponent("b")))
        XCTAssertNoThrow(try files.check())
        XCTAssertFalse(files.save(data(source), to: saved.appendingPathComponent("no folder").appendingPathComponent("c")))
        XCTAssertThrowsError(try files.check())
        XCTAssertEqual(names, ["a"])
    }

    func testASavedFileCreatesItsFolderAndAMissingOneDoesNot() throws {
        let source = saved.appendingPathComponent("source"), files = ExportFileSaver()
        try Data([1]).write(to: source)
        func data(_ url: URL) -> MediaResourceData { MediaResourceData(path: url.path, offset: 0, size: 1, complete: true) }
        XCTAssertEqual(files.save(data(source), as: "photo.jpg", in: "a/b", of: saved), "a/b/photo.jpg")
        XCTAssertNil(files.save(data(folder.appendingPathComponent("gone")), as: "photo.jpg", in: "c", of: saved))
        XCTAssertEqual(Set(names), ["a", "source"])
    }

    func testAnEncryptedExportNamesTheChatsThatFailed() throws {
        let failed = ExportFailedChat(peerId: 5, reason: ExportFailure(.unverified))
        let updates = exportUpdates(on: "test", encrypted: true, password: "correct horse battery", stagingRoot: staging, destinationPath: saved.path, folderName: { "Export" }) { folder, _, emit in
            _ = folder.map { try? FileManager.default.createDirectory(at: $0, withIntermediateDirectories: true) }
            emit(.completed(self.saved, failedChats: [failed], encrypted: false))
        }
        guard case let .completed(_, chats, true) = try read(updates |> filter { if case .completed = $0 { true } else { false } }) else { return XCTFail("not encrypted") }
        XCTAssertEqual(chats, [failed])
    }

    func testAFileThatDidNotArriveIsNotBlamedOnTheSettings() throws {
        func away(_ id: Int64, _ type: String, _ attributes: [TelegramMediaFileAttribute], _ previews: [TelegramMediaImageRepresentation] = []) -> TelegramMediaFile {
            TelegramMediaFile(fileId: MediaId(namespace: 0, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: previews, videoThumbnails: [], immediateThumbnailData: nil, mimeType: type, size: 900,
                              attributes: attributes, alternativeRepresentations: [])
        }
        let picture = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 30), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 40, height: 30), resource: LocalFileMediaResource(fileId: 30), progressiveSizes: [], immediateThumbnailData: nil)],
                                         immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        try add(1, "", [], [picture])
        try add(2, "", [], [away(31, "video/mp4", [.Video(duration: 5, size: PixelDimensions(width: 40, height: 30), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])])
        try add(3, "", [], [away(32, "text/plain", [.FileName(fileName: "notes.txt")])])
        try add(4, "", [], [video(8, 100)])
        try add(5, "", [], [away(33, "audio/ogg", [.Audio(isVoice: true, duration: 3, title: nil, performer: nil, waveform: nil)])])
        try add(6, "", [], [away(34, "video/mp4", [.Video(duration: 5, size: PixelDimensions(width: 40, height: 40), flags: .instantRoundVideo, preloadSize: nil, coverTime: nil, videoCodec: nil)])])
        try add(7, "", [], [away(35, "image/webp", [.Sticker(displayText: "", packReference: nil, maskData: nil)], photo(36).representations)])
        try add(8, "", [], [TelegramMediaImage(imageId: MediaId(namespace: 0, id: 37), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])])
        for (kinds, unavailable, excluded) in [(ChatExportMediaTypes.all, 7, 0), (.videoFiles, 1, 3)] {
            var sent: [[String: Any]] = []
            let folder = saved.appendingPathComponent("away-\(unavailable)")
            let run = ChatExportRun(context: context(), peerId: ada, peerTitle: "Ada Park", settings: settings(kinds), cancelled: Atomic(value: false), outputURL: folder, format: .both, jsonSink: { sent.append($0) }, downloadTimeout: 0.1, emit: { _ in })
            XCTAssertTrue(run.run(isVerified: true))
            let page = try String(contentsOf: folder.appendingPathComponent("messages.html"), encoding: .utf8)
            XCTAssertEqual(page.components(separatedBy: "Unavailable, please try again later.").count - 1, unavailable)
            XCTAssertEqual(page.components(separatedBy: "Not included, change data exporting settings to download.").count - 1, excluded)
            let notes = sent.compactMap { ($0["photo"] ?? $0["file"]) as? String }
            XCTAssertEqual(notes.filter { $0 == "(File unavailable, please try again later)" }.count, unavailable)
            XCTAssertEqual(notes.filter { $0.hasPrefix("(File not included.") }.count, 7 - unavailable)
            guard unavailable == 7 else { continue }
            let preview = try XCTUnwrap(sent.first { $0["media_type"] as? String == "sticker" }?["thumbnail"] as? String)
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(preview).path))
            XCTAssertTrue(page.contains("src=\"\(preview)\""))
        }
    }

    func testAContactKeepsBothNames() throws {
        try add(1, "", [], [TelegramMediaContact(firstName: "Ada", lastName: "Park", phoneNumber: "15550100", peerId: nil, vCardData: nil)])
        try add(2, "", [], [TelegramMediaContact(firstName: "", lastName: "", phoneNumber: "15550101", peerId: nil, vCardData: nil)])
        _ = try export(context(), settings())
        let page = try page()
        for title in ["Ada Park", "15550101"] { XCTAssertTrue(page.contains("<div class=\"title bold\">\(title)</div>"), title) }
        let saved = try messages(context(), settings()).map { $0["contact_information"] as? NSDictionary }
        XCTAssertEqual(saved, [["first_name": "Ada", "last_name": "Park", "phone_number": "15550100"], ["first_name": "", "last_name": "", "phone_number": "15550101"]])
    }

    func testALongFormattedMessageIsSavedWhole() throws {
        let start = page([.paragraph(.plain("The start"))], isComplete: false), whole = page([.paragraph(.plain("The start")), .paragraph(.plain("and the end"))])
        try add(1, "", [RichTextMessageAttribute(instantPage: start, fullInstantPage: whole)])
        try add(2, "", [RichTextMessageAttribute(instantPage: start, fullInstantPage: nil)])
        _ = try export(context(), settings())
        XCTAssertEqual(try page().components(separatedBy: "<p>and the end</p>").count, 2)
        XCTAssertEqual(try page().components(separatedBy: "The app has only the beginning of this message.").count, 2)
        let saved = try messages(context(), settings())
        XCTAssertEqual(saved.map { $0["text"] as? String }, ["The start\nand the end", "The start"])
        XCTAssertEqual(saved.map { $0["rich_message"] as? NSDictionary }, [nil, ["part": true, "blocks": [Any]()]])
    }

    func testAFormattedMessageKeepsItsPicturesFilesAndCaptions() throws {
        let pictures = [photo(5), photo(6)], film = video(7, 300)
        let blocks: [InstantPageBlock] = [
            .image(id: pictures[0].imageId, caption: caption("The <harbour>", "Ada & co"), url: "javascript:alert(1)", webpageId: nil, spoiler: false),
            .details(title: .plain("More"), blocks: [.collage(items: [pictures[1], pictures[0]].map { .image(id: $0.imageId, caption: caption(""), url: nil, webpageId: nil, spoiler: false) }, caption: caption("Two views"))], expanded: false),
            .list(items: [.blocks([.video(id: film.fileId, caption: caption("The film"), autoplay: false, loop: false, spoiler: false)], nil, nil)], ordered: false),
            .map(latitude: 55.5, longitude: 37.25, zoom: 10, dimensions: PixelDimensions(width: 10, height: 10), caption: caption("Meet here")),
            .map(latitude: .nan, longitude: 0, zoom: 10, dimensions: PixelDimensions(width: 10, height: 10), caption: caption("")),
            .image(id: MediaId(namespace: 0, id: 99), caption: caption("Never came"), url: nil, webpageId: nil, spoiler: false),
            .webEmbed(url: "https://example.com/?a=1&b=2", html: "<script>alert(1)</script>", dimensions: nil, caption: caption("A page"), stretchToWidth: false, allowScrolling: false, coverId: nil),
            .webEmbed(url: "javascript:alert(2)", html: nil, dimensions: nil, caption: caption(""), stretchToWidth: false, allowScrolling: false, coverId: nil),
        ]
        try add(1, "", [RichTextMessageAttribute(instantPage: page(blocks, pictures + [film]), fullInstantPage: nil)])
        _ = try export(context(), settings())
        let html = try page(), tags = StartTag.all(in: html)
        for text in ["The &lt;harbour&gt;", "Ada &amp; co", "Two views", "The film", "Meet here", "Never came", "A page", "maps.google.com/?q=55.5,37.25", "href=\"https://example.com/?a=1&amp;b=2\""] { XCTAssertTrue(html.contains(text), text) }
        XCTAssertFalse(html.contains("<script>alert"))
        XCTAssertFalse(html.contains("nan"))
        XCTAssertFalse(tags.contains { $0.attributes["href"]?.hasPrefix("javascript") == true })
        XCTAssertEqual(tags.filter { $0.attributes["class"] == "photo" }.compactMap { $0.attributes["src"] }, ["photos/photo_1_0.jpg", "photos/photo_1_1.jpg", "photos/photo_1_0.jpg"])
        let files = try FileManager.default.subpathsOfDirectory(atPath: saved.path).filter { $0.contains("/photos/photo") || $0.contains("/video_files/") }
        XCTAssertEqual(files.count, 3, "\(files)")

        let message = try messages(context(), settings())[0], saved = try XCTUnwrap(message["rich_message"] as? [String: Any])
        XCTAssertEqual(message["text"] as? String, "The <harbour>\nAda & co\nMore\nTwo views\n- The film\nMeet here\nNever came\nhttps://example.com/?a=1&b=2\nA page\njavascript:alert(2)")
        XCTAssertEqual(saved["part"] as? Bool, false)
        let list = try XCTUnwrap(saved["blocks"] as? [[String: Any]])
        XCTAssertEqual(list.map { $0["type"] as? String }, ["photo", "photo", "photo", "video", "map"])
        XCTAssertEqual(list.map { ($0["photo"] ?? $0["file"]) as? String }, ["photos/photo_1_0.jpg", "photos/photo_1_1.jpg", "photos/photo_1_0.jpg", "video_files/1_file_1_2.mp4", nil])
        XCTAssertEqual(list[0]["caption"] as? [String: String], ["text": "The <harbour>", "credit": "Ada & co"])
    }

    func testFilesOfAFormattedMessageFollowTheChosenKindsAndSize() throws {
        let picture = photo(5), film = video(7, 900)
        let blocks: [InstantPageBlock] = [.image(id: picture.imageId, caption: caption("A view"), url: nil, webpageId: nil, spoiler: false), .video(id: film.fileId, caption: caption("A film"), autoplay: false, loop: false, spoiler: false)]
        try add(1, "", [RichTextMessageAttribute(instantPage: page(blocks, [picture, film]), fullInstantPage: nil)])
        try add(2, "secret", flags: .CopyProtected, [RichTextMessageAttribute(instantPage: page(blocks, [picture, film]), fullInstantPage: nil)])
        var small = settings(.videoFiles)
        small.sizeLimit = 500
        _ = try export(context(), small)
        let html = try page()
        XCTAssertEqual(html.components(separatedBy: "Not included, change data exporting settings to download.").count, 3)
        XCTAssertEqual(html.components(separatedBy: "A view").count, 2)
        XCTAssertFalse(try FileManager.default.subpathsOfDirectory(atPath: saved.path).contains { $0.contains("/photos/photo") || $0.contains("/video_files/") })
    }

    func testTextsOfReactionsPollsContactsAndPagesStayText() throws {
        let glued = ["\u{301}", "\u{200D}", "\u{FE0F}"].flatMap { ["\"\($0) onmouseover=alert(1) x=\"\($0)", "'\($0));alert(1)//", "<\($0)img src=x>&\($0)"] }
        let schemes = ["https://example.com/", "javascript:alert(1)//", "javascript:\u{E33}=alert(1)//", " java\tscript:alert(1)//", "data:text/html,"]
        var usual: Set<String> = []
        for (index, text) in (["plain", "<img src=x onerror=alert(1)>", "\"><script>alert(1)</script>"] + glued).enumerated() {
            let number = Int64(index), start = 1_000_000 + Int32(index) * 1_000
            let emoji = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 500 + number), partialReference: nil, resource: stored(77, 10), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                                          mimeType: "image/webp", size: 10, attributes: [.CustomEmoji(isPremium: false, isSingleColor: false, alt: text, packReference: nil)], alternativeRepresentations: [])
            _ = try read(postbox.transaction { $0.storeMediaIfNotPresent(media: emoji) })
            let option = TelegramMediaPollOption(text: text, entities: [], opaqueIdentifier: Data([1]), date: nil, addedBy: nil)
            let results = TelegramMediaPollResults(voters: [TelegramMediaPollOptionVoters(selected: true, opaqueIdentifier: Data([1]), count: 1, isCorrect: false)], totalVoters: 1, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false)
            let poll = TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: 500 + number), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: text, textEntities: [], options: [option], correctAnswers: nil,
                                         results: results, isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
            let picture = photo(5), url = schemes.map { $0 + text }
            var blocks: [InstantPageBlock] = [.image(id: picture.imageId, caption: caption(text, text), url: url[1], webpageId: nil, spoiler: false)]
            for address in url {
                blocks.append(.webEmbed(url: address, html: text, dimensions: nil, caption: caption(text), stretchToWidth: false, allowScrolling: false, coverId: nil))
                blocks.append(.postEmbed(url: address, webpageId: nil, avatarId: nil, author: text, date: 0, blocks: [.paragraph(.plain(text))], caption: caption(text)))
                blocks.append(.relatedArticles(title: .plain(text), articles: [text, ""].map { InstantPageRelatedArticle(url: address, webpageId: MediaId(namespace: 0, id: 1), title: $0, description: nil, photoId: nil, author: nil, date: nil) }))
            }
            let reaction = MessageReaction(value: .custom(500 + number), count: 1, chosenOrder: nil), id = Int32(index) * 10
            try add(id + 1, "", at: start, [ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: [reaction], recentPeers: [], topPeers: [])], [poll])
            try add(id + 2, "", at: start + 1, [], [TelegramMediaContact(firstName: text, lastName: text, phoneNumber: text, peerId: nil, vCardData: nil)])
            try add(id + 3, "", at: start + 2, [RichTextMessageAttribute(instantPage: self.page(blocks, [picture]), fullInstantPage: nil)])
            _ = try export(context(), settings(from: start, until: start + 1_000), title: "t\(index)")
            let tags = StartTag.all(in: try page("ChatExport_t\(index)")), shape = Set(tags.flatMap(\.shape))
            if index == 0 { usual = shape }
            XCTAssertEqual(shape.subtracting(usual), [], text)
            for link in tags.filter({ $0.name == "a" }).compactMap({ $0.attributes["href"] }) where !link.hasPrefix("#") {
                XCTAssertTrue(link.hasPrefix("https://example.com/") || link.hasPrefix("photos/"), link)
            }
        }
    }
}

private struct StartTag {
    var name = "", attributes: [String: String] = [:]
    var shape: [String] { [name] + attributes.keys.map { "\(name) \($0)" } }

    static func all(in page: String) -> [StartTag] {
        let page = Array(page.unicodeScalars), space: Set<Unicode.Scalar> = [" ", "\n", "\r", "\t"]
        var tags: [StartTag] = [], at = 0
        func text(until isEnd: (Unicode.Scalar) -> Bool) -> String {
            let start = at
            while at < page.count, !isEnd(page[at]) { at += 1 }
            return String(String.UnicodeScalarView(page[start ..< at]))
        }
        while at + 1 < page.count {
            guard page[at] == "<", page[at + 1].isASCII, page[at + 1].properties.isAlphabetic else { at += 1; continue }
            at += 1
            var tag = StartTag(name: text { space.contains($0) || $0 == "/" || $0 == ">" })
            while at < page.count, page[at] != ">" {
                if space.contains(page[at]) || page[at] == "/" { at += 1; continue }
                let name = text { space.contains($0) || $0 == "=" || $0 == ">" || $0 == "/" }
                var value = ""
                if at + 1 < page.count, page[at] == "=" {
                    at += 1
                    if page[at] == "\"" || page[at] == "'" { let quote = page[at]; at += 1; value = text { $0 == quote }; at += 1 } else { value = text { space.contains($0) || $0 == ">" } }
                }
                tag.attributes[name] = [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")].reduce(value) { $0.replacingOccurrences(of: $1.0, with: $1.1, options: .literal) }
            }
            tags.append(tag)
        }
        return tags
    }
}
