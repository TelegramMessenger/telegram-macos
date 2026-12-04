import AppKit
import XCTest
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import TelegramTheme
import TGUIKit
import ColorPalette
@testable import ChatUI

final class ChatLoomDrawnWebpageTests: XCTestCase {
    func testActionTextWithoutIconIsCenteredLikeTextButton() {
        let geometry = ChatLoomDrawnWebpage.actionGeometry(width: 300, textSize: NSMakeSize(101, 17), iconSize: nil)
        XCTAssertEqual(geometry.border, CGRect(x: 0, y: 0, width: 300, height: 1))
        XCTAssertEqual(geometry.text, CGPoint(x: round((300 - 101) / 2), y: floor((36 - 17) / 2)))
        XCTAssertNil(geometry.icon)
    }

    func testActionTextNarrowerThanButtonWidthClampsTheBlock() {
        let geometry = ChatLoomDrawnWebpage.actionGeometry(width: 80, textSize: NSMakeSize(120, 17), iconSize: nil)
        XCTAssertEqual(geometry.text.x, 0)
    }

    func testInstantViewIconSitsLeftOfTheTextWithTheButtonImageInset() {
        let geometry = ChatLoomDrawnWebpage.actionGeometry(width: 300, textSize: NSMakeSize(100, 17), iconSize: NSMakeSize(14, 14))
        let icon = try! XCTUnwrap(geometry.icon)
        XCTAssertEqual(icon, CGRect(x: round((300 - 100 - 14 - 6) / 2), y: round((36 - 14) / 2), width: 14, height: 14))
        XCTAssertEqual(geometry.text, CGPoint(x: icon.maxX + 6, y: round((36 - 17) / 2) - 1))
    }

    func testInstantViewIconShrinksTheBlockWhenTheTextFillsTheButton() {
        let geometry = ChatLoomDrawnWebpage.actionGeometry(width: 100, textSize: NSMakeSize(100, 17), iconSize: NSMakeSize(14, 14))
        let icon = try! XCTUnwrap(geometry.icon)
        XCTAssertEqual(icon.minX, round((100 - (100 - 20) - 14 - 6) / 2))
    }

