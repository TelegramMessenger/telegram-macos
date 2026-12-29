import SwiftSignalKit
import TelegramCore
import TelegramMedia; import OnDeviceSpeech; import MediaPlayerCore
@testable import ChatUI

final class ChatLoomDrawnWebpageTests: ChatUITestCase {
    private final class EmptyHost: ChatLoomWebpageHost {
        var webpageLayout: WPLayout? { nil }
    }

    private func file(_ mime: String, _ attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
        TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 7_773_000), partialReference: nil, resource: LocalFileMediaResource(fileId: 7_773_000),
                          previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mime, size: nil,
                          attributes: attributes, alternativeRepresentations: [])
    }

    private func sponsoredPhotoMessage(local: Bool = false, hasContentMedia: Bool = true, hasRepresentations: Bool = true, buttonText: String = "View Post") -> (EngineRawMessage, TelegramMediaImage) {
        let channelId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(7_770_001))
        let sponsorId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(7_770_002))
        let full: TelegramMediaResource = local ? LocalFileMediaResource(fileId: 9)
            : CloudPhotoSizeMediaResource(datacenterId: 2, photoId: 42, accessHash: 1, sizeSpec: "y", size: 120_000, fileReference: Data([1]))
        let representations = [
            TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 90, height: 60), resource: CloudPhotoSizeMediaResource(datacenterId: 2, photoId: 42, accessHash: 1, sizeSpec: "s", size: 1_000, fileReference: Data([1])), progressiveSizes: [], immediateThumbnailData: nil),
            TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 1280, height: 853), resource: full, progressiveSizes: [], immediateThumbnailData: nil)
        ]
        let image = TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.CloudImage, id: 42), representations: hasRepresentations ? representations : [], immediateThumbnailData: Data([1, 2, 3]), reference: nil, partialReference: nil, flags: [])
        let ad = AdMessageAttribute(opaqueId: Data([7]), messageType: .sponsored, url: "https://t.me/telegram", buttonText: buttonText, sponsorInfo: nil, additionalInfo: nil, canReport: true, hasContentMedia: hasContentMedia, minDisplayDuration: nil, maxDisplayDuration: nil)
        let chat = makeChatTestChannel(id: channelId, title: "Channel", participationStatus: .left, info: .broadcast(.init(flags: [])), nameColor: .blue)
        let sponsor = makeChatTestChannel(id: sponsorId, title: "Sponsor", participationStatus: .left, info: .broadcast(.init(flags: [])), nameColor: .blue)
        var peers = EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>()
        peers[chat.id] = chat
        peers[sponsor.id] = sponsor
        let message = EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: channelId, namespace: Namespaces.Message.Local, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: sponsor, text: "Ad text", attributes: [ad], media: [image], peers: peers, associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        return (message, image)
    }

    func testActionGeometryRegistryTokensAndWaveforms() throws {
        let plain = ChatLoomDrawnWebpage.actionGeometry(width: 300, textSize: CGSize(width: 101, height: 17), iconSize: nil)
        XCTAssertEqual(plain.border, CGRect(x: 0, y: 0, width: 300, height: 1))
        XCTAssertEqual(plain.text, CGPoint(x: round((300 - 101) / 2), y: floor((36 - 17) / 2)))
        XCTAssertNil(plain.icon)
        XCTAssertEqual(ChatLoomDrawnWebpage.actionGeometry(width: 80, textSize: CGSize(width: 120, height: 17), iconSize: nil).text.x, 0)
        let withIcon = ChatLoomDrawnWebpage.actionGeometry(width: 300, textSize: CGSize(width: 100, height: 17), iconSize: CGSize(width: 14, height: 14))
        let icon = try XCTUnwrap(withIcon.icon)
        XCTAssertEqual(withIcon.text.x, icon.maxX + 6)
        XCTAssertEqual(try XCTUnwrap(ChatLoomDrawnWebpage.actionGeometry(width: 100, textSize: CGSize(width: 100, height: 17), iconSize: CGSize(width: 14, height: 14)).icon).minX, 0)

        let small = TransformImageArguments(corners: LoomImageOptions(radius: 4), imageSize: CGSize(width: 300, height: 300), boundingSize: CGSize(width: 54, height: 54))
        let large = TransformImageArguments(corners: LoomImageOptions(radius: 4), imageSize: CGSize(width: 300, height: 300), boundingSize: CGSize(width: 300, height: 300))
        let name = ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)test:1", .transform(signal: { _ in .never() }, arguments: small))
        guard case .transform? = ChatLoomDrawnWebpage.entry(name) else { return XCTFail("missing entry") }
        XCTAssertNil(ChatLoomDrawnWebpage.entry("\(ChatLoomDrawnWebpage.imagePrefix)missing"))
        XCTAssertNotEqual(ChatLoomDrawnWebpage.argumentsToken(small), ChatLoomDrawnWebpage.argumentsToken(large))
        XCTAssertNil(ChatLoomDrawnWebpage.mediaToken(nil))
        XCTAssertEqual(ChatLoomDrawnWebpage.mediaToken(EngineMedia.Id(namespace: 7, id: 42)), "7_42")

        let waveform = AudioWaveform(samples: Data([10, 0, 20, 0, 40, 0, 5, 0, 0, 0, 30, 0, 15, 0, 40, 0]), peak: 40)
        XCTAssertNil(ChatLoomDrawnWebpageMedia.waveformPeaks(nil, width: 16))
        XCTAssertEqual(ChatLoomDrawnWebpageMedia.waveformPeaks(waveform, width: 16), [0.5, 1, 0.75, 1])
        let (peaks, inverse) = ChatLoomDrawnAudioImages.waveformSamples(waveform, width: 16)
        XCTAssertEqual(peaks.map { CGFloat($0) * inverse }, [0.5, 1, 0.75, 1])
    }

    func testSponsoredPreviewContentAndFullPhotoFetchPolicy() throws {
        let (articleMsg, articleImg) = sponsoredPhotoMessage(hasContentMedia: false)
        let articleAd = try XCTUnwrap(articleMsg.adAttribute)
        let article = ChatCompactAdPreview.content(articleMsg, ad: articleAd)
        XCTAssertTrue(article.isMediaLargeByDefault == false && article.image?.imageId == articleImg.imageId && article.title == "Sponsor" && articleAd.previewButtonText == "View Post")

        let (blankBtnMsg, blankBtnImg) = sponsoredPhotoMessage(buttonText: " \n ")
        let blankAd = try XCTUnwrap(blankBtnMsg.adAttribute)
        XCTAssertNil(blankAd.previewButtonText)
        XCTAssertEqual(ChatCompactAdPreview.content(blankBtnMsg, ad: blankAd).image?.imageId, blankBtnImg.imageId)

        let (noRepMsg, _) = sponsoredPhotoMessage(hasRepresentations: false)
        XCTAssertNil(ChatCompactAdPreview.content(noRepMsg, ad: try XCTUnwrap(noRepMsg.adAttribute)).image)

        let (message, image) = sponsoredPhotoMessage()
        XCTAssertEqual(ChatCompactAdPreview.content(message, ad: try XCTUnwrap(message.adAttribute)).isMediaLargeByDefault, true)
        let auto = ChatMediaGalleryParameters(media: image, automaticDownload: true)
        let manual = ChatMediaGalleryParameters(media: image, automaticDownload: false)
        XCTAssertTrue(ChatLoomDrawnWebpageMedia.fetchesFullPhoto(image, parent: message, parameters: auto, hidden: false))
        XCTAssertFalse(ChatLoomDrawnWebpageMedia.fetchesFullPhoto(image, parent: message, parameters: manual, hidden: false))
        XCTAssertFalse(ChatLoomDrawnWebpageMedia.fetchesFullPhoto(image, parent: message, parameters: auto, hidden: true))
        XCTAssertFalse(ChatLoomDrawnWebpageMedia.fetchesFullPhoto(image, parent: message, parameters: nil, hidden: false))
        let (localMsg, localImg) = sponsoredPhotoMessage(local: true)
        XCTAssertFalse(ChatLoomDrawnWebpageMedia.fetchesFullPhoto(localImg, parent: localMsg, parameters: ChatMediaGalleryParameters(media: localImg, automaticDownload: true), hidden: false))
    }

    func patternView() throws -> LoomView {
        let solid = try makeChatTestImage(CGSize(width: 8, height: 8), gray: 1), soft = try makeChatTestImage(CGSize(width: 8, height: 8), gray: 1, alpha: 0.5)
        let view = try ChatDecorationProbe.view("state n = \"solid\"\nstate c = \"#ff0000\"\nZStack(alignment: .topLeading) { NamePattern(image: n, color: c, x: 100) }", images: { ["solid": solid, "soft": soft][$0] })
        view.images = ChatLoomDrawnChromeAvatars()
        return view
    }

    func testPatternRecoloursOneImageAndFadesItsSpots() throws {
        let view = try patternView()
        for (color, name) in [("#ff0000", "solid"), ("#0000ff", "solid"), ("#0000ff", "soft"), ("#0000ff", ""), ("#0000ff", "peer:1")] {
            view.runtime.set("n", .string(name)); view.runtime.set("c", .string(color)); view.updateNow()
            let spots = view.elements(where: { $0.kind == .image }, limit: .max)
            XCTAssertEqual(spots.count, 8)
            XCTAssertTrue(spots.allSatisfy { $0.style.image == name && $0.style.tint == ColorRef(.string(color)) }, "\(color) \(name)")
            XCTAssertEqual(spots.map(\.style.opacity).max() ?? 0, 0.3 * (1 - 51.0 / 400), accuracy: 0.001)
            XCTAssertEqual(view.theme.images?(name) != nil, ["solid", "soft"].contains(name))
        }
    }

    func testSensitiveSpoilerAndVisualElements() throws {
        XCTAssertEqual(ChatLoomDrawnWebpageMedia.shimmerElement("s", frame: CGRect(x: 0, y: 0, width: 100, height: 160)).custom, "wpShimmer")
        XCTAssertEqual(ChatLoomDrawnWebpageMedia.wallpaperElement("w", colors: [PlatformColor(0xff0000), PlatformColor(0x00ff00), PlatformColor(0x0000ff)], frame: CGRect(x: 0, y: 0, width: 200, height: 200)).custom, "wpWall")

        let pill = ChatLoomDrawnWebpageMedia.sensitivePill(in: CGSize(width: 300, height: 200), textSize: CGSize(width: 120, height: 16), iconSize: CGSize(width: 14, height: 14))
        XCTAssertEqual(pill.frame, CGRect(x: round((300 - 159) / 2), y: round((200 - 30) / 2), width: 159, height: 30))
        let corners = LoomImageOptions(topLeft: 5, topRight: 5, bottomLeft: 12, bottomRight: 5)
        let spoiler = ChatLoomDrawnWebpageMedia.spoilerElement("s", frame: CGRect(x: 0, y: 0, width: 200, height: 120), corners: corners, pill: pill, icon: nil)
        XCTAssertTrue(spoiler.custom == "wpSpoiler" && spoiler.corners == .init(5, 5, 12, 5) && spoiler.extra["pw"] == .double(159))
        XCTAssertEqual(ChatLoomDrawnWebpageMedia.spoilerElement("s", frame: CGRect(x: 0, y: 0, width: 200, height: 120), corners: corners, pill: nil, icon: nil).extra["pw"], .double(0))
        XCTAssertEqual(ChatLoomDrawnWebpageMedia.countAccessory(imageSize: CGSize(width: 260, height: 180), textSize: CGSize(width: 30, height: 12), scale: 2).frame, CGRect(x: 210, y: 10, width: 40, height: 18))
    }

    func testWebpageHostedLayersVideosAndStickers() {
        for source in ["chatrich:3:wp:round.t1", "chatrich:3:wp:video.t1", "chatrich:3:wp:gsticker.t1~2", "chatrich:3:wp:sticker.t1~0", "chatrich:3:wp:tile.t1~0", "chatrich:3:wp:prize.t1~0", "chatrich:3:wp:emoji.t1~5"] {
            XCTAssertTrue(ChatLoomDrawnRich.hostsLayer(source), source)
        }
        for source in ["chatrich:3:wp:node.t1", "chatrich:3:wp:gnode.t1~0"] {
            XCTAssertFalse(ChatLoomDrawnRich.hostsLayer(source), source)
        }
        XCTAssertEqual(ChatLoomDrawnWebpageMedia.giftElement(backdrop: nil, media: CGRect(x: 0, y: 0, width: 120, height: 120), token: "t1").name, "wp:sticker.t1")

        let video: [TelegramMediaFileAttribute] = [.Video(duration: 5, size: PixelDimensions(width: 640, height: 360), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)]
        let round: [TelegramMediaFileAttribute] = [.Video(duration: 5, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)]
        let sticker: [TelegramMediaFileAttribute] = [.FileName(fileName: "sticker.tgs"), .Sticker(displayText: "😀", packReference: nil, maskData: nil)]
        XCTAssertTrue(ChatLoomDrawnWebpageMedia.drawsGroupVideo(file("video/mp4", video), kind: .interactive))
        XCTAssertTrue(ChatLoomDrawnWebpageMedia.drawsGroupVideo(file("video/mp4", round), kind: .instantVideo))
        XCTAssertFalse(ChatLoomDrawnWebpageMedia.drawsGroupVideo(file("application/pdf", [.FileName(fileName: "a.pdf")]), kind: .file))
        XCTAssertFalse(ChatLoomDrawnWebpageMedia.drawsGroupVideo(file("video/mp4", video), kind: .file))
        XCTAssertTrue(ChatLoomDrawnWebpageMedia.isGroupSticker(file("application/x-tgsticker", sticker)))
        XCTAssertFalse(ChatLoomDrawnWebpageMedia.isGroupSticker(file("application/pdf", [.FileName(fileName: "a.pdf")])))
        XCTAssertFalse(ChatLoomDrawnWebpageMedia.isGroupSticker(file("image/webp", [.FileName(fileName: "photo.webp")])))

        let host = EmptyHost()
        XCTAssertNil(ChatLoomDrawnRich.webpageStickerLayer(argument: "node.t1", host: host))
        XCTAssertNil(ChatLoomDrawnRich.webpageStickerLayer(argument: "emoji.t1~5", host: host))
        XCTAssertTrue(ChatLoomDrawnRich.webpageStickerLayer(argument: "tile.t1~0", host: host) is ChatLoomDrawnFileStickerLayer)
        XCTAssertNil(ChatLoomDrawnWebpage.stickerFile(argument: "gsticker.t1~2", host: host))
        XCTAssertNil(ChatLoomDrawnWebpage.stickerFile(argument: "tile.t1~0", host: host))
    }

    func testTopLeadingCutoutDecorationsDatesAndSingleLineReply() throws {
        let reply = TelegramTextLayout(NSAttributedString.initialize(string: "مرحبا", color: .black, font: .normal(.text)), width: 180, lineLimit: 1, cutouts: .init(topLeading: CGSize(width: 36, height: 18)))
        let replyX = try XCTUnwrap(reply.glyphOrigins().first?.x)
        XCTAssertTrue(replyX >= 36 && replyX + reply.lines[0].frame.width <= reply.size.width)
        XCTAssertEqual(reply.glyphOrigins(drawingSize: reply.size), reply.glyphOrigins())
        XCTAssertEqual(ChatLoomPreparedText(reply).hostLayout()?.size, reply.size)
        let latinReply = TelegramTextLayout(NSAttributedString.initialize(string: "Hello", color: .black, font: .normal(.text)), width: 180, lineLimit: 1, cutouts: .init(topLeading: CGSize(width: 36, height: 18)))
        XCTAssertEqual(latinReply.size, latinReply.shape.size)
        let rtl = NSMutableAttributedString(attributedString: .initialize(string: "مثال\nنص قصير عن الجهاز وعيناته في المعاينة.", color: .black, font: .normal(.text)))
        let first = NSRange(location: 0, length: 4)
        rtl.addAttribute(TextInputAttributes.embedded, value: NSObject(), range: NSRange(location: 3, length: 1))
        rtl.addAttribute(TextInputAttributes.spoiler, value: true, range: first)
        rtl.add(link: "https://example.org", for: first)
        let rtlLayout = TelegramTextLayout(rtl, width: 250, cutouts: .init(topLeading: CGSize(width: 70, height: 64))).selectable(strokeLinks: true)
        let prepared = ChatLoomPreparedText(rtlLayout), host = try XCTUnwrap(prepared.hostLayout())
        XCTAssertLessThanOrEqual(try XCTUnwrap(rtlLayout.embeddedItems.first?.rect.maxX), rtlLayout.size.width)
        XCTAssertTrue((try XCTUnwrap(host.spoilers.first?.rect.maxX)) <= rtlLayout.size.width && prepared.spoilerRects().first?.rect == host.spoilers.first?.rect)
        XCTAssertLessThanOrEqual(try XCTUnwrap(host.backgroundFills.first?.rect.maxX), rtlLayout.size.width)
        let date = NSMutableAttributedString(attributedString: .initialize(string: "Meet noon\nSecond line below cutout", color: .black, font: .normal(.text)))
        date.addAttribute(TextInputAttributes.formattedDate, value: TextViewFormattedDateData(text: "noon", date: 1000), range: NSRange(location: 0, length: 9))
        let dateLayout = TelegramTextLayout(date, width: 250, cutouts: .init(topLeading: CGSize(width: 70, height: 64)))
        XCTAssertTrue(dateLayout.formattedDate(at: CGPoint(x: 78, y: 4)) != nil && dateLayout.formattedDate(at: CGPoint(x: 5, y: 4)) == nil)
    }
}

