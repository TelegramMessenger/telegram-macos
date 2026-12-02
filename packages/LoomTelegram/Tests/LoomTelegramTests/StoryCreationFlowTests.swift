import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class StoryCreationFlowTests: XCTestCase {
    private enum Call: Equatable {
        case start
        case chooseFiles
        case choosePhotos
        case toggleCamera
        case setVideoMode(Bool)
        case switchCamera
        case toggleDualCamera
        case selectCollage(String)
        case editEditorCollage
        case cancelCollage
        case removeLastCollageTile
        case beginCollageTileEdit(Int)
        case toggleCollageClipPlayback
        case setCollageClipVolume(Double)
        case finishCollageTileEdit(Bool)
        case finishCollage
        case openDraft(String)
        case selectClip(Int)
        case togglePlayback
        case toggleMute
        case saveMedia
        case cropMedia
        case editTool(String)
        case setPeriod(Int)
        case toggleVideoNote
        case removeVideoNote
        case toggleDualInset
        case chooseSoundtrack
        case beginSoundtrackEdit
        case setSoundtrackVolume(Double)
        case moveSoundtrackToPlayhead
        case removeSoundtrack
        case finishSoundtrackEdit(Bool)
        case openAdjustments
        case selectAdjustmentSection(Int)
        case setAdjustment(String, Double)
        case selectTintBand(Int)
        case setTint(Int, Double)
        case setBlur(Int, Double)
        case selectCurveChannel(Int)
        case moveCurvePoint(Double, Double, Double, Double)
        case shutterPress(Bool)
        case shutterDrag(Double, Double)
        case shutterActivate
        case dragBlurGuide(Double, Double, Double, Double, Bool)
        case magnifyBlurGuide(Double)
        case rotateBlurGuide(Double)
        case stageDrag(Double, Double, Double, Double, Bool)
        case stagePress(Bool, Double, Double)
        case stageMagnify(Double, Bool, Double, Double, Bool)
        case stageRotate(Double, Bool, Double, Double, Bool)
        case stageScroll(Double, Double, String, Bool, Double, Double, Double)
        case stageDrop([String])
        case finishAdjustments(Bool)
        case continueToPrivacy(String)
        case dismissCaptionMentions
        case confirmSaveDraft(String)
        case saveDraft(String, Bool)
        case discardStory(Bool)
        case cancelPicker
        case cancelCanvas
        case cancelGesture
        case deselectVideoInset
        case canvasReturn
        case cleanup
        case menu(String, Int)
        case confirm(String)
        case done
        case pass
        case trimPointer(String, String, Double)
        case trimKey(String, String)
        case trimSelect(String)
    }

    private final class Harness {
        var calls: [Call] = []
        var menuItems: [LoomMenuItem] = []
        var pushState: ((Value) -> Void)?
        var lastSend: ((String, [Value]) -> Void)?
        var trimArgs: [String: [Value]] = [:]
    }

    private func trimRecord(id: String, args: [Value]) -> Value {
        let width = args.first?.asDouble ?? 300
        let height = args.count > 1 ? (args[1].asDouble ?? 48) : 48
        let playhead: Value = .record([
            "x": .double(11), "y": .double(0), "h": .double(height), "hidden": .bool(false),
            "moving": .bool(false), "hold": .double(0), "from": .double(11), "duration": .double(0), "run": .int(0),
        ])
        let thumbs: Value = .record(["count": .int(0), "width": .double(40), "generation": .int(1)])
        let fields: [String: Value] = [
            "w": .double(width), "h": .double(height), "stripY": .double(2), "stripH": .double(height - 4),
            "thumbs": thumbs, "frame": .bool(true), "frameX": .double(0), "frameW": .double(width),
            "framePath": .string(""), "color": .string("#ffffff"), "curtainLeftW": .double(11), "curtainRightX": .double(width - 11), "curtainRightW": .double(11),
            "gripLeftX": .double(4.5), "gripRightX": .double(width - 6.5), "gripY": .double(8),
            "handleLeftX": .double(-6), "handleRightX": .double(width - 18), "handleW": .double(24),
            "playhead": playhead, "collapsed": .bool(false), "enabled": .bool(true), "canTrim": .bool(true),
            "value": .double(0),
        ]
        return .record(fields)
    }

    private func defaultState(_ overrides: [String: Value] = [:]) -> Value {
        var record: [String: Value] = [
            "mode": .string("camera"),
            "viewWidth": .double(420),
            "viewHeight": .double(700),
            "busy": .bool(false),
            "showSpinner": .bool(false),
            "choosing": .bool(false),
            "closing": .bool(false),
            "confirmingClose": .bool(false),
            "savingDraft": .bool(false),
            "sharing": .bool(false),
            "hasCanvas": .bool(false),
            "hasSource": .bool(false),
            "isVideo": .bool(false),
            "isEditingCaption": .bool(false),
            "isPreviewTransitioning": .bool(false),
            "hasActiveGesture": .bool(false),
            "hasPicker": .bool(false),
            "videoInsetSelected": .bool(false),
            "needsDraftConfirmation": .bool(false),
            "hasNoteCamera": .bool(false),
            "hasCollageTiles": .bool(false),
            "isEditingCollageFromEditor": .bool(false),
            "cameraActive": .bool(false),
            "cameraReady": .bool(false),
            "requestingCamera": .bool(false),
            "cameraMessage": .string("Enable Camera or choose media"),
            "videoMode": .bool(false),
            "recording": .bool(false),
            "recordingLocked": .bool(false),
            "recordingHolding": .bool(false),
            "recordingClock": .string("00:00"),
            "recordingHint": .string(""),
            "recordingLockReady": .bool(false),
            "capturePending": .bool(false),
            "shutterEnabled": .bool(false),
            "shutterState": .string("photo"),
            "shutterProgress": .double(0),
            "shutterLabel": .string("Take Photo"),
            "canSwitchCamera": .bool(false),
            "flipEnabled": .bool(false),
            "canUseDualCamera": .bool(false),
            "dualEnabled": .bool(false),
            "dualReady": .bool(false),
            "dualTooltip": .string("Dual Camera"),
            "canChooseMedia": .bool(true),
            "canPhotosPicker": .bool(true),
            "drafts": .list([]),
            "hasCollage": .bool(false),
            "collageReady": .bool(false),
            "collageRowsKey": .string("2-2"),
            "collageTileCount": .int(0),
            "collageTotalCount": .int(0),
            "collageButtonVisible": .bool(true),
            "collageButtonEnabled": .bool(true),
            "collageButtonSelected": .bool(false),
            "collageIsEditorMode": .bool(false),
            "collageTooltip": .string("Collage"),
            "cameraHint": .string("Drop media to import"),
            "editingVideoTile": .bool(false),
            "editingAudibleTile": .bool(false),
            "collageTilePlaying": .bool(false),
            "collageTileVolume": .double(1),
            "collageTileVolumeLabel": .string("100%"),
            "canEdit": .bool(true),
            "isPlaying": .bool(false),
            "canPlay": .bool(false),
            "isMuted": .bool(false),
            "period": .int(24),
            "periodLabel": .string("24 hours"),
            "captionHeight": .double(37),
            "hasVideoNote": .bool(false),
            "isDualVideoNote": .bool(false),
            "dualInsetVisible": .bool(false),
            "noteRecording": .bool(false),
            "noteFinishing": .bool(false),
            "noteTimelineVisible": .bool(false),
            "noteTimelineSelected": .bool(false),
            "noteTimelineStartFrac": .double(0),
            "noteTimelineWidthFrac": .double(1),
            "hasSoundtrack": .bool(false),
            "editingSoundtrack": .bool(false),
            "soundtrackTitle": .string(""),
            "soundtrackVolume": .double(1),
            "linkSelected": .bool(false),
            "linkTooltip": .string("Link"),
            "clipIndex": .int(0),
            "clipCount": .int(0),
            "enhanceVisible": .bool(false),
            "enhanceLabel": .string(""),
            "adjustmentSection": .int(0),
            "adjustmentTools": .list([]),
            "tintBand": .int(0),
            "tintColor": .int(-1),
            "tintHex": .string("#ffffff"),
            "tintIntensity": .double(0.5),
            "tintSwatches": .list([]),
            "blurMode": .int(0),
            "blurIntensity": .double(0.5),
            "blurGuideVisible": .bool(false),
            "curveChannel": .int(0),
            "curvePoints": .list([.double(0), .double(0.25), .double(0.5), .double(0.75), .double(1)]),
            "curveColor": .string("#ffffff"),
            "blurGuide": .record(["rings": .list([]), "dotX": .double(0), "dotY": .double(0)]),
            "histogramRev": .int(0),
            "stageRev": .int(0),
        ]
        for (k, v) in overrides { record[k] = v }
        return .record(record)
    }

    private func makeRuntime() throws -> (LoomRuntime, Harness) {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let url = packages.appendingPathComponent("StoriesUI/Sources/StoriesUI/Loom/stories.creation.loom")
        let source = try String(contentsOf: url, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let h = Harness()

        libraries.implementSource("storyCreation.state") { _, _, update in
            h.pushState = update
            return { h.pushState = nil }
        }
        libraries.implementSource("videoTrim.state") { args, _, update in
            let id = args[0].text
            h.trimArgs[id] = Array(args.dropFirst())
            update(self.trimRecord(id: id, args: Array(args.dropFirst())))
            return {}
        }
        libraries.implementAction("videoTrim.pointer") { args, _ in h.calls.append(.trimPointer(args[0].text, args[1].text, args[2].asDouble ?? 0)) }
        libraries.implementAction("videoTrim.key") { args, _ in h.calls.append(.trimKey(args[0].text, args[1].text)) }
        libraries.implementAction("videoTrim.select") { args, _ in h.calls.append(.trimSelect(args[0].text)) }
        libraries.implementAction("storyCreation.start") { _, _ in h.calls.append(.start) }
        libraries.implementAction("storyCreation.chooseFiles") { _, _ in h.calls.append(.chooseFiles) }
        libraries.implementAction("storyCreation.choosePhotos") { _, _ in h.calls.append(.choosePhotos) }
        libraries.implementAction("storyCreation.toggleCamera") { _, _ in h.calls.append(.toggleCamera) }
        libraries.implementAction("storyCreation.setVideoMode") { args, _ in h.calls.append(.setVideoMode(args[0].isTruthy)) }
        libraries.implementAction("storyCreation.switchCamera") { _, _ in h.calls.append(.switchCamera) }
        libraries.implementAction("storyCreation.toggleDualCamera") { _, _ in h.calls.append(.toggleDualCamera) }
        libraries.implementAction("storyCreation.selectCollage") { args, _ in h.calls.append(.selectCollage(args[0].text)) }
        libraries.implementAction("storyCreation.editEditorCollage") { _, _ in h.calls.append(.editEditorCollage) }
        libraries.implementAction("storyCreation.cancelCollage") { _, _ in h.calls.append(.cancelCollage) }
        libraries.implementAction("storyCreation.removeLastCollageTile") { _, _ in h.calls.append(.removeLastCollageTile) }
        libraries.implementAction("storyCreation.beginCollageTileEdit") { args, _ in h.calls.append(.beginCollageTileEdit(args[0].asInt ?? -1)) }
        libraries.implementAction("storyCreation.toggleCollageClipPlayback") { _, _ in h.calls.append(.toggleCollageClipPlayback) }
        libraries.implementAction("storyCreation.setCollageClipVolume") { args, _ in h.calls.append(.setCollageClipVolume(args[0].asDouble ?? 0)) }
        libraries.implementAction("storyCreation.finishCollageTileEdit") { args, _ in h.calls.append(.finishCollageTileEdit(args[0].isTruthy)) }
        libraries.implementAction("storyCreation.finishCollage") { _, _ in h.calls.append(.finishCollage) }
        libraries.implementAction("storyCreation.openDraft") { args, _ in h.calls.append(.openDraft(args[0].text)) }
        libraries.implementAction("storyCreation.selectClip") { args, _ in h.calls.append(.selectClip(args[0].asInt ?? 0)) }
        libraries.implementAction("storyCreation.togglePlayback") { _, _ in h.calls.append(.togglePlayback) }
        libraries.implementAction("storyCreation.toggleMute") { _, _ in h.calls.append(.toggleMute) }
        libraries.implementAction("storyCreation.saveMedia") { _, _ in h.calls.append(.saveMedia) }
        libraries.implementAction("storyCreation.cropMedia") { _, _ in h.calls.append(.cropMedia) }
        libraries.implementAction("storyCreation.editTool") { args, _ in h.calls.append(.editTool(args[0].text)) }
        libraries.implementAction("storyCreation.setPeriod") { args, _ in h.calls.append(.setPeriod(args[0].asInt ?? 0)) }
        libraries.implementAction("storyCreation.toggleVideoNote") { _, _ in h.calls.append(.toggleVideoNote) }
        libraries.implementAction("storyCreation.removeVideoNote") { _, _ in h.calls.append(.removeVideoNote) }
        libraries.implementAction("storyCreation.toggleDualInset") { _, _ in h.calls.append(.toggleDualInset) }
        libraries.implementAction("storyCreation.chooseSoundtrack") { _, _ in h.calls.append(.chooseSoundtrack) }
        libraries.implementAction("storyCreation.beginSoundtrackEdit") { _, _ in h.calls.append(.beginSoundtrackEdit) }
        libraries.implementAction("storyCreation.setSoundtrackVolume") { args, _ in h.calls.append(.setSoundtrackVolume(args[0].asDouble ?? 0)) }
        libraries.implementAction("storyCreation.moveSoundtrackToPlayhead") { _, _ in h.calls.append(.moveSoundtrackToPlayhead) }
        libraries.implementAction("storyCreation.removeSoundtrack") { _, _ in h.calls.append(.removeSoundtrack) }
        libraries.implementAction("storyCreation.finishSoundtrackEdit") { args, _ in h.calls.append(.finishSoundtrackEdit(args[0].isTruthy)) }
        libraries.implementAction("storyCreation.openAdjustments") { _, _ in h.calls.append(.openAdjustments) }
        libraries.implementAction("storyCreation.selectAdjustmentSection") { args, _ in h.calls.append(.selectAdjustmentSection(args[0].asInt ?? 0)) }
        libraries.implementAction("storyCreation.setAdjustment") { args, _ in h.calls.append(.setAdjustment(args[0].text, args[1].asDouble ?? 0)) }
        libraries.implementAction("storyCreation.selectTintBand") { args, _ in h.calls.append(.selectTintBand(args[0].asInt ?? 0)) }
        libraries.implementAction("storyCreation.setTint") { args, _ in h.calls.append(.setTint(args[0].asInt ?? -1, args[1].asDouble ?? 0)) }
        libraries.implementAction("storyCreation.setBlur") { args, _ in h.calls.append(.setBlur(args[0].asInt ?? 0, args[1].asDouble ?? 0)) }
        libraries.implementAction("storyCreation.selectCurveChannel") { args, _ in h.calls.append(.selectCurveChannel(args[0].asInt ?? 0)) }
        libraries.implementAction("storyCreation.moveCurvePoint") { args, _ in
            h.calls.append(.moveCurvePoint(args[0].asDouble ?? 0, args[1].asDouble ?? 0, args[2].asDouble ?? 0, args[3].asDouble ?? 0))
        }
        libraries.implementAction("storyCreation.shutterPress") { args, _ in h.calls.append(.shutterPress(args[0].isTruthy)) }
        libraries.implementAction("storyCreation.shutterDrag") { args, _ in h.calls.append(.shutterDrag(args[0].asDouble ?? 0, args[1].asDouble ?? 0)) }
        libraries.implementAction("storyCreation.shutterActivate") { _, _ in h.calls.append(.shutterActivate) }
        libraries.implementAction("storyCreation.dragBlurGuide") { args, _ in
            h.calls.append(.dragBlurGuide(args[0].asDouble ?? 0, args[1].asDouble ?? 0, args[2].asDouble ?? 0, args[3].asDouble ?? 0, args[4].isTruthy))
        }
        libraries.implementAction("storyCreation.stageDrag") { args, _ in
            h.calls.append(.stageDrag(args[0].asDouble ?? 0, args[1].asDouble ?? 0, args[2].asDouble ?? 0, args[3].asDouble ?? 0, args[4].isTruthy))
        }
        libraries.implementAction("storyCreation.stagePress") { args, _ in h.calls.append(.stagePress(args[0].isTruthy, args[1].asDouble ?? 0, args[2].asDouble ?? 0)) }
        libraries.implementAction("storyCreation.stageMagnify") { args, _ in
            h.calls.append(.stageMagnify(args[0].asDouble ?? 0, args[1].isTruthy, args[2].asDouble ?? 0, args[3].asDouble ?? 0, args[4].isTruthy))
        }
        libraries.implementAction("storyCreation.stageRotate") { args, _ in
            h.calls.append(.stageRotate(args[0].asDouble ?? 0, args[1].isTruthy, args[2].asDouble ?? 0, args[3].asDouble ?? 0, args[4].isTruthy))
        }
        libraries.implementAction("storyCreation.stageScroll") { args, _ in
            h.calls.append(.stageScroll(args[0].asDouble ?? 0, args[1].asDouble ?? 0, args[2].text, args[3].isTruthy, args[4].asDouble ?? 0, args[5].asDouble ?? 0, args[6].asDouble ?? 0))
        }
        libraries.implementAction("storyCreation.stageDrop") { args, _ in
            if case let .list(items)? = args.first {
                h.calls.append(.stageDrop(items.map { $0.text }))
            }
        }
        libraries.implementAction("storyCreation.magnifyBlurGuide") { args, _ in h.calls.append(.magnifyBlurGuide(args[0].asDouble ?? 0)) }
        libraries.implementAction("storyCreation.rotateBlurGuide") { args, _ in h.calls.append(.rotateBlurGuide(args[0].asDouble ?? 0)) }
        libraries.implementAction("storyCreation.finishAdjustments") { args, _ in h.calls.append(.finishAdjustments(args[0].isTruthy)) }
        libraries.implementAction("storyCreation.continueToPrivacy") { args, call in
            h.lastSend = call.send
            h.calls.append(.continueToPrivacy(args[0].text))
        }
        libraries.implementAction("storyCreation.dismissCaptionMentions") { _, _ in h.calls.append(.dismissCaptionMentions) }
        libraries.implementAction("storyCreation.confirmSaveDraft") { args, call in
            h.lastSend = call.send
            h.calls.append(.confirmSaveDraft(args[0].text))
        }
        libraries.implementAction("storyCreation.saveDraft") { args, call in
            h.lastSend = call.send
            h.calls.append(.saveDraft(args[0].text, args[1].isTruthy))
        }
        libraries.implementAction("storyCreation.discardStory") { args, _ in h.calls.append(.discardStory(args[0].isTruthy)) }
        libraries.implementAction("storyCreation.cancelPicker") { _, _ in h.calls.append(.cancelPicker) }
        libraries.implementAction("storyCreation.cancelCanvas") { _, _ in h.calls.append(.cancelCanvas) }
        libraries.implementAction("storyCreation.cancelGesture") { _, _ in h.calls.append(.cancelGesture) }
        libraries.implementAction("storyCreation.deselectVideoInset") { _, _ in h.calls.append(.deselectVideoInset) }
        libraries.implementAction("storyCreation.canvasReturn") { _, _ in h.calls.append(.canvasReturn) }
        libraries.implementAction("storyCreation.cleanup") { _, _ in h.calls.append(.cleanup) }

        libraries.implementAction("ui.menu") { args, _ in
            h.menuItems = args.count > 1 ? LoomMenuItem.parse(args[1]) : []
            h.calls.append(.menu(args[0].text, h.menuItems.count))
        }
        libraries.implementAction("ui.confirm") { args, _ in h.calls.append(.confirm(args[0].text)) }
        libraries.implementAction("ui.done") { _, _ in h.calls.append(.done) }
        libraries.implementAction("ui.pass") { _, _ in h.calls.append(.pass) }

        let binary = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded()
        XCTAssertEqual(binary, try LoomScreenBuild.binary(at: url.deletingPathExtension().appendingPathExtension("loomb"), profile: .telegram))
        let document = try Document(data: binary)
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["size"], .string("fixed"))
        XCTAssertEqual(document.meta["header"], .bool(false))
        XCTAssertEqual(document.meta["border"], .bool(false))
        XCTAssertEqual(document.meta["analytics"], .string("stories.creation"))

        let environment = DefaultEnvironment(strings: [
            "Timer.Hours_other": "%d hours",
            "StoryCreationController.Rows_other": "%1$d Rows",
            "StoryCreationController.Columns_other": "%1$d Columns",
            "StoryCreationController.EditTile_other": "Edit Tile %1$d",
        ])
        let runtime = LoomRuntime(document: document, environment: environment, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, h)
    }

    private func push(_ h: Harness, _ runtime: LoomRuntime, _ overrides: [String: Value] = [:]) throws {
        try XCTUnwrap(h.pushState)(defaultState(overrides))
        _ = runtime.flush()
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        for child in root.children {
            if let hit = element(id, in: child) { return hit }
        }
        return nil
    }

    private func descendants(of root: Element) -> [Element] {
        var result: [Element] = []
        root.forEachDescendant { result.append($0) }
        return result
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let view = try XCTUnwrap(element(id, in: runtime.root), "missing element \(id)")
        runtime.perform(action: try XCTUnwrap(view.style.onTap, "no onTap on \(id)"), on: view)
    }

    private func change(_ id: String, to value: Value, in runtime: LoomRuntime) throws {
        let view = try XCTUnwrap(element(id, in: runtime.root), "missing element \(id)")
        runtime.perform(action: try XCTUnwrap(view.style.onChange, "no onChange on \(id)"), on: view, arguments: [value])
    }

    func testCameraAndMenusFlow() throws {
        let (runtime, h) = try makeRuntime()
        XCTAssertTrue(runtime.handle("appear"))
        XCTAssertEqual(h.calls, [.start])
        h.calls.removeAll()

        try push(h, runtime, [
            "cameraActive": .bool(false),
            "cameraReady": .bool(false),
            "canSwitchCamera": .bool(true),
            "flipEnabled": .bool(true),
            "canUseDualCamera": .bool(true),
            "dualEnabled": .bool(true),
            "drafts": .list([.record(["id": .string("draft-1"), "title": .string("Today")])]),
        ])

        try tap("enableCameraButton", in: runtime)
        try tap("flipButton", in: runtime)
        try tap("dualButton", in: runtime)
        try change("cameraMode", to: .int(0), in: runtime)
        try tap("galleryButton", in: runtime)
        XCTAssertTrue(runtime.handle("galleryMenu", [.string("files")]))
        XCTAssertTrue(runtime.handle("galleryMenu", [.string("photos")]))
        try tap("draftsButton", in: runtime)
        XCTAssertTrue(runtime.handle("draftsMenu", [.string("draft-1")]))
        try tap("collageButton", in: runtime)
        XCTAssertTrue(runtime.handle("collageMenu", [.string("2-2")]))

        XCTAssertEqual(h.calls, [
            .toggleCamera,
            .switchCamera,
            .toggleDualCamera,
            .setVideoMode(true),
            .menu("galleryMenu", 2),
            .chooseFiles,
            .choosePhotos,
            .menu("draftsMenu", 1),
            .openDraft("draft-1"),
            .menu("collageMenu", 10),
            .selectCollage("2-2"),
        ])
    }

    func testGalleryMenuShowsDisabledPhotosWhenUnavailable() throws {
        let (runtime, h) = try makeRuntime()
        try push(h, runtime, ["canPhotosPicker": .bool(false)])
        try tap("galleryButton", in: runtime)
        XCTAssertEqual(h.menuItems.map(\.reply), [.string("files"), .string("photos")])
        XCTAssertEqual(h.menuItems.map(\.enabled), [true, false])
        XCTAssertTrue(runtime.handle("galleryMenu", [.string("photos")]))
        XCTAssertTrue(runtime.handle("galleryMenu", [.string("files")]))
        XCTAssertEqual(h.calls, [.menu("galleryMenu", 2), .chooseFiles])

        h.calls.removeAll()
        try push(h, runtime, ["canPhotosPicker": .bool(true)])
        try tap("galleryButton", in: runtime)
        XCTAssertEqual(h.menuItems.map(\.enabled), [true, true])
        XCTAssertTrue(runtime.handle("galleryMenu", [.string("photos")]))
        XCTAssertEqual(h.calls, [.menu("galleryMenu", 2), .choosePhotos])
    }

    func testCollageAndTileEditFlows() throws {
        let (runtime, h) = try makeRuntime()
        try push(h, runtime, [
            "mode": .string("collage"),
            "hasCollage": .bool(true),
            "collageReady": .bool(true),
            "collageTileCount": .int(2),
            "collageTotalCount": .int(2),
            "hasCollageTiles": .bool(true),
        ])

        try tap("collageButton", in: runtime)
        XCTAssertTrue(runtime.handle("collageMenu", [.string("removeLast")]))
        XCTAssertTrue(runtime.handle("collageMenu", [.string("tile1")]))
        XCTAssertTrue(runtime.handle("collageMenu", [.string("cancel")]))
        try tap("collageContinue", in: runtime)
        XCTAssertTrue(runtime.handle("key", [.string("return")]))

        XCTAssertEqual(h.calls, [
            .menu("collageMenu", 4),
            .removeLastCollageTile,
            .beginCollageTileEdit(1),
            .cancelCollage,
            .finishCollage,
            .finishCollage,
        ])
        h.calls.removeAll()

        try push(h, runtime, [
            "mode": .string("collageEdit"),
            "hasCollage": .bool(true),
            "editingVideoTile": .bool(true),
            "editingAudibleTile": .bool(true),
            "collageTileVolume": .double(1.0),
        ])
        try tap("collageClipPlay", in: runtime)
        try change("collageClipVolume", to: .double(0.75), in: runtime)
        try tap("collageTrimDone", in: runtime)
        try tap("collageTrimCancel", in: runtime)
        XCTAssertTrue(runtime.handle("key", [.string("return")]))
        XCTAssertTrue(runtime.handle("close"))

        XCTAssertEqual(h.calls, [
            .toggleCollageClipPlayback,
            .setCollageClipVolume(0.75),
            .finishCollageTileEdit(true),
            .finishCollageTileEdit(false),
            .finishCollageTileEdit(true),
            .finishCollageTileEdit(false),
        ])
    }

    func testEditorToolsSoundtrackVideoNoteAndPrivacyFlows() throws {
        let (runtime, h) = try makeRuntime()
        try push(h, runtime, [
            "mode": .string("editor"),
            "hasSource": .bool(true),
            "isVideo": .bool(true),
            "canPlay": .bool(true),
            "clipIndex": .int(1),
            "clipCount": .int(3),
            "hasSoundtrack": .bool(true),
            "hasVideoNote": .bool(true),
            "noteTimelineVisible": .bool(true),
        ])

        try tap("playButton", in: runtime)
        try tap("muteButton", in: runtime)
        try tap("saveButton", in: runtime)
        try tap("batchPrev", in: runtime)
        try tap("batchNext", in: runtime)
        try tap("toolDraw", in: runtime)
        try tap("toolText", in: runtime)
        try tap("toolStickers", in: runtime)
        try tap("toolLink", in: runtime)
        try tap("toolAudio", in: runtime)
        XCTAssertTrue(runtime.handle("audioMenu", [.string("edit")]))
        XCTAssertTrue(runtime.handle("audioMenu", [.string("replace")]))
        XCTAssertTrue(runtime.handle("audioMenu", [.string("move")]))
        XCTAssertTrue(runtime.handle("audioMenu", [.string("remove")]))
        try tap("toolAdjustments", in: runtime)
        try tap("timerButton", in: runtime)
        XCTAssertTrue(runtime.handle("timerMenu", [.int(48)]))
        try tap("videoNoteButton", in: runtime)
        XCTAssertTrue(runtime.handle("confirmRemoveNote"))
        try tap("nextButton", in: runtime)
        XCTAssertTrue(runtime.handle("posted"))

        XCTAssertEqual(h.calls, [
            .togglePlayback,
            .toggleMute,
            .saveMedia,
            .selectClip(-1),
            .selectClip(1),
            .editTool("draw"),
            .editTool("text"),
            .editTool("stickers"),
            .editTool("link"),
            .menu("audioMenu", 4),
            .beginSoundtrackEdit,
            .chooseSoundtrack,
            .moveSoundtrackToPlayhead,
            .removeSoundtrack,
            .openAdjustments,
            .menu("timerMenu", 4),
            .setPeriod(48),
            .confirm("confirmRemoveNote"),
            .removeVideoNote,
            .continueToPrivacy("posted"),
            .cleanup,
            .done,
        ])
    }

    func testSoundtrackEditingAndDualInsetAndPhotoCropFlows() throws {
        let (runtime, h) = try makeRuntime()
        try push(h, runtime, [
            "mode": .string("editor"),
            "hasSource": .bool(true),
            "isVideo": .bool(false),
            "hasSoundtrack": .bool(true),
            "editingSoundtrack": .bool(true),
            "soundtrackTitle": .string("Track.mp3"),
            "soundtrackVolume": .double(0.8),
        ])

        try tap("cropButton", in: runtime)
        try change("audioVolume", to: .double(1.2), in: runtime)
        try tap("audioDone", in: runtime)
        try tap("audioCancel", in: runtime)
        XCTAssertTrue(runtime.handle("key", [.string("return")]))
        XCTAssertTrue(runtime.handle("close"))

        XCTAssertEqual(h.calls, [
            .cropMedia,
            .setSoundtrackVolume(1.2),
            .finishSoundtrackEdit(true),
            .finishSoundtrackEdit(false),
            .finishSoundtrackEdit(true),
            .finishSoundtrackEdit(false),
        ])
        h.calls.removeAll()

        try push(h, runtime, [
            "mode": .string("editor"),
            "hasSource": .bool(true),
            "isVideo": .bool(true),
            "hasVideoNote": .bool(true),
            "isDualVideoNote": .bool(true),
            "dualInsetVisible": .bool(true),
        ])
        try tap("videoNoteButton", in: runtime)
        XCTAssertTrue(runtime.handle("dualInsetMenu", [.string("toggle")]))
        XCTAssertEqual(h.calls, [.menu("dualInsetMenu", 1), .toggleDualInset])
    }

    func testAdjustmentsTabsAndControlsFlow() throws {
        let (runtime, h) = try makeRuntime()
        try push(h, runtime, [
            "mode": .string("adjustments"),
            "hasSource": .bool(true),
            "adjustmentSection": .int(0),
            "adjustmentTools": .list([
                .record(["id": .string("brightness"), "title": .string("Brightness"), "min": .double(-1), "value": .double(0.2), "formatted": .string("+0.20")]),
            ]),
        ])
        try change("adjust_brightness", to: .double(0.5), in: runtime)
        try change("adjustmentModes", to: .int(1), in: runtime)

        try push(h, runtime, [
            "mode": .string("adjustments"),
            "hasSource": .bool(true),
            "adjustmentSection": .int(1),
            "tintBand": .int(0),
            "tintColor": .int(0xff4d4d),
            "tintHex": .string("#ff4d4d"),
            "tintIntensity": .double(0.5),
            "tintSwatches": .list([
                .record(["index": .int(0), "rgb": .int(-1), "hex": .string("#1c1f22"), "name": .string("None"), "selected": .bool(false)]),
                .record(["index": .int(1), "rgb": .int(0xff4d4d), "hex": .string("#ff4d4d"), "name": .string("Red"), "selected": .bool(true)]),
            ]),
        ])
        try change("tintBands", to: .int(1), in: runtime)
        try tap("tintSwatch_1", in: runtime)
        try change("tintIntensity", to: .double(0.7), in: runtime)

        try push(h, runtime, [
            "mode": .string("adjustments"),
            "hasSource": .bool(true),
            "adjustmentSection": .int(2),
            "blurMode": .int(1),
            "blurIntensity": .double(0.5),
            "blurGuideVisible": .bool(true),
        ])
        XCTAssertNotNil(element("blurGuide", in: runtime.root))
        try tap("blurLinear", in: runtime)
        try change("blurIntensity", to: .double(0.9), in: runtime)

        try push(h, runtime, [
            "mode": .string("adjustments"),
            "hasSource": .bool(true),
            "adjustmentSection": .int(3),
            "curveChannel": .int(0),
        ])
        XCTAssertNotNil(element("curveEditor", in: runtime.root))
        try change("curveChannels", to: .int(2), in: runtime)
        try tap("adjustDone", in: runtime)
        try tap("adjustCancel", in: runtime)
        XCTAssertTrue(runtime.handle("key", [.string("return")]))
        XCTAssertTrue(runtime.handle("close"))

        XCTAssertEqual(h.calls, [
            .setAdjustment("brightness", 0.5),
            .selectAdjustmentSection(1),
            .selectTintBand(1),
            .setTint(0xff4d4d, 0.5),
            .setTint(0xff4d4d, 0.7),
            .setBlur(2, 0.5),
            .setBlur(1, 0.9),
            .selectCurveChannel(2),
            .finishAdjustments(true),
            .finishAdjustments(false),
            .finishAdjustments(true),
            .finishAdjustments(false),
        ])
    }

    func testCurveEditorDrawsTheStateCurveAndTapsMoveAPoint() throws {
        let (runtime, h) = try makeRuntime()
        try push(h, runtime, [
            "mode": .string("adjustments"),
            "hasSource": .bool(true),
            "adjustmentSection": .int(3),
            "curvePoints": .list([.double(0), .double(0.5), .double(0.5), .double(0.75), .double(1)]),
            "curveColor": .string("#ff453a"),
        ])
        let editor = try XCTUnwrap(element("curveEditor", in: runtime.root))
        let paths = descendants(of: editor).filter { !$0.style.pathData.isEmpty }
        XCTAssertEqual(paths.count, 2)
        XCTAssertEqual(descendants(of: editor).filter { $0.kind == .circle }.count, 5)
        let line = try XCTUnwrap(paths.last)
        XCTAssertTrue(line.style.pathData.hasPrefix("M0 0 L0 0 M7 "))
        XCTAssertNotNil(editor.style.onDrag)
        try tap("curveEditor", in: runtime)
        guard case .moveCurvePoint(_, _, let width, let height) = try XCTUnwrap(h.calls.last) else {
            return XCTFail("expected moveCurvePoint")
        }
        XCTAssertEqual(width, Double(editor.style.width ?? 0), accuracy: 0.01)
        XCTAssertEqual(height, Double(editor.style.height ?? 0), accuracy: 0.01)
    }

    func testShutterIsDrawnAndReportsPressDragAndRelease() throws {
        let (runtime, h) = try makeRuntime()
        try push(h, runtime, ["mode": .string("camera"), "shutterEnabled": .bool(true)])
        let shutter = try XCTUnwrap(element("shutter", in: runtime.root))
        XCTAssertNotNil(shutter.style.onPress)
        XCTAssertNotNil(shutter.style.onDrag)
        XCTAssertNotNil(shutter.style.onAccessibilityPress)
        XCTAssertNil(shutter.style.onTap)
        XCTAssertTrue(descendants(of: shutter).allSatisfy { $0.kind != .media })
        XCTAssertEqual(descendants(of: shutter).filter { !$0.style.pathData.isEmpty }.count, 1)

        runtime.perform(action: try XCTUnwrap(shutter.style.onPress), on: shutter, arguments: [.bool(true), .double(10), .double(10)])
        runtime.perform(action: try XCTUnwrap(shutter.style.onDrag), on: shutter, arguments: [.double(-40), .double(-12), .bool(false), .double(10), .double(10)])
        runtime.perform(action: try XCTUnwrap(shutter.style.onPress), on: shutter, arguments: [.bool(false), .double(0), .double(0)])
        runtime.perform(action: try XCTUnwrap(shutter.style.onDrag), on: shutter, arguments: [.double(-40), .double(-12), .bool(true), .double(10), .double(10)])
        runtime.perform(action: try XCTUnwrap(shutter.style.onAccessibilityPress), on: shutter)
        XCTAssertEqual(h.calls, [.shutterPress(true), .shutterDrag(-40, 12), .shutterPress(false), .shutterActivate])

        try push(h, runtime, [
            "mode": .string("camera"),
            "shutterEnabled": .bool(true),
            "shutterState": .string("holding"),
            "shutterProgress": .double(0.4),
            "recording": .bool(true),
            "recordingHolding": .bool(true),
        ])
        let holding = try XCTUnwrap(element("shutter", in: runtime.root))
        XCTAssertEqual(descendants(of: holding).filter { !$0.style.pathData.isEmpty }.count, 2)
    }

    func testShutterRingAndHoldingArcAreCenteredOnTheShutter() throws {
        let (runtime, h) = try makeRuntime()
        try push(h, runtime, ["mode": .string("camera"), "shutterEnabled": .bool(true)])
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 420, height: 700))
        let shutter = try XCTUnwrap(element("shutter", in: runtime.root))
        XCTAssertEqual(shutter.frame.size, CGSize(width: 68, height: 68))
        let ring = try XCTUnwrap(descendants(of: shutter).first { !$0.style.pathData.isEmpty })
        XCTAssertEqual(ring.frame.size, CGSize(width: 95, height: 95))
        XCTAssertEqual(frameInRoot(ring).midX, frameInRoot(shutter).midX, accuracy: 0.01)
        XCTAssertEqual(frameInRoot(ring).midY, frameInRoot(shutter).midY, accuracy: 0.01)

        try push(h, runtime, [
            "mode": .string("camera"),
            "shutterEnabled": .bool(true),
            "shutterState": .string("holding"),
            "shutterProgress": .double(0.4),
            "recording": .bool(true),
            "recordingHolding": .bool(true),
        ])
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 420, height: 700))
        let holding = try XCTUnwrap(element("shutter", in: runtime.root))
        XCTAssertEqual(holding.frame.size, CGSize(width: 68, height: 68))
        let paths = descendants(of: holding).filter { !$0.style.pathData.isEmpty }
        XCTAssertEqual(paths.map { $0.frame.width }, [95, 92])
        for path in paths {
            XCTAssertEqual(frameInRoot(path).midX, frameInRoot(holding).midX, accuracy: 0.01)
            XCTAssertEqual(frameInRoot(path).midY, frameInRoot(holding).midY, accuracy: 0.01)
        }
    }

    private func frameInRoot(_ element: Element) -> CGRect {
        guard let parent = element.layoutParent else { return element.frame }
        let origin = frameInRoot(parent).origin
        return element.frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    func testBlurGuideIsDrawnFromTheStateRingsAndForwardsGestures() throws {
        let (runtime, h) = try makeRuntime()
        let ring: Value = .record([
            "index": .int(0),
            "path": .string("M0 0 L0 0 M10 10 L90 90 M100 100"),
            "x": .double(20), "y": .double(30), "width": .double(100), "height": .double(100),
        ])
        try push(h, runtime, [
            "mode": .string("adjustments"),
            "hasSource": .bool(true),
            "adjustmentSection": .int(2),
            "blurGuideVisible": .bool(true),
            "blurGuide": .record(["rings": .list([ring]), "dotX": .double(50), "dotY": .double(60)]),
        ])
        let guide = try XCTUnwrap(element("blurGuide", in: runtime.root))
        XCTAssertEqual(descendants(of: guide).filter { !$0.style.pathData.isEmpty }.count, 1)
        XCTAssertEqual(descendants(of: guide).filter { $0.kind == .circle }.count, 1)
        let hit = try XCTUnwrap(element("blurGuideHit", in: runtime.root))
        XCTAssertNotNil(hit.style.onDrag)
        XCTAssertNotNil(hit.style.onMagnify)
        XCTAssertNotNil(hit.style.onRotate)
        runtime.perform(action: try XCTUnwrap(hit.style.onDrag), on: hit, arguments: [.double(5), .double(6), .bool(false), .double(10), .double(20)])
        runtime.perform(action: try XCTUnwrap(hit.style.onMagnify), on: hit, arguments: [.double(0.25), .bool(false)])
        runtime.perform(action: try XCTUnwrap(hit.style.onRotate), on: hit, arguments: [.double(-3), .bool(true)])
        XCTAssertEqual(h.calls, [.dragBlurGuide(10, 20, 5, 6, false), .magnifyBlurGuide(0.25), .rotateBlurGuide(-3)])
    }

    func testStageGesturesAreOneFullViewHandlerElementThatForwardsEveryGesture() throws {
        let (runtime, h) = try makeRuntime()
        try push(h, runtime, ["mode": .string("editor"), "hasSource": .bool(true)])
        let stage = try XCTUnwrap(element("stageGestures", in: runtime.root))
        XCTAssertNil(element("gestures", in: runtime.root))
        XCTAssertTrue(descendants(of: runtime.root).allSatisfy { !($0.kind == .media && $0.style.image == "storyCreation:gestures") })
        XCTAssertEqual(stage.style.width, 420)
        XCTAssertLessThan(try XCTUnwrap(stage.style.height), 700)
        XCTAssertNotNil(stage.style.onDrag)
        XCTAssertNotNil(stage.style.onPress)
        XCTAssertNil(stage.style.onTap)
        XCTAssertNotNil(stage.style.onMagnify)
        XCTAssertNotNil(stage.style.onRotate)
        XCTAssertNotNil(stage.style.onScroll)
        XCTAssertTrue(stage.style.yieldsToControls)
        XCTAssertTrue(stage.style.declinesFocus)
        XCTAssertNil(stage.style.onDrop)

        runtime.perform(action: try XCTUnwrap(stage.style.onDrag), on: stage, arguments: [.double(7), .double(8), .bool(false), .double(1), .double(2)])
        runtime.perform(action: try XCTUnwrap(stage.style.onPress), on: stage, arguments: [.bool(false), .double(3), .double(4)])
        runtime.perform(action: try XCTUnwrap(stage.style.onMagnify), on: stage, arguments: [.double(0.5), .bool(false), .double(5), .double(6), .bool(false)])
        runtime.perform(action: try XCTUnwrap(stage.style.onRotate), on: stage, arguments: [.double(-2), .bool(true), .double(9), .double(10), .bool(true)])
        runtime.perform(action: try XCTUnwrap(stage.style.onScroll), on: stage, arguments: [.double(1), .double(-20), .string("changed"), .bool(false), .double(30), .double(40), .double(12.5), .bool(true), .list([])])
        XCTAssertEqual(h.calls, [
            .stageDrag(1, 2, 7, 8, false),
            .stagePress(false, 3, 4),
            .stageMagnify(0.5, false, 5, 6, false),
            .stageRotate(-2, true, 9, 10, true),
            .stageScroll(1, -20, "changed", false, 30, 40, 12.5),
        ])
    }

    func testFileDropCoversTheWholeWindowInEveryModeWithNoOtherHandlers() throws {
        let (runtime, h) = try makeRuntime()
        for mode in ["camera", "editor", "adjustments"] {
            try push(h, runtime, ["mode": .string(mode), "hasSource": .bool(mode != "camera")])
            let drop = try XCTUnwrap(element("stageDrop", in: runtime.root), mode)
            XCTAssertEqual(drop.style.width, 420, mode)
            XCTAssertEqual(drop.style.height, 700, mode)
            XCTAssertNotNil(drop.style.onDrop, mode)
            XCTAssertNil(drop.style.onDrag, mode)
            XCTAssertNil(drop.style.onPress, mode)
            XCTAssertNil(drop.style.onTap, mode)
            XCTAssertNil(drop.style.onScroll, mode)
        }
        h.calls.removeAll()
        let drop = try XCTUnwrap(element("stageDrop", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(drop.style.onDrop), on: drop, arguments: [.list([]), .list([.string("/tmp/a.jpg"), .string("/tmp/b.mov")]), .string(""), .string("")])
        XCTAssertEqual(h.calls, [.stageDrop(["/tmp/a.jpg", "/tmp/b.mov"])])
    }

    func testStageGestureHandlerStopsAboveTheAdjustmentsPanel() throws {
        let (runtime, h) = try makeRuntime()
        func surfaceHeight(_ mode: String) throws -> CGFloat {
            try push(h, runtime, ["mode": .string(mode), "hasSource": .bool(mode != "camera")])
            return try XCTUnwrap(try XCTUnwrap(element("stageGestures", in: runtime.root), mode).style.height, mode)
        }
        let editor = try surfaceHeight("editor")
        let adjusting = try surfaceHeight("adjustments")
        let camera = try surfaceHeight("camera")
        XCTAssertEqual(editor, 638, accuracy: 0.01)
        XCTAssertEqual(adjusting, 507, accuracy: 0.01)
        XCTAssertLessThan(adjusting, editor)
        XCTAssertEqual(camera, 700, accuracy: 0.01)
    }

    func testCloseEscapeDraftConfirmationAndKeyPassFlows() throws {
        let (runtime, h) = try makeRuntime()

        try push(h, runtime, ["mode": .string("camera")])
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertEqual(h.calls, [.cleanup, .done])
        h.calls.removeAll()

        try push(h, runtime, ["mode": .string("camera"), "hasPicker": .bool(true)])
        XCTAssertTrue(runtime.handle("close"))
        try push(h, runtime, ["mode": .string("editor"), "hasActiveGesture": .bool(true)])
        XCTAssertTrue(runtime.handle("close"))
        try push(h, runtime, ["mode": .string("editor"), "hasCanvas": .bool(true)])
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertTrue(runtime.handle("key", [.string("return")]))
        try push(h, runtime, ["mode": .string("editor"), "videoInsetSelected": .bool(true)])
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertEqual(h.calls, [.cancelPicker, .cancelGesture, .cancelCanvas, .canvasReturn, .deselectVideoInset])
        h.calls.removeAll()

        try push(h, runtime, ["mode": .string("editor"), "hasSource": .bool(true), "needsDraftConfirmation": .bool(true)])
        try tap("closeButton", in: runtime)
        XCTAssertTrue(runtime.handle("draftChoice", [.string("save")]))
        XCTAssertTrue(runtime.handle("draftChoice", [.string("discard")]))
        XCTAssertTrue(runtime.handle("key", [.string("delete")]))
        try push(h, runtime, ["mode": .string("editor"), "hasSource": .bool(true), "isEditingCaption": .bool(true)])
        XCTAssertTrue(runtime.handle("key", [.string("return")]))

        XCTAssertEqual(h.calls, [
            .confirmSaveDraft("draftChoice"),
            .saveDraft("draftSaved", false),
            .discardStory(false),
            .pass,
            .pass,
        ])
        h.calls.removeAll()

        try push(h, runtime, ["mode": .string("camera"), "recording": .bool(true)])
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertTrue(runtime.handle("confirmDiscard"))
        XCTAssertEqual(h.calls, [.confirm("confirmDiscard"), .cleanup, .done])
    }

    func testBackdropDismissesUneditedImportWhileBackAndEscapeReturnToCamera() throws {
        let (runtime, h) = try makeRuntime()
        let imported: [String: Value] = ["mode": .string("editor"), "hasSource": .bool(true)]

        try push(h, runtime, imported)
        XCTAssertTrue(runtime.handle("backdropClick"))
        XCTAssertEqual(h.calls, [.dismissCaptionMentions, .discardStory(true), .cleanup, .done])
        h.calls.removeAll()

        try push(h, runtime, imported)
        try tap("closeButton", in: runtime)
        XCTAssertEqual(h.calls, [.discardStory(false)])
        h.calls.removeAll()

        try push(h, runtime, imported)
        XCTAssertTrue(runtime.handle("key", [.string("escape")]))
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertEqual(h.calls, [.pass, .discardStory(false)])
    }

    func testBackdropRetainsDismissalThroughDraftChoices() throws {
        let (runtime, h) = try makeRuntime()
        let edited: [String: Value] = [
            "mode": .string("editor"),
            "hasSource": .bool(true),
            "needsDraftConfirmation": .bool(true)
        ]

        try push(h, runtime, edited)
        XCTAssertTrue(runtime.handle("backdropClick"))
        XCTAssertTrue(runtime.handle("draftChoice", [.string("cancel")]))
        XCTAssertEqual(h.calls, [.dismissCaptionMentions, .confirmSaveDraft("draftChoice")])
        h.calls.removeAll()

        XCTAssertTrue(runtime.handle("backdropClick"))
        XCTAssertTrue(runtime.handle("draftChoice", [.string("save")]))
        XCTAssertTrue(runtime.handle("draftSaved", [.bool(false), .bool(true)]))
        XCTAssertEqual(h.calls, [.dismissCaptionMentions, .confirmSaveDraft("draftChoice"), .saveDraft("draftSaved", true)])
        h.calls.removeAll()

        XCTAssertTrue(runtime.handle("backdropClick"))
        XCTAssertTrue(runtime.handle("draftChoice", [.string("save")]))
        XCTAssertTrue(runtime.handle("draftSaved", [.bool(true), .bool(true)]))
        XCTAssertEqual(h.calls, [.dismissCaptionMentions, .confirmSaveDraft("draftChoice"), .saveDraft("draftSaved", true), .cleanup, .done])
        h.calls.removeAll()

        try push(h, runtime, edited)
        XCTAssertTrue(runtime.handle("backdropClick"))
        XCTAssertTrue(runtime.handle("draftChoice", [.string("discard")]))
        XCTAssertEqual(h.calls, [.dismissCaptionMentions, .confirmSaveDraft("draftChoice"), .discardStory(true), .cleanup, .done])
    }

    func testBackdropGivesCanvasPriorityAndDoesNotFollowEscapeSubmodeOrder() throws {
        let (runtime, h) = try makeRuntime()
        try push(h, runtime, [
            "mode": .string("editor"),
            "hasSource": .bool(true),
            "hasActiveGesture": .bool(true),
            "hasCanvas": .bool(true)
        ])

        XCTAssertTrue(runtime.handle("backdropClick"))
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertEqual(h.calls, [.cancelCanvas, .cancelGesture])
        h.calls.removeAll()

        try push(h, runtime, ["hasSource": .bool(true), "choosing": .bool(true)])
        XCTAssertTrue(runtime.handle("backdropClick"))
        XCTAssertEqual(h.calls, [])
    }

    private let editorWithNote: [String: Value] = [
        "mode": .string("editor"),
        "hasSource": .bool(true),
        "isVideo": .bool(true),
        "canPlay": .bool(true),
        "hasVideoNote": .bool(true),
        "noteTimelineVisible": .bool(true),
    ]

    private func merged(_ base: [String: Value], _ extra: [String: Value]) -> [String: Value] {
        return base.merging(extra) { _, new in new }
    }

    func testEditorTimelinesAreDrawnFromTheirSourcesAndSizedByTheDocument() throws {
        let (runtime, h) = try makeRuntime()
        try push(h, runtime, editorWithNote)
        XCTAssertNotNil(element("timeline", in: runtime.root))
        XCTAssertNotNil(element("noteTimeline", in: runtime.root))
        XCTAssertNil(element("audioTimeline", in: runtime.root))
        XCTAssertNil(element("collageTimeline", in: runtime.root))
        let main = try XCTUnwrap(h.trimArgs["timeline"])
        XCTAssertEqual(try XCTUnwrap(main[0].asDouble), 329.25, accuracy: 0.001)
        XCTAssertEqual(main[1].asDouble, 48)
        XCTAssertEqual(main[2].asList?.compactMap { $0.asDouble }, [0, -26, 329.25, 28])
        let note = try XCTUnwrap(h.trimArgs["noteTimeline"])
        XCTAssertEqual(try XCTUnwrap(note[0].asDouble), 329.25, accuracy: 0.001)
        XCTAssertEqual(note[1].asDouble, 28)
        XCTAssertTrue(note[2].isNull)
        XCTAssertEqual(h.trimArgs["audioTimeline"]?[1].asDouble, 48)

        try push(h, runtime, merged(editorWithNote, ["hasSoundtrack": .bool(true)]))
        XCTAssertNotNil(element("audioTimeline", in: runtime.root))
    }

    func testSelectingTheNoteTrackSwapsTheCollapsedTrackAndTheSpannedNeighbour() throws {
        let (runtime, h) = try makeRuntime()
        try push(h, runtime, merged(editorWithNote, ["noteTimelineSelected": .bool(true)]))
        let main = try XCTUnwrap(h.trimArgs["timeline"])
        XCTAssertEqual(main[1].asDouble, 28)
        XCTAssertTrue(main[2].isNull)
        let note = try XCTUnwrap(h.trimArgs["noteTimeline"])
        XCTAssertEqual(try XCTUnwrap(note[0].asDouble), 329.25, accuracy: 0.001)
        XCTAssertEqual(note[1].asDouble, 48)
        XCTAssertEqual(note[2].asList?.compactMap { $0.asDouble }, [0, 46, 329.25, 28])
    }

    func testTheNoteTrackIsNarrowedAndShiftedByItsTiming() throws {
        let (runtime, h) = try makeRuntime()
        try push(h, runtime, merged(editorWithNote, ["noteTimelineStartFrac": .double(0.5), "noteTimelineWidthFrac": .double(0.25)]))
        let note = try XCTUnwrap(h.trimArgs["noteTimeline"])
        XCTAssertEqual(try XCTUnwrap(note[0].asDouble), 97.3125, accuracy: 0.001)
        let main = try XCTUnwrap(h.trimArgs["timeline"])
        XCTAssertEqual(try XCTUnwrap(main[2].asList?[0].asDouble), 154.625, accuracy: 0.001)
    }

    func testCollageClipTimelineIsDrawnOnlyWhileEditingAVideoTile() throws {
        let (runtime, h) = try makeRuntime()
        try push(h, runtime, ["mode": .string("collageEdit"), "hasCollage": .bool(true), "editingVideoTile": .bool(false)])
        XCTAssertNil(element("collageTimeline", in: runtime.root))
        try push(h, runtime, ["mode": .string("collageEdit"), "hasCollage": .bool(true), "editingVideoTile": .bool(true)])
        XCTAssertNotNil(element("collageTimeline", in: runtime.root))
        let collage = try XCTUnwrap(h.trimArgs["collageTimeline"])
        XCTAssertEqual(try XCTUnwrap(collage[0].asDouble), 248.25, accuracy: 0.001)
        XCTAssertEqual(collage[1].asDouble, 48)
    }

    func testTimelinePointerSelectAndKeyEventsReachTheLibrary() throws {
        let (runtime, h) = try makeRuntime()
        try push(h, runtime, editorWithNote)
        XCTAssertTrue(runtime.handle("trimPointer", [.string("noteTimeline"), .string("press"), .double(40)]))
        XCTAssertTrue(runtime.handle("trimPointer", [.string("noteTimeline"), .string("drag"), .double(12)]))
        XCTAssertTrue(runtime.handle("trimPointer", [.string("noteTimeline"), .string("release"), .double(52)]))
        XCTAssertTrue(runtime.handle("trimSelect", [.string("noteTimeline")]))
        XCTAssertTrue(runtime.handle("trimKey", [.string("noteTimeline"), .string("right")]))
        XCTAssertEqual(h.calls, [
            .trimPointer("noteTimeline", "press", 40),
            .trimPointer("noteTimeline", "drag", 12),
            .trimPointer("noteTimeline", "release", 52),
            .trimSelect("noteTimeline"),
            .trimKey("noteTimeline", "right"),
        ])
    }

    func testArrowKeysStepTheClickedTimelineAndReturnStaysWithTheScreen() throws {
        let (runtime, h) = try makeRuntime()
        try push(h, runtime, editorWithNote)
        XCTAssertTrue(runtime.handle("key", [.string("left")]))
        XCTAssertEqual(h.calls, [.pass])
        h.calls.removeAll()

        XCTAssertTrue(runtime.handle("trimPointer", [.string("timeline"), .string("press"), .double(100)]))
        XCTAssertTrue(runtime.handle("key", [.string("right")]))
        XCTAssertTrue(runtime.handle("key", [.string("left")]))
        XCTAssertTrue(runtime.handle("key", [.string("return")]))
        XCTAssertEqual(h.calls, [
            .trimPointer("timeline", "press", 100),
            .trimKey("timeline", "right"),
            .trimKey("timeline", "left"),
            .continueToPrivacy("posted"),
        ])
        h.calls.removeAll()

        try push(h, runtime, merged(editorWithNote, ["noteTimelineSelected": .bool(true)]))
        XCTAssertTrue(runtime.handle("key", [.string("return")]))
        XCTAssertTrue(runtime.handle("key", [.string("space")]))
        XCTAssertEqual(h.calls, [.continueToPrivacy("posted"), .pass])
    }

    func testTimelineKeysStopWhenTheEditorIsLeft() throws {
        let (runtime, h) = try makeRuntime()
        try push(h, runtime, editorWithNote)
        XCTAssertTrue(runtime.handle("trimPointer", [.string("timeline"), .string("press"), .double(100)]))
        h.calls.removeAll()
        try push(h, runtime, ["mode": .string("camera")])
        XCTAssertTrue(runtime.handle("key", [.string("left")]))
        XCTAssertEqual(h.calls, [.pass])
    }

    func testPressingACollapsedTrackDoesNotTakeKeyFocus() throws {
        let (runtime, h) = try makeRuntime()
        try push(h, runtime, editorWithNote)
        XCTAssertTrue(runtime.handle("trimPointer", [.string("noteTimeline"), .string("press"), .double(20)]))
        XCTAssertTrue(runtime.handle("key", [.string("left")]))
        XCTAssertEqual(h.calls, [.trimPointer("noteTimeline", "press", 20), .pass])
    }

    func testKeysIgnoreAFocusedTimelineThatIsNotShown() throws {
        let (runtime, h) = try makeRuntime()
        try push(h, runtime, editorWithNote)
        XCTAssertTrue(runtime.handle("trimPointer", [.string("audioTimeline"), .string("press"), .double(20)]))
        XCTAssertTrue(runtime.handle("key", [.string("left")]))
        XCTAssertEqual(h.calls, [.trimPointer("audioTimeline", "press", 20), .pass])
        h.calls.removeAll()
        try push(h, runtime, merged(editorWithNote, ["hasSoundtrack": .bool(true)]))
        XCTAssertTrue(runtime.handle("key", [.string("left")]))
        XCTAssertEqual(h.calls, [.trimKey("audioTimeline", "left")])
    }

    func testKeysStopWhileTheCaptionIsEdited() throws {
        let (runtime, h) = try makeRuntime()
        try push(h, runtime, editorWithNote)
        XCTAssertTrue(runtime.handle("trimPointer", [.string("timeline"), .string("press"), .double(20)]))
        h.calls.removeAll()
        try push(h, runtime, merged(editorWithNote, ["isEditingCaption": .bool(true)]))
        XCTAssertTrue(runtime.handle("key", [.string("left")]))
        XCTAssertEqual(h.calls, [.pass])
    }
}
