import Foundation
import InlineStickerLayer
import XCTest
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import Colors
@testable import ChatUI
import LoomCompiler

final class ChatLoomDrawnPollTests: XCTestCase {
    private final class MountedPollMedia: LoomNativeControl {
        let view: LoomPlatformView = LoomHostView(frame: .zero)
        var mountHost: LoomHost { view }
        let isRevealed: Bool?
        init(parameters: ChatMediaLayoutParameters) { isRevealed = parameters.isRevealed }
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func makeDrawnView() throws -> (LoomView, ChatLoomDrawnRows) {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { packages.deleteLastPathComponent() }
        let file = packages.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.history.list.drawn.loomb")
        let document = try Document(data: try LoomScreenBuild.binary(at: file, profile: .telegram), limits: .bundled)
        let scope = ChatLoomDrawnRows(textOffset: 0)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = context.libraries.merged(with: LoomLibraries.rowData(scope))
        let view = LoomView(document: document, context: context, frame: CGRect(x: 0, y: 0, width: 320, height: 200), trust: .app, rendersInitially: false)
        view.structuralAnimation = 0
        return (view, scope)
    }

    private func explanationParameters(for file: TelegramMediaFile, revealed: Bool) -> ChatMediaLayoutParameters {
        ChatMediaLayoutParameters.layout(for: file, isWebpage: true, showPlayer: { _ in }, isLogInteraction: false, presentation: .Empty,
                                         automaticDownload: false, isIncoming: true, autoplayMedia: .defaultSettings, isChatRelated: true, isRevealed: revealed)
    }

    func testExplanationVideoRevealRefreshesMountedMediaAndVoterAvatarMask() throws {
        let video = makeChatTestMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 1), resource: LocalFileMediaResource(fileId: 1), mimeType: "video/mp4", size: nil,
            attributes: [.FileName(fileName: "answer.mp4"), .Video(duration: 5, size: PixelDimensions(width: 640, height: 360), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)]
        )
        let file = try XCTUnwrap(TelegramMediaPollResults.Solution(text: "Watch", entities: [], media: video).media as? TelegramMediaFile)
        XCTAssertEqual(ChatLayoutUtils.contentKind(for: file), .interactive)
        for revealed in [false, true] {
            let params = explanationParameters(for: file, revealed: revealed)
            XCTAssertTrue(params is ChatFileLayoutParameters && params.isRevealed == revealed)
        }