extension ChatHistoryMediaModeTests {
    func testVideoBadgeUsesBundledDurationAndDownloadLayout() throws {
        try cardContext { context, peer, _ in
            let video = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: 51), partialReference: nil, resource: LocalFileMediaResource(fileId: 51), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 1024, attributes: [.Video(duration: 65, size: PixelDimensions(width: 320, height: 240), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
            let parent = cardMessage(chat: peer, media: [video])
            XCTAssertEqual(try XCTUnwrap(ChatLoomVisualBubble.accessory(file: video, parent: parent, status: .Local, width: 180, controls: false, compact: false)).text.attributedString.string, "01:05")
            let transfer = try XCTUnwrap(ChatLoomVisualBubble.accessory(file: video, parent: parent, status: .Paused(progress: 0.5), width: 140, controls: true, compact: false))
            XCTAssertEqual(transfer.ringValue, 0.5)
            XCTAssertEqual(transfer.ring, CGRect(x: 6, y: 6, width: 24, height: 24))
            context.account.postbox.mediaBox.storeResourceData(video.resource.id, data: Data([0]), synchronous: true)
            let store = ChatLoomVisualStore(owner: nil), parameters = ChatMediaLayoutParameters(presentation: .Empty, media: video)
            func cell() -> ChatLoomVisualBubble.Cell? { ChatLoomVisualBubble.mediaCell(video, parent: parent, frame: CGRect(x: 0, y: 0, width: 320, height: 180), flags: nil, parameters: parameters, grouped: false, groupWidth: 320, isPaid: false, context: context, key: 1, store: store) }
            for _ in 0 ..< 250 where cell()?.player == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            XCTAssertNotNil(cell()?.player)
            XCTAssertEqual(cell()?.accessory?.text.attributedString.string, "01:05", "the length waits for the player")
        }
    }

    func testAPlayerReportBringsTheRowUpAgainOnlyForAnotherBadge() throws {
        try cardContext { context, peer, _ in
            let kinds: [(id: Int64, attributes: [TelegramMediaFileAttribute], label: String)] = [(52, [], "01:01"), (53, [.Animated], "GIF")]
            for (id, attributes, label) in kinds {
                let isRunning = attributes.isEmpty, resource = LocalFileMediaResource(fileId: id)
                let video = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 1024, attributes: [.Video(duration: 65, size: PixelDimensions(width: 320, height: 240), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)] + attributes, alternativeRepresentations: [])
                let parent = cardMessage(chat: peer, media: [video]), parameters = ChatMediaLayoutParameters(presentation: .Empty, media: video)
                context.account.postbox.mediaBox.storeResourceData(resource.id, data: Data([0]), synchronous: true)
                let owner = ChatLoomDrawnRows(textOffset: 0), store = owner.visual, lifetime = NSObject()
                owner.begin(lifetime, key: 1, revision: 1, palette: 0, candidate: .surface(.null))
                var prepared = 0, shown: String?
                func prepare() -> ChatLoomVisualBubble.Cell? {
                    let cell = ChatLoomVisualBubble.mediaCell(video, parent: parent, frame: CGRect(x: 0, y: 0, width: 320, height: 180), flags: nil, parameters: parameters, grouped: false, groupWidth: 320, isPaid: false, context: context, key: 1, store: store)
                    shown = cell?.accessory?.text.attributedString.string
                    return cell
                }
                func pass(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
                for _ in 0 ..< 250 where prepare()?.player == nil { pass(0.02) }
                let source = try XCTUnwrap(prepare()?.player?.source)
                pass(0.4)
                store.attach(refresh: { _ in prepared += 1; _ = prepare() })
                func report(_ time: Double) {
                    store.playerChanged(source, status: MediaPlayerStatus(generationTimestamp: PlatformClock.now, duration: 65, dimensions: .zero, timestamp: time, baseRate: 1, volume: 0, seekId: 0, status: .playing))
                }
                report(3.01)
                pass(0.05)
                XCTAssertEqual(prepared, isRunning ? 1 : 0, label)
                for step in 1 ... 60 {
                    report(3.01 + Double(step) / 300)
                    pass(0.01)
                }
                pass(0.55)
                XCTAssertEqual(prepared, isRunning ? 1 : 0, "\(label): 60 reports in one second")
                XCTAssertEqual(shown, label)
                report(10.1)
                pass(0.6)
                XCTAssertEqual(prepared, isRunning ? 2 : 0, "\(label): another second")
                pass(2.2)
                XCTAssertEqual(prepared > 2, isRunning, "\(label): time goes on without a report")
                var measured = 0; _ = store.playerBadge(source, runs: false) { _ in measured += 1; return nil }
                for step in 1 ... 60 { report(20 + Double(step)) }
                XCTAssertEqual(measured, 1, "\(label): reports that wait for the row's turn measure no badge")
                owner.end(lifetime)
            }
        }
    }

    func testSmallPicturePreviewMirrorsWithoutOverlap() throws {
        try cardContext { context, peer, interaction in
            let wasRTL = LoomView.interfaceRightToLeft
            defer { LoomView.setInterfaceRightToLeft(wasRTL) }
            let pres = WPLayoutPresentation(text: theme.colors.text, activity: .init(main: theme.colors.accent), link: theme.colors.link, selectText: theme.colors.selectText, renderType: .bubble, pattern: nil)
            func page(_ site: String, _ title: String, _ body: String, large: Bool = false, parent: EngineRawMessage? = nil) -> WPArticleLayout {
                let c = TelegramMediaWebpageLoadedContent(url: "https://example.org", displayUrl: "example.org", hash: 0, type: large ? "photo" : "article", websiteName: site, title: title, text: body, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: large, imageIsVideoCover: false, image: localTestPhoto(77), file: nil, story: nil, attributes: [], instantPage: nil)
                let wp = WPArticleLayout(with: c, context: context, chatInteraction: interaction, parent: parent ?? cardMessage(chat: peer, media: []), fontSize: 13, presentation: pres, approximateSynchronousValue: true, downloadSettings: .defaultSettings, autoplayMedia: .defaultSettings, theme: theme, mayCopyText: true)
                wp.measure(width: 314)
                return wp
            }
            for (rtl, site, title, body) in [(false, "Example", "How the rig works", "Short preview text."), (true, "Example", "How the rig works", "Short preview text."), (false, "مثال", "كيف يعمل", "نص قصير عن الجهاز وعيناته."), (true, "مثال", "كيف يعمل", "نص قصير عن الجهاز وعيناته.")] {
                LoomView.setInterfaceRightToLeft(rtl)
                let wp = page(site, title, body), size = try XCTUnwrap(wp.imageArguments?.boundingSize)
                let origin = ChatLoomDrawnWebpage.imageOrigin(wp, size: size), text = try XCTUnwrap(wp.textLayout), cutout = try XCTUnwrap(wp.textCutout)
                XCTAssertEqual(origin.x, wp.contentRect.width - size.width)
                XCTAssertEqual(rtl ? text.cutouts.topLeading : text.cutouts.topTrailing, cutout)
                let (imgX, textX) = rtl ? (wp.size.width - wp.contentRect.minX - origin.x - size.width, wp.size.width - wp.contentRect.minX - text.layoutSize.width) : (wp.contentRect.minX + origin.x, wp.contentRect.minX)
                XCTAssertTrue(zip(text.lines, text.glyphOrigins()).filter { $0.0.frame.minY <= cutout.height }.allSatisfy { rtl ? textX + $0.1.x >= imgX + size.width && textX + $0.1.x + $0.0.frame.width <= wp.size.width : textX + $0.1.x >= 0 && textX + $0.1.x + $0.0.frame.width <= imgX })
            }
            XCTAssertEqual(ChatLoomDrawnWebpage.imageOrigin(page("Example", "Big", "Caption", large: true), size: CGSize(width: 240, height: 180)).x, 0)
            let ad = AdMessageAttribute(opaqueId: Data([7]), messageType: .sponsored, url: "https://t.me/telegram", buttonText: "Open", sponsorInfo: nil, additionalInfo: nil, canReport: true, hasContentMedia: false, minDisplayDuration: nil, maxDisplayDuration: nil)
            let adMsg = EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Local, id: 2), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer, text: "Ad", attributes: [ad], media: [], peers: EngineSimpleDictionary([peer.id: peer]), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            let adLayout = page("Example", "Sponsor", "Short ad text.", parent: adMsg)
            var chrome = ChatLoomDrawnChrome(rowItem: nil, rowContext: nil, backdrop: try XCTUnwrap(ChatLoomBubbleBackdrop.list(width: 314, height: 100)), content: CGRect(x: 0, y: 0, width: 314, height: 100), stamp: .zero, time: nil, state: nil, read: nil, fillMode: "none", families: [])
            XCTAssertTrue(ChatLoomDrawnWebpageMedia.addWhatThis(adLayout, container: adLayout.contentRect, textOrigin: .zero, to: &chrome))
            XCTAssertEqual(try XCTUnwrap(chrome.extras.anchors.first { $0.id == "webpage:whatThis" }?.frame.minX), try adLayout.contentRect.minX + XCTUnwrap(adLayout.textLayout?.lines.first?.frame.width) + 5)
            LoomView.setInterfaceRightToLeft(false)
            adLayout.measureText(width: adLayout.contentRect.width, cutout: adLayout.textCutout)
            XCTAssertEqual(adLayout.textLayout?.cutouts.topTrailing, adLayout.textCutout)
        }
    }
}
