import ChatCore
import ColorPalette
import InputDataUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
@testable import ChatUI

private final class ModelTile: ChatModelPreviewView {
    static var all: [ModelTile] = []
    var openHandler: (() -> Void)?, fetchHandler: (() -> Void)?, fallbackHandler: (() -> Void)?
    private(set) var path: String?, fileName: String?, colors: [String] = [], isDark = false, shown: [Data] = [], request: ChatModelPreviewOpenRequest?

    init() { Self.all.append(self) }

    func open(_ request: ChatModelPreviewOpenRequest) { self.request = request }

    func update(path: String?, fileName: String?, mimeType: String?, backgroundColor: PlatformColor, foregroundColor: PlatformColor, isDark: Bool) {
        (self.path, self.fileName, self.isDark) = (path, fileName, isDark)
        colors = [backgroundColor, foregroundColor].map { ChatLoomTextBubble.color($0) }
        if let path, let bytes = FileManager.default.contents(atPath: path) { shown.append(bytes) }
    }
}

struct ModelFiles: FetchManager {
    var status = Signal<EngineMediaResourceStatus, NoError>.single(.Local)
    var load: () -> Void = {}
    var cancel: () -> Void = {}

    func interactivelyFetched(category: FetchManagerCategory, location: FetchManagerLocation, locationKey: FetchManagerLocationKey, mediaReference: AnyMediaReference?, resourceReference: MediaResourceReference, ranges: IndexSet,
                              statsCategory: MediaResourceStatsCategory, elevatedPriority: Bool, userInitiated: Bool, priority: FetchManagerPriority) -> Signal<Void, NoError> {
        load()
        return .never()
    }
    func cancelInteractiveFetches(category: FetchManagerCategory, location: FetchManagerLocation, locationKey: FetchManagerLocationKey, resource: EngineRawMediaResource) { cancel() }
    func cancelInteractiveFetches(resourceId: String) {}
    func toggleInteractiveFetchPaused(resourceId: String, isPaused: Bool) {}
    func fetchStatus(category: FetchManagerCategory, location: FetchManagerLocation, locationKey: FetchManagerLocationKey, resource: EngineRawMediaResource) -> Signal<EngineMediaResourceStatus, NoError> { status }
    func fetchStatus(category: FetchManagerCategory, location: FetchManagerLocation, locationKey: FetchManagerLocationKey, resource: EngineRawMediaResource, reportExternalFetches: Bool) -> Signal<EngineMediaResourceStatus, NoError> { status }
}