    func testRegistryReturnsTheStoredEntryByName() {
        let name = ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)test:1", .transform(signal: { _ in .never() }, arguments: TransformImageArguments(corners: ImageCorners(radius: 4), imageSize: NSMakeSize(54, 54), boundingSize: NSMakeSize(54, 54), intrinsicInsets: NSEdgeInsets())))
        XCTAssertTrue(name.hasPrefix(ChatLoomDrawnWebpage.imagePrefix))
        guard case .transform? = ChatLoomDrawnWebpage.entry(name) else { return XCTFail("missing entry") }
        XCTAssertNil(ChatLoomDrawnWebpage.entry("\(ChatLoomDrawnWebpage.imagePrefix)missing"))
    }

    func testArgumentsTokenChangesWithTheBoundingSize() {
        let small = TransformImageArguments(corners: ImageCorners(radius: 4), imageSize: NSMakeSize(300, 300), boundingSize: NSMakeSize(54, 54), intrinsicInsets: NSEdgeInsets())
        let large = TransformImageArguments(corners: ImageCorners(radius: 4), imageSize: NSMakeSize(300, 300), boundingSize: NSMakeSize(300, 300), intrinsicInsets: NSEdgeInsets())
        XCTAssertNotEqual(ChatLoomDrawnWebpage.argumentsToken(small), ChatLoomDrawnWebpage.argumentsToken(large))
        XCTAssertEqual(ChatLoomDrawnWebpage.argumentsToken(small), ChatLoomDrawnWebpage.argumentsToken(small))
    }

    private func sponsoredPhotoMessage(local: Bool = false, hasContentMedia: Bool = true, hasRepresentations: Bool = true, buttonText: String = "View Post") -> (Message, TelegramMediaImage) {
        let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_770_001))
        let sponsorId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_770_002))
        func channel(_ id: PeerId, _ title: String) -> TelegramChannel {
            TelegramChannel(id: id, accessHash: nil, title: title, username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .left,
                            info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil,
                            defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: .blue, backgroundEmojiId: nil, profileColor: nil,
                            profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
                            verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        }
        let full: TelegramMediaResource = local ? LocalFileMediaResource(fileId: 9)
            : CloudPhotoSizeMediaResource(datacenterId: 2, photoId: 42, accessHash: 1, sizeSpec: "y", size: 120_000, fileReference: Data([1]))
        let representations = [
            TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 90, height: 60),
                                             resource: CloudPhotoSizeMediaResource(datacenterId: 2, photoId: 42, accessHash: 1, sizeSpec: "s", size: 1_000, fileReference: Data([1])),
                                             progressiveSizes: [], immediateThumbnailData: nil),
            TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 1280, height: 853), resource: full, progressiveSizes: [], immediateThumbnailData: nil)
        ]
        let image = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 42), representations: hasRepresentations ? representations : [],
                                       immediateThumbnailData: Data([1, 2, 3]), reference: nil, partialReference: nil, flags: [])
        let ad = AdMessageAttribute(opaqueId: Data([7]), messageType: .sponsored, url: "https://t.me/telegram", buttonText: buttonText, sponsorInfo: nil,
                                    additionalInfo: nil, canReport: true, hasContentMedia: hasContentMedia, minDisplayDuration: nil, maxDisplayDuration: nil)
        var peers = SimpleDictionary<PeerId, Peer>()
        let chat = channel(channelId, "Channel")
        let sponsor = channel(sponsorId, "Sponsor")
        peers[chat.id] = chat
        peers[sponsor.id] = sponsor
        let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: channelId, namespace: Namespaces.Message.Local, id: 1), globallyUniqueId: nil,
                              groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [],
                              forwardInfo: nil, author: sponsor, text: "Ad text", attributes: [ad], media: [image], peers: peers,
                              associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        return (message, image)
    }

    func testSponsorPhotoWithoutContentMediaUsesAnArticlePreview() throws {
        let (message, image) = sponsoredPhotoMessage(hasContentMedia: false)
        let ad = try XCTUnwrap(message.adAttribute)
        let content = ChatCompactAdPreview.content(message, ad: ad)
        XCTAssertEqual(content.isMediaLargeByDefault, false)
        XCTAssertEqual(content.image?.imageId, image.imageId)
        XCTAssertEqual(content.title, "Sponsor")
        XCTAssertEqual(content.text, message.text)
        XCTAssertEqual(ad.previewButtonText, "View Post")
    }

    func testSponsoredPreviewWithBlankButtonKeepsItsMedia() throws {
        let (message, image) = sponsoredPhotoMessage(buttonText: " \n ")
        let ad = try XCTUnwrap(message.adAttribute)
        XCTAssertNil(ad.previewButtonText)
        XCTAssertEqual(ChatCompactAdPreview.content(message, ad: ad).image?.imageId, image.imageId)
    }

    func testSponsorPhotoWithoutDimensionsKeepsTheTextPreview() throws {
        let (message, _) = sponsoredPhotoMessage(hasRepresentations: false)
        let content = ChatCompactAdPreview.content(message, ad: try XCTUnwrap(message.adAttribute))
        XCTAssertEqual(content.isMediaLargeByDefault, false)
        XCTAssertNil(content.image)
        XCTAssertEqual(content.text, message.text)
    }

    func testSponsoredPhotoFetchesItsFullSizeWhenAutomaticDownloadAllowsIt() throws {
        let (message, image) = sponsoredPhotoMessage()
        let content = ChatCompactAdPreview.content(message, ad: try XCTUnwrap(message.adAttribute))
        XCTAssertEqual(content.isMediaLargeByDefault, true)
        let automatic = ChatMediaGalleryParameters(isWebpage: true, media: image, automaticDownload: true)
        XCTAssertTrue(ChatLoomDrawnWebpageMedia.fetchesFullPhoto(image, parent: message, parameters: automatic, hidden: false))
        let manual = ChatMediaGalleryParameters(isWebpage: true, media: image, automaticDownload: false)
        XCTAssertFalse(ChatLoomDrawnWebpageMedia.fetchesFullPhoto(image, parent: message, parameters: manual, hidden: false))
    }

    func testHiddenOrLocalWebpagePhotosStartNoFullSizeFetch() {
        let (message, image) = sponsoredPhotoMessage()
        let automatic = ChatMediaGalleryParameters(isWebpage: true, media: image, automaticDownload: true)
        XCTAssertFalse(ChatLoomDrawnWebpageMedia.fetchesFullPhoto(image, parent: message, parameters: automatic, hidden: true))
        XCTAssertFalse(ChatLoomDrawnWebpageMedia.fetchesFullPhoto(image, parent: message, parameters: nil, hidden: false))
        let (localMessage, localImage) = sponsoredPhotoMessage(local: true)
        XCTAssertFalse(ChatLoomDrawnWebpageMedia.fetchesFullPhoto(localImage, parent: localMessage,
                                                                 parameters: ChatMediaGalleryParameters(isWebpage: true, media: localImage, automaticDownload: true), hidden: false))
    }

    func testMediaTokenNeedsAnId() {
        XCTAssertNil(ChatLoomDrawnWebpage.mediaToken(nil))
        XCTAssertEqual(ChatLoomDrawnWebpage.mediaToken(MediaId(namespace: 7, id: 42)), "7_42")
    }

    func testCorpusCoversEveryPreviewShape() {
        let chat = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1))
        var kinds: Set<String> = []
        for i in Int32(0) ..< 5 {
            let media = ChatLoomDrawnWebpage.corpusMedia(i, chat: chat)
            guard let webpage = media.first as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content else { return XCTFail("no webpage") }
            if content.image == nil { kinds.insert("text") }
            if content.instantPage != nil { kinds.insert("iv") }
            if content.type == "photo" { kinds.insert("photo") }
            if content.type == "telegram_channel" { kinds.insert("action") }
            if content.image != nil, content.type == "article", content.instantPage == nil { kinds.insert("thumb") }
        }
        XCTAssertEqual(kinds, ["text", "iv", "photo", "action", "thumb"])
    }

    func testCorpusAddsADocumentPreview() {
        let chat = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1))
        guard let webpage = ChatLoomDrawnWebpage.corpusMedia(5, chat: chat).first as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content else { return XCTFail("no webpage") }
        XCTAssertEqual(content.file?.mimeType, "application/pdf")
        XCTAssertNil(content.image)
    }

    func testPatternPlacementsMirrorLegacyFramesAndAlpha() {
        let first = ChatLoomDrawnWebpageMedia.placements[0]
        let frame = ChatLoomDrawnWebpageMedia.patternFrame(first, start: CGPoint(x: 300, y: 0))
        XCTAssertEqual(frame.size.width, 38.0 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(frame.minX, 300 - 176.0 / 3.0 - 19.0 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(frame.minY, 13.0 / 3.0 - 19.0 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(ChatLoomDrawnWebpageMedia.patternAlpha(first), CGFloat(Float(0.3) * Float(1.0 - 176.0 / 400.0)), accuracy: 0.0001)
        XCTAssertEqual(ChatLoomDrawnWebpageMedia.placements.count, 8)
    }

    func testGradientPointsFollowTheLegacyRotation() {
        let straight = ChatLoomDrawnWebpageMedia.gradientPoints(size: CGSize(width: 200, height: 200), rotation: 0)
        XCTAssertEqual(straight.start.x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(straight.start.y, 0, accuracy: 0.0001)
        XCTAssertEqual(straight.end.y, 1, accuracy: 0.0001)
        let side = ChatLoomDrawnWebpageMedia.gradientPoints(size: CGSize(width: 200, height: 200), rotation: 90)
        XCTAssertEqual(side.start.x, 0, accuracy: 0.0001)
        XCTAssertEqual(side.end.x, 1, accuracy: 0.0001)
    }

    func testMultiplyKeepsTransparentPixelsAndTintsOpaqueOnes() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 1, bitsPerComponent: 8, bytesPerRow: 8, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        let image = try XCTUnwrap(context.makeImage())
        let tinted = try XCTUnwrap(ChatLoomDrawnWebpageMedia.multiply(image, NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)))
        let data = try XCTUnwrap(tinted.dataProvider?.data as Data?)
        XCTAssertEqual(Array(data.prefix(8)), [255, 0, 0, 255, 0, 0, 0, 0])
    }

    func testShimmerAndWallpaperElementsUseTheirModuleKinds() {
        let shimmer = ChatLoomDrawnWebpageMedia.shimmerElement("s", frame: CGRect(x: 0, y: 0, width: 100, height: 160))
        XCTAssertEqual(shimmer.custom, "wpShimmer")
        XCTAssertEqual(shimmer.radius, 4)
        let wall = ChatLoomDrawnWebpageMedia.wallpaperElement("w", colors: [.red, .green, .blue], frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        XCTAssertEqual(wall.custom, "wpWall")
        XCTAssertEqual(wall.radius, .cornerRadius)
    }

    func testRichFamilyIncludesWebpage() {
        XCTAssertTrue(ChatLoomBubbleFamilies.all.contains(.webpage))
        XCTAssertTrue(ChatLoomBubbleFamilies(list: "webpage").contains(.webpage))
    }

    func testSensitivePillIsCenteredLikeMediaInkView() {
        let pill = ChatLoomDrawnWebpageMedia.sensitivePill(in: NSMakeSize(300, 200), textSize: NSMakeSize(120, 16), iconSize: NSMakeSize(14, 14))
        XCTAssertEqual(pill.frame, CGRect(x: round((300 - 159) / 2), y: round((200 - 30) / 2), width: 159, height: 30))
        XCTAssertEqual(pill.icon, CGRect(x: 10, y: 8, width: 14, height: 14))
        XCTAssertEqual(pill.text, CGPoint(x: 29, y: 7))
    }

    func testSpoilerElementCarriesCornersAndPill() {
        let corners = ImageCorners(topLeft: .Corner(5), topRight: .Corner(5), bottomLeft: .Corner(12), bottomRight: .Corner(5))
        let pill = ChatLoomDrawnWebpageMedia.SensitivePill(frame: CGRect(x: 10, y: 20, width: 100, height: 30), icon: CGRect(x: 10, y: 8, width: 14, height: 14), text: CGPoint(x: 29, y: 7))
        let element = ChatLoomDrawnWebpageMedia.spoilerElement("s", frame: CGRect(x: 0, y: 0, width: 200, height: 120), corners: corners, pill: pill, icon: nil)
        XCTAssertEqual(element.custom, "wpSpoiler")
        XCTAssertEqual(element.corners, .init(5, 5, 12, 5))
        XCTAssertEqual(element.extra["pw"], .double(100))
        XCTAssertEqual(element.extra["py"], .double(20))
        let plain = ChatLoomDrawnWebpageMedia.spoilerElement("s", frame: CGRect(x: 0, y: 0, width: 200, height: 120), corners: corners, pill: nil, icon: nil)
        XCTAssertEqual(plain.extra["pw"], .double(0))
    }

    func testCountAccessorySitsTenPointsInsideTheImageCorner() {
        let accessory = ChatLoomDrawnWebpageMedia.countAccessory(imageSize: NSMakeSize(260, 180), textSize: NSMakeSize(30, 12), scale: 2)
        XCTAssertEqual(accessory.frame, CGRect(x: 260 - 40 - 10, y: 10, width: 40, height: 18))
        XCTAssertEqual(accessory.text, CGPoint(x: 6, y: 3.5))
        let narrow = ChatLoomDrawnWebpageMedia.countAccessory(imageSize: NSMakeSize(260, 180), textSize: NSMakeSize(20, 12), scale: 1)
        XCTAssertEqual(narrow.frame.width, 32)
        XCTAssertEqual(narrow.text.y, 4)
    }

    func testWaveformBucketsPeaksLikeAudioWaveformView() {
        XCTAssertNil(ChatLoomDrawnWebpageMedia.waveformPeaks(nil, width: 120))
        let samples: [UInt16] = [10, 20, 40, 5, 0, 30, 15, 40]
        let data = samples.withUnsafeBufferPointer { Data(buffer: $0) }
        let waveform = AudioWaveform(samples: data, peak: 40)
        let peaks = ChatLoomDrawnWebpageMedia.waveformPeaks(waveform, width: 16)
        XCTAssertEqual(peaks?.count, 4)
        XCTAssertEqual(peaks?.first, 0.5)
        XCTAssertEqual(peaks?.last, 1)
    }

    func testVoiceWaveformFrameFollowsTheLegacyCenter() {
        let presentation = ChatMediaPresentation.Empty
        let file = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/ogg", size: nil, attributes: [], alternativeRepresentations: [])
        let parameters = ChatMediaVoiceLayoutParameters(showPlayer: { _ in }, waveform: nil, duration: 3, isMarked: false, isWebpage: true, resource: file.resource, presentation: presentation, media: file, automaticDownload: false)
        XCTAssertEqual(ChatLoomDrawnWebpageMedia.voiceWaveformFrame(parameters), CGRect(x: 50, y: -2, width: parameters.waveformWidth, height: 20))
    }
}
