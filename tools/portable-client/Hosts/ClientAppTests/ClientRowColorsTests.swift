@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import TelegramCore
import XCTest

final class ClientRowColorsTests: XCTestCase {
    private let ada = SamplePeers.user(2, "Ada"), account = SamplePeers.id(1)

    private func colors(_ sample: SampleApp) throws -> [(part: String, shown: String, mac: String)] {
        let screen = try XCTUnwrap(sample.app.screens["chats"]), labels = try SamplePeers.labels(), pictures = ClientPictures(sample.account)
        let bubble = ClientBubble(screen: screen, labels: labels, account: account, width: 592, media: ClientMedia(sample.account, engine: TelegramEngine(account: sample.account), pictures: pictures),
                                  avatars: ClientAvatars(labels, pictures: pictures))
        func file(_ type: String, _ attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
            TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [],
                              immediateThumbnailData: nil, mimeType: type, size: nil, attributes: attributes, alternativeRepresentations: [])
        }
        let voice = file("audio/ogg", [.Audio(isVoice: true, duration: 2, title: nil, performer: nil, waveform: nil)])
        let sticker = file("image/webp", [.Sticker(displayText: "", packReference: nil, maskData: nil), .ImageSize(size: PixelDimensions(width: 128, height: 128))])
        var result: [(String, String, String)] = []
        for side in ["incoming", "outgoing"] {
            let message = SamplePeers.service(.historyCleared, in: ada, by: ada, replying: voice).withUpdatedText("Hello").withUpdatedMedia([]).withUpdatedFlags(side == "incoming" ? [.Incoming] : [])
            func fields(_ message: Message) throws -> [String: Value] {
                try XCTUnwrap(bubble.row(MessageHistoryEntry(message: message, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false)), previous: nil, next: nil).data.fields)
            }
            func styled(_ type: MessageTextEntityType) throws -> [String: Value] {
                try fields(message.withUpdatedAttributes([TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 5, type: type)])]))
            }
            func add(_ part: String, _ shown: Value?, _ mac: String) {
                var name = shown?.asString ?? "nothing"
                if name.hasPrefix("theme:") { name = name.split(separator: ":").dropFirst(2).joined(separator: ":") }
                result.append((side + " " + part, name.hasPrefix("palette.") ? screen.hex(name) : name, screen.hex("palette." + mac)))
            }
            func first(_ value: Value?, _ key: String) -> Value? { value?.asList?.first?.fields?[key] }
            let own = "Bubble_" + side, person = String(ClientBubble.color(ada).dropFirst(8)), plain = message.withUpdatedAttributes([])
            if side == "outgoing" {
                let sent = try fields(plain), sending = try fields(plain.withUpdatedFlags([.Unsent]))
                add("tick", sent["state"], "accentIconBubble_outgoing")
                add("second tick", sent["read"], "accentIconBubble_outgoing")
                add("clock", sending["state"], "grayIconBubble_outgoing")
            }
            let audio = try fields(plain.withUpdatedMedia([voice]).withUpdatedText(""))["audio"]?.fields
            add("wave", audio?["wfc"], "waveformForeground" + own)
            add("unplayed wave", audio?["wbc"], "waveformBackground" + own)
            let reply = try fields(message)["reply"]?.fields, lines = reply?["text"]?.asList
            add("reply bar", reply?["bar"]?.fields?["c"], side == "incoming" ? person : "chatReplyTitle" + own)
            add("reply title", first(lines?.first?.fields?["spans"], "color"), side == "incoming" ? person : "chatReplyTitle" + own)
            add("reply text", first(lines?.last?.fields?["spans"], "color"), "chatReplyTextEnabled" + own)
            add("reply to a deleted message", try fields(message.withUpdatedAttributes([ReplyMessageAttribute(messageId: MessageId(peerId: ada.id, namespace: Namespaces.Message.Cloud, id: 9), threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)]))["reply"]?.fields?["bar"]?.fields?["c"], "chatReplyTitle" + own)
            add("quote", first(try styled(.BlockQuote(isCollapsed: false))["boxes"], "bar")?.fields?["c"], side == "incoming" ? person : "chatReplyTitle" + own)
            add("code block", first(try styled(.Pre(language: nil))["boxes"], "bar")?.fields?["c"], "webPreviewActivity" + own)
            add("code", first(first(try styled(.Code)["blocks"], "s"), "color"), "text" + own)
            let bare = try fields(message.withUpdatedMedia([sticker]).withUpdatedText(""))["reply"]?.fields
            add("reply bar above a sticker", bare?["bar"]?.fields?["c"], side == "incoming" ? person : "chatReplyTitle")
            add("reply text above a sticker", first(bare?["text"]?.asList?.last?.fields?["spans"], "color"), "chatReplyTextEnabled")
            add("reply plate above a sticker", bare?["plate"], "bubbleBackground_incoming")
        }
        return result
    }

    func testRowsUseTheColorsOfTheMac() throws {
        for (theme, clock, wave) in [("Day", "#effaffcc", "#effaffff"), ("Night", "#b1c3d5ff", "#ffffffff")] {
            let sample = try SampleApp(self, ["--theme", theme], opensSettings: false), rows = try colors(sample)
            XCTAssertEqual(rows.count, 27)
            for row in rows { XCTAssertEqual(row.shown, row.mac, "\(theme) \(row.part)") }
            XCTAssertEqual(rows.first { $0.part == "outgoing clock" }?.shown, clock)
            XCTAssertEqual(rows.first { $0.part == "outgoing wave" }?.shown, wave)
        }
    }
}