extension ChatHistoryMediaModeTests {
    private func modelMessage(_ name: String = "ring.stl", id: Int64 = 21, file: Int64 = 21, text: String = "", attributes: [EngineMessage.Attribute] = [], hasPicture: Bool = false,
                              group: EngineMessage.GroupInfo? = nil, peer: TelegramUser) -> EngineRawMessage {
        var file = localTestFile(file, mime: "model/stl", attributes: [.FileName(fileName: name)])
        if hasPicture { file = file.withUpdatedPreviewRepresentations(localTestPhoto(22).representations) }
        return makeChatTestMessage(stableId: UInt32(id), id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: Int32(id)), groupingKey: group.map { Int64($0.stableId) }, groupInfo: group,
                                   timestamp: 1_800_000_000, flags: [.Incoming], author: peer, text: text, attributes: attributes, media: [file], peers: EngineSimpleDictionary([peer.id: peer]))
    }

    private func showingModels<Row>(_ make: () throws -> Row) rethrows -> Row {
        ChatModelPreviewHooks.canPreview = { name, _, size in name?.hasSuffix(".stl") == true && size == 4096 }
        defer { ChatModelPreviewHooks.canPreview = { _, _, _ in false } }
        return try make()
    }

    private func modelRow(_ message: EngineRawMessage, _ interaction: ChatInteraction, _ render: ChatItemRenderType = .bubble, width: CGFloat = 460) throws -> ChatCompactAttachmentItem {
        try XCTUnwrap(showingModels {
            ChatCompactAttachmentItem.make(CGSize(width: width, height: 0), entry: bubbleTestEntry(message, render), interaction: interaction, presentation: theme)
        })
    }

    private func withModelTiles(_ context: MediaModeTestContext, _ files: ModelFiles = .init(), _ body: () throws -> Void) rethrows {
        context.fetchManager = files
        LoomNativeSlots.register("model.preview.bubble") { (_: Void) in LoomViewSlot(LoomView(document: Document(nodes: [Node(kind: .group)])), owner: ModelTile()) }
        defer {
            ModelTile.all = []
            LoomNativeSlots.register("model.preview.bubble") { (_: Void) -> LoomViewSlot? in nil }
        }
        try body()
    }

    private func withModelChat(_ context: MediaModeTestContext, _ interaction: ChatInteraction, _ files: ModelFiles = .init(),
                               _ body: (_ show: (EngineRawMessage) throws -> ChatCompactAttachmentItem) throws -> Void) throws {
        let (list, window) = try UITestBootstrap.historyList(context, size: CGSize(width: 460, height: 400))
        defer { window.close() }
        try withModelTiles(context, files) {
            try body { message in
                let row = try modelRow(message, interaction)
                list.set(newestFirst: [row], animated: false, drawnWidth: .init(points: 460, epoch: 1, isSettled: true))
                list.view.updateNow()
                return row
            }
        }
    }

    private func drawnFile(_ drawn: ChatLoomDrawnAudio?) throws -> LoomRecord {
        let admission = try XCTUnwrap(drawn).admit(key: 3, prefix: "scope/3.1", palette: 9, registry: LoomHostText(limit: 64, costLimit: 1 << 20), images: ChatLoomBubbleImages(limit: 16), shape: .masked, remainingEntries: 64, remainingCost: 1 << 20)
        guard case let .registered(row) = admission, case let .record(record) = row.value, case let .record(body)? = record["audio"] else { return try XCTUnwrap(nil) }
        return body
    }

    private func tileHeight(_ body: LoomRecord) -> Double? {
        guard case let .record(model)? = body["model"] else { return nil }
        return model["h"]?.asDouble
    }

    func testPreviewableModelFileKeepsItsFileRowInsteadOfASummaryBubble() throws {
        try showingModels {
            try cardContext { _, peer, interaction in
                let model = localTestFile(21, mime: "model/stl", attributes: [.FileName(fileName: "ring.stl")])
                XCTAssertTrue(ChatModelPreviewHooks.canPreview(model))
                let entry = bubbleTestEntry(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [model]))
                XCTAssertNotNil(ChatCompactAttachmentItem.make(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme))
            }
        }
    }

    func testAModelStandsAboveItsFile() throws {
        try cardContext { _, peer, interaction in
            for render: ChatItemRenderType in [.bubble, .list] {
                for hasPicture in [false, true] {
                    let side: CGFloat = hasPicture ? 70 : 40, width: CGFloat = 600, name = "\(render) \(hasPicture)"
                    let row = try modelRow(modelMessage(hasPicture: hasPicture, peer: peer), interaction, render, width: width)
                    let plain = try modelRow(modelMessage("ring.zip", hasPicture: hasPicture, peer: peer), interaction, render, width: width)
                    let model = try drawnFile(row.audioRow(width: width, live: nil)), file = try drawnFile(plain.audioRow(width: width, live: nil))
                    XCTAssertEqual(row.contentFrame.size, CGSize(width: 320, height: 248 + side), name)
                    XCTAssertEqual(plain.contentFrame.height, side, name)
                    XCTAssertEqual(tileHeight(model), 240, name)
                    XCTAssertNil(tileHeight(file), name)
                    XCTAssertEqual(model["top"]?.asDouble, 248, name)
                    XCTAssertEqual(file["top"]?.asDouble, 0, name)
                    XCTAssertEqual(try XCTUnwrap(model["ay"]?.asDouble), try XCTUnwrap(file["ay"]?.asDouble) + 248, name)
                    XCTAssertEqual(model["ax"], file["ax"], name)
                    if render == .bubble { XCTAssertGreaterThanOrEqual(row.stampFrame.minY, row.contentFrame.minY + 248, name) }
                    XCTAssertEqual(row.accessibilityLabel, plain.accessibilityLabel?.replacingOccurrences(of: "ring.zip", with: "ring.stl"), name)
                    XCTAssertEqual(row.accessibilityValue, plain.accessibilityValue, name)
                }
            }
        }
    }

    func testAModelGetsSmallerInANarrowChatAndNeverTallerThanItsLimit() throws {
        try cardContext { _, peer, interaction in
            let narrow = try modelRow(modelMessage(peer: peer), interaction, width: 260), width = narrow.contentFrame.width
            XCTAssertLessThan(width, 320)
            XCTAssertEqual(tileHeight(try drawnFile(narrow.audioRow(width: 260, live: nil))), Double((width * 0.75).rounded(.down)))
            XCTAssertEqual(narrow.contentFrame.height, (width * 0.75).rounded(.down) + 48)
            let wide = try modelRow(modelMessage(text: String(repeating: "A ring for the exhibition. ", count: 12), peer: peer), interaction, width: 700)
            XCTAssertGreaterThan(wide.contentFrame.width, 320)
            XCTAssertEqual(tileHeight(try drawnFile(wide.audioRow(width: 700, live: nil))), 240)
        }
    }

    func testTheTimeStandsBelowAModelAsItStandsBelowAFile() throws {
        try cardContext { _, peer, interaction in
            let edited = [EditedMessageAttribute(date: 1_800_000_060, isHidden: false)]
            var compared = 0
            for width in stride(from: CGFloat(150), through: 300, by: 10) {
                let rows = showingModels {
                    ["ring.stl", "ring.zip"].compactMap {
                        ChatCompactAttachmentItem.make(CGSize(width: width, height: 0), entry: bubbleTestEntry(modelMessage($0, attributes: edited, hasPicture: true, peer: peer)), interaction: interaction, presentation: theme)
                    }
                }
                guard rows.count == 2, rows[0].contentFrame.width == rows[1].contentFrame.width else { continue }
                XCTAssertEqual(rows[0].height - rows[0].contentFrame.height, rows[1].height - rows[1].contentFrame.height, "\(width)")
                compared += 1
            }
            XCTAssertGreaterThan(compared, 0)
        }
    }

    func testADragOnAModelIsNotTakenForASelectionOfText() throws {
        try cardContext { context, peer, interaction in
            let (list, window) = try UITestBootstrap.historyList(context, size: CGSize(width: 460, height: 400))
            defer { window.close() }
            try withModelTiles(context) {
                let row = try modelRow(modelMessage(text: "A ring for the exhibition.", peer: peer), interaction)
                list.set(newestFirst: [row], animated: false, drawnWidth: .init(points: 460, epoch: 1, isSettled: true))
                list.view.updateNow()
                let slot = try XCTUnwrap(list.view.subviews.first { $0.frame.height == 240 })
                let middle = slot.convert(CGPoint(x: slot.bounds.midX, y: slot.bounds.midY), to: nil), below = slot.convert(CGPoint(x: slot.bounds.midX, y: slot.bounds.maxY + 20), to: nil)
                XCTAssertEqual([middle, below].map { list.drawnCanMultiselect(row, location: $0) }, [false, true])
            }
        }
    }

    func testModelsOfAnAlbumStayFiles() throws {
        try cardContext { _, peer, interaction in
            let group = EngineMessage.GroupInfo(stableId: 77), entries = [31, 32].map { bubbleTestEntry(modelMessage(id: $0, file: $0, group: group, peer: peer)) }
            let album = try XCTUnwrap(showingModels {
                ChatCompactGroupedAudioItem.make(CGSize(width: 460, height: 0), entry: .groupedPhotos(entries, groupInfo: group), interaction: interaction, presentation: theme)
            })
            let slots = try XCTUnwrap(try drawnFile(album.audioRow(width: 460, live: nil))["slots"]?.asList)
            XCTAssertEqual(slots.count, 2)
            for case let .record(slot) in slots {
                XCTAssertNil(slot["model"])
                XCTAssertEqual(slot["top"]?.asDouble, 0)
            }
        }
    }

    func testTheTileFollowsTheFileTheColorsAndTheProtectionOfItsRow() throws {
        try cardContext { context, peer, interaction in
            let previous = theme, wasDark = theme.colors.isDark
            defer { telegramUpdateTheme(previous, animated: false) }
            for id: Int64 in [122, 123, 124] {
                context.account.postbox.mediaBox.storeResourceData(LocalFileMediaResource(fileId: id).id, data: Data("solid \(id)".utf8), synchronous: true)
            }
            try withModelChat(context, interaction) { show in
                _ = try show(modelMessage(file: 121, peer: peer))
                let tile = try XCTUnwrap(ModelTile.all.first)
                XCTAssertEqual(tile.fileName, "ring.stl")
                tile.openHandler?()
                XCTAssertNil(tile.request)

                func waitForThePicture() {
                    let deadline = Date(timeIntervalSinceNow: 20)
                    while tile.path == nil, Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
                }
                for (id, name) in [(122, "ring.stl"), (123, "cup.stl")] as [(Int64, String)] {
                    _ = try show(modelMessage(name, file: id, peer: peer))
                    XCTAssertNil(tile.path, name)
                    waitForThePicture()
                    XCTAssertEqual(tile.shown.last, Data("solid \(id)".utf8))
                    XCTAssertEqual(tile.fileName, name)
                    tile.openHandler?()
                    XCTAssertEqual(tile.request?.path, tile.path)
                    XCTAssertEqual(tile.request?.fileName, name)
                    XCTAssertEqual(tile.request?.canOpenExternally, true)
                    XCTAssertTrue(tile.request?.saveAs != nil && tile.request?.showInFinder != nil)
                }

                let count = tile.shown.count
                _ = try show(modelMessage(file: 122, peer: peer))
                _ = try show(modelMessage("cup.stl", file: 124, peer: peer))
                waitForThePicture()
                XCTAssertEqual(Array(tile.shown.dropFirst(count)), [Data("solid 124".utf8)])

                let path = tile.path, colors = tile.colors
                XCTAssertEqual(tile.isDark, wasDark)
                telegramUpdateTheme(generateTheme(palette: wasDark ? dayClassicPalette : nightAccentPalette, cloudTheme: nil, bubbled: theme.bubbled, fontSize: 13, wallpaper: theme.wallpaper, liquidGlass: false), animated: false)
                let ink = try show(modelMessage("cup.stl", file: 124, peer: peer)).parameters.presentation.grayText
                XCTAssertEqual(tile.isDark, !wasDark)
                XCTAssertEqual(tile.colors, [ink.withAlphaComponent(0.1), ink].map { ChatLoomTextBubble.color($0) })
                XCTAssertNotEqual(tile.colors, colors)
                XCTAssertEqual(tile.path, path)

                interaction.update(animated: false) { $0.updatingHeader { $0.cachedData = CachedUserData().withUpdatedFlags(.copyProtectionEnabled) } }
                tile.openHandler?()
                XCTAssertEqual(tile.request?.canOpenExternally, false)
                XCTAssertTrue(tile.request?.saveAs == nil && tile.request?.showInFinder == nil)
                XCTAssertEqual(ModelTile.all.count, 1)
            }
        }
    }

    func testAClickOnTheTileLoadsAMissingFileOnceAndOpensALoadedOne() throws {
        let status = ValuePromise<EngineMediaResourceStatus>(.Remote(progress: 0))
        var loads = 0, opened = 0
        AppActions.register(.galleryOpen) { _, _ in opened += 1 }
        defer { AppActions.unregister(.galleryOpen) }
        let files = ModelFiles(status: status.get()) { loads += 1 }
        try cardContext { context, peer, interaction in
            try withModelChat(context, interaction, files) { show in
                _ = try show(modelMessage(file: 151, peer: peer))
                let tile = try XCTUnwrap(ModelTile.all.first)
                func click(_ value: EngineMediaResourceStatus, _ handler: (() -> Void)?) -> [Int] {
                    status.set(value)
                    let before = [loads, opened]
                    handler?()
                    return [loads - before[0], opened - before[1]]
                }
                XCTAssertEqual(click(.Remote(progress: 0), tile.fetchHandler), [1, 0])
                XCTAssertEqual(click(.Fetching(isActive: true, progress: 0.5), tile.fetchHandler), [0, 0])
                XCTAssertEqual(click(.Paused(progress: 0.5), tile.fetchHandler), [0, 0])
                XCTAssertEqual(click(.Local, tile.fetchHandler), [0, 1])
                XCTAssertEqual(click(.Local, tile.fallbackHandler), [0, 1])
                interaction.update(animated: false) { $0.withSelectionState() }
                XCTAssertEqual(click(.Local, tile.fallbackHandler), [0, 0])
            }
        }
    }

    func testEachRowOfAMessageShowsTheModelOfItsOwnFile() throws {
        try cardContext { context, peer, interaction in
            try withModelTiles(context) {
                let root = LoomView(document: Document(nodes: [Node(kind: .group)]), rendersInitially: false), rows = ChatLoomDrawnRows(textOffset: 0, options: .init(families: .all)), size = CGSize(width: 320, height: 240)
                let list = ChatLoomHistoryList(attaching: root, presentation: theme, owner: rows, context: nil)
                defer { withExtendedLifetime(list) {} }
                ChatLoomDrawnAudioLive.install(on: list, context: context)
                let live = try XCTUnwrap(ChatLoomDrawnAudioLive.live(for: rows)), names = ["ring.stl", "cup.stl"], owners = [NSObject(), NSObject()]
                let items = try names.enumerated().map { try modelRow(modelMessage($1, file: 131 + Int64($0), peer: peer), interaction) }
                let sources = items.enumerated().map { index, item in
                    live.modelSource(item.attachment, file: item.file, ink: item.parameters.presentation.grayText) + ":\(index + 3)"
                }
                rows.rowItem = { items[$0 - 3] }
                for (index, item) in items.enumerated() {
                    XCTAssertNil(rows.mediaControl(source: sources[index], size: size))
                    rows.begin(owners[index], key: index + 3, revision: 1, palette: 9, candidate: item.audioRow(width: 460, live: live).map { .audio($0) } ?? .hosted)
                }
                XCTAssertNil(rows.mediaControl(source: String(sources[0].dropLast()) + "4", size: size))
                for (index, name) in names.enumerated() {
                    let control = try XCTUnwrap(rows.mediaControl(source: sources[index], size: size) as? ChatLoomModelPreview)
                    XCTAssertEqual((control.preview as? ModelTile)?.fileName, name)
                    XCTAssertEqual(control.hitPolicy, .view)
                    interaction.update(animated: false) { $0.withSelectionState() }
                    XCTAssertEqual(control.hitPolicy, .none)
                    interaction.update(animated: false) { $0.withoutSelectionState() }
                    rows.end(owners[index])
                    XCTAssertNil(rows.mediaControl(source: sources[index], size: size))
                }
            }
        }
    }
}