        let (view, scope) = try makeDrawnView()
        let key = 7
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
            let media = ChatLoomDrawnElement.media(revealed ? "poll.explanation.media" : "poll.explanation.media.covered", kind: "poll", argument: "explnode", CGRect(x: 10, y: 0, width: 160, height: 90))
            var avatar = ChatLoomDrawnElement.source("poll.voters.a1", "chatrichavatar:x", CGRect(x: 15, y: 0, width: 16, height: 16), mode: "stretch")
            avatar.custom = ChatLoomDrawnPoll.avatarKind
            scope.setVerification(key: key, revision: revision, value: .record(LoomRecord(["list": .bool(true), "x5": .list([media.value(imageName: nil, key: key), avatar.value(imageName: nil, key: key)])])))
            return .record(LoomRecord(shape: LoomTableRow.revisionShape, values: [.double(100), .int(0), .int(key), .int(revision), .null]))
        }
        func patch(revision: Int, revealed: Bool) {
            XCTAssertTrue(view.runtime.applyListOps("rows", [.update(key: .int(key), record: row(revision: revision, revealed: revealed), at: 0)]))
            view.updateNow()
        }

        view.runtime.set("rows", .list([row(revision: 1, revealed: false)]))
        view.updateNow()
        let historyRow = try XCTUnwrap(view.element(id: "m\(key)"))
        let covered = try XCTUnwrap(mounted.first)
        XCTAssertTrue(covered.isRevealed == false && covered.view.superview != nil)
        let avatar = try XCTUnwrap(view.element(id: "poll.voters.a1"))
        guard case let .record(mask) = avatar.style.mask else { return XCTFail("missing mask") }
        XCTAssertEqual(mask["fillRule"], .string("evenOdd"))
        XCTAssertTrue(mask["path"]?.asString?.contains("M2 8") == true)

        patch(revision: 2, revealed: false)
        XCTAssertEqual(mounted.count, 1)
        patch(revision: 3, revealed: true)
        XCTAssertTrue(view.element(id: "m\(key)") === historyRow && mounted.count == 2)
        XCTAssertTrue(mounted.last?.isRevealed == true && mounted.last?.view.superview != nil && covered.view.superview == nil)
        patch(revision: 4, revealed: true)
        XCTAssertEqual(mounted.count, 2)
    }

    func testPollAssetsShimmerSpringAndPercentKeyframes() throws {
        XCTAssertTrue(ChatLoomDrawnPoll.addOptionIcon(PlatformColor(white: 0.5, alpha: 1)) === ChatLoomDrawnPoll.addOptionIcon(PlatformColor(white: 0.5, alpha: 1)))
        XCTAssertTrue(ChatLoomDrawnPoll.addOptionLabel(PlatformColor(white: 0.5, alpha: 1), width: 200) === ChatLoomDrawnPoll.addOptionLabel(PlatformColor(white: 0.5, alpha: 1), width: 200))

        let bar = ChatLoomDrawnPoll.custom("pollBar", id: "poll.o0.fill", frame: CGRect(x: 46, y: 30, width: 200, height: 5), color: PlatformColor(0x0000ff), radius: 2.5, continuous: false, alpha: 1, animation: ChatLoomDrawnPoll.springDuration, extra: ["fw": .double(80), "fv": .double(ChatLoomDrawnPoll.springDuration / 2)])
        guard case let .record(barRec) = bar.value(imageName: nil, key: 1) else { return XCTFail("bar") }
        XCTAssertTrue(bar.valid && barRec["k"] == .string("pollBar") && barRec["v"] == .double(0.4) && barRec["fw"] == .double(80))

        let pop = ChatLoomDrawnPoll.custom(ChatLoomDrawnPoll.popKind, id: "poll.o1.selected", frame: CGRect(x: 30, y: 20, width: 12, height: 12), alpha: 0, animation: ChatLoomDrawnPoll.springDuration, name: ChatLoomDrawnGeneratedImages.name(try makeChatTestImage(CGSize(width: 4, height: 4))), extra: ["sc": .double(0.2)])
        guard case let .record(popRec) = pop.value(imageName: nil, key: 1) else { return XCTFail("pop") }
        XCTAssertTrue(pop.valid && popRec["a"] == .double(0) && popRec["sc"] == .double(0.2))

        let percent = ChatLoomDrawnPoll.percentFrames("poll.o0.percentCount", from: 10, to: 40, incoming: true, bubbled: true, presentation: theme, frame: CGRect(x: 0, y: 0, width: 36, height: 16))
        guard case let .record(pRec) = percent.value(imageName: nil, key: 1), case let .list(frames) = pRec["fr"] ?? .null, case let .record(last)? = frames.last else { return XCTFail("frames") }
        XCTAssertTrue(frames.count > 1 && last["k"] == .string("final") && last["o"] == .double(1))
        for case let .record(frame) in frames {
            guard case let .list(times) = frame["kt"] ?? .null, case let .list(opacities) = frame["ko"] ?? .null else { return XCTFail("tracks") }
            XCTAssertTrue(times.count == opacities.count && times.first == .double(0) && times.last == .double(1))
        }

        let key = "test.\(UUID().uuidString)"
        XCTAssertNil(ChatLoomDrawnPoll.percentAnimation(key, value: 10, now: 100))
        let change = ChatLoomDrawnPoll.percentAnimation(key, value: 40, now: 101)
        XCTAssertEqual(change?.from, 10)
        XCTAssertEqual(change?.to, 40)
        XCTAssertEqual(ChatLoomDrawnPoll.percentAnimation(key, value: 40, now: 101.1)?.to, 40)
        XCTAssertNil(ChatLoomDrawnPoll.percentAnimation(key, value: 40, now: 101 + ChatLoomDrawnPoll.percentAnimationWindow + 0.01))

        let block = try XCTUnwrap(TelegramTextLayout(.initialize(string: "Shimmer", color: .black, font: .normal(13)), width: 200).blockMask(color: .blackTransparent))
        let shimmer = try XCTUnwrap(ChatLoomDrawnPoll.shimmer("t.shimmer", mask: block, at: CGPoint(x: 40, y: 20)))
        XCTAssertEqual(shimmer.frame, CGRect(x: 35, y: 19, width: block.backingSize.width, height: block.backingSize.height))
        XCTAssertTrue(ChatLoomDrawnGeneratedImages.image(try XCTUnwrap(shimmer.name)) === block)
    }
}
