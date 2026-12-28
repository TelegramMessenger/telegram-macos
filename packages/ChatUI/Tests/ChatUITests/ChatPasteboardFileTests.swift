#if canImport(AppKit)
import AppKit
import LoomAppKit
#endif
import Foundation
import PlatformServices
import ChatCore
import ChatModeTypes
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import XCTest
@testable import ChatUI

func runMain(until done: () -> Bool) {
    let limit = Date(timeIntervalSinceNow: 10)
    while !done(), Date() < limit { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
}

extension ChatHistoryMediaModeTests {
    func testFilesOfASlowFolderKeepTheChatUsable() throws {
        let context = try sharedCardAccount(), look = FileChecks.look, patience = ChatFilePicks.patience
        context.playbackWindow = UITestBootstrap.window()
        let chat = ChatInteraction(chatLocation: .peer(PeerId(6)), context: context), answer = DispatchSemaphore(value: 0), looked = Atomic(value: 0)
        var opened: [String] = []
        chat.presentPreviewSender = { urls, _, _, _ in opened.append(urls.map(\.lastPathComponent).joined(separator: " ")) }
        FileChecks.look = { url in
            XCTAssertFalse(Thread.isMainThread)
            _ = looked.modify { $0 + 1 }
            if url.lastPathComponent == "slow" { answer.wait() }
            return PickedFile(url: url, size: 1, isFolder: false)
        }
        defer {
            for _ in 0 ..< 9 { answer.signal() }
            (FileChecks.look, ChatFilePicks.patience, context.playbackWindow) = (look, patience, nil)
        }
        func paste(_ names: String...) {
            chat.showPreviewSender(names.map { URL(fileURLWithPath: "/" + $0, isDirectory: false) }, false, nil)
        }

        ChatFilePicks.patience = 60
        paste("slow", "a")
        paste("b")
        runMain { looked.with { $0 } == 2 }
        XCTAssertEqual(opened, [])
        XCTAssertTrue(chat.holdsSending())
        answer.signal()
        runMain { opened.count == 2 }
        XCTAssertEqual(opened, ["slow a", "b"])
        XCTAssertEqual(looked.with { $0 }, 3)

        for _ in 0 ..< 5 {
            paste("slow")
            XCTAssertTrue(chat.filePicks.cancel())
            XCTAssertFalse(chat.holdsSending())
        }
        XCTAssertFalse(chat.filePicks.cancel())
        paste("c")
        runMain { opened.count == 3 }
        paste("slow")
        chat.update { _ in ChatPresentationInterfaceState(chatLocation: .peer(PeerId(7)), chatMode: .history) }
        XCTAssertFalse(chat.filePicks.cancel())

        ChatFilePicks.patience = 0.05
        paste("slow")
        paste("d")
        runMain { opened.count == 4 }
        XCTAssertEqual(opened.last, "d")
        for _ in 0 ..< 7 { answer.signal() }
        runMain { opened.count == 5 }
        XCTAssertEqual(opened, ["slow a", "b", "c", "d", "slow"])
    }

    func testPasteboardKeepsExistingFilesInOrderWithDuplicates() throws {
        let context = try sharedCardAccount(), window = UITestBootstrap.window(); context.playbackWindow = window
        defer { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1)); LoomModals.closeAll(in: window); context.playbackWindow = nil }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = directory.appendingPathComponent("first"), second = directory.appendingPathComponent("second"), missing = directory.appendingPathComponent("missing")
        try Data([1]).write(to: first)
        try Data([2]).write(to: second)

        var refused: [URL] = []
        #if !os(Windows)
        let pipe = directory.appendingPathComponent("pipe"), locked = directory.appendingPathComponent("locked")
        XCTAssertEqual(mkfifo(pipe.path, 0o600), 0)
        try Data([3]).write(to: locked)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        refused = getuid() == 0 ? [pipe] : [pipe, locked]
        #endif
        let link = directory.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: second)
        let urls = [first, missing, second, first, link] + refused
        #if canImport(AppKit)
        let native = NSPasteboard.withUniqueName(), pasteboard = native.platformPasteboard
        defer { native.releaseGlobally() }
        func write() -> Bool {
            native.writeObjects(urls.map { url in
                let item = NSPasteboardItem()
                item.setString(url.absoluteString, forType: .fileURL)
                return item
            })
        }
        #else
        let pasteboard: PlatformPasteboard = MemoryPasteboard()
        func write() -> Bool { pasteboard.writeFileURLs(urls) }
        #endif
        XCTAssertTrue(InputPasteboardParser.canProccessPasteboard(pasteboard, context: context))
        XCTAssertTrue(write())
        XCTAssertFalse(InputPasteboardParser.canProccessPasteboard(pasteboard, context: context))
        var received: [URL]?
        let interaction = ChatInteraction(chatLocation: .peer(PeerId(4)), context: context)
        interaction.presentPreviewSender = { urls, _, _, _ in received = urls }
        XCTAssertFalse(InputPasteboardParser.proccess(pasteboard: pasteboard, chatInteraction: interaction, window: window))
        runMain { received != nil }
        XCTAssertEqual(received, [first, second, first, link])
    }

    #if !canImport(AppKit)
    func testPhotoPasteHoldsSendUntilThePictureArrives() throws {
        let context = try sharedCardAccount(), window = UITestBootstrap.window(); context.playbackWindow = window
        defer { context.playbackWindow = nil }
        let interaction = ChatInteraction(chatLocation: .peer(PeerId(5)), context: context)
        let board: PlatformPasteboard = MemoryPasteboard()
        _ = board.declareTypes([.png])
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
        XCTAssertTrue(board.setData(png, forType: .png))
        let preview = expectation(description: "picture with the latest caption")
        interaction.presentPreviewSender = { [weak interaction] urls, _, _, _ in
            XCTAssertEqual(interaction?.presentation.effectiveInput.inputText, "caption!")
            urls.forEach { try? FileManager.default.removeItem(at: $0) }
            preview.fulfill()
        }
        interaction.updateInput(with: "caption")
        XCTAssertFalse(InputPasteboardParser.proccess(pasteboard: board, chatInteraction: interaction, window: window))
        XCTAssertTrue(interaction.holdsSending())
        interaction.updateInput(with: "caption!")
        XCTAssertTrue(interaction.holdsSending())
        wait(for: [preview], timeout: 5)
        XCTAssertFalse(interaction.holdsSending())
        let pending = interaction.readingAttachment(Signal<URL, NoError>.never()).start()
        XCTAssertTrue(interaction.holdsSending())
        pending.dispose()
        XCTAssertFalse(interaction.holdsSending())
        let stale = interaction.readingAttachment(Signal<URL, NoError>.single(URL(fileURLWithPath: #filePath)))
        interaction.invalidateDeferredSendActions()
        _ = stale.start(next: { _ in XCTFail("a paste arrived after leaving the chat") })
        XCTAssertFalse(interaction.holdsSending())
    }

    func testAPastedPictureIsRefusedOnlyWhereItCannotGoInAnyWay() throws {
        let context = try sharedCardAccount(), window = UITestBootstrap.window(), provider = LoomAsk.presentProvider; context.playbackWindow = window
        setMimeTypesFileURL((0 ..< 5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }.appendingPathComponent("Resources/data/mime-types.txt")); applyMacEnglishStrings()
        var refusals = 0, shown = ""
        LoomAsk.presentProvider = { _, spec, _, _, _, _, _, _ in refusals += 1; shown = LoomAsk.data(spec, appName: "", images: nil).richInfo?.text ?? "" }
        let picture = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try Data([1]).write(to: picture)
        defer {
            (LoomAsk.presentProvider, context.playbackWindow) = (provider, nil)
            setMimeTypesFileURL(nil); applyMacEnglishStrings([:])
            try? FileManager.default.removeItem(at: picture)
        }
        let id = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(4))
        for (banned, isRefused) in [([], false), (.banSendPhotos, false), (.banSendFiles, false), ([.banSendPhotos, .banSendFiles], true)] as [(TelegramChatBannedRightsFlags, Bool)] {
            let group = TelegramGroup(id: id, title: "Group", photo: [], participantCount: 10, role: .member, membership: .Member, flags: [], defaultBannedRights: TelegramChatBannedRights(flags: banned, untilDate: Int32.max), migrationReference: nil, creationDate: 0, version: 0)
            let interaction = ChatInteraction(chatLocation: .peer(id), context: context), pasteboard: PlatformPasteboard = MemoryPasteboard()
            var opened: [[URL]] = []
            interaction.presentPreviewSender = { urls, _, _, _ in opened.append(urls) }
            interaction.update { $0.updatingHeader { $0.peer = group } }
            XCTAssertTrue(pasteboard.writeFileURLs([picture]))
            refusals = 0
            XCTAssertFalse(InputPasteboardParser.proccess(pasteboard: pasteboard, chatInteraction: interaction, window: window))
            runMain { isRefused || !opened.isEmpty }
            XCTAssertEqual(opened, isRefused ? [] : [[picture]])
            XCTAssertEqual(refusals, isRefused ? 1 : 0)
        }
        let interaction = ChatInteraction(chatLocation: .peer(id), context: context), pasteboard: PlatformPasteboard = MemoryPasteboard()
        interaction.presentPreviewSender = { _, _, _, _ in XCTFail("a missing file opened the send window") }
        XCTAssertTrue(pasteboard.writeFileURLs(["[a](tg:b)\u{202E}", "b", "c", "fourth"].map { URL(fileURLWithPath: picture.path + $0) }))
        XCTAssertFalse(InputPasteboardParser.proccess(pasteboard: pasteboard, chatInteraction: interaction, window: window))
        runMain { refusals == 2 }
        XCTAssertEqual(refusals, 2)
        XCTAssertTrue(shown.contains("[a](tg:b)") && shown.contains("c, …") && !shown.contains("fourth") && !shown.contains("\u{202E}"))
    }

    func testATextThatComesWithAPictureOfItIsPastedAsText() throws {
        let context = try sharedCardAccount(), window = UITestBootstrap.window()
        let interaction = ChatInteraction(chatLocation: .peer(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(5))), context: context)
        var opened = 0
        let started = ProcessInfo.processInfo.systemUptime
        interaction.presentPreviewSender = { _, _, _, _ in opened += 1 }
        let table = "<table><tr><td>12</td></tr></table>", image = "<meta charset=\"utf-8\"><img src=\"https://example.org/cat.png\">"
        let offers: [(what: String, text: String?, html: String?, isText: Bool)] = [
            ("cells of a spreadsheet", "Name\tCount\nApples\t12\n", "<table><tr><td>Name</td></tr></table>", true),
            ("one cell", "12\n", table, true),
            ("a paragraph with a picture in it", "A cat:\n", "<p><b>A cat:</b><img src=\"cat.png\"></p>", true),
            ("a word with a colon", "Total:", nil, true),
            ("a picture alone, as a screenshot", nil, nil, false),
            ("a picture from a browser without a text", nil, image, false),
            ("a picture from a browser with its address", "https://example.org/cat.png", image, false),
            ("a picture with the address of its file", "file:///home/me/cat%20one.png\n", nil, false),
            ("a picture with its bytes as an address", "data:image/png;base64,AQ==", nil, false),
            ("a chart with only blanks", " \n", nil, false),
            ("a picture from a browser with its alternative text", "A grey cat", image.replacingOccurrences(of: ">", with: " alt=\"A grey cat\">"), false),
            ("a picture with styles around it and a text of its own", "A grey cat", "<head><title>cat</title></head><style>img{border:0}</style><!--StartFragment-->" + image, false),
            ("a picture with a head that never ends, many times", "A grey cat", String(repeating: "<head ", count: 100_000), false),
            ("a picture with styles that never end, after a head", "A grey cat", "<head></head>" + String(repeating: "<style>", count: 100_000), false),
        ]
        for offer in offers {
            let pasteboard: PlatformPasteboard = MemoryPasteboard()
            _ = pasteboard.declareTypes((offer.text == nil ? [] : [.string]) + (offer.html == nil ? [] : [.html]) + [.png])
            if let text = offer.text { XCTAssertTrue(pasteboard.setString(text, forType: .string)) }
            if let html = offer.html { XCTAssertTrue(pasteboard.setString(html, forType: .html)) }
            XCTAssertTrue(pasteboard.setData(Data([1]), forType: .png))
            XCTAssertEqual(InputPasteboardParser.canProccessPasteboard(pasteboard, context: context), offer.isText, offer.what)
            if offer.isText { XCTAssertTrue(InputPasteboardParser.proccess(pasteboard: pasteboard, chatInteraction: interaction, window: window), offer.what) }
        }
        let copied: PlatformPasteboard = MemoryPasteboard()
        XCTAssertTrue(copied.writeFileURLs([URL(fileURLWithPath: #filePath)]))
        XCTAssertTrue(copied.setString("A photo and its caption", forType: .string))
        XCTAssertFalse(InputPasteboardParser.canProccessPasteboard(copied, context: context), "a file that comes with a text")
        XCTAssertEqual(opened, 0)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 5)
    }
    #endif
}
