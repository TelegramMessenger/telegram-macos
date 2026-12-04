import AppKit
import XCTest
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit
@testable import ChatUI
import LoomTelegram
import LoomCompiler

final class ChatLoomDrawnPollTests: XCTestCase {
    private final class MountedPollMedia: LoomNativeControl {
        let view = NSView()
        let isRevealed: Bool?

        init(parameters: ChatMediaLayoutParameters) {
            isRevealed = parameters.isRevealed
        }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testCorpusCoversEveryPollState() throws {
        let chat = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1))
        let polls = (0 ..< 6).compactMap { ChatLoomDrawnPoll.corpusMedia(Int32($0), chat: chat).first as? TelegramMediaPoll }
        XCTAssertEqual(polls.count, 6)
        XCTAssertNil(polls[0].results.voters)
        XCTAssertEqual(polls[1].results.voters?.filter(\.selected).count, 1)
        XCTAssertTrue(polls[2].kind.multipleAnswers)
        XCTAssertEqual(polls[3].results.voters?.first(where: \.selected)?.isCorrect, true)
        XCTAssertEqual(polls[4].results.voters?.first(where: \.selected)?.isCorrect, false)
        XCTAssertNotNil(polls[4].results.solution)
        XCTAssertTrue(polls[5].isClosed)
        XCTAssertEqual(Set(polls.map { $0.pollId }).count, 6)
    }

    func testCoveredPollPhotosFollowTheirOwnMediaRevealState() throws {
        typealias Source = ChatLoomDrawnPoll.PreviewSource
        let attachment = try XCTUnwrap(Source(rawValue: "poll:media"))
        let explanation = try XCTUnwrap(Source(rawValue: "poll:explanation:media"))
        let image = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [],
                                       immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let coveredAttachment = ChatMediaGalleryParameters(isWebpage: false, media: image, automaticDownload: true, isRevealed: false)
        let revealedAttachment = ChatMediaGalleryParameters(isWebpage: false, media: image, automaticDownload: true, isRevealed: true)
        let coveredExplanation = ChatMediaGalleryParameters(isWebpage: true, media: image, automaticDownload: true, isRevealed: false)
        let revealedExplanation = ChatMediaGalleryParameters(isWebpage: true, media: image, automaticDownload: true, isRevealed: true)

        for (spoiler, sensitive) in [(true, false), (false, true)] {
            XCTAssertFalse(attachment.allowsPreview(messageSpoiler: spoiler, sensitive: sensitive, attachment: coveredAttachment, explanation: revealedExplanation))
            XCTAssertTrue(attachment.allowsPreview(messageSpoiler: spoiler, sensitive: sensitive, attachment: revealedAttachment, explanation: coveredExplanation))
            XCTAssertFalse(explanation.allowsPreview(messageSpoiler: spoiler, sensitive: sensitive, attachment: revealedAttachment, explanation: coveredExplanation))
            XCTAssertTrue(explanation.allowsPreview(messageSpoiler: spoiler, sensitive: sensitive, attachment: coveredAttachment, explanation: revealedExplanation))
        }
        XCTAssertTrue(attachment.allowsPreview(messageSpoiler: false, sensitive: false, attachment: coveredAttachment, explanation: nil))
        XCTAssertTrue(explanation.allowsPreview(messageSpoiler: false, sensitive: false, attachment: nil, explanation: coveredExplanation))
        coveredAttachment.forceSpoiler = true
        coveredExplanation.forceSpoiler = true
        XCTAssertFalse(attachment.allowsPreview(messageSpoiler: false, sensitive: false, attachment: coveredAttachment, explanation: nil))
        XCTAssertFalse(explanation.allowsPreview(messageSpoiler: false, sensitive: false, attachment: nil, explanation: coveredExplanation))
    }

    private func explanationVideo() -> TelegramMediaFile {
        TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 1), partialReference: nil,
            resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [],
            immediateThumbnailData: nil, mimeType: "video/mp4", size: nil,
            attributes: [.FileName(fileName: "answer.mp4"), .Video(duration: 5, size: PixelDimensions(width: 640, height: 360), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)],
            alternativeRepresentations: []
        )
    }

    private func explanationParameters(for file: TelegramMediaFile, revealed: Bool) -> ChatMediaLayoutParameters {
        ChatMediaLayoutParameters.layout(
            for: file, isWebpage: true, showPlayer: { _ in }, isLogInteraction: false, presentation: .Empty,
            automaticDownload: false, isIncoming: true, autoplayMedia: .defaultSettings, isChatRelated: true,
            isRevealed: revealed
        )
    }

    func testPollExplanationVideoUsesTheUpdatedRevealState() throws {
        let video = explanationVideo()
        let solution = TelegramMediaPollResults.Solution(text: "Watch the answer", entities: [], media: video)
        let file = try XCTUnwrap(solution.media as? TelegramMediaFile)
        XCTAssertTrue(ChatLayoutUtils.contentNode(for: file) == ChatInteractiveContentView.self)

        for revealed in [false, true] {
            let parameters = explanationParameters(for: file, revealed: revealed)
            XCTAssertTrue(parameters is ChatFileLayoutParameters)
            XCTAssertEqual(parameters.isRevealed, revealed)
            XCTAssertEqual(ChatLoomDrawnPoll.PreviewSource.explanation.allowsPreview(
                messageSpoiler: true, sensitive: false, attachment: nil, explanation: parameters
            ), revealed)
            XCTAssertEqual(ChatLoomDrawnPoll.PreviewSource.explanation.allowsPreview(
                messageSpoiler: false, sensitive: true, attachment: nil, explanation: parameters
            ), revealed)
        }
    }

    func testRevealRefreshesTheMountedExplanationVideoInTheSameHistoryRow() throws {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { packages.deleteLastPathComponent() }
        let file = packages.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.history.list.drawn.loomb")
        let document = try Document(data: try LoomScreenBuild.binary(at: file, profile: .telegram))
        let scope = ChatLoomDrawnRows(textOffset: 0)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = context.libraries.merged(with: scope.libraries())
        let view = LoomView(document: document, context: context, frame: CGRect(x: 0, y: 0, width: 320, height: 200), trust: .app, rendersInitially: false)
        view.structuralAnimation = 0

        let key = 7
        let video = explanationVideo()
        var parameters: ChatMediaLayoutParameters?
        var mounted: [MountedPollMedia] = []
        view.media = { element, _ in
            guard element.style.image == "chatrich:\(key):poll:explnode", let parameters else { return nil }
            let control = MountedPollMedia(parameters: parameters)
            mounted.append(control)
            return control
        }

        func row(revision: Int, revealed: Bool) -> Value {
            parameters = explanationParameters(for: video, revealed: revealed)
            let covered = !ChatLoomDrawnPoll.PreviewSource.explanation.allowsPreview(
                messageSpoiler: true, sensitive: false, attachment: nil, explanation: parameters
            )
            let media = ChatLoomDrawnPoll.nativeFileElement(id: "poll.explanation.media", source: "expl",
                                                           frame: CGRect(x: 10, y: 0, width: 160, height: 90), covered: covered)
            scope.setVerification(key: key, revision: revision, value: .record(LoomRecord([
                "list": .bool(true),
                "x5": .list([media.value(imageName: nil, key: key)])
            ])))
            return .record(LoomRecord(shape: ChatLoomHistoryList.drawnRowShape, values: [.double(100), .int(0), .int(key), .int(revision), .null]))
        }

        func patch(revision: Int, revealed: Bool) {
            let record = row(revision: revision, revealed: revealed)
            XCTAssertTrue(view.runtime.applyListOps("rows", [.update(key: .int(key), record: record, at: 0)]))
            view.updateNow()
        }

        view.runtime.set("rows", .list([row(revision: 1, revealed: false)]))
        view.updateNow()
        let historyRow = try XCTUnwrap(view.element(id: "m\(key)"))
        let covered = try XCTUnwrap(mounted.first)
        XCTAssertEqual(covered.isRevealed, false)
        XCTAssertNotNil(covered.view.superview)

        patch(revision: 2, revealed: false)
        XCTAssertEqual(mounted.count, 1)
        XCTAssertNotNil(covered.view.superview)

        patch(revision: 3, revealed: true)
        XCTAssertTrue(view.element(id: "m\(key)") === historyRow)
        XCTAssertEqual(mounted.count, 2)
        let revealed = try XCTUnwrap(mounted.last)
        XCTAssertEqual(revealed.isRevealed, true)
        XCTAssertNotNil(revealed.view.superview)
        XCTAssertNil(covered.view.superview)

        patch(revision: 4, revealed: true)
        XCTAssertEqual(mounted.count, 2)
        XCTAssertNotNil(revealed.view.superview)
    }

    func testAvatarStackWidthMatchesTheMergedAvatarsMetrics() {
        XCTAssertEqual(ChatLoomDrawnPoll.avatarSize, 16)
        XCTAssertEqual(ChatLoomDrawnPoll.avatarSpacing, 15)
        for count in 1 ... 5 {
            XCTAssertEqual(ChatLoomDrawnPoll.avatarStackWidth(count), 15 * CGFloat(count) + 2)
        }
    }

    func testAvatarMaskCutsOnlyTheLeadingRing() throws {
        let mask = try XCTUnwrap(ChatLoomDrawnPoll.avatarMask())
        XCTAssertEqual(CGFloat(mask.width), ChatLoomDrawnPoll.avatarSize * System.backingScale)
        XCTAssertEqual(CGFloat(mask.height), ChatLoomDrawnPoll.avatarSize * System.backingScale)
        let space = CGColorSpaceCreateDeviceRGB()
        let width = mask.width
        let height = mask.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(mask, in: CGRect(x: 0, y: 0, width: width, height: height))
        func alpha(_ x: Int, _ y: Int) -> UInt8 { pixels[(y * width + x) * 4 + 3] }
        XCTAssertEqual(alpha(0, height / 2), 0)
        XCTAssertEqual(alpha(width - 1, height / 2), 255)
        XCTAssertEqual(alpha(width / 2, height / 2), 255)
    }

    func testAvatarMaskIsCachedPerScale() {
        XCTAssertTrue(ChatLoomDrawnPoll.avatarMask() === ChatLoomDrawnPoll.avatarMask())
    }

    func testActionButtonMatchesTextButtonSizing() {
        let style = ChatLoomDrawnPoll.actionStyle("View Results", color: .systemBlue)
        let button = TextButton()
        button.set(font: .normal(.text), for: .Normal)
        button.set(color: .systemBlue, for: .Normal)
        button.set(text: "View Results", for: .Normal)
        _ = button.sizeToFit(ChatLoomDrawnPoll.actionPadding, thatFit: false)
        XCTAssertEqual(style.size, button.frame.size)
        XCTAssertTrue(ChatLoomDrawnPoll.actionStyle("View Results", color: .systemBlue).text === style.text)
    }

    func testAddOptionAssetsAreCached() {
        XCTAssertTrue(ChatLoomDrawnPoll.addOptionIcon(.gray) === ChatLoomDrawnPoll.addOptionIcon(.gray))
        XCTAssertTrue(ChatLoomDrawnPoll.addOptionLabel(.gray, width: 200) === ChatLoomDrawnPoll.addOptionLabel(.gray, width: 200))
    }

    func testCutAvatarElementCarriesMaskAndSource() throws {
        let mask = try XCTUnwrap(ChatLoomDrawnPoll.avatarMask())
        var element = ChatLoomDrawnGeneratedImages.element("poll.voters.a1", mask, CGRect(x: 15, y: 0, width: 16, height: 16))
        element.custom = ChatLoomDrawnPoll.avatarKind
        element.extra = ["av": .string("chatrichavatar:x")]
        XCTAssertTrue(element.images.isEmpty)
        guard case let .record(record) = element.value(imageName: nil, key: 7) else { return XCTFail("record") }
        XCTAssertEqual(record["k"], .string(ChatLoomDrawnPoll.avatarKind))
        XCTAssertEqual(record["n"], .string(ChatLoomDrawnGeneratedImages.name(mask)))
        XCTAssertEqual(record["av"], .string("chatrichavatar:x"))
    }

    func testSpringElementsCarryLegacyDurations() throws {
        let bar = ChatLoomDrawnPoll.custom(ChatLoomDrawnPoll.barKind, id: "poll.o0.fill", frame: CGRect(x: 46, y: 30, width: 200, height: 5), color: .blue,
                                           radius: 2.5, continuous: false, alpha: 1, animation: ChatLoomDrawnPoll.springDuration,
                                           extra: ["fw": .double(80), "fv": .double(ChatLoomDrawnPoll.springDuration / 2)])
        XCTAssertTrue(bar.valid)
        guard case let .record(record) = bar.value(imageName: nil, key: 1) else { return XCTFail("record") }
        XCTAssertEqual(record["k"], .string("pollBar"))
        XCTAssertEqual(record["v"], .double(0.4))
        XCTAssertEqual(record["fv"], .double(0.2))
        XCTAssertEqual(record["fw"], .double(80))
        XCTAssertEqual(record["r"], .double(2.5))
        XCTAssertNil(record["cv"])
        XCTAssertNil(record["tl"])
    }

    func testHiddenSelectedIconStartsScaledDown() throws {
        let icon = try image()
        let element = ChatLoomDrawnPoll.custom(ChatLoomDrawnPoll.popKind, id: "poll.o1.selected", frame: CGRect(x: 30, y: 20, width: 12, height: 12),
                                               alpha: 0, animation: ChatLoomDrawnPoll.popSpringDuration, name: ChatLoomDrawnGeneratedImages.name(icon),
                                               extra: ["sc": .double(0.2)])
        XCTAssertTrue(element.valid)
        guard case let .record(record) = element.value(imageName: nil, key: 1) else { return XCTFail("record") }
        XCTAssertEqual(record["a"], .double(0))
        XCTAssertEqual(record["sc"], .double(0.2))
        XCTAssertEqual(record["k"], .string("pollPop"))
    }

    func testPercentFramesStepThroughLegacyKeyframesAndEndOnTheFinalValue() throws {
        let element = ChatLoomDrawnPoll.percentFrames("poll.o0.percentCount", from: 10, to: 40, incoming: true, bubbled: true,
                                                      presentation: theme, frame: CGRect(x: 0, y: 0, width: 36, height: 16))
        XCTAssertTrue(element.valid)
        guard case let .record(record) = element.value(imageName: nil, key: 1) else { return XCTFail("record") }
        XCTAssertEqual(record["k"], .string("pollFrames"))
        XCTAssertEqual(record["d"], .double(ChatLoomDrawnPoll.springDuration / 2))
        guard case let .list(frames) = record["fr"] ?? .null, case let .record(last)? = frames.last else { return XCTFail("frames") }
        XCTAssertGreaterThan(frames.count, 1)
        XCTAssertEqual(last["k"], .string("final"))
        XCTAssertEqual(last["o"], .double(1))
        for case let .record(frame) in frames {
            guard case let .list(times) = frame["kt"] ?? .null, case let .list(opacities) = frame["ko"] ?? .null else { return XCTFail("tracks") }
            XCTAssertEqual(times.count, opacities.count)
            XCTAssertEqual(times.first, .double(0))
            XCTAssertEqual(times.last, .double(1))
        }
        guard case let .record(first) = frames[0], case let .list(firstOpacity) = first["ko"] ?? .null else { return XCTFail("first") }
        XCTAssertEqual(firstOpacity.first, .double(1))
    }

    func testSpoilerAndStatusFramesFollowTheLegacyCentring() {
        let frame = CGRect(x: 10, y: 20, width: 201, height: 151)
        let status = ChatLoomDrawnPoll.statusFrame(frame)
        XCTAssertEqual(status.size, NSMakeSize(40, 40))
        XCTAssertEqual(status.minX, 10 + round((201 - 40) / 2))
        XCTAssertEqual(status.minY, 20 + round((151 - 40) / 2))
        let spoiler = ChatLoomDrawnPoll.custom(ChatLoomDrawnPoll.spoilerKind, id: "poll.media.spoiler", frame: frame, radius: .cornerRadius)
        guard case let .record(record) = spoiler.value(imageName: nil, key: 1) else { return XCTFail("record") }
        XCTAssertEqual(record["k"], .string("pollSpoiler"))
        XCTAssertEqual(record["r"], .double(5))
    }

    func testPercentCountsOnlyAfterAChange() {
        let key = "test.\(UUID().uuidString)"
        XCTAssertNil(ChatLoomDrawnPoll.percentAnimation(key, value: 10, now: 100))
        XCTAssertNil(ChatLoomDrawnPoll.percentAnimation(key, value: 10, now: 100.1))
        let change = ChatLoomDrawnPoll.percentAnimation(key, value: 40, now: 101)
        XCTAssertEqual(change?.from, 10)
        XCTAssertEqual(change?.to, 40)
        XCTAssertEqual(ChatLoomDrawnPoll.percentAnimation(key, value: 40, now: 101.1)?.to, 40)
        XCTAssertNil(ChatLoomDrawnPoll.percentAnimation(key, value: 40, now: 101 + ChatLoomDrawnPoll.percentAnimationWindow + 0.01))
    }

    func testPlainCopyDropsTheBlockMaskButKeepsGlyphs() {
        let source = TextViewLayout(.initialize(string: "Translating poll option", color: .black, font: .normal(13)), alwaysStaticItems: true)
        source.measure(width: 200)
        XCTAssertTrue(ChatLoomDrawnPoll.plainCopy(source) === source)
        source.maskBlockImage = source.generateBlock(backgroundColor: .blackTransparent)
        let copy = ChatLoomDrawnPoll.plainCopy(source)
        XCTAssertFalse(copy === source)
        XCTAssertNil(copy.maskBlockImage.1)
        XCTAssertEqual(copy.layoutSize, source.layoutSize)
        XCTAssertEqual(copy.lines.count, source.lines.count)
        XCTAssertTrue(ChatLoomDrawnPoll.plainCopy(source) === copy)
    }

    func testShimmerCoversTheBlockWithTheLegacyInset() throws {
        let source = TextViewLayout(.initialize(string: "Shimmer", color: .black, font: .normal(13)), alwaysStaticItems: true)
        source.measure(width: 200)
        source.maskBlockImage = source.generateBlock(backgroundColor: .blackTransparent)
        let block = try XCTUnwrap(source.maskBlockImage.1)
        let element = try XCTUnwrap(ChatLoomDrawnPoll.shimmer("t.shimmer", layout: source, at: CGPoint(x: 40, y: 20)))
        XCTAssertEqual(element.frame, CGRect(x: 35, y: 19, width: block.backingSize.width, height: block.backingSize.height))
        XCTAssertEqual(element.custom, ChatLoomDrawnPoll.shimmerKind)
    }

    private func image() throws -> CGImage {
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try XCTUnwrap(bitmap.makeImage())
    }
}
