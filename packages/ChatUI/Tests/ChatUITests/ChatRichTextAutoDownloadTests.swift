import XCTest
import AppKit
import TelegramCore
import Postbox
import InAppSettings
@testable import ChatUI

/// Media embedded in a rich message must follow the recipient's auto-download settings instead of
/// always downloading (and, for documents, being copied to Downloads) as soon as the row renders.
final class ChatRichTextAutoDownloadTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        ChatMediaUIHooks.install(.placeholder)
    }

    func testDefaultSettingsDoNotAutoDownloadEmbeddedDocument() {
        // Defaults: master on, files off for every chat type, photos on, videos up to 10 MB.
        let settings = AutomaticMediaDownloadSettings.defaultSettings
        for peer in [user(), group(), channel()] {
            let message = richMessage(in: peer)
            XCTAssertFalse(downloadable(file("notebook.ipynb", size: 47_623), message, settings), "\(peer.id)")
            XCTAssertTrue(downloadable(photo(), message, settings), "\(peer.id)")
            XCTAssertTrue(downloadable(video(size: 1024 * 1024), message, settings), "\(peer.id)")
            XCTAssertFalse(downloadable(video(size: 20 * 1024 * 1024), message, settings), "\(peer.id)")
        }
    }

    func testEnabledFilesAutoDownloadOnlyForAllowedChatTypes() {
        let settings = withFiles { $0.withUpdatedChannels(true) }
        XCTAssertTrue(downloadable(file("notes.md", size: 12_500), richMessage(in: channel()), settings))
        XCTAssertFalse(downloadable(file("notes.md", size: 12_500), richMessage(in: user()), settings))
        XCTAssertFalse(downloadable(file("notes.md", size: 12_500), richMessage(in: group()), settings))
    }

    func testMasterSwitchOffBlocksEveryEmbeddedMedia() {
        let settings = withFiles { $0.withUpdatedPrivateChats(true) }.withUpdatedAutomaticDownload(false)
        let message = richMessage(in: user())
        XCTAssertFalse(downloadable(file("notes.md", size: 12_500), message, settings))
        XCTAssertFalse(downloadable(photo(), message, settings))
        XCTAssertFalse(downloadable(video(size: 1024), message, settings))
    }

    func testFileSizeLimitAndBlockedExtensionsApply() {
        let settings = withFiles { $0.withUpdatedPrivateChats(true).withUpdatedSizeLimit(1024 * 1024) }
        let message = richMessage(in: user())
        XCTAssertTrue(downloadable(file("small.pdf", size: 512 * 1024), message, settings))
        XCTAssertFalse(downloadable(file("large.pdf", size: 2 * 1024 * 1024), message, settings))
        XCTAssertFalse(downloadable(file("installer.pkg", size: 1024), message, settings))
    }

    func testDecisionUsesEmbeddedMediaNotTheRichMessageMedia() {
        // The rich message itself carries a photo that may download; an embedded document in it may not.
        let settings = AutomaticMediaDownloadSettings.defaultSettings
        let message = richMessage(in: user(), media: [photo()])
        XCTAssertFalse(downloadable(file("notebook.ipynb", size: 47_623), message, settings))
        XCTAssertTrue(downloadable(photo(), richMessage(in: user(), media: [file("a.pdf", size: 1)]), settings))
    }

    func testClickOnEmbeddedFileThatIsNotDownloadedStartsManualDownload() {
        // With auto-download off the embedded file stays remote; a click must still fetch it as a
        // user-initiated download (the path rich-message files never took while they always auto-downloaded).
        let view = FetchProbe(frame: NSMakeRect(0, 0, 300, 50))
        view.parent = richMessage(in: user()).withUpdatedMedia([file("notebook.ipynb", size: 47_623)])
        view.fetchStatus = .Remote(progress: 0)
        view.executeInteraction(false)
        XCTAssertEqual(view.fetches, [true])
    }

    // MARK: - Fixtures

    private final class FetchProbe: ChatFileContentView {
        var fetches: [Bool] = []
        override func fetch(userInitiated: Bool) {
            fetches.append(userInitiated)
        }
    }

    private func downloadable(_ media: Media, _ message: Message, _ settings: AutomaticMediaDownloadSettings) -> Bool {
        return ChatRichTextRowItem.isEmbeddedMediaDownloadable(media, in: message, settings: settings)
    }

    private func withFiles(_ update: (AutomaticMediaDownloadCategoryPeers) -> AutomaticMediaDownloadCategoryPeers) -> AutomaticMediaDownloadSettings {
        let settings = AutomaticMediaDownloadSettings.defaultSettings
        return settings.withUpdatedCategories(settings.categories.withUpdatedFiles(update(settings.categories.files)))
    }

    private func richMessage(in peer: Peer, media: [Media] = []) -> Message {
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[peer.id] = peer
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer, text: "", attributes: [], media: media, peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func user() -> Peer {
        return TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)), accessHash: nil, firstName: "Sender", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func group() -> Peer {
        return TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(2)), title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
    }

    private func channel() -> Peer {
        return TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3)), accessHash: nil, title: "Channel", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func file(_ name: String, size: Int64, attributes: [TelegramMediaFileAttribute] = []) -> TelegramMediaFile {
        let resource = CloudDocumentMediaResource(datacenterId: 1, fileId: 1, accessHash: 0, size: size, fileReference: nil, fileName: name)
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 1), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/octet-stream", size: size, attributes: [.FileName(fileName: name)] + attributes, alternativeRepresentations: [])
    }

    private func video(size: Int64) -> TelegramMediaFile {
        return file("clip.mp4", size: size, attributes: [.Video(duration: 5, size: PixelDimensions(width: 640, height: 360), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
    }

    private func photo() -> TelegramMediaImage {
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 2), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }
}
