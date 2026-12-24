import Postbox
import TelegramCore

let testBot = TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42)), accessHash: .personal(1), firstName: "Bot", lastName: nil, username: "find", phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)

func testFile(_ id: Int64, _ mimeType: String, _ attributes: [TelegramMediaFileAttribute] = [], preview: [TelegramMediaImageRepresentation] = []) -> TelegramMediaFile {
    TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: EmptyMediaResource(), previewRepresentations: preview, videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: nil, attributes: attributes, alternativeRepresentations: [])
}

func testWebFile(_ mimeType: String, _ attributes: [TelegramMediaFileAttribute] = []) -> TelegramMediaWebFile {
    TelegramMediaWebFile(resource: EmptyMediaResource(), mimeType: mimeType, size: 1, attributes: attributes)
}

func testResult(_ id: String, type: String = "article", title: String? = nil, file: TelegramMediaFile? = nil, message: ChatContextResultMessage = .auto(caption: "", entities: nil, replyMarkup: nil)) -> ChatContextResult {
    .internalReference(.init(queryId: 0, id: id, type: type, title: title, description: nil, image: nil, file: file, message: message))
}

func testLink(title: String? = nil, url: String? = nil, content: TelegramMediaWebFile? = nil, thumbnail: TelegramMediaWebFile? = nil) -> ChatContextResult {
    .externalReference(.init(queryId: 0, id: "1", type: "article", title: title, description: "Author", url: url, content: content, thumbnail: thumbnail, message: .auto(caption: "", entities: nil, replyMarkup: nil)))
}

func testPage(_ results: [ChatContextResult], next: String? = nil, presentation: ChatContextResultCollectionPresentation = .list, switchPeer: ChatContextResultSwitchPeer? = nil, webView: ChatContextResultWebView? = nil) -> ChatContextResultCollection {
    ChatContextResultCollection(botId: testBot.id, peerId: testBot.id, query: "cat", geoPoint: nil, queryId: 1, nextOffset: next, presentation: presentation, switchPeer: switchPeer, webView: webView, results: results, cacheTimeout: 0)
}
