import AlertsUI
import AppKit
import AVFoundation
import ChatUI
import ColorPalette
import FilePanels
import HiddenChats
import InputDataUI
import InputTextView
import InputView
import LocalAnimations
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaUtils
import TelegramTheme
import TGUIKit

#if DEBUG || LOOM_BENCH
struct StoryCreationLabSnapshot {
    var mode: String
    var previewImage: CGImage?
    var cameraMessage: String = L.storyCreationController.enableCameraOrChooseMedia
    var period: Int = 24
    var caption: String = ""
    var adjustmentSection: Int = 0
    var colors: StoryCreationColorSettings = .init()
    var enhance: CGFloat = 0
}
#endif

enum StoryCreationLoomLibrary {
    struct Bundle {
        let libraries: LoomLibraries
        let media: LoomNativeControlFactory
        let layers: LoomHostedLayerFactory
        let images: LoomImageSource
        let resizeViewport: (CGSize) -> Void
    }

    static func make(context: (any AccountContextProtocol)?, initialSize: CGSize = CGSize(width: 420, height: 700)) -> Bundle {
        return make(session: StoryCreationSession(context: context, initialSize: initialSize))
    }

    #if DEBUG || LOOM_BENCH
    static func make(context: (any AccountContextProtocol)?, initialSize: CGSize = CGSize(width: 420, height: 700), lab: StoryCreationLabSnapshot?) -> Bundle {
        guard let lab else { return make(context: context, initialSize: initialSize) }
        return make(session: StoryCreationSession(context: context, initialSize: initialSize, lab: lab))
    }
    #endif

    private static func make(session: StoryCreationSession) -> Bundle {
        let libraries = LoomLibraries([LoomTelegramLibraries.storyCreation, LoomTelegramLibraries.videoTrim])
        session.trimBinding.install(on: libraries)

        libraries.implementSource("storyCreation.state") { _, call, update in
            session.attachOrigin(call.origin)
            return session.subscribe(update)
        }
        libraries.implementAction("storyCreation.start") { _, call in
            session.attachOrigin(call.origin)
            session.start()
        }
        libraries.implementAction("storyCreation.chooseFiles") { _, call in
            session.attachOrigin(call.origin)
            session.browseStoryFiles()
        }
        libraries.implementAction("storyCreation.choosePhotos") { _, call in
            session.attachOrigin(call.origin)
            session.browsePhotoLibraryIfAvailable()
        }
        libraries.implementAction("storyCreation.shutterPress") { args, call in
            session.attachOrigin(call.origin)
            session.setShutterPressed(args.first?.isTruthy == true)
        }
        libraries.implementAction("storyCreation.shutterDrag") { args, call in
            session.attachOrigin(call.origin)
            if args.count > 1, let dx = args[0].asDouble, let up = args[1].asDouble {
                session.dragShutterControl(dx: CGFloat(dx), up: CGFloat(up))
            }
        }
        libraries.implementAction("storyCreation.shutterActivate") { _, call in
            session.attachOrigin(call.origin)
            session.activateShutter()
        }
        libraries.implementAction("storyCreation.toggleCamera") { _, call in
            session.attachOrigin(call.origin)
            session.toggleCamera()
        }
        libraries.implementAction("storyCreation.setVideoMode") { args, call in
            session.attachOrigin(call.origin)
            session.setVideoMode(args.first?.isTruthy == true)
        }
        libraries.implementAction("storyCreation.switchCamera") { _, call in
            session.attachOrigin(call.origin)
            session.switchCamera()
        }
        libraries.implementAction("storyCreation.toggleDualCamera") { _, call in
            session.attachOrigin(call.origin)
            session.toggleDualCamera()
        }
        libraries.implementAction("storyCreation.selectCollage") { args, call in
            session.attachOrigin(call.origin)
            if let key = args.first?.asString {
                session.selectCollage(rowsKey: key)
            }
        }
        libraries.implementAction("storyCreation.editEditorCollage") { _, call in
            session.attachOrigin(call.origin)
            session.editEditorCollage()
        }
        libraries.implementAction("storyCreation.cancelCollage") { _, call in
            session.attachOrigin(call.origin)
            session.cancelCollage()
        }
        libraries.implementAction("storyCreation.removeLastCollageTile") { _, call in
            session.attachOrigin(call.origin)
            session.removeLastCollageTile()
        }
        libraries.implementAction("storyCreation.beginCollageTileEdit") { args, call in
            session.attachOrigin(call.origin)
            if let idx = args.first?.asInt {
                session.beginCollageTileEdit(at: idx)
            }
        }
        libraries.implementAction("storyCreation.toggleCollageClipPlayback") { _, call in
            session.attachOrigin(call.origin)
            session.toggleCollageClipPlayback()
        }
        libraries.implementAction("storyCreation.setCollageClipVolume") { args, call in
            session.attachOrigin(call.origin)
            if let v = args.first?.asDouble {
                session.setCollageClipVolume(Float(v))
            }
        }
        libraries.implementAction("storyCreation.finishCollageTileEdit") { args, call in
            session.attachOrigin(call.origin)
            session.finishCollageTileEdit(apply: args.first?.isTruthy == true)
        }
        libraries.implementAction("storyCreation.finishCollage") { _, call in
            session.attachOrigin(call.origin)
            session.finishCollage()
        }
        libraries.implementAction("storyCreation.openDraft") { args, call in
            session.attachOrigin(call.origin)
            if let id = args.first?.asString {
                session.openDraft(id: id)
            }
        }
        libraries.implementAction("storyCreation.selectClip") { args, call in
            session.attachOrigin(call.origin)
            if let delta = args.first?.asInt {
                session.selectClip(delta: delta)
            }
        }
        libraries.implementAction("storyCreation.togglePlayback") { _, call in
            session.attachOrigin(call.origin)
            session.togglePlayback()
        }
        libraries.implementAction("storyCreation.toggleMute") { _, call in
            session.attachOrigin(call.origin)
            session.toggleMute()
        }
        libraries.implementAction("storyCreation.saveMedia") { _, call in
            session.attachOrigin(call.origin)
            session.saveMedia()
        }
        libraries.implementAction("storyCreation.cropMedia") { _, call in
            session.attachOrigin(call.origin)
            session.cropMedia()
        }
        libraries.implementAction("storyCreation.editTool") { args, call in
            session.attachOrigin(call.origin)
            if let tool = args.first?.asString {
                session.editTool(tool)
            }
        }
        libraries.implementAction("storyCreation.setPeriod") { args, call in
            session.attachOrigin(call.origin)
            if let hours = args.first?.asInt {
                session.changeDuration(hours)
            }
        }
        libraries.implementAction("storyCreation.toggleVideoNote") { _, call in
            session.attachOrigin(call.origin)
            session.toggleVideoNote()
        }
        libraries.implementAction("storyCreation.removeVideoNote") { _, call in
            session.attachOrigin(call.origin)
            session.removeVideoNoteConfirmed()
        }
        libraries.implementAction("storyCreation.toggleDualInset") { _, call in
            session.attachOrigin(call.origin)
            session.toggleCameraInsetVisibility()
        }
        libraries.implementAction("storyCreation.chooseSoundtrack") { _, call in
            session.attachOrigin(call.origin)
            session.chooseSoundtrack()
        }
        libraries.implementAction("storyCreation.beginSoundtrackEdit") { _, call in
            session.attachOrigin(call.origin)
            session.beginSoundtrackEdit()
        }
        libraries.implementAction("storyCreation.setSoundtrackVolume") { args, call in
            session.attachOrigin(call.origin)
            if let v = args.first?.asDouble {
                session.setSoundtrackVolume(Float(v))
            }
        }
        libraries.implementAction("storyCreation.moveSoundtrackToPlayhead") { _, call in
            session.attachOrigin(call.origin)
            session.moveSoundtrack()
        }
        libraries.implementAction("storyCreation.removeSoundtrack") { _, call in
            session.attachOrigin(call.origin)
            session.removeSoundtrack()
        }
        libraries.implementAction("storyCreation.finishSoundtrackEdit") { args, call in
            session.attachOrigin(call.origin)
            session.finishSoundtrackEdit(apply: args.first?.isTruthy == true)
        }
        libraries.implementAction("storyCreation.openAdjustments") { _, call in
            session.attachOrigin(call.origin)
            session.openAdjustments()
        }
        libraries.implementAction("storyCreation.selectAdjustmentSection") { args, call in
            session.attachOrigin(call.origin)
            if let section = args.first?.asInt {
                session.selectAdjustmentSection(section)
            }
        }
        libraries.implementAction("storyCreation.setAdjustment") { args, call in
            session.attachOrigin(call.origin)
            if let tool = args.first?.asString, args.count > 1, let val = args[1].asDouble {
                session.setAdjustment(tool: tool, value: val)
            }
        }
        libraries.implementAction("storyCreation.selectTintBand") { args, call in
            session.attachOrigin(call.origin)
            if let band = args.first?.asInt {
                session.selectTintBand(band)
            }
        }
        libraries.implementAction("storyCreation.setTint") { args, call in
            session.attachOrigin(call.origin)
            if let rgb = args.first?.asInt, args.count > 1, let intensity = args[1].asDouble {
                session.setTint(rgb: rgb, intensity: intensity)
            }
        }
        libraries.implementAction("storyCreation.setBlur") { args, call in
            session.attachOrigin(call.origin)
            if let mode = args.first?.asInt, args.count > 1, let intensity = args[1].asDouble {
                session.setBlur(mode: mode, intensity: intensity)
            }
        }
        libraries.implementAction("storyCreation.selectCurveChannel") { args, call in
            session.attachOrigin(call.origin)
            if let ch = args.first?.asInt {
                session.selectCurveChannel(ch)
            }
        }
        libraries.implementAction("storyCreation.moveCurvePoint") { args, call in
            session.attachOrigin(call.origin)
            if args.count > 3, let x = args[0].asDouble, let y = args[1].asDouble, let width = args[2].asDouble, let height = args[3].asDouble {
                session.moveCurvePoint(x: CGFloat(x), y: CGFloat(y), width: CGFloat(width), height: CGFloat(height))
            }
        }
        libraries.implementAction("storyCreation.stageDrag") { args, call in
            session.attachOrigin(call.origin)
            if args.count > 4, let x = args[0].asDouble, let y = args[1].asDouble, let dx = args[2].asDouble, let dy = args[3].asDouble {
                session.handleDrag(x: CGFloat(x), y: CGFloat(y), dx: CGFloat(dx), dy: CGFloat(dy), ended: args[4].isTruthy, time: ProcessInfo.processInfo.systemUptime)
            }
        }
        libraries.implementAction("storyCreation.stagePress") { args, call in
            session.attachOrigin(call.origin)
            if args.count > 2, let x = args[1].asDouble, let y = args[2].asDouble {
                session.handleStagePress(args[0].isTruthy, x: CGFloat(x), y: CGFloat(y))
            }
        }
        libraries.implementAction("storyCreation.stageMagnify") { args, call in
            session.attachOrigin(call.origin)
            if args.count > 4, let magnification = args[0].asDouble, let x = args[2].asDouble, let y = args[3].asDouble {
                session.handleMagnify(CGFloat(magnification), ended: args[1].isTruthy, cancelled: args[4].isTruthy, x: CGFloat(x), y: CGFloat(y))
            }
        }
        libraries.implementAction("storyCreation.stageRotate") { args, call in
            session.attachOrigin(call.origin)
            if args.count > 4, let degrees = args[0].asDouble, let x = args[2].asDouble, let y = args[3].asDouble {
                session.handleRotate(degrees: CGFloat(degrees), ended: args[1].isTruthy, cancelled: args[4].isTruthy, x: CGFloat(x), y: CGFloat(y))
            }
        }
        libraries.implementAction("storyCreation.stageScroll") { args, call in
            session.attachOrigin(call.origin)
            if args.count > 6, let dx = args[0].asDouble, let dy = args[1].asDouble, let x = args[4].asDouble, let y = args[5].asDouble, let time = args[6].asDouble {
                session.handleScroll(dx: CGFloat(dx), dy: CGFloat(dy), phase: args[2].text, momentum: args[3].isTruthy, x: CGFloat(x), y: CGFloat(y), time: time)
            }
        }
        libraries.implementAction("storyCreation.stageDrop") { args, call in
            session.attachOrigin(call.origin)
            if case let .list(items)? = args.first {
                session.dropFiles(items.map { URL(fileURLWithPath: $0.text) })
            }
        }
        libraries.implementAction("storyCreation.dragBlurGuide") { args, call in
            session.attachOrigin(call.origin)
            if args.count > 4, let x = args[0].asDouble, let y = args[1].asDouble, let dx = args[2].asDouble, let dy = args[3].asDouble {
                session.dragBlurGuide(x: CGFloat(x), y: CGFloat(y), dx: CGFloat(dx), dy: CGFloat(dy), ended: args[4].isTruthy)
            }
        }
        libraries.implementAction("storyCreation.magnifyBlurGuide") { args, call in
            session.attachOrigin(call.origin)
            if let magnification = args.first?.asDouble {
                session.magnifyBlurGuide(CGFloat(magnification))
            }
        }
        libraries.implementAction("storyCreation.rotateBlurGuide") { args, call in
            session.attachOrigin(call.origin)
            if let degrees = args.first?.asDouble {
                session.rotateBlurGuide(degrees: CGFloat(degrees))
            }
        }
        libraries.implementAction("storyCreation.finishAdjustments") { args, call in
            session.attachOrigin(call.origin)
            session.finishAdjustments(apply: args.first?.isTruthy == true)
        }
        libraries.implementAction("storyCreation.continueToPrivacy") { args, call in
            session.attachOrigin(call.origin)
            let event = args.first?.asString ?? ""
            session.continueToPrivacy {
                if !event.isEmpty {
                    call.send(event, [])
                }
            }
        }
        libraries.implementAction("storyCreation.dismissCaptionMentions") { _, _ in
            session.dismissCaptionMentions()
        }
        libraries.implementAction("storyCreation.confirmSaveDraft") { args, call in
            session.attachOrigin(call.origin)
            let event = args.first?.asString ?? ""
            session.confirmSaveDraft { choice in
                if !event.isEmpty {
                    call.send(event, [.string(choice)])
                }
            }
        }
        libraries.implementAction("storyCreation.saveDraft") { args, call in
            session.attachOrigin(call.origin)
            let event = args.first?.asString ?? ""
            let dismiss = args.count > 1 ? args[1].isTruthy : false
            session.saveDraft(dismissComposer: dismiss) { ok in
                if !event.isEmpty {
                    call.send(event, [.bool(ok), .bool(dismiss)])
                }
            }
        }
        libraries.implementAction("storyCreation.discardStory") { args, call in
            session.attachOrigin(call.origin)
            session.discardStory(dismissComposer: args.first?.isTruthy == true)
        }
        libraries.implementAction("storyCreation.cancelPicker") { _, call in
            session.attachOrigin(call.origin)
            session.cancelPicker()
        }
        libraries.implementAction("storyCreation.cancelCanvas") { _, call in
            session.attachOrigin(call.origin)
            session.cancelCanvas()
        }
        libraries.implementAction("storyCreation.cancelGesture") { _, call in
            session.attachOrigin(call.origin)
            session.cancelGesture()
        }
        libraries.implementAction("storyCreation.deselectVideoInset") { _, call in
            session.attachOrigin(call.origin)
            session.deselectVideoInset()
        }
        libraries.implementAction("storyCreation.canvasReturn") { _, call in
            session.attachOrigin(call.origin)
            session.canvasReturn()
        }
        libraries.implementAction("storyCreation.cleanup") { _, call in
            session.attachOrigin(call.origin)
            session.cleanup()
        }

        let layers: LoomHostedLayerFactory = { element in
            guard element.style.image.hasPrefix("storyCreation:stage") else { return nil }
            return session.stageLayer
        }

        let media: LoomNativeControlFactory = { element, _ in
            session.makeNativeControl(for: element.style.image)
        }

        let images = StoryCreationImageSource(session: session)
        return Bundle(libraries: libraries, media: media, layers: layers, images: images, resizeViewport: session.syncViewportSize)
    }
}

private final class StoryCollageLayerNode: CALayer {
    let poster = CALayer()
    var mediaSize = CGSize.zero
    var framing = StoryCollageFraming()
}

private struct StoryInsetSelectionState: Equatable {
    let placement: StoryCreationVideoNote.Placement
    let constrained: Bool
    let showsHandles: Bool

    func frame(in size: CGSize) -> CGRect {
        let frame = placement.frame(in: size, constrained: constrained)
        return showsHandles ? frame.insetBy(dx: -10, dy: -10) : frame
    }

    func handles(in frame: CGRect) -> [CGPoint] {
        let angle = placement.rotation ?? 0
        let radius = frame.width / 2
        let dx = cos(angle) * radius
        let dy = sin(angle) * radius
        return [CGPoint(x: frame.midX - dx, y: frame.midY - dy), CGPoint(x: frame.midX + dx, y: frame.midY + dy)]
    }
}

private final class StoryCreationStageLayer: LoomHostedLayer {
    let layer = CALayer()
    private let backdrop = CAGradientLayer()
    private let ambient = CAGradientLayer()
    private let previewLayer = CALayer()
    let playerLayer = AVPlayerLayer()
    private let animatedPhotoLayer = CALayer()
    private let vignette = CAGradientLayer()
    private var previewVeil: CALayer?
    private let dualPreview = CALayer()
    private var dualPreviewLayer: AVCaptureVideoPreviewLayer?
    private var dualSwap: (surface: CALayer, outgoing: AVCaptureVideoPreviewLayer)?
    private(set) var dualCorner = StoryDualCameraCorner.topRight
    var dualDrag: (origin: CGPoint, center: CGPoint)?
    private let collageOverlay = CALayer()
    private var collageLayers: [StoryCollageLayerNode] = []
    private var collagePlaybackLayers: [Int: AVPlayerLayer] = [:]
    private var collageLoopers: [AVPlayerLooper] = []
    private var collageTrimPlayer: AVPlayer?
    private var collageTrimIndex: Int?
    private var collageEditAudioTracks: [AVAssetTrack] = []
    private var collagePlaybackSync: VideoTrimPlaybackSync?
    private var collagePlaybackEndObserver: NSObjectProtocol?
    private var collageDragIndex: Int?
    private var collageDragTarget: Int?
    private let collageDividers = CAShapeLayer()
    private let collageSelection = CAShapeLayer()
    private var collage: StoryPhotoCollage?
    private var collageCount = 0
    private let notePreview = CALayer()
    private var noteCameraLayer: AVCaptureVideoPreviewLayer?
    private let notePlacement = StoryCreationVideoNote.Placement()
    private let noteHandle = CALayer()
    private let insetSelectionRing = CAShapeLayer()
    private let insetSelectionHandles = CAShapeLayer()
    private(set) var insetSelection: StoryInsetSelectionState?
    private(set) var previewImage: CGImage?
    private var stageSize = CGSize.zero
    weak var hostView: LoomView?
    weak var session: StoryCreationSession?
    var onCollagePlaybackStatus: ((Bool, Double) -> Void)?
    var onCollagePlaybackPlayingChanged: ((Bool) -> Void)?

    var cameraLayer: AVCaptureVideoPreviewLayer? {
        didSet {
            oldValue?.removeFromSuperlayer()
            if let cameraLayer {
                cameraLayer.opacity = 0
                previewLayer.insertSublayer(cameraLayer, below: vignette)
            }
            layoutSublayers()
        }
    }

    init() {
        layer.isGeometryFlipped = true
        layer.masksToBounds = true
        layer.cornerRadius = StoryCreationView.previewCornerRadius

        backdrop.colors = [
            NSColor(srgbRed: 0.29, green: 0.46, blue: 0.55, alpha: 1).cgColor,
            NSColor(srgbRed: 0.18, green: 0.25, blue: 0.34, alpha: 1).cgColor,
            NSColor(srgbRed: 0.09, green: 0.14, blue: 0.22, alpha: 1).cgColor,
        ]
        backdrop.startPoint = CGPoint(x: 0.05, y: 0.12)
        backdrop.endPoint = CGPoint(x: 0.9, y: 0.93)

        ambient.type = .radial
        ambient.startPoint = CGPoint(x: 0.76, y: 0.2)
        ambient.endPoint = CGPoint(x: 1.35, y: 0.78)
        ambient.colors = [
            NSColor(srgbRed: 0.74, green: 0.56, blue: 0.48, alpha: 0.55).cgColor,
            NSColor.clear.cgColor,
        ]

        previewLayer.contentsGravity = .resizeAspect
        previewLayer.masksToBounds = true
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.isHidden = true
        animatedPhotoLayer.contentsGravity = .resizeAspect

        vignette.colors = [
            NSColor.black.withAlphaComponent(0.52).cgColor,
            NSColor.clear.cgColor,
            NSColor.clear.cgColor,
            NSColor.black.withAlphaComponent(0.66).cgColor,
        ]
        vignette.locations = [0, 0.19, 0.62, 1]

        dualPreview.isHidden = true
        dualPreview.masksToBounds = true

        collageOverlay.masksToBounds = true
        collageDividers.fillColor = nil
        collageDividers.strokeColor = NSColor.white.withAlphaComponent(0.35).cgColor
        collageSelection.fillColor = nil
        collageSelection.zPosition = 2
        collageSelection.strokeColor = NSColor.white.cgColor
        collageOverlay.addSublayer(collageDividers)
        collageOverlay.addSublayer(collageSelection)

        notePreview.isHidden = true
        notePreview.masksToBounds = true
        notePreview.borderWidth = 2
        notePreview.borderColor = NSColor.white.cgColor

        noteHandle.isHidden = true
        insetSelectionRing.fillColor = nil
        insetSelectionRing.strokeColor = NSColor.white.withAlphaComponent(0.85).cgColor
        insetSelectionRing.lineWidth = 2
        insetSelectionRing.lineCap = .round
        insetSelectionHandles.fillColor = NSColor(srgbRed: 0.04, green: 0.40, blue: 1, alpha: 1).cgColor
        insetSelectionHandles.strokeColor = NSColor.white.cgColor
        insetSelectionHandles.lineWidth = 1.5
        noteHandle.addSublayer(insetSelectionRing)
        noteHandle.addSublayer(insetSelectionHandles)

        previewLayer.addSublayer(playerLayer)
        previewLayer.addSublayer(animatedPhotoLayer)
        previewLayer.addSublayer(vignette)

        layer.addSublayer(backdrop)
        layer.addSublayer(ambient)
        layer.addSublayer(previewLayer)
        layer.addSublayer(dualPreview)
        layer.addSublayer(collageOverlay)
        layer.addSublayer(notePreview)
        layer.addSublayer(noteHandle)
    }

    deinit {
        resetCollagePlayback()
    }

    func hosted(in view: NSView?) {
        if let loom = view as? LoomView {
            hostView = loom
            session?.attachHostView(loom)
        }
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        if stageSize != size {
            stageSize = size
            layoutSublayers()
        }
    }

    var bounds: CGRect { CGRect(origin: .zero, size: stageSize) }

    var dualPreviewFrame: CGRect { dualPreview.isHidden ? .zero : dualPreview.frame }

    var hasDualPreview: Bool { !dualPreview.isHidden }

    var activeCollage: StoryPhotoCollage? { collage }

    var activeCollageTrimIndex: Int? { collageTrimIndex }

    var activeCollageCount: Int { collageCount }

    var activeCollageLayerCount: Int { collageLayers.count }

    func layoutSublayers() {
        let bounds = CGRect(origin: .zero, size: stageSize)
        guard bounds.width > 0, bounds.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdrop.frame = bounds
        ambient.frame = bounds
        previewLayer.frame = bounds
        vignette.frame = bounds
        playerLayer.frame = bounds
        animatedPhotoLayer.frame = bounds
        previewVeil?.frame = bounds
        collageOverlay.frame = bounds

        if let swap = dualSwap, swap.surface.bounds.size != bounds.size {
            finishDualCameraSwap(revealInset: false)
        }
        let noteFrame = notePlacement.frame(in: bounds.size)
        notePreview.frame = noteFrame
        notePreview.cornerRadius = noteFrame.width / 2
        noteCameraLayer?.frame = notePreview.bounds

        layoutInsetSelection()
        layoutDualPreview()

        let tiles = collage?.frames(in: bounds) ?? []
        for (index, pair) in zip(collageLayers, tiles).enumerated() where index != collageDragIndex {
            pair.0.frame = pair.1
        }
        for (index, tileLayer) in collageLayers.enumerated() {
            let display = tileLayer.framing.imageFrame(size: tileLayer.mediaSize, in: tileLayer.bounds, topDown: true)
            tileLayer.poster.frame = display
            collagePlaybackLayers[index]?.frame = display
        }
        collageDividers.frame = bounds
        collageDividers.path = collage?.dividers(in: bounds)
        collageSelection.frame = bounds
        let selectedTile = collageTrimIndex ?? collageDragTarget ?? collageCount
        if let collage, tiles.indices.contains(selectedTile) {
            collageSelection.path = collage.selectionOutline(for: tiles[selectedTile], in: bounds,
                                                             cornerRadius: layer.cornerRadius, lineWidth: collageSelection.lineWidth)
        } else {
            collageSelection.path = nil
        }
        if let cameraLayer {
            let frame = tiles.indices.contains(collageCount) ? tiles[collageCount] : bounds
            cameraLayer.position = CGPoint(x: frame.midX, y: frame.midY)
            cameraLayer.bounds = CGRect(origin: .zero, size: frame.size)
        }
        CATransaction.commit()
    }

    func setPreview(_ image: CGImage?, animated: Bool) {
        previewImage = image
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previewLayer.contents = image
        CATransaction.commit()
        if animated {
            animatePreviewHandoff()
        }
    }

    func setAnimatedPhotoFrame(_ image: CGImage?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        animatedPhotoLayer.contents = image
        CATransaction.commit()
    }

    func animatePreviewHandoff() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let image = previewImage,
              let blurred = StoryCreationRendering.blurredPreview(image) else { return }
        previewVeil?.removeFromSuperlayer()
        let veil = CALayer()
        previewVeil = veil
        veil.contents = blurred
        veil.contentsGravity = .resizeAspectFill
        veil.frame = bounds
        veil.opacity = 0
        previewLayer.insertSublayer(veil, below: vignette)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = 0.26
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak veil] in
            veil?.removeFromSuperlayer()
            if self?.previewVeil === veil {
                self?.previewVeil = nil
            }
        }
        veil.add(fade, forKey: "storyEditorReveal")
        CATransaction.commit()
    }

    func flashCameraShutter() {
        finishDualCameraSwap(revealInset: false)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        StoryCameraHandoffMotion.shutter(on: layer)
    }

    func setCameraReady() {
        guard let cameraLayer else { return }
        cameraLayer.opacity = 1
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.25
            cameraLayer.add(fade, forKey: "storyCameraReveal")
        }
    }

    func beginCameraSwitch() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        cameraLayer?.opacity = 0
    }

    func setDualCameraLayers(background: AVCaptureVideoPreviewLayer?, inset: AVCaptureVideoPreviewLayer?, corner: StoryDualCameraCorner) {
        finishDualCameraSwap(revealInset: false)
        let revealsInset = inset != nil && dualPreviewLayer == nil
        let swapsFeeds = inset != nil && inset === cameraLayer && background === dualPreviewLayer
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let start = dualPreview.presentation()?.frame ?? dualPreview.frame
        if dualPreviewLayer !== inset {
            dualPreviewLayer?.removeFromSuperlayer()
            dualPreviewLayer = nil
        }
        dualCorner = corner
        dualDrag = nil
        if swapsFeeds, !reduceMotion, let background, let inset, !start.isEmpty, !bounds.isEmpty {
            expandDualCamera(background, over: inset, from: start)
            return
        }
        if cameraLayer !== background {
            cameraLayer = background
            setCameraReady()
        }
        if let inset, dualPreviewLayer == nil {
            attachDualInset(inset)
        }
        dualPreview.isHidden = inset == nil
        layoutSublayers()
        if revealsInset, !reduceMotion {
            let enter = CASpringAnimation(keyPath: "transform.translation.x")
            enter.fromValue = (corner == .topLeft || corner == .bottomLeft ? -1 : 1) * dualPreview.frame.width
            enter.toValue = 0
            enter.damping = 24
            enter.duration = 0.4
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.2
            dualPreview.add(enter, forKey: "storyDualCameraEntrance")
            dualPreview.add(fade, forKey: "storyDualCameraOpacity")
        }
    }

    private func attachDualInset(_ inset: AVCaptureVideoPreviewLayer) {
        inset.opacity = 1
        inset.setAffineTransform(.identity)
        dualPreview.addSublayer(inset)
        dualPreviewLayer = inset
        dualPreview.isHidden = false
    }

    private func expandDualCamera(_ incoming: AVCaptureVideoPreviewLayer, over outgoing: AVCaptureVideoPreviewLayer, from start: CGRect) {
        let surface = CALayer()
        let viewfinder = bounds
        let radius = layer.cornerRadius
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self, weak surface] in
            guard let self, let surface, self.dualSwap?.surface === surface else { return }
            self.finishDualCameraSwap(revealInset: true)
        }
        dualPreview.isHidden = true
        dualPreview.removeAllAnimations()
        cameraLayer = incoming
        incoming.removeAllAnimations()
        incoming.opacity = 1
        outgoing.removeAllAnimations()
        outgoing.opacity = 1
        surface.frame = viewfinder
        surface.cornerRadius = radius
        surface.masksToBounds = true
        previewLayer.insertSublayer(outgoing, below: incoming)
        previewLayer.insertSublayer(surface, above: outgoing)
        surface.addSublayer(incoming)
        incoming.frame = surface.bounds
        dualSwap = (surface, outgoing)
        StoryLiveCameraSwapMotion.expand(surface: surface, feed: incoming, from: start, to: viewfinder, radius: radius)
        CATransaction.commit()
    }

    func finishDualCameraSwap(revealInset: Bool) {
        guard let swap = dualSwap else { return }
        dualSwap = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        swap.surface.removeAnimation(forKey: StoryLiveCameraSwapMotion.surfaceKey)
        if let cameraLayer, cameraLayer.superlayer === swap.surface {
            cameraLayer.removeAnimation(forKey: StoryLiveCameraSwapMotion.feedKey)
            previewLayer.insertSublayer(cameraLayer, above: swap.surface)
        }
        swap.surface.removeFromSuperlayer()
        attachDualInset(swap.outgoing)
        layoutDualPreview()
        if revealInset, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            StoryLiveCameraSwapMotion.revealInset(on: dualPreview)
        }
        CATransaction.commit()
    }

    func layoutDualPreview() {
        guard let dualPreviewLayer else { return }
        let size = stageSize
        guard size.width > 0, size.height > 0 else { return }
        var placement = dualCorner.placement(in: size)
        if let drag = dualDrag {
            placement.center = CGPoint(x: drag.center.x / size.width, y: drag.center.y / size.height)
        }
        dualPreview.frame = placement.frame(in: size)
        dualPreview.cornerRadius = dualPreview.frame.width / 2
        dualPreviewLayer.frame = dualPreview.bounds
    }

    func finishDualDrag(to corner: StoryDualCameraCorner) {
        dualCorner = corner
        dualDrag = nil
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let from = dualPreview.presentation()?.position ?? dualPreview.position
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layoutDualPreview()
            CATransaction.commit()
            let snap = CASpringAnimation(keyPath: "position")
            snap.fromValue = from
            snap.toValue = dualPreview.position
            snap.damping = 22
            snap.duration = 0.36
            dualPreview.add(snap, forKey: "storyDualCameraCorner")
        } else {
            layoutSublayers()
        }
    }

    func setNoteCameraLayer(_ layer: AVCaptureVideoPreviewLayer?) {
        noteCameraLayer?.removeFromSuperlayer()
        noteCameraLayer = layer
        notePreview.isHidden = layer == nil
        if let layer {
            notePreview.addSublayer(layer)
        }
        layoutSublayers()
    }

    func showInsetSelection(_ placement: StoryCreationVideoNote.Placement?, constrained: Bool = true, showsHandles: Bool = false) {
        let selection = placement.map { StoryInsetSelectionState(placement: $0, constrained: constrained, showsHandles: showsHandles) }
        guard insetSelection != selection else { return }
        insetSelection = selection
        noteHandle.isHidden = selection == nil
        layoutSublayers()
    }

    func isInsetResizeHandle(atNormalized point: CGPoint) -> Bool {
        isInsetResizeHandle(atStagePoint: CGPoint(x: point.x * stageSize.width, y: point.y * stageSize.height))
    }

    func isInsetResizeHandle(atStagePoint point: CGPoint) -> Bool {
        guard let selection = insetSelection, selection.showsHandles else { return false }
        return selection.handles(in: selection.frame(in: stageSize)).contains {
            hypot($0.x - point.x, $0.y - point.y) <= 11
        }
    }

    private func layoutInsetSelection() {
        guard let selection = insetSelection else { return }
        noteHandle.frame = bounds
        insetSelectionRing.frame = bounds
        insetSelectionHandles.frame = bounds
        let frame = selection.frame(in: stageSize)
        insetSelectionRing.path = CGPath(ellipseIn: frame, transform: nil)
        let dash = NSNumber(value: Double(frame.width * .pi / 40))
        insetSelectionRing.lineDashPattern = selection.showsHandles ? [dash, dash] : nil
        let path = CGMutablePath()
        if selection.showsHandles {
            for point in selection.handles(in: frame) {
                path.addEllipse(in: CGRect(x: point.x - 5, y: point.y - 5, width: 10, height: 10))
            }
        }
        insetSelectionHandles.path = path
    }

    func setCollage(_ collage: StoryPhotoCollage?, tiles: [StoryCollageTile]) {
        resetCollageDrag()
        resetCollagePlayback()
        for playback in collagePlaybackLayers.values {
            playback.player?.pause()
            playback.removeFromSuperlayer()
        }
        collagePlaybackLayers.removeAll()
        collageLoopers.removeAll()
        collageTrimIndex = nil
        self.collage = collage
        collageCount = tiles.count
        let count = collage?.count ?? 0
        while collageLayers.count > count {
            collageLayers.removeLast().removeFromSuperlayer()
        }
        while collageLayers.count < count {
            let node = StoryCollageLayerNode()
            node.masksToBounds = true
            node.poster.contentsGravity = .resizeAspect
            node.addSublayer(node.poster)
            collageOverlay.insertSublayer(node, below: collageDividers)
            collageLayers.append(node)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, tileLayer) in collageLayers.enumerated() {
            let tile = tiles.indices.contains(index) ? tiles[index] : nil
            tileLayer.poster.contents = tile?.poster
            tileLayer.mediaSize = tile?.displaySize ?? .zero
            tileLayer.framing = tile?.framing ?? .init()
            tileLayer.backgroundColor = NSColor.black.withAlphaComponent(index > tiles.count ? 0.5 : 0).cgColor
            if let tile, let range = tile.range {
                let item = AVPlayerItem(url: tile.file.url)
                let start = CMTime(seconds: tile.videoStart + range.lowerBound, preferredTimescale: 600)
                let end = CMTime(seconds: tile.videoStart + range.upperBound, preferredTimescale: 600)
                let player = AVQueuePlayer()
                player.isMuted = true
                let looper = AVPlayerLooper(player: player, templateItem: item, timeRange: CMTimeRange(start: start, end: end))
                let playback = AVPlayerLayer(player: player)
                playback.videoGravity = .resizeAspectFill
                tileLayer.addSublayer(playback)
                collagePlaybackLayers[index] = playback
                collageLoopers.append(looper)
                player.play()
            }
        }
        CATransaction.commit()
        layoutSublayers()
    }

    func beginCollageTileEdit(at index: Int, tile: StoryCollageTile) {
        for playback in collagePlaybackLayers.values {
            playback.player?.pause()
        }
        collageTrimIndex = index
        if let playback = collagePlaybackLayers[index] {
            let asset = AVURLAsset(url: tile.file.url)
            let item = AVPlayerItem(asset: asset)
            let player = AVPlayer(playerItem: item)
            collageTrimPlayer = player
            collageEditAudioTracks = asset.tracks(withMediaType: .audio)
            playback.player = player
            updateCollageVolume(tile.playbackVolume)
            collagePlaybackSync = VideoTrimPlaybackSync(player: player, time: { [weak player] in
                return player?.currentTime().seconds ?? 0
            }, isActive: { [weak self, weak player] in
                guard let self, let player else { return false }
                return self.collageTrimPlayer === player
            }, handler: { [weak self] playing, time in
                self?.onCollagePlaybackStatus?(playing, time)
            })
            collagePlaybackEndObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                self?.onCollagePlaybackPlayingChanged?(false)
            }
        }
        layoutSublayers()
    }

    func updateCollageFraming(_ framing: StoryCollageFraming, at index: Int) {
        guard collageLayers.indices.contains(index) else { return }
        collageLayers[index].framing = framing
        layoutSublayers()
    }

    func updateCollageVolume(_ value: Float) {
        guard let item = collageTrimPlayer?.currentItem else { return }
        if value == 1 || collageEditAudioTracks.isEmpty {
            item.audioMix = nil
        } else {
            let mix = AVMutableAudioMix()
            mix.inputParameters = collageEditAudioTracks.map { track in
                let parameters = AVMutableAudioMixInputParameters(track: track)
                parameters.setVolume(value, at: .zero)
                return parameters
            }
            item.audioMix = mix
        }
    }

    func toggleCollageClipPlayback(from time: Double, to end: Double) {
        guard let player = collageTrimPlayer else { return }
        if player.rate != 0 {
            player.pause()
            onCollagePlaybackPlayingChanged?(false)
        } else {
            player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: end, preferredTimescale: 600)
            player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            player.play()
            onCollagePlaybackPlayingChanged?(true)
        }
    }

    func seekCollageTrim(to time: Double) {
        collageTrimPlayer?.pause()
        onCollagePlaybackPlayingChanged?(false)
        collageTrimPlayer?.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func resetCollagePlayback() {
        collagePlaybackSync = nil
        if let observer = collagePlaybackEndObserver {
            NotificationCenter.default.removeObserver(observer)
            collagePlaybackEndObserver = nil
        }
        collageTrimPlayer?.pause()
        collageTrimPlayer = nil
        collageEditAudioTracks = []
        onCollagePlaybackPlayingChanged?(false)
    }

    func beginCollageDrag(index: Int) {
        collageDragIndex = index
        collageDragTarget = index
    }

    func updateCollageDrag(offset: CGPoint, target: Int?) {
        guard let index = collageDragIndex, collageLayers.indices.contains(index) else { return }
        collageDragTarget = target
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let tileLayer = collageLayers[index]
        tileLayer.zPosition = 1
        tileLayer.setAffineTransform(CGAffineTransform(translationX: offset.x, y: offset.y))
        tileLayer.opacity = 0.82
        CATransaction.commit()
        layoutSublayers()
    }

    func endCollageDrag() -> Int? {
        let start = collageDragIndex
        resetCollageDrag()
        return start
    }

    func resetCollageDrag() {
        if let index = collageDragIndex, collageLayers.indices.contains(index) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            collageLayers[index].setAffineTransform(.identity)
            collageLayers[index].zPosition = 0
            collageLayers[index].opacity = 1
            CATransaction.commit()
        }
        collageDragIndex = nil
        collageDragTarget = nil
        layoutSublayers()
    }
}

private final class StoryCreationViewControl: LoomNativeControl {
    let view: NSView
    private let onUpdate: ((Element) -> Void)?

    init(view: NSView, onUpdate: ((Element) -> Void)? = nil) {
        self.view = view
        self.onUpdate = onUpdate
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        onUpdate?(element)
    }
}

private final class StoryCreationSession {
    private struct Source {
        let file: StoryDraftFile
        var frame: CGImage
        let videoDuration: Double?
        var location: StoryCreationSourceLocation?
        var collage: StoryVideoCollage?
        var rawCollage: StoryVideoComposition?
        var imported = false
        var cameraCapture = false
        var videoStart: Double = 0

        func videoFrame(at time: Double) -> CGImage? {
            if let rawCollage {
                return StoryCreationRendering.videoPreview(rawCollage.asset, at: time, composition: rawCollage.video)
            }
            return StoryCreationRendering.videoPreview(AVURLAsset(url: file.url), at: time)
        }
    }

    private struct PreviewPlayback {
        let position: Double
        let playingVideo: Bool
        let playingPhoto: Bool
    }

    private struct MediaFramingGesture {
        let zoom: CGFloat
        let offset: CGPoint
        let framing: StoryCreationFraming?
        var rawAngle: CGFloat
        var hasStartedRotating: Bool
        let frame: CGImage
        let playback: PreviewPlayback
        let showedVideo: Bool
    }

    private struct InsetPlacementGesture {
        let original: StoryCreationVideoNote.Placement
        var current: StoryCreationVideoNote.Placement
        var rawRotation: CGFloat
        let constrained: Bool
        let playback: PreviewPlayback
        let apply: (StoryCreationVideoNote.Placement) -> CGImage?
    }

    private struct Clip {
        var file: StoryDraftFile
        var adjustments: StoryCreationDrafts.Adjustments = .init()
        var note: StoryCreationVideoNote?
        var canvas: (any StoryCanvasEdits)?
        var collage: StoryVideoCollage?
        var soundtrack: StoryCreationAudioTrack?
        var needsInitialFraming = false

        func preparedAdjustments(photo: CGImage?) -> StoryCreationDrafts.Adjustments {
            guard needsInitialFraming else { return adjustments }
            var prepared = adjustments
            if let photo {
                prepared.framing = StoryCreationFraming.forImport(photo)
            } else {
                prepared.framing = StoryCreationFraming.forVideoImport(file.url)
            }
            return prepared
        }
    }

    private weak var context: (any AccountContextProtocol)?
    private weak var hostView: LoomView?
    #if DEBUG || LOOM_BENCH
    private var labSnapshot: StoryCreationLabSnapshot?
    #endif
    let stageLayer = StoryCreationStageLayer()
    let captionView = UITextView(frame: .zero)
    let timeline = VideoTrimTimeline(id: "timeline")
    let noteTimeline = VideoTrimTimeline(id: "noteTimeline")
    let audioTimeline = VideoTrimTimeline(id: "audioTimeline")
    let collageTimeline = VideoTrimTimeline(id: "collageTimeline")
    private(set) lazy var trimBinding = VideoTrimLoomBinding(timelines: [timeline, noteTimeline, audioTimeline, collageTimeline])
    private var videoPlaybackSync: VideoTrimPlaybackSync?
    private var photoAudioSync: VideoTrimPlaybackSync?
    private var blurGuide = StoryCreationBlurGuide()
    private var blurDrag: StoryCreationBlurGuide.Drag?
    private var blurDragStarted = false
    private var blurDragGrab = CGPoint.zero
    private let scrollSwipe = StoryScrollSwipeRouter()
    private var framingSet = StoryFramingGestureSet()
    private var dragRoute = StoryDragRoute.ignored
    private var dragStarted = false
    private var dragLast = CGPoint.zero
    private var dragGrab = CGPoint.zero
    private var pinchActive = false
    private var pinchIgnored = false
    private var rotationActive = false
    private var rotationIgnored = false
    private var dragVelocity = StoryDragVelocity()
    private var dragInsetHandle = false
    private var collageTileDrag = StoryCollageTileDrag()
    private var scrollIgnored = false
    private var cameraDismissProgress: CGFloat = 0
    private var completingCameraDismissal = false
    private var settlingEditorDismissal = false
    private var editorDismissOffset: CGFloat = 0
    private weak var registeredWindow: Window?
    private let windowHandlerOwner = NSObject()
    private let canvasHost = NSView(frame: .zero)

    private var subscriber: ((Value) -> Void)?
    private var viewportSize: CGSize
    private var captionHeight: CGFloat = 37
    private var histogramRev = 0
    private var histograms: [[Int]] = []

    private let operation = MetaDisposable()
    private let thumbnails = MetaDisposable()
    private let noteThumbnails = MetaDisposable()
    private let soundtrackWaveform = MetaDisposable()
    private let collageThumbnails = MetaDisposable()
    private let captionMentionSearch = MetaDisposable()
    private let renderQueue = Queue(name: "StoryCreationImport")

    private var captionInteraction: ChatInteraction?
    private var captionSuggestions: InputContextHelper?
    private var captionMention: StoryCaptionMention?
    private var captionMentionPeers = Set<PeerId>()

    private var soundtrack: StoryCreationAudioTrack?
    private var soundtrackSnapshot: StoryCreationAudioTrack?
    private var editingSoundtrack = false
    private var photoAudioPlayer: AVPlayer?
    private var photoAudioEndObserver: NSObjectProtocol?

    private var cameraEntered = false
    private var videoMode = false
    private var showAdjustment = false
    private var adjustmentSection: StoryCreationAdjustmentsView.Section = .adjustments
    private var tintBand: StoryCreationColorSettings.TintBand = .shadows
    private var curveChannel: StoryCreationColorSettings.Channel = .all
    private var enhanceSign: Double = 1
    private var adjustmentSnapshot: (adjustments: StoryCreationDrafts.Adjustments, playback: PreviewPlayback)?

    private var storyPeriod = 24
    private var richCaption: Updated_ChatTextInputState?
    private var embeddedCanvas: ViewController?
    private var canvasEdits: (any StoryCanvasEdits)?
    private var animatedPhotoBase: CGImage?
    private var animatedPhoto: StoryPhotoPreviewAnimation?
    private var sharing = false

    private var noteCamera: StoryCreationCamera?
    private var note: StoryCreationVideoNote?
    private var playbackComposition: StoryVideoComposition?
    private var insetGesture: InsetPlacementGesture?
    private var videoInsetSelected = false
    private var noteRecording = false
    private var noteFinishing = false
    private var noteTimelineSelected = false

    private var source: Source?
    private var mediaFramingGesture: MediaFramingGesture?
    private var adjustments = StoryCreationDrafts.Adjustments()
    private var clips: [Clip] = []
    private var clipIndex = 0
    private let draftStore: StoryCreationDrafts?
    private var drafts: [StoryCreationDrafts.Draft] = []
    private var openedDraft: StoryCreationDrafts.Draft?

    private var confirmingClose = false
    private var savingDraft = false
    private var busy = false
    private var showInlineProgress = false
    private var choosing = false
    private var closePhotoLibraryPicker: (() -> Void)?
    private var closing = false

    private var capture: StoryCreationCamera?
    private var secondaryCapture: StoryCreationCamera?
    private var dualReady = false
    private var dualSwapped = false
    private var dualCorner = StoryDualCameraCorner(rawValue: UserDefaults.standard.integer(forKey: "StoryDualCameraCorner")) ?? .topRight
    private var dualTake: StoryDualCameraTake?
    private var dualDeadline: DispatchWorkItem?

    private var cameraReady = false
    private var cameraCapabilities = StoryCreationCamera.Capabilities()
    private var cameraMessage = L.storyCreationController.enableCameraOrChooseMedia

    private var collage: StoryPhotoCollage?
    private var collageTiles: [StoryCollageTile] = []
    private var collageTileEdit: (index: Int, tile: StoryCollageTile)?
    private var collageEditorWasPlaying: Bool?
    private var collageTilePlaying = false

    private var requestingCamera = false
    private var capturePending = false
    private var shutterDown = false
    private var shutterDelta = CGPoint.zero
    private var shutterProgress = 0.0
    private var recording = false
    private var recordingLocked = false
    private var stoppingLockedRecording = false
    private var microphoneRequest: UUID?
    private var shutterHoldRequested = false
    private var recordingClock: Foundation.Timer?
    private var recordingClockLabel = "00:00"
    private var recordingHint = StoryCaptureHoldHint.zoom
    private var captureZoom: CGFloat = 1
    private var recordingBaseZoom: CGFloat = 1
    private var switchingCamera = false
    private var lastCameraSwitch: TimeInterval?
    private var flippedDuringHold = false
    private var shutterTimer: DispatchWorkItem?

    private var videoObserver: Any?
    private var observedPlayer: AVPlayer?
    private var videoEndObserver: NSObjectProtocol?
    private var playbackNeedsComposition = true
    private var isPlayingVideoOrAudio = false
    private var enhanceGestureStart: CGFloat?
    private var resumeAfterEnhance = false
    private var enhanceVisible = false
    private var enhanceLabel = ""
    private var hideEnhanceWork: DispatchWorkItem?
    private var resumeAfterTimelineEdit = false
    private weak var previewHandoff: StoryPreviewHandoffView?

    private var player: AVPlayer? { stageLayer.playerLayer.player }
    private var window: Window? { (hostView?.window as? Window) ?? context?.window }
    var hasCanvas: Bool { embeddedCanvas != nil }
    var isPreviewTransitioning: Bool { previewHandoff != nil }
    var isEditingCaption: Bool { (hostView?.window)?.firstResponder === captionView.inputView }
    var hasCaptionMention: Bool { captionMention != nil }
    var isEditorMode: Bool {
        #if DEBUG || LOOM_BENCH
        if let labSnapshot {
            return labSnapshot.mode == "editor" || labSnapshot.mode == "adjustments"
        }
        #endif
        return capture == nil && source != nil && collageEditorWasPlaying == nil
    }
    var canMoveDualPreview: Bool {
        dualReady && !capturePending && !busy && microphoneRequest == nil && !choosing
    }
    var canReorderCollage: Bool {
        collageReady && collageTileEdit == nil && !busy && !closing
    }
    var canDismissCamera: Bool {
        source == nil && !busy && !choosing && !recording && !capturePending && !closing && !requestingCamera && collageTiles.isEmpty
    }
    var editorDismissalMode: StoryEditorDismissal? {
        guard source != nil, !busy, !closing, !confirmingClose, !savingDraft, !sharing, !choosing,
              noteCamera == nil, insetGesture == nil, embeddedCanvas == nil, !showAdjustment,
              !editingSoundtrack, collageEditorWasPlaying == nil, !isEditingCaption else { return nil }
        return needsDraftConfirmation ? .confirmDraft : .dismiss
    }
    var currentStageFrame: CGRect {
        isEditorMode ? StoryCreationView.editorPreviewFrame(in: viewportSize) : StoryCreationView.cameraPreviewFrame(in: viewportSize)
    }

    private var canStartCameraCapture: Bool { cameraReady && (secondaryCapture == nil || dualReady) }
    private var collageReady: Bool { collage?.count == collageTiles.count }
    private var canChooseMedia: Bool {
        (source == nil || collageEditorWasPlaying != nil) && !busy && !choosing && !closing && !recording && !capturePending
            && !shutterDown && !collageReady && collageTileEdit == nil && noteCamera == nil && microphoneRequest == nil && !switchingCamera
    }
    private var videoRange: ClosedRange<Double> {
        StoryCreationRendering.videoRange(duration: source?.videoDuration ?? 0, start: adjustments.trimStart, end: adjustments.trimEnd)
    }
    private var needsDraftConfirmation: Bool {
        guard source?.imported == true, openedDraft == nil else { return true }
        if adjustments.hasUserEdits || note != nil || canvasEdits != nil || soundtrack != nil || storyPeriod != 24 {
            return true
        }
        return clips.enumerated().contains { index, clip in
            index != clipIndex && (clip.adjustments.hasUserEdits || clip.note != nil || clip.canvas != nil || clip.soundtrack != nil)
        }
    }

    private init(context: (any AccountContextProtocol)?, initialSize: CGSize, draftStore: StoryCreationDrafts?) {
        self.context = context
        self.viewportSize = initialSize
        self.draftStore = draftStore
        stageLayer.session = self
        scrollSwipe.host = self
    }

    convenience init(context: (any AccountContextProtocol)?, initialSize: CGSize) {
        self.init(context: context, initialSize: initialSize, draftStore: context.map { StoryCreationDrafts(accountPath: $0.account.basePath) })
        configureNativeControls()
        drafts = draftStore?.list() ?? []
    }

    deinit {
        cleanup()
    }

    #if DEBUG || LOOM_BENCH
    convenience init(context: (any AccountContextProtocol)?, initialSize: CGSize, lab: StoryCreationLabSnapshot) {
        self.init(context: context, initialSize: initialSize, draftStore: nil)
        self.labSnapshot = lab
        configureNativeControls()
        cameraMessage = lab.cameraMessage
        storyPeriod = lab.period
        adjustments.caption = lab.caption
        adjustments.colors = lab.colors
        adjustments.enhance = lab.enhance
        showAdjustment = lab.mode == "adjustments"
        adjustmentSection = StoryCreationAdjustmentsView.Section(rawValue: lab.adjustmentSection) ?? .adjustments
        if let image = lab.previewImage {
            stageLayer.setPreview(image, animated: false)
            computeHistograms(for: image)
        }
        if !lab.caption.isEmpty {
            captionView.set(ChatTextInputState(inputText: lab.caption))
            recalculateCaptionHeight()
        }
    }
    #endif

    private func configureNativeControls() {
        captionView.appearance = darkPalette.appearance
        captionView.interactions.min_height = 27
        captionView.interactions.max_height = 105
        captionView.inputTheme = theme.inputTheme.withUpdatedTextColor(.white).withUpdatedFontSize(14)
            .withUpdatedPlaceholderColor(NSColor.white.withAlphaComponent(0.72))
        captionView.placeholder = L.previewSender.captionPlaceholder
        captionView.inputView.focusRingType = .none
        captionView.inputView.setAccessibilityLabel(L.story.creationViewStoryCaption)
        if let context {
            captionView.context = context
            let interaction = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
            interaction.movePeerToInput = { [weak self] peer in
                self?.insertCaptionMention(peer)
            }
            let helper = InputContextHelper(chatInteraction: interaction)
            helper.getHeight = { [weak self] in
                guard let self else { return 0 }
                let stage = self.currentStageFrame
                let captionTop = stage.maxY - 14 - self.captionHeight
                return min(168, max(0, captionTop - 10))
            }
            captionInteraction = interaction
            captionSuggestions = helper
        }
        captionView.interactions.responderDidUpdate = { [weak self] in
            guard let self else { return }
            self.updateCaptionMentions(self.captionView.inputTextState)
            self.publishState()
        }
        captionView.interactions.processEnter = { [weak self] event in
            if event.modifierFlags.contains(.shift) { return false }
            guard let self else { return true }
            if let host = self.hostView {
                host.window?.makeFirstResponder(host)
            }
            self.publishState()
            return true
        }
        captionView.interactions.inputDidUpdate = { [weak self] state in
            guard let self else { return }
            self.recalculateCaptionHeight()
            self.updateCaptionMentions(state)
            guard self.isEditingCaption else { return }
            self.adjustments.caption = state.string
            if self.clipIndex == 0 {
                self.richCaption = state
            }
        }

        let beginTimelineEdit: () -> Void = { [weak self] in
            guard let self else { return }
            self.resumeAfterTimelineEdit = (self.player?.rate ?? 0) != 0
            self.player?.pause()
            self.setPlayingState(false)
        }
        timeline.usesStoryTrimming = true
        timeline.minimumDuration = 0.5
        timeline.maximumDuration = StoryCreationRendering.maximumVideoDuration
        timeline.onBeginSeeking = beginTimelineEdit
        timeline.onSeek = { [weak self] time in self?.scrubVideo(to: time) }
        timeline.onBeginTrimming = beginTimelineEdit
        timeline.onTrim = { [weak self] start, end, isRightHandle in
            self?.updateTrim(start: start, end: end)
            self?.scrubVideo(to: isRightHandle ? end : start)
        }
        timeline.onEndTrimming = { [weak self] in
            guard let self else { return }
            self.finishTimelineEdit(resumingAt: self.videoRange.lowerBound)
        }
        timeline.onEndSeeking = { [weak self] in
            guard let self else { return }
            self.finishTimelineEdit(resumingAt: self.timeline.position)
        }
        timeline.onSelectTrack = { [weak self] in
            self?.selectNoteTimeline(false)
        }

        noteTimeline.minimumDuration = 0.1
        noteTimeline.onSelectTrack = { [weak self] in
            self?.selectNoteTimeline(true)
        }
        noteTimeline.onMoveCollapsedTrack = { [weak self] delta in
            guard let self, let note = self.note, note.timing.dualVideo == nil else { return }
            let width = self.timeline.stripWidth - 2 * VideoTrimTimeline.handleWidth
            guard width > 0 else { return }
            let range = self.videoRange
            let length = note.timing.trimEnd - note.timing.trimStart
            let latest = max(range.lowerBound, range.upperBound - length)
            let start = note.timing.start + Double(delta / width) * self.timeline.duration
            self.note?.timing.start = min(latest, max(range.lowerBound, start))
            self.publishState()
            self.refreshPlayheadsIfPlaying()
        }
        noteTimeline.onBeginTrimming = beginTimelineEdit
        noteTimeline.onTrim = { [weak self] start, end, _ in
            guard let self else { return }
            self.note?.timing.trimStart = start
            self.note?.timing.trimEnd = end
            self.publishState()
        }
        noteTimeline.onEndTrimming = { [weak self] in
            guard let self, let note = self.note else { return }
            self.playbackNeedsComposition = true
            self.finishTimelineEdit(resumingAt: note.timing.start, refreshPausedPreview: true)
        }
        noteTimeline.onSeek = { [weak self] time in
            guard let self, let timing = self.note?.timing else { return }
            self.scrubVideo(to: timing.start + time - timing.trimStart)
        }
        noteTimeline.onBeginSeeking = beginTimelineEdit
        noteTimeline.onEndSeeking = { [weak self] in
            guard let self else { return }
            self.finishTimelineEdit(resumingAt: self.timeline.position)
        }

        audioTimeline.minimumDuration = 0.1
        audioTimeline.onSeek = { [weak self] time in self?.seekSoundtrack(to: time) }
        audioTimeline.onTrim = { [weak self] start, end, right in
            guard let self else { return }
            self.soundtrack?.timing.trim = start...end
            self.playbackNeedsComposition = true
            self.seekSoundtrack(to: right ? end : start, updateComposition: false)
        }

        collageTimeline.usesStoryTrimming = true
        collageTimeline.minimumDuration = 0.5
        collageTimeline.maximumDuration = StoryCreationRendering.maximumVideoDuration
        collageTimeline.onSeek = { [weak self] time in self?.seekCollageTrim(to: time) }
        collageTimeline.onTrim = { [weak self] start, end, right in
            self?.collageTileEdit?.tile.trim = start...end
            self?.seekCollageTrim(to: right ? end : start)
        }

        stageLayer.onCollagePlaybackStatus = { [weak self] playing, time in
            guard let self, !self.collageTimeline.isInteracting, let edit = self.collageTileEdit, let range = edit.tile.range else { return }
            let position = min(range.upperBound, max(range.lowerBound, time - edit.tile.videoStart))
            if playing {
                self.collageTimeline.play(from: position, until: range.upperBound)
            } else {
                self.collageTimeline.setPosition(position)
            }
        }
        stageLayer.onCollagePlaybackPlayingChanged = { [weak self] playing in
            guard let self, self.collageTilePlaying != playing else { return }
            self.collageTilePlaying = playing
            self.publishState()
        }

        canvasHost.wantsLayer = true
        canvasHost.layer?.backgroundColor = NSColor(calibratedWhite: 0.055, alpha: 1).cgColor
    }

    func attachOrigin(_ origin: AnyObject?) {
        if let loom = origin as? LoomView {
            attachHostView(loom)
        }
    }

    func attachHostView(_ view: LoomView) {
        if hostView !== view {
            hostView = view
            syncViewportSize(view.bounds.size)
        }
        registerWindowHandlers()
    }

    func syncViewportSize(_ size: CGSize) {
        guard size.width > 0, size.height > 0, size != viewportSize else { return }
        viewportSize = size
        recalculateCaptionHeight()
        publishState()
    }

    func subscribe(_ update: @escaping (Value) -> Void) -> () -> Void {
        subscriber = update
        update(buildState())
        return { [weak self] in
            self?.subscriber = nil
            self?.cleanup()
        }
    }

    func makeNativeControl(for name: String) -> LoomNativeControl? {
        switch name {
        case "storyCreation:caption":
            return StoryCreationViewControl(view: captionView) { [weak self] _ in
                self?.syncCaptionControl()
            }
        case "storyCreation:canvas":
            return StoryCreationViewControl(view: canvasHost) { [weak self] _ in
                guard let self, let embedded = self.embeddedCanvas else { return }
                embedded.view.frame = self.canvasHost.bounds
            }
        default:
            return nil
        }
    }

    private func syncCaptionControl() {
        let canEdit = !busy && noteCamera == nil
        captionView.inputView.isEditable = canEdit
        captionView.interactions.inputIsEnabled = canEdit
        let width = max(1, captionView.bounds.width)
        let (size, textHeight) = inputTextViewSize(captionView, width: width)
        captionView.updateLayout(size: size, textHeight: textHeight, transition: .immediate)
        if hostView?.window?.firstResponder === captionView.inputView, textHeight > size.height {
            captionView.scrollToCursor()
        }
        if captionSuggestions?.accessoryView != nil {
            captionSuggestions?.updateLayout(animated: false)
        }
    }

    private func syncTimelineControls() {
        let canEdit = !busy && noteCamera == nil
        timeline.isEnabled = canEdit
        noteTimeline.isEnabled = canEdit
        let hasNote = isEditorMode && source?.videoDuration != nil && !showAdjustment && note != nil && note?.timing.dualVideo == nil
        let noteSel = hasNote && noteTimelineSelected
        timeline.isCollapsedTrack = noteSel
        noteTimeline.isCollapsedTrack = !noteSel
        audioTimeline.isEnabled = canEdit
    }

    private func recalculateCaptionHeight() {
        let stage = currentStageFrame
        let showVideoNoteBtn = isEditorMode && source?.videoDuration != nil && !showAdjustment
        let noteSpace: CGFloat = showVideoNoteBtn ? 41 : 0
        let rowWidth = stage.width - 24
        let captionWidth = max(1, rowWidth - noteSpace - 52)
        let (size, _) = inputTextViewSize(captionView, width: captionWidth)
        let nextHeight = max(37, min(115, size.height + 10))
        if abs(nextHeight - captionHeight) > 0.5 {
            captionHeight = nextHeight
            publishState()
        }
    }

    private func selectNoteTimeline(_ selected: Bool) {
        guard noteTimelineSelected != selected else { return }
        noteTimelineSelected = selected
        syncTimelineControls()
        publishState()
        refreshPlayheadsIfPlaying()
    }

    func histogramBins(for channelIndex: Int) -> ([Int], NSColor) {
        let channels = StoryCreationColorSettings.Channel.allCases
        let channel = channels.indices.contains(channelIndex) ? channels[channelIndex] : .all
        let bins = histograms.indices.contains(channelIndex) ? histograms[channelIndex] : []
        return (bins, channel.color)
    }

    private func computeHistograms(for image: CGImage) {
        let side = 64
        var data = [UInt8](repeating: 0, count: side * side * 4)
        let didDraw = data.withUnsafeMutableBytes { bytes -> Bool in
            guard let ctx = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard didDraw else { return }
        var bins = Array(repeating: Array(repeating: 0, count: 48), count: 4)
        for index in stride(from: 0, to: data.count, by: 4) {
            let red = Int(data[index])
            let green = Int(data[index + 1])
            let blue = Int(data[index + 2])
            bins[0][(red * 21 + green * 72 + blue * 7) * 48 / 25600] += 1
            bins[1][red * 48 / 256] += 1
            bins[2][green * 48 / 256] += 1
            bins[3][blue * 48 / 256] += 1
        }
        histograms = bins
        histogramRev += 1
    }

    func start() {
        #if DEBUG || LOOM_BENCH
        guard labSnapshot == nil else { return }
        #endif
        registerWindowHandlers()
        guard !cameraEntered else { return }
        cameraEntered = true
        if StoryCreationCamera.isAuthorized(for: .video) {
            startCamera()
        }
    }

    func triggerDismissNow() {
        _ = hostView?.handle("dismissNow")
    }

    func triggerRequestClose() {
        _ = hostView?.handle("close")
    }

    func handlePlaybackKey(_ event: NSEvent) -> KeyHandlerResult {
        guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return .rejected }
        if hostView?.window?.firstResponder is NSTextView { return .invokeNext }
        guard !closing, !busy, !choosing, !sharing, !confirmingClose, !savingDraft, embeddedCanvas == nil,
              !isPreviewTransitioning, mediaFramingGesture == nil, insetGesture == nil else { return .rejected }
        if collageTileEdit?.tile.videoDuration != nil {
            if !event.isARepeat { toggleCollageClipPlayback() }
            return .invoked
        }
        let hasMedia = isEditorMode
        let canPlay = hasMedia && !showAdjustment && (source?.videoDuration != nil || soundtrack != nil) && !busy && noteCamera == nil
        if canPlay {
            if !event.isARepeat { togglePlayback() }
            return .invoked
        }
        return .rejected
    }

    func publishState() {
        updateAnimatedPhotoPlayback()
        syncTimelineControls()
        subscriber?(buildState())
    }

    private static func hexString(_ rgb: UInt32) -> String {
        String(format: "#%06x", rgb)
    }

    private func buildState() -> Value {
        let editingCollage = collageEditorWasPlaying != nil
        let hasMedia = isEditorMode
        let isVideo = hasMedia && source?.videoDuration != nil
        let trimmingCollage = collageTileEdit != nil
        let editingVideoTile = collageTileEdit?.tile.videoDuration != nil
        let editingAudibleTile = collageTileEdit?.tile.hasAudio == true
        let canChangeCamera = !busy && !recording && !capturePending
        let canSwitchCamera = cameraReady && cameraCapabilities.canSwitch
        let canUseDualCamera = cameraReady && cameraCapabilities.alternateDeviceID != nil && collage == nil
        let canEdit = !busy && noteCamera == nil
        let hasNoteTimeline = isVideo && !showAdjustment && note != nil && note?.timing.dualVideo == nil

        let mode: String
        if hasMedia {
            mode = showAdjustment ? "adjustments" : "editor"
        } else if trimmingCollage {
            mode = "collageEdit"
        } else if collage != nil {
            mode = "collage"
        } else {
            mode = "camera"
        }

        let activeCollageGrid = (hasMedia ? source?.collage?.grid : nil) ?? collage
        let collageRowsKey = (activeCollageGrid ?? StoryPhotoCollage(rows: StoryPhotoCollage.defaultRows)).rows.map(String.init).joined(separator: "-")
        let collageTooltip = (hasMedia && source?.collage != nil) ? L.story.creationViewEditCollage : L.story.creationViewCollage
        let cameraHintText: String
        if trimmingCollage {
            cameraHintText = L.story.creationViewPositionAndZoom
        } else if let collage {
            cameraHintText = collageTiles.count == collage.count ? L.story.creationViewDragTilesToReorder : L.story.creationViewCollageProgress(collageTiles.count, collage.count)
        } else {
            cameraHintText = L.story.creationViewDropMediaToImport
        }

        let linkURL = canvasEdits?.mediaAreas.reversed().compactMap { area -> String? in
            if case let .link(_, url) = area { return url }
            return nil
        }.first ?? adjustments.link?.url

        var noteStartFrac = 0.0
        var noteWidthFrac = 1.0
        if hasNoteTimeline, let timing = note?.timing, timing.isValid, timeline.duration > 0 {
            let start = min(1, max(0, timing.start / timeline.duration))
            let end = min(1, max(start, timing.end / timeline.duration))
            noteStartFrac = start
            noteWidthFrac = end - start
        }

        let colorSettings = adjustments.colors ?? StoryCreationColorSettings()
        let visibleTools = StoryCreationColorSettings.Tool.visible(isVideo: isVideo)
        let toolRecords: [Value] = visibleTools.map { tool -> Value in
            let val: Double = tool == .enhance ? abs(Double(adjustments.enhance)) : colorSettings.value(tool)
            let formatted: String = abs(val) < 0.005 ? "" : String(format: "%+.2f", val)
            let fields: [String: Value] = [
                "id": .string(tool.rawValue),
                "title": .string(tool.title),
                "min": .double(tool.minimum),
                "value": .double(val),
                "formatted": .string(formatted),
            ]
            return .record(fields)
        }

        let tint = colorSettings.tint(tintBand)
        let swatchNames: [String] = [
            L.storyCreationAdjustmentsView.none,
            L.storyCreationAdjustmentsView.red,
            L.storyCreationAdjustmentsView.orange,
            L.storyCreationAdjustmentsView.yellow,
            L.storyCreationAdjustmentsView.green,
            L.storyCreationAdjustmentsView.cyan,
            L.storyCreationAdjustmentsView.blue,
            L.storyCreationAdjustmentsView.purple,
        ]
        let swatchRecords: [Value] = zip(swatchNames, tintBand.palette).enumerated().map { idx, pair -> Value in
            let (name, rgb) = pair
            let rgbValue: Int = rgb.map(Int.init) ?? -1
            let hex: String = rgb.map(Self.hexString) ?? "#1c1f22"
            let fields: [String: Value] = [
                "index": .int(idx),
                "rgb": .int(rgbValue),
                "hex": .string(hex),
                "name": .string(name),
                "selected": .bool(rgb == tint.color),
            ]
            return .record(fields)
        }

        let blur = colorSettings.blur ?? StoryCreationColorSettings.Blur()
        let blurGuideVisible = showAdjustment && adjustmentSection == .blur && blur.mode != .off

        let draftRecords: [Value] = drafts.map { draft -> Value in
            let title: String = DateFormatter.localizedString(from: draft.createdAt, dateStyle: .medium, timeStyle: .short)
            let fields: [String: Value] = ["id": .string(draft.id.uuidString), "title": .string(title)]
            return .record(fields)
        }

        let canPhotosPicker: Bool
        if #available(macOS 13.0, *) {
            canPhotosPicker = true
        } else {
            canPhotosPicker = false
        }

        let tileVolume = Double(collageTileEdit?.tile.playbackVolume ?? 1)
        var fields: [String: Value] = stateStatusFields(mode: mode, isVideo: isVideo)
        fields.merge(stateFlowFields(editingCollage: editingCollage)) { _, new in new }
        fields.merge(stateRecordingFields()) { _, new in new }
        fields.merge(stateShutterFields()) { _, new in new }
        fields.merge(stateCameraFields(canSwitchCamera: canSwitchCamera, canUseDualCamera: canUseDualCamera, canChangeCamera: canChangeCamera,
                                       canPhotosPicker: canPhotosPicker, draftRecords: draftRecords)) { _, new in new }
        fields.merge(stateCollageFields(hasMedia: hasMedia, trimmingCollage: trimmingCollage, canChangeCamera: canChangeCamera,
                                        collageRowsKey: collageRowsKey, collageTooltip: collageTooltip)) { _, new in new }
        fields.merge(stateTileFields(cameraHintText: cameraHintText, editingVideoTile: editingVideoTile,
                                     editingAudibleTile: editingAudibleTile, tileVolume: tileVolume)) { _, new in new }
        fields.merge(statePlaybackFields(hasMedia: hasMedia, isVideo: isVideo, canEdit: canEdit)) { _, new in new }
        fields.merge(stateNoteFields(hasNoteTimeline: hasNoteTimeline, noteStartFrac: noteStartFrac, noteWidthFrac: noteWidthFrac)) { _, new in new }
        fields.merge(stateSoundtrackFields(linkURL: linkURL)) { _, new in new }
        fields.merge(stateAdjustmentFields(toolRecords: toolRecords, swatchRecords: swatchRecords, tint: tint, blur: blur,
                                           blurGuideVisible: blurGuideVisible)) { _, new in new }
        fields.merge(stateCurveFields(colorSettings: colorSettings, blurGuideVisible: blurGuideVisible)) { _, new in new }
        return .record(fields)
    }

    private func stateStatusFields(mode: String, isVideo: Bool) -> [String: Value] {
        let showSpinner: Bool = busy && showInlineProgress
        let hasCanvas: Bool = embeddedCanvas != nil
        let hasSource: Bool = source != nil
        let hasActiveGesture: Bool = mediaFramingGesture != nil || insetGesture != nil
        let fields: [String: Value] = [
            "mode": .string(mode),
            "viewWidth": .double(Double(viewportSize.width)),
            "viewHeight": .double(Double(viewportSize.height)),
            "busy": .bool(busy),
            "showSpinner": .bool(showSpinner),
            "choosing": .bool(choosing),
            "closing": .bool(closing),
            "confirmingClose": .bool(confirmingClose),
            "savingDraft": .bool(savingDraft),
            "sharing": .bool(sharing),
            "hasCanvas": .bool(hasCanvas),
            "hasSource": .bool(hasSource),
            "isVideo": .bool(isVideo),
            "isEditingCaption": .bool(isEditingCaption),
            "isPreviewTransitioning": .bool(isPreviewTransitioning),
            "hasActiveGesture": .bool(hasActiveGesture),
        ]
        return fields
    }

    private func stateFlowFields(editingCollage: Bool) -> [String: Value] {
        let hasPicker: Bool = closePhotoLibraryPicker != nil
        let hasNoteCamera: Bool = noteCamera != nil
        let hasCollageTiles: Bool = !collageTiles.isEmpty
        let fields: [String: Value] = [
            "hasPicker": .bool(hasPicker),
            "videoInsetSelected": .bool(videoInsetSelected),
            "needsDraftConfirmation": .bool(needsDraftConfirmation),
            "hasNoteCamera": .bool(hasNoteCamera),
            "hasCollageTiles": .bool(hasCollageTiles),
            "isEditingCollageFromEditor": .bool(editingCollage),
        ]
        return fields
    }

    private func stateRecordingFields() -> [String: Value] {
        let cameraActive: Bool = capture != nil
        let holding: Bool = recording && !recordingLocked
        let lockReady: Bool = recordingHint == .releaseToLock
        let fields: [String: Value] = [
            "cameraActive": .bool(cameraActive),
            "cameraReady": .bool(cameraReady),
            "requestingCamera": .bool(requestingCamera),
            "cameraMessage": .string(cameraMessage),
            "videoMode": .bool(videoMode),
            "recording": .bool(recording),
            "recordingLocked": .bool(recordingLocked),
            "recordingHolding": .bool(holding),
            "recordingClock": .string(recordingClockLabel),
            "recordingHint": .string(recordingHint.title),
            "recordingLockReady": .bool(lockReady),
            "capturePending": .bool(capturePending),
        ]
        return fields
    }

    private func stateShutterFields() -> [String: Value] {
        let enabled: Bool = canStartCameraCapture && !busy && !capturePending
        let state: String
        let label: String
        if recording {
            state = recordingLocked ? "handsFree" : "holding"
            label = L.storyCreationCamera.stopRecording
        } else if videoMode {
            state = "video"
            label = L.storyCreationCamera.recordVideo
        } else {
            state = "photo"
            label = L.storyCreationCamera.takePhoto
        }
        let fields: [String: Value] = [
            "shutterEnabled": .bool(enabled),
            "shutterState": .string(state),
            "shutterProgress": .double(shutterProgress),
            "shutterLabel": .string(label),
        ]
        return fields
    }

    private func stateCameraFields(canSwitchCamera: Bool, canUseDualCamera: Bool, canChangeCamera: Bool, canPhotosPicker: Bool, draftRecords: [Value]) -> [String: Value] {
        let flipEnabled: Bool = canStartCameraCapture && canSwitchCamera && !busy && !capturePending && !switchingCamera
        let dualEnabled: Bool = canUseDualCamera && canChangeCamera && !switchingCamera
        let dualTooltip: String = cameraCapabilities.alternateDeviceID == nil ? L.storyCreationController.connectDualCamera : L.storyCreationController.dualCamera
        let fields: [String: Value] = [
            "canSwitchCamera": .bool(canSwitchCamera),
            "flipEnabled": .bool(flipEnabled),
            "canUseDualCamera": .bool(canUseDualCamera),
            "dualEnabled": .bool(dualEnabled),
            "dualReady": .bool(dualReady),
            "dualTooltip": .string(dualTooltip),
            "canChooseMedia": .bool(canChooseMedia),
            "canPhotosPicker": .bool(canPhotosPicker),
            "drafts": .list(draftRecords),
        ]
        return fields
    }

    private func stateCollageFields(hasMedia: Bool, trimmingCollage: Bool, canChangeCamera: Bool, collageRowsKey: String, collageTooltip: String) -> [String: Value] {
        let hasEditorCollage: Bool = source?.collage != nil
        let buttonVisible: Bool = !recording && (!hasMedia || (hasEditorCollage && !showAdjustment))
        let buttonEnabled: Bool = canChangeCamera && !trimmingCollage && noteCamera == nil
        let buttonSelected: Bool = collage != nil || (hasMedia && hasEditorCollage)
        let isEditorCollage: Bool = hasMedia && hasEditorCollage
        let fields: [String: Value] = [
            "hasCollage": .bool(collage != nil),
            "collageReady": .bool(collageReady),
            "collageRowsKey": .string(collageRowsKey),
            "collageTileCount": .int(collageTiles.count),
            "collageTotalCount": .int(collage?.count ?? 0),
            "collageButtonVisible": .bool(buttonVisible),
            "collageButtonEnabled": .bool(buttonEnabled),
            "collageButtonSelected": .bool(buttonSelected),
            "collageIsEditorMode": .bool(isEditorCollage),
            "collageTooltip": .string(collageTooltip),
        ]
        return fields
    }

    private func stateTileFields(cameraHintText: String, editingVideoTile: Bool, editingAudibleTile: Bool, tileVolume: Double) -> [String: Value] {
        let volumeLabel: String = "\(Int((tileVolume * 100).rounded()))%"
        let fields: [String: Value] = [
            "cameraHint": .string(cameraHintText),
            "editingVideoTile": .bool(editingVideoTile),
            "editingAudibleTile": .bool(editingAudibleTile),
            "collageTilePlaying": .bool(collageTilePlaying),
            "collageTileVolume": .double(tileVolume),
            "collageTileVolumeLabel": .string(volumeLabel),
        ]
        return fields
    }

    private func statePlaybackFields(hasMedia: Bool, isVideo: Bool, canEdit: Bool) -> [String: Value] {
        let canPlay: Bool = isVideo || (hasMedia && soundtrack != nil)
        let isMuted: Bool = adjustments.muted == true
        let fields: [String: Value] = [
            "canEdit": .bool(canEdit),
            "isPlaying": .bool(isPlayingVideoOrAudio),
            "canPlay": .bool(canPlay),
            "isMuted": .bool(isMuted),
            "period": .int(storyPeriod),
            "periodLabel": .string(L.timer.hours(storyPeriod)),
            "captionHeight": .double(Double(captionHeight)),
        ]
        return fields
    }

    private func stateNoteFields(hasNoteTimeline: Bool, noteStartFrac: Double, noteWidthFrac: Double) -> [String: Value] {
        let hasNote: Bool = note != nil
        let isDual: Bool = note?.timing.dualVideo != nil
        let insetVisible: Bool = note?.timing.dualVideo?.showsInset == true
        let fields: [String: Value] = [
            "hasVideoNote": .bool(hasNote),
            "isDualVideoNote": .bool(isDual),
            "dualInsetVisible": .bool(insetVisible),
            "noteRecording": .bool(noteRecording),
            "noteFinishing": .bool(noteFinishing),
            "noteTimelineVisible": .bool(hasNoteTimeline),
            "noteTimelineSelected": .bool(noteTimelineSelected),
            "noteTimelineStartFrac": .double(noteStartFrac),
            "noteTimelineWidthFrac": .double(noteWidthFrac),
        ]
        return fields
    }

    private func stateSoundtrackFields(linkURL: String?) -> [String: Value] {
        let hasSoundtrack: Bool = soundtrack != nil
        let soundtrackTitle: String = soundtrack?.title ?? ""
        let soundtrackVolume: Double = Double(soundtrack?.volume ?? 1)
        let linkTooltip: String = linkURL ?? L.storyCreationController.link
        let fields: [String: Value] = [
            "hasSoundtrack": .bool(hasSoundtrack),
            "editingSoundtrack": .bool(editingSoundtrack),
            "soundtrackTitle": .string(soundtrackTitle),
            "soundtrackVolume": .double(soundtrackVolume),
            "linkSelected": .bool(linkURL != nil),
            "linkTooltip": .string(linkTooltip),
            "clipIndex": .int(clipIndex),
            "clipCount": .int(clips.count),
            "enhanceVisible": .bool(enhanceVisible),
            "enhanceLabel": .string(enhanceLabel),
        ]
        return fields
    }

    private func stateAdjustmentFields(toolRecords: [Value], swatchRecords: [Value], tint: StoryCreationColorSettings.Tint,
                                       blur: StoryCreationColorSettings.Blur, blurGuideVisible: Bool) -> [String: Value] {
        let tintColor: Int = tint.color.map(Int.init) ?? -1
        let tintHex: String = tint.color.map(Self.hexString) ?? "#ffffff"
        let fields: [String: Value] = [
            "adjustmentSection": .int(adjustmentSection.rawValue),
            "adjustmentTools": .list(toolRecords),
            "tintBand": .int(tintBand.rawValue),
            "tintColor": .int(tintColor),
            "tintHex": .string(tintHex),
            "tintIntensity": .double(tint.intensity),
            "tintSwatches": .list(swatchRecords),
            "blurMode": .int(blur.mode.rawValue),
            "blurIntensity": .double(Double(blur.intensity)),
            "blurGuideVisible": .bool(blurGuideVisible),
        ]
        return fields
    }

    private func stateCurveFields(colorSettings: StoryCreationColorSettings, blurGuideVisible: Bool) -> [String: Value] {
        let channels = StoryCreationColorSettings.Channel.allCases
        let channelIndex: Int = channels.firstIndex(of: curveChannel) ?? 0
        let points: [Double] = colorSettings.curves[curveChannel.rawValue] ?? StoryCreationColorSettings.identity
        let pointValues: [Value] = points.map { Value.double($0) }
        let fields: [String: Value] = [
            "curveChannel": .int(channelIndex),
            "curvePoints": .list(pointValues),
            "curveColor": .string(curveChannel.hex),
            "blurGuide": blurGuideRecord(visible: blurGuideVisible),
            "histogramRev": .int(histogramRev),
            "stageRev": .int(0),
        ]
        return fields
    }

    private func blurGuideRecord(visible: Bool) -> Value {
        let bounds = blurGuideBounds
        let rings: [Value] = visible ? blurGuide.rings(in: bounds).enumerated().map { index, ring in
            Value.record([
                "index": .int(index),
                "path": .string(ring.path),
                "x": .double(Double(ring.frame.minX)),
                "y": .double(Double(ring.frame.minY)),
                "width": .double(Double(ring.frame.width)),
                "height": .double(Double(ring.frame.height)),
            ])
        } : []
        let dot = visible ? blurGuide.dot(in: bounds) : CGPoint.zero
        return .record([
            "rings": .list(rings),
            "dotX": .double(Double(dot.x)),
            "dotY": .double(Double(dot.y)),
        ])
    }

    private func setBusy(_ value: Bool, showInlineProgress: Bool = true) {
        busy = value
        self.showInlineProgress = value && showInlineProgress
        publishState()
    }

    private func setPlayingState(_ playing: Bool) {
        if isPlayingVideoOrAudio != playing {
            isPlayingVideoOrAudio = playing
            publishState()
        }
    }

    private var canSuggestCaptionMentions: Bool {
        isEditingCaption && isEditorMode && !showAdjustment && captionView.inputView.isEditable
            && !captionView.inputView.hasMarkedText() && !sharing && !closing && !confirmingClose && embeddedCanvas == nil
    }

    private func updateCaptionMentions(_ state: Updated_ChatTextInputState) {
        guard canSuggestCaptionMentions, let context, let hostView,
              let mention = StoryCaptionMention(text: state.string, selection: state.selectionRange) else {
            dismissCaptionMentions()
            return
        }
        guard captionMention != mention else { return }
        dismissCaptionMentions()
        captionMention = mention

        let peers: Signal<[Peer], NoError>
        if mention.query.isEmpty {
            peers = context.engine.peers.recentPeers() |> map { recent in
                guard case let .peers(peers) = recent else { return [] }
                return peers.filter { $0.addressName?.isEmpty == false }
            }
        } else {
            peers = context.engine.contacts.searchLocalPeers(query: mention.query.lowercased()) |> map { results in
                results.compactMap { result -> Peer? in
                    guard let peer = result.peer, case .user = peer, peer.addressName?.isEmpty == false else { return nil }
                    return peer._asPeer()
                }
            }
        }

        let visiblePeers = combineLatest(peers, HiddenChatsContext.context(for: context.account).visibility) |> map { peers, visibility in
            peers.filter { visibility.isVisible($0.id) }
        }

        captionMentionSearch.set((visiblePeers |> deliverOnMainQueue).start(next: { [weak self, weak hostView] peers in
            guard let self, let hostView, self.canSuggestCaptionMentions, self.captionMention == mention else { return }
            self.captionMentionPeers = Set(peers.map(\.id))
            self.captionSuggestions?.context(with: peers.isEmpty ? nil : .mentions(peers), for: hostView,
                                             relativeView: self.captionView, animated: false)
        }))
    }

    func dismissCaptionMentions() {
        guard captionMention != nil else { return }
        captionMention = nil
        captionMentionPeers.removeAll()
        captionMentionSearch.set(nil)
        captionSuggestions?.viewWillRemove()
        if let hostView {
            captionSuggestions?.context(with: nil, for: hostView, relativeView: captionView, animated: false)
        }
    }

    private func insertCaptionMention(_ peer: Peer) {
        let state = captionView.inputTextState
        guard canSuggestCaptionMentions, captionMentionPeers.contains(peer.id), let username = peer.addressName,
              let mention = captionMention, mention == StoryCaptionMention(text: state.string, selection: state.selectionRange) else { return }
        let replacement = mention.replacingUsername(with: username, in: state.inputText)
        dismissCaptionMentions()
        captionView.interactions.update { _ in
            Updated_ChatTextInputState(inputText: replacement.text, selectionRange: replacement.selection)
        }
    }

    private func setChoosingMedia(_ value: Bool) {
        choosing = value
        guard !closing else { return }
        capture?.setPreviewPaused(value)
        secondaryCapture?.setPreviewPaused(value)
        publishState()
    }

    func browseStoryFiles() {
        guard canChooseMedia, let window else { return }
        setChoosingMedia(true)
        let allowMultiple = collage.map { $0.count - collageTiles.count > 1 } ?? true
        filePanel(with: photoExts + videoExts + ["webp"], allowMultiple: allowMultiple, for: window) { [weak self] paths in
            guard let self else { return }
            self.setChoosingMedia(false)
            if let paths {
                self.selectFiles(paths.map { URL(fileURLWithPath: $0) })
            }
        }
    }

    func browsePhotoLibraryIfAvailable() {
        if #available(macOS 13.0, *) {
            DispatchQueue.main.async { [weak self] in
                self?.browsePhotoLibrary()
            }
        }
    }

    @available(macOS 13.0, *)
    private func browsePhotoLibrary() {
        guard canChooseMedia, let window else { return }
        setChoosingMedia(true)
        let picker = StoryPhotoLibraryPicker()
        closePhotoLibraryPicker = { picker.cancel() }
        let limit = collage.map { $0.count - collageTiles.count } ?? 10
        picker.present(in: window, limit: limit) { [weak self] result in
            guard let self else { return }
            self.closePhotoLibraryPicker = nil
            self.setChoosingMedia(false)
            guard !self.closing else { return }
            let open: () -> Void = { [weak self] in self?.selectMedia(result.files) }
            if result.failed > 0, let window = self.window {
                let message = result.files.isEmpty ? L.storyCreationController.photosImportFailed : L.storyCreationController.photosImportPartiallyFailed
                alert(for: window, info: message, completion: open)
            } else {
                open()
            }
        }
    }

    func selectFiles(_ urls: [URL]) {
        selectMedia(urls.map { StoryDraftFile($0) })
    }

    private func selectMedia(_ files: [StoryDraftFile]) {
        guard let first = files.first, !sharing, !busy, !choosing, !closing, !recording, !capturePending,
              collageTileEdit == nil, noteCamera == nil else { return }
        if collage != nil {
            addCollageTiles(files)
            return
        }
        load(first, imported: true) { [weak self] in
            guard let self else { return }
            self.richCaption = nil
            self.clips = files.map { Clip(file: $0, needsInitialFraming: true) }
            self.clipIndex = 0
        }
    }

    private func storeActiveClip() {
        guard let source, clips.indices.contains(clipIndex) else { return }
        clips[clipIndex] = Clip(file: source.file, adjustments: adjustments, note: note, canvas: canvasEdits, collage: source.collage, soundtrack: soundtrack)
    }

    func selectClip(delta: Int) {
        guard !busy else { return }
        let index = clipIndex + delta
        guard clips.indices.contains(index) else { return }
        storeActiveClip()
        let clip = clips[index]
        load(clip.file, adjustments: clip.adjustments, note: clip.note, canvas: clip.canvas, collage: clip.collage, soundtrack: clip.soundtrack,
             keepOpenedDraft: true, initializeFraming: clip.needsInitialFraming, imported: source?.imported == true) { [weak self] in
            self?.clipIndex = index
        }
    }

    private func load(_ file: StoryDraftFile, adjustments: StoryCreationDrafts.Adjustments = .init(), note: StoryCreationVideoNote? = nil, canvas: (any StoryCanvasEdits)? = nil, collage: StoryVideoCollage? = nil, soundtrack: StoryCreationAudioTrack? = nil, draft: StoryCreationDrafts.Draft? = nil, keepOpenedDraft: Bool = false, initializeFraming: Bool = true, imported: Bool = false, cameraCapture: Bool = false, resumeAt: (position: Double, playing: Bool)? = nil, onLoaded: (() -> Void)? = nil) {
        guard !busy, !closing, !recording, !capturePending else { return }
        let wasPlaying = (player?.rate ?? 0) != 0
        let position = timeline.position
        player?.pause()
        photoAudioPlayer?.pause()
        setBusy(true)
        let store = draftStore
        let signal = Signal<(Source?, (any StoryCanvasEdits)?, StoryCreationAudioTrack?), NoError> { subscriber in
            let restored: (any StoryCanvasEdits)?
            let retainedCollage: StoryVideoCollage?
            let restoredAudio: StoryCreationAudioTrack?
            do {
                retainedCollage = try draft.flatMap { try store?.collage($0) } ?? collage
                restoredAudio = try draft.flatMap { try store?.soundtrack($0) } ?? soundtrack
                if let draft, let data = try store?.canvas(draft) {
                    guard let restore = StoriesHooks.shared.restoreStoryCanvas else {
                        subscriber.putNext((nil, nil, nil))
                        subscriber.putCompletion()
                        return EmptyDisposable
                    }
                    restored = try restore(data)
                } else {
                    restored = canvas
                }
            } catch {
                subscriber.putNext((nil, nil, nil))
                subscriber.putCompletion()
                return EmptyDisposable
            }
            var source: Source?
            if let retainedCollage {
                source = retainedCollage.compose().flatMap { composition in
                    let image = StoryCreationRendering.videoPreview(composition.asset, at: adjustments.coverTime ?? 0, composition: composition.video)
                        ?? StoryCreationRendering.videoPreview(composition.asset, composition: composition.video)
                    return image.map {
                        Source(file: file, frame: $0, videoDuration: retainedCollage.duration, collage: retainedCollage, rawCollage: composition)
                    }
                }
            } else if let photo = StoryCreationRendering.readPhoto(file.url) {
                source = Source(file: file, frame: photo, videoDuration: nil,
                                location: adjustments.sourceLocation ?? StoryCreationSourceLocation.photo(at: file.url))
            } else {
                let asset = AVURLAsset(url: file.url)
                let duration = asset.duration.seconds
                if duration.isFinite, duration > 0, let frame = StoryCreationRendering.videoPreview(asset, at: adjustments.coverTime ?? 0) ?? StoryCreationRendering.videoPreview(asset) {
                    source = Source(file: file, frame: frame, videoDuration: duration,
                                    location: adjustments.sourceLocation ?? StoryCreationSourceLocation.video(asset),
                                    videoStart: asset.tracks(withMediaType: .video).first?.timeRange.start.seconds ?? 0)
                } else {
                    source = nil
                }
            }
            source?.imported = imported
            source?.cameraCapture = cameraCapture
            subscriber.putNext((source, restored, restoredAudio))
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(renderQueue) |> deliverOnMainQueue

        operation.set(signal.start(next: { [weak self] source, restored, restoredAudio in
            guard let self else { return }
            guard let source else {
                self.setBusy(false)
                if wasPlaying {
                    self.resumePlayback(at: position)
                }
                self.showMediaError()
                return
            }
            let fromCamera = self.source == nil || self.collageEditorWasPlaying != nil
            self.stopCamera()
            onLoaded?()
            self.source = source
            self.adjustments = adjustments
            if initializeFraming, draft == nil, adjustments.framing == nil {
                self.adjustments.framing = StoryCreationFraming.forImport(source.frame)
            }
            self.adjustments.sourceLocation = source.location
            if source.collage != nil, let duration = source.videoDuration {
                if let start = self.adjustments.trimStart, start > duration - min(0.5, duration) + 0.001 {
                    self.adjustments.trimStart = nil
                    self.adjustments.trimEnd = nil
                }
                if let cover = self.adjustments.coverTime, !self.videoRange.contains(cover) {
                    self.adjustments.coverTime = nil
                }
            }
            self.canvasEdits = restored
            self.soundtrack = restoredAudio
            self.editingSoundtrack = false
            self.soundtrackSnapshot = nil
            self.updateSoundtrackTimeline()
            self.note = source.videoDuration == nil ? nil : note
            self.updateNoteTimeline()
            self.showAdjustment = false
            if !keepOpenedDraft {
                self.richCaption = nil
                self.openedDraft = draft
            }
            let savedCaption = adjustments.caption ?? ""
            let currentRich = self.clipIndex == 0 && self.richCaption?.string == savedCaption ? self.richCaption : nil
            self.captionView.set(currentRich?.textInputState() ?? ChatTextInputState(inputText: savedCaption))
            self.recalculateCaptionHeight()
            self.setupPlayback(source: source)
            self.stageLayer.playerLayer.isHidden = true
            self.updatePreview(animated: !cameraCapture)
            self.setBusy(false)
            let playAfterHandoff = { [weak self, file = source.file] in
                guard let self, !self.closing, self.source?.file === file, source.videoDuration != nil, resumeAt == nil else { return }
                self.resumePlayback(at: self.videoRange.lowerBound)
            }
            let cameraMotion: Bool
            if cameraCapture, fromCamera, let editorFrame = self.editorHandoffFrame() {
                let image = StoryCreationRendering.blurredPreview(editorFrame.image) ?? editorFrame.image
                let cameraFrame = self.cameraHandoffFrame(image: image)
                cameraMotion = self.animatePreviewHandoff(from: cameraFrame, to: editorFrame, completion: playAfterHandoff)
            } else {
                cameraMotion = false
            }
            self.updateFilmstrip(source)
            if source.videoDuration != nil {
                if let resumeAt {
                    let range = self.videoRange
                    let pos = range.contains(resumeAt.position) && resumeAt.position < range.upperBound - 0.05
                        ? resumeAt.position : range.lowerBound
                    if resumeAt.playing {
                        self.resumePlayback(at: pos)
                    } else {
                        self.scrubVideo(to: pos)
                    }
                } else if !cameraMotion {
                    self.resumePlayback(at: self.videoRange.lowerBound)
                }
            }
        }))
    }

    private func editorHandoffFrame() -> StoryPreviewHandoffFrame? {
        guard let image = stageLayer.previewImage else { return nil }
        let rect = StoryCreationView.editorPreviewFrame(in: viewportSize)
        return StoryPreviewHandoffFrame(rect: rect, image: image, radius: StoryCreationView.previewCornerRadius)
    }

    private func cameraHandoffFrame(image: CGImage) -> StoryPreviewHandoffFrame {
        let rect = StoryCreationView.cameraPreviewFrame(in: viewportSize)
        return StoryPreviewHandoffFrame(rect: rect, image: image, radius: StoryCreationView.previewCornerRadius)
    }

    @discardableResult
    private func animatePreviewHandoff(from start: StoryPreviewHandoffFrame, to end: StoryPreviewHandoffFrame, completion: @escaping () -> Void) -> Bool {
        guard previewHandoff == nil, let hostView, hostView.window != nil,
              hostView.bounds.intersects(start.rect), hostView.bounds.intersects(end.rect),
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return false }
        let transition = StoryPreviewHandoffView(frame: hostView.bounds)
        transition.autoresizingMask = [.width, .height]
        previewHandoff = transition
        hostView.addSubview(transition)
        transition.animate(from: start, to: end) { [weak self, weak transition] in
            transition?.removeFromSuperview()
            self?.previewHandoff = nil
            completion()
        }
        return true
    }

    private func updateFilmstrip(_ source: Source) {
        thumbnails.set(nil)
        timeline.setThumbnails([])
        guard source.videoDuration != nil else { return }
        let raw = AVURLAsset(url: source.file.url)
        let dual = note.flatMap { note in
            note.timing.dualVideo == nil ? nil : note.compose(base: raw, range: 0...(source.videoDuration ?? 0), zoom: 1,
                                                              offset: .zero, enhance: 0, link: nil, colors: nil)
        }
        let composition = source.rawCollage ?? dual
        let asset: AVAsset = composition?.asset ?? raw
        let signal = generateVideoScrubberThumbs(for: asset, composition: composition?.video, size: CGSize(width: 70, height: 44), count: 8, gradually: false, blur: false)
        thumbnails.set((signal |> deliverOnMainQueue).start(next: { [weak self] images, _ in
            self?.timeline.setThumbnails(images)
        }))
    }

    private func updatePreview(animated: Bool = false, frame: CGImage? = nil) {
        guard let source else { return }
        player?.pause()
        stageLayer.playerLayer.isHidden = true
        let time = timeline.position
        let base: CGImage?
        let image: CGImage?
        if let note, note.timing.dualVideo != nil {
            base = nil
            let raw = frame ?? source.videoFrame(at: min(time, videoRange.upperBound - 0.01)) ?? source.frame
            image = StoryCreationRendering.dualVideoPreview(main: raw, note: note, at: time, baseStart: source.videoStart,
                                                            adjustments: adjustments, canvas: canvasEdits)?(note.timing.placement ?? .init())
        } else {
            base = StoryCreationRendering.photo(frame ?? source.frame, zoom: adjustments.zoom, offset: adjustments.offset, framing: adjustments.framing,
                                                enhance: adjustments.enhance, link: adjustments.link, colors: adjustments.colors, note: note?.frame(at: time))
            image = base.map { canvasEdits?.renderPhoto($0) ?? $0 }
        }
        animatedPhoto = nil
        animatedPhotoBase = source.videoDuration == nil && canvasEdits?.hasAnimation == true ? base : nil
        stageLayer.setAnimatedPhotoFrame(nil)
        stageLayer.setPreview(image, animated: animated)
        updateAnimatedPhotoPlayback()
        if showAdjustment, let image {
            let raw = frame ?? source.frame
            let size = framingSize(for: raw)
            let transform = StoryCreationRendering.sourceToStoryTransform(size: size, zoom: adjustments.zoom,
                                                                          offset: adjustments.offset, framing: adjustments.framing)
            blurGuide = StoryCreationBlurGuide(blur: adjustments.colors?.blur ?? .init(), sourceSize: size, sourceTransform: transform)
            computeHistograms(for: image)
        }
        playbackNeedsComposition = true
        setPlayingState(false)
    }

    private func updateAnimatedPhotoPlayback() {
        guard !busy, !closing, !sharing, embeddedCanvas == nil, !showAdjustment, enhanceGestureStart == nil, mediaFramingGesture == nil, insetGesture == nil,
              let image = animatedPhotoBase, let canvasEdits else {
            if animatedPhoto != nil {
                animatedPhoto = nil
                stageLayer.setAnimatedPhotoFrame(nil)
            }
            return
        }
        if animatedPhoto == nil {
            animatedPhoto = StoryPhotoPreviewAnimation(image: image, canvas: canvasEdits) { [weak self] image in
                self?.stageLayer.setAnimatedPhotoFrame(image)
            }
        }
    }

    private func removePlaybackObservers() {
        if let videoObserver {
            observedPlayer?.removeTimeObserver(videoObserver)
        }
        if let videoEndObserver {
            NotificationCenter.default.removeObserver(videoEndObserver)
        }
        videoObserver = nil
        observedPlayer = nil
        videoEndObserver = nil
        videoPlaybackSync = nil
    }

    private func setupPlayback(source: Source) {
        removePlaybackObservers()
        let range = videoRange
        timeline.update(duration: source.videoDuration ?? 0, trimStart: range.lowerBound,
                        trimEnd: range.upperBound, position: range.lowerBound)
        guard source.videoDuration != nil else {
            stageLayer.playerLayer.player = nil
            return
        }
        let asset: AVAsset = source.rawCollage?.asset ?? AVURLAsset(url: source.file.url)
        let item = AVPlayerItem(asset: asset)
        item.videoComposition = source.rawCollage?.video
        playbackComposition = source.rawCollage
        installVideoItem(item, on: AVPlayer())
    }

    private func installVideoItem(_ item: AVPlayerItem, on player: AVPlayer) {
        removePlaybackObservers()
        item.forwardPlaybackEndTime = CMTime(seconds: videoRange.upperBound, preferredTimescale: 600)
        player.replaceCurrentItem(with: item)
        stageLayer.playerLayer.player = player
        updatePlaybackMute()
        observedPlayer = player
        videoObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self, weak player] time in
            guard let self, let player, self.player === player, player.rate != 0, self.videoInsetSelected else { return }
            self.updateVideoInsetSelection(at: time.seconds)
        }
        videoPlaybackSync = VideoTrimPlaybackSync(player: player, time: { [weak player] in
            return player?.currentTime().seconds ?? 0
        }, isActive: { [weak self, weak player] in
            guard let self, let player else { return false }
            return self.player === player && !self.closing
        }, handler: { [weak self] playing, time in
            self?.syncPlayheads(playing: playing, at: time)
        })
        videoEndObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self, weak player] _ in
            guard let self, let player, self.player === player else { return }
            player.pause()
            self.setPlayingState(false)
        }
    }

    private func preparePlayback() {
        guard playbackNeedsComposition, let player, let source, let duration = source.videoDuration else { return }
        let asset = AVURLAsset(url: source.file.url)
        if let collage = source.collage {
            playbackComposition = collage.compose(zoom: adjustments.zoom, offset: adjustments.offset, framing: adjustments.framing, enhance: adjustments.enhance,
                                                  link: adjustments.link, colors: adjustments.colors, canvas: canvasEdits, note: note, soundtrack: soundtrack) ?? source.rawCollage
        } else if let note {
            playbackComposition = note.compose(base: asset, range: 0...duration, zoom: adjustments.zoom, offset: adjustments.offset, framing: adjustments.framing,
                                               enhance: adjustments.enhance, link: adjustments.link, colors: adjustments.colors, canvas: canvasEdits, soundtrack: soundtrack)
        } else if let soundtrack {
            playbackComposition = StoryCreationRendering.composeWithSoundtrack(base: asset, range: 0...duration, zoom: adjustments.zoom,
                                                                               offset: adjustments.offset, framing: adjustments.framing, enhance: adjustments.enhance, link: adjustments.link, colors: adjustments.colors, canvas: canvasEdits,
                                                                               soundtrack: soundtrack)
        } else {
            playbackComposition = nil
        }
        if let playbackComposition {
            let item = AVPlayerItem(asset: playbackComposition.asset)
            item.videoComposition = playbackComposition.video
            installVideoItem(item, on: player)
        } else {
            let item = AVPlayerItem(asset: asset)
            item.videoComposition = StoryCreationRendering.videoComposition(asset: asset, zoom: adjustments.zoom, offset: adjustments.offset, framing: adjustments.framing,
                                                                            enhance: adjustments.enhance, link: adjustments.link, colors: adjustments.colors, canvas: canvasEdits)
            installVideoItem(item, on: player)
        }
        playbackNeedsComposition = false
    }

    private func updateTrim(start: Double, end: Double) {
        adjustments.trimStart = start
        adjustments.trimEnd = end
        if let cover = adjustments.coverTime, !videoRange.contains(cover) {
            adjustments.coverTime = nil
        }
        player?.currentItem?.forwardPlaybackEndTime = CMTime(seconds: end, preferredTimescale: 600)
    }

    private func scrubVideo(to time: Double, updateComposition: Bool = true, completion: ((Bool) -> Void)? = nil) {
        guard let player, !busy else {
            completion?(false)
            return
        }
        if updateComposition {
            preparePlayback()
        }
        player.pause()
        stageLayer.playerLayer.isHidden = false
        let range = videoRange
        let position = min(range.upperBound, max(range.lowerBound, time))
        timeline.setPosition(position)
        updateNotePlayhead(at: position)
        updateSoundtrackPlayhead(at: position)
        let frame = CMTime(seconds: previewFrameTime(at: time), preferredTimescale: 600)
        player.seek(to: frame, toleranceBefore: .zero, toleranceAfter: .zero) { finished in
            guard let completion else { return }
            Queue.mainQueue().async { completion(finished) }
        }
        setPlayingState(false)
    }

    func togglePlayback() {
        if source?.videoDuration == nil, soundtrack != nil {
            togglePhotoSoundtrack()
            return
        }
        guard let player, !busy else { return }
        if player.rate != 0 {
            player.pause()
            setPlayingState(false)
        } else {
            let range = videoRange
            let position = timeline.position
            resumePlayback(at: range.contains(position) && position < range.upperBound - 0.05 ? position : range.lowerBound)
        }
    }

    private func finishTimelineEdit(resumingAt time: Double, refreshPausedPreview: Bool = false) {
        let shouldResume = resumeAfterTimelineEdit
        resumeAfterTimelineEdit = false
        if shouldResume {
            resumePlayback(at: time)
        } else if refreshPausedPreview {
            scrubVideo(to: time)
        }
    }

    private func resumePlayback(at time: Double) {
        guard let player, !busy else { return }
        scrubVideo(to: time)
        player.play()
        setPlayingState(true)
    }

    private func suspendPreview() -> PreviewPlayback {
        let playback = PreviewPlayback(position: timeline.position,
                                       playingVideo: (player?.rate ?? 0) != 0, playingPhoto: (photoAudioPlayer?.rate ?? 0) != 0)
        player?.pause()
        photoAudioPlayer?.pause()
        setPlayingState(false)
        return playback
    }

    private func resumePreview(_ playback: PreviewPlayback) {
        guard !closing else { return }
        if playback.playingVideo {
            resumePlayback(at: playback.position)
        } else if playback.playingPhoto, photoAudioPlayer?.rate == 0 {
            togglePhotoSoundtrack()
        }
    }

    func beginMediaFraming(at point: CGPoint) -> Bool {
        guard let source, capture == nil, !busy, !closing, !sharing, !showAdjustment, embeddedCanvas == nil,
              noteCamera == nil, insetGesture == nil, collageEditorWasPlaying == nil, enhanceGestureStart == nil,
              !editingSoundtrack, mediaFramingGesture == nil else { return false }
        if let note = videoInset(at: point) {
            guard beginVideoInset(note, source: source) else { return false }
            videoInsetSelected = true
            publishState()
            return true
        }
        videoInsetSelected = false
        updateVideoInsetSelection(at: timeline.position)
        if let canvas = canvasEdits as? any StoryCameraInsetEdits, let transform = canvas.cameraInset(at: point) {
            return beginPhotoInset(transform, canvas: canvas, source: source)
        }
        let showedVideo = !stageLayer.playerLayer.isHidden
        let playback = suspendPreview()
        let frame: CGImage
        if source.videoDuration != nil, showedVideo {
            guard let videoFrame = source.videoFrame(at: min(playback.position, videoRange.upperBound - 0.01)) else {
                resumePreview(playback)
                return false
            }
            frame = videoFrame
        } else {
            frame = source.frame
        }
        let angle = adjustments.framing?.angle ?? 0
        mediaFramingGesture = MediaFramingGesture(zoom: adjustments.zoom, offset: adjustments.offset,
                                                  framing: adjustments.framing, rawAngle: angle, hasStartedRotating: abs(angle) >= 0.03,
                                                  frame: frame, playback: playback, showedVideo: showedVideo)
        publishState()
        return true
    }

    private func framingSize(for image: CGImage) -> CGSize {
        let size = CGSize(width: image.width, height: image.height)
        return note?.timing.dualVideo == nil ? size : StoryCreationRendering.dualPortraitSize(for: size)
    }

    func changeMediaFraming(translation: CGPoint, scale: CGFloat, anchor: CGPoint) {
        if insetGesture != nil {
            changeInsetPlacement(offset: CGPoint(x: translation.x, y: -translation.y), scale: scale, rotation: 0)
            return
        }
        guard let gesture = mediaFramingGesture, scale.isFinite, scale > 0, scale != 1 || translation != .zero else { return }
        let size = framingSize(for: gesture.frame)
        let framing = StoryCreationRendering.reframedCrop(in: size, zoom: adjustments.zoom, offset: adjustments.offset,
                                                          translation: translation, scale: scale, anchor: anchor, fitsLandscape: adjustments.framing?.fitsLandscape == true)
        adjustments.zoom = framing.zoom
        adjustments.offset = framing.offset
        updatePreview(frame: gesture.frame)
    }

    func rotateMedia(by delta: CGFloat) {
        if insetGesture != nil {
            changeInsetPlacement(offset: .zero, scale: 1, rotation: -delta)
            return
        }
        guard var gesture = mediaFramingGesture, let source, delta.isFinite, delta != 0 else { return }
        gesture.rawAngle = (gesture.rawAngle + delta).remainder(dividingBy: 2 * .pi)
        if !gesture.hasStartedRotating {
            if abs(gesture.rawAngle) >= 0.08 * .pi {
                gesture.hasStartedRotating = true
                gesture.rawAngle = gesture.framing?.angle ?? 0
            }
            mediaFramingGesture = gesture
            return
        }
        mediaFramingGesture = gesture
        let snapped = StoryCreationFraming.snapped(gesture.rawAngle)
        let angle = snapped ?? gesture.rawAngle
        guard angle != (adjustments.framing?.angle ?? 0) else { return }
        if snapped != nil {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .drawCompleted)
        }
        var framing = adjustments.framing ?? StoryCreationFraming(angle: angle, source: source.frame)
        framing.angle = angle
        adjustments.framing = framing
        updatePreview(frame: gesture.frame)
    }

    func endMediaFraming(apply: Bool) {
        if insetGesture != nil {
            endInsetPlacement(apply: apply)
            return
        }
        guard let gesture = mediaFramingGesture else { return }
        mediaFramingGesture = nil
        if !apply {
            adjustments.zoom = gesture.zoom
            adjustments.offset = gesture.offset
            adjustments.framing = gesture.framing
            if !gesture.showedVideo {
                updatePreview()
            }
        }
        if gesture.showedVideo && !gesture.playback.playingVideo {
            scrubVideo(to: gesture.playback.position)
        } else {
            resumePreview(gesture.playback)
        }
        publishState()
    }

    func cancelGesture() {
        endMediaFraming(apply: false)
    }

    func deselectVideoInset() {
        videoInsetSelected = false
        updateVideoInsetSelection(at: timeline.position)
        publishState()
    }

    private func syncPlayheads(playing: Bool, at time: Double) {
        guard !timeline.isInteracting, !noteTimeline.isInteracting, !audioTimeline.isInteracting else { return }
        guard playing else {
            if timeline.isRunning || noteTimeline.isRunning || audioTimeline.isRunning {
                timeline.setPosition(time)
                updateNotePlayhead(at: time)
                updateSoundtrackPlayhead(at: time)
            }
            return
        }
        let end = videoRange.upperBound
        timeline.play(from: time)
        if let timing = note?.timing, timing.dualVideo == nil, timing.trimStart <= timing.trimEnd {
            playMapped(noteTimeline, at: time, until: end, offset: timing.start, trim: timing.trimStart...timing.trimEnd)
        }
        if let audio = soundtrack, audio.timing.trim.lowerBound <= audio.timing.trim.upperBound {
            playMapped(audioTimeline, at: time, until: end, offset: audio.timing.start, trim: audio.timing.trim)
        }
    }

    private func playMapped(_ track: VideoTrimTimeline, at time: Double, until end: Double, offset: Double, trim: ClosedRange<Double>) {
        let run = VideoTrimModel.mappedRun(at: time, until: end, offset: offset, trim: trim)
        track.play(from: run.start, until: run.end, after: run.delay)
    }

    private func refreshPlayheadsIfPlaying() {
        guard let player, player.rate != 0, !timeline.isInteracting, !noteTimeline.isInteracting, !audioTimeline.isInteracting else { return }
        syncPlayheads(playing: true, at: player.currentTime().seconds)
    }

    private func updateNotePlayhead(at time: Double) {
        updateVideoInsetSelection(at: time)
        guard let timing = note?.timing, timing.dualVideo == nil else { return }
        noteTimeline.setPosition(min(timing.trimEnd, max(timing.trimStart, time - timing.start + timing.trimStart)))
    }

    private func previewFrameTime(at time: Double) -> Double {
        let range = videoRange
        return max(range.lowerBound, min(time, range.upperBound - 0.01))
    }

    private func visibleVideoInset(at time: Double) -> StoryCreationVideoNote? {
        let time = previewFrameTime(at: time)
        guard let note, note.timing.dualVideo?.showsInset != false,
              time >= note.timing.start, time < note.timing.end else { return nil }
        return note
    }

    private func updateVideoInsetSelection(at time: Double) {
        guard insetGesture == nil else { return }
        let visible = videoInsetSelected && !busy && !closing && !sharing && !showAdjustment && !editingSoundtrack
            && embeddedCanvas == nil && collageEditorWasPlaying == nil && noteCamera == nil
        let placement = visible ? visibleVideoInset(at: time).map { $0.timing.placement ?? .init() } : nil
        stageLayer.showInsetSelection(placement, showsHandles: true)
    }

    private func videoInset(at point: CGPoint) -> StoryCreationVideoNote? {
        guard let note = visibleVideoInset(at: timeline.position) else { return nil }
        if videoInsetSelected && stageLayer.isInsetResizeHandle(atNormalized: point) { return note }
        let size = CGSize(width: 9, height: 16)
        let frame = (note.timing.placement ?? .init()).frame(in: size)
        let distance = hypot(point.x * size.width - frame.midX, point.y * size.height - frame.midY)
        return distance <= frame.width / 2 ? note : nil
    }

    private func beginVideoInset(_ note: StoryCreationVideoNote, source: Source) -> Bool {
        let position = previewFrameTime(at: timeline.position)
        guard let noteFrame = note.frame(at: position), let frame = source.videoFrame(at: position) else { return false }
        let render: ((StoryCreationVideoNote.Frame) -> CGImage?)?
        if note.timing.dualVideo != nil {
            let preview = StoryCreationRendering.dualVideoPreview(main: frame, note: note, at: position, baseStart: source.videoStart,
                                                                  adjustments: adjustments, canvas: canvasEdits)
            render = preview.map { renderer in { renderer($0.placement) } }
        } else {
            render = StoryCreationRendering.notePlacementPreview(frame, zoom: adjustments.zoom, offset: adjustments.offset,
                                                                 framing: adjustments.framing, enhance: adjustments.enhance, link: adjustments.link, colors: adjustments.colors,
                                                                 canvas: canvasEdits, time: position)
        }
        guard let render, let preview = render(noteFrame) else { return false }
        beginInsetPlacement(noteFrame.placement, constrained: true, preview: preview) { [weak self] placement in
            self?.note?.timing.placement = placement
            return render(.init(image: noteFrame.image, placement: placement))
        }
        return true
    }

    private func beginPhotoInset(_ transform: StoryCameraInsetTransform, canvas: any StoryCameraInsetEdits, source: Source) -> Bool {
        guard source.videoDuration == nil,
              let base = StoryCreationRendering.photo(source.frame, zoom: adjustments.zoom, offset: adjustments.offset, framing: adjustments.framing,
                                                      enhance: adjustments.enhance, link: adjustments.link, colors: adjustments.colors) else { return false }
        let initial = StoryCreationVideoNote.Placement(center: transform.center, widthFraction: transform.widthFraction, rotation: transform.rotation)
        beginInsetPlacement(initial, constrained: false, preview: canvas.renderPhoto(base)) { [weak self] placement in
            var moved = transform
            moved.center = placement.center
            moved.widthFraction = placement.widthFraction
            moved.rotation = placement.rotation ?? 0
            let updated: any StoryCanvasEdits = placement == initial ? canvas : canvas.placingCameraInset(moved)
            self?.canvasEdits = updated
            return updated.renderPhoto(base)
        }
        return true
    }

    private func beginInsetPlacement(_ placement: StoryCreationVideoNote.Placement, constrained: Bool, preview: CGImage,
                                     apply: @escaping (StoryCreationVideoNote.Placement) -> CGImage?) {
        let playback = suspendPreview()
        insetGesture = InsetPlacementGesture(original: placement, current: placement, rawRotation: placement.rotation ?? 0,
                                             constrained: constrained, playback: playback, apply: apply)
        stageLayer.setPreview(preview, animated: false)
        stageLayer.playerLayer.isHidden = true
        stageLayer.showInsetSelection(placement, constrained: constrained, showsHandles: constrained)
        publishState()
    }

    func changeInsetPlacement(offset: CGPoint, scale: CGFloat, rotation: CGFloat) {
        guard var gesture = insetGesture, offset.x.isFinite, offset.y.isFinite, scale.isFinite, scale > 0, rotation.isFinite,
              offset != .zero || scale != 1 || rotation != 0 else { return }
        if offset != .zero {
            gesture.current.center.x = min(1, max(0, gesture.current.center.x + offset.x))
            gesture.current.center.y = min(1, max(0, gesture.current.center.y + offset.y))
        }
        if scale != 1 {
            let range: ClosedRange<CGFloat> = gesture.constrained ? 0.15...0.65 : 0.025...2.0
            let fraction = gesture.current.widthFraction * scale
            gesture.current.widthFraction = min(range.upperBound, max(range.lowerBound, fraction))
        }
        if rotation != 0 {
            gesture.rawRotation = (gesture.rawRotation + rotation).remainder(dividingBy: 2 * .pi)
            let snapped = StoryCreationFraming.snapped(gesture.rawRotation)
            if let snapped, snapped != gesture.current.rotation {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .drawCompleted)
            }
            gesture.current.rotation = snapped ?? gesture.rawRotation
        }
        insetGesture = gesture
        if let preview = gesture.apply(gesture.current) {
            stageLayer.setPreview(preview, animated: false)
        }
        stageLayer.showInsetSelection(gesture.current, constrained: gesture.constrained, showsHandles: gesture.constrained)
    }

    private func endInsetPlacement(apply: Bool) {
        guard let gesture = insetGesture else { return }
        insetGesture = nil
        if !apply, let preview = gesture.apply(gesture.original) {
            stageLayer.setPreview(preview, animated: false)
        }
        updateVideoInsetSelection(at: gesture.playback.position)
        if source?.videoDuration == nil {
            updatePreview()
            resumePreview(gesture.playback)
            publishState()
            return
        }
        if apply, note?.timing.dualVideo != nil, let source {
            updateFilmstrip(source)
        }
        playbackNeedsComposition = true
        if gesture.playback.playingVideo {
            resumePreview(gesture.playback)
        } else {
            scrubVideo(to: gesture.playback.position)
        }
        publishState()
    }

    private func updateNoteTimeline() {
        videoInsetSelected = false
        updateVideoInsetSelection(at: timeline.position)
        noteTimelineSelected = false
        noteThumbnails.set(nil)
        noteTimeline.setThumbnails([])
        guard let note, note.timing.dualVideo == nil else { return }
        let timing = note.timing
        noteTimeline.update(duration: timing.duration, trimStart: timing.trimStart, trimEnd: timing.trimEnd, position: timing.trimStart)
        refreshPlayheadsIfPlaying()
        let asset = AVURLAsset(url: note.file.url)
        let frames = generateVideoScrubberThumbs(for: asset, composition: nil, size: CGSize(width: 60, height: 40), count: 8, gradually: false, blur: false)
        noteThumbnails.set((frames |> deliverOnMainQueue).start(next: { [weak self] images, _ in
            self?.noteTimeline.setThumbnails(images)
        }))
    }

    func removeVideoNoteConfirmed() {
        guard !busy, note != nil else { return }
        note = nil
        updateNoteTimeline()
        playbackNeedsComposition = true
        publishState()
        resumePlayback(at: timeline.position)
    }

    func toggleCameraInsetVisibility() {
        guard !busy, let source, let dual = note?.timing.dualVideo else { return }
        let playback = suspendPreview()
        note?.timing.dualVideo?.showsInset = !dual.showsInset
        playbackNeedsComposition = true
        publishState()
        updateFilmstrip(source)
        if playback.playingVideo {
            resumePreview(playback)
        } else {
            scrubVideo(to: playback.position)
        }
    }

    func toggleVideoNote() {
        if let camera = noteCamera {
            if noteRecording {
                noteFinishing = true
                camera.stopRecording()
                publishState()
            } else {
                stopNoteCamera()
            }
            return
        }
        guard !busy, !closing, source?.videoDuration != nil, note == nil else { return }
        let camera = StoryCreationCamera(recordsVideoNote: true)
        noteCamera = camera
        _ = suspendPreview()
        publishState()
        StoryCreationCamera.requestAccess(for: .video) { [weak self, weak camera] allowed in
            Queue.mainQueue().async {
                guard let self, let camera, self.noteCamera === camera else { return }
                guard allowed else {
                    self.stopNoteCamera()
                    if let window = self.window {
                        alert(for: window, info: L.storyCreationController.videoNoteCameraAccessRequired)
                    }
                    return
                }
                if StoryCreationCamera.needsPermission(for: .audio) {
                    StoryCreationCamera.requestAccess(for: .audio) { [weak self, weak camera] _ in
                        Queue.mainQueue().async {
                            guard let self, let camera, self.noteCamera === camera else { return }
                            self.startNoteCamera(camera)
                        }
                    }
                } else {
                    self.startNoteCamera(camera)
                }
            }
        }
    }

    private func startNoteCamera(_ camera: StoryCreationCamera) {
        camera.onReady = { [weak self, weak camera] ready, _ in
            guard let self, let camera, self.noteCamera === camera else { return }
            guard ready else {
                self.stopNoteCamera()
                if let window = self.window {
                    alert(for: window, info: L.storyCreationController.videoNoteCameraUnavailable)
                }
                return
            }
            let range = self.videoRange
            self.player?.isMuted = true
            self.stageLayer.setNoteCameraLayer(camera.previewLayer)
            self.scrubVideo(to: range.lowerBound) { [weak self, weak camera] finished in
                guard let self, let camera, self.noteCamera === camera else { return }
                if finished {
                    camera.record(maximumDuration: range.upperBound - range.lowerBound)
                } else {
                    self.stopNoteCamera()
                }
            }
        }
        camera.onRecordingStarted = { [weak self, weak camera] _, _ in
            guard let self, let camera, self.noteCamera === camera else { return }
            self.noteRecording = true
            self.player?.play()
            self.publishState()
        }
        camera.onCapture = { [weak self, weak camera] result in
            guard let self, let camera, self.noteCamera === camera else { return }
            self.stopNoteCamera()
            guard case let .video(segments)? = result, let file = segments.first?.file,
                  let track = AVURLAsset(url: file.url).tracks(withMediaType: .video).first,
                  track.timeRange.duration.seconds.isFinite, track.timeRange.duration.seconds > 0 else {
                if let window = self.window {
                    alert(for: window, info: L.storyCreationController.videoNoteRecordingFailed)
                }
                return
            }
            let duration = track.timeRange.duration.seconds
            let timing = StoryCreationVideoNote.Timing(start: self.videoRange.lowerBound, duration: duration, trimEnd: duration)
            self.note = StoryCreationVideoNote(file: file, timing: timing)
            self.updateNoteTimeline()
            self.playbackNeedsComposition = true
            self.publishState()
            self.resumePlayback(at: timing.start)
        }
        camera.start()
    }

    private func stopNoteCamera() {
        let camera = noteCamera
        noteCamera = nil
        noteRecording = false
        noteFinishing = false
        camera?.onReady = nil
        camera?.onCapture = nil
        camera?.onRecordingStarted = nil
        camera?.stop()
        stageLayer.setNoteCameraLayer(nil)
        player?.pause()
        updatePlaybackMute()
        setPlayingState(false)
        publishState()
    }

    func toggleMute() {
        adjustments.muted = adjustments.muted != true
        updatePlaybackMute()
        publishState()
    }

    private func updatePlaybackMute() {
        player?.currentItem?.audioMix = playbackComposition?.audioMix(muted: adjustments.muted == true)
        player?.isMuted = noteCamera != nil || (playbackComposition == nil && adjustments.muted == true)
    }

    func saveMedia() {
        guard let source, let window, !busy, !closing else { return }
        let playback = suspendPreview()
        setBusy(true, showInlineProgress: false)
        let clip = Clip(file: source.file, adjustments: adjustments, note: note, canvas: canvasEdits,
                        collage: source.collage, soundtrack: soundtrack)
        var didPrepare = false
        let prepared = render(clip, forPosting: false)
        |> map { media -> StoryDraftFile? in
            guard let media else { return nil }
            switch media.content {
            case .photo:
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("jpg")
                let file = StoryDraftFile(url, owned: true)
                let bitmap = NSBitmapImageRep(cgImage: media.preview)
                guard let data = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.94]),
                      (try? data.write(to: url, options: .atomic)) != nil else { return nil }
                return file
            case let .video(file, _, _):
                return file
            }
        }
        |> afterDisposed { [weak self] in
            Queue.mainQueue().async {
                guard let self, !self.closing, !didPrepare else { return }
                self.setBusy(false)
                self.resumePreview(playback)
            }
        }
        operation.set(showModalProgress(signal: prepared, for: window, timeout: 0).start(next: { [weak self, weak window] file in
            didPrepare = true
            Queue.mainQueue().async {
                guard let self, let window, !self.closing else { return }
                guard let file else {
                    self.setBusy(false)
                    self.resumePreview(playback)
                    self.showMediaError()
                    return
                }
                self.savePreparedMedia(file, in: window, playback: playback)
            }
        }))
    }

    private func savePreparedMedia(_ file: StoryDraftFile, in window: Window, playback: PreviewPlayback) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Story." + file.url.pathExtension
        panel.beginSheetModal(for: window) { [weak self, weak window] response in
            guard let self, let window, !self.closing else { return }
            guard response == .OK, let url = panel.url else {
                self.setBusy(false)
                self.resumePreview(playback)
                return
            }
            let destination = Result { try SaveMediaDestination(url: url) }
            self.renderQueue.async { [weak self, weak window] in
                let result = destination.flatMap { destination in Result { try destination.copy(from: file.url.path) } }
                Queue.mainQueue().async {
                    guard let self, let window, !self.closing else { return }
                    self.setBusy(false)
                    self.resumePreview(playback)
                    switch result {
                    case .success:
                        FilePanelsHooks.shared?.showSavedPathSuccess(url.path)
                    case .failure:
                        showModalText(for: window, text: L.unscoped.unknownError)
                    }
                }
            }
        }
    }

    func openAdjustments() {
        guard let source, !showAdjustment, !busy else { return }
        let playback = suspendPreview()
        if source.videoDuration != nil, let frame = source.videoFrame(at: playback.position) {
            self.source?.frame = frame
        }
        adjustmentSnapshot = (adjustments, playback)
        enhanceSign = adjustments.enhance < 0 ? -1 : 1
        showAdjustment = true
        adjustmentSection = .adjustments
        updatePreview()
        publishState()
    }

    func selectAdjustmentSection(_ index: Int) {
        guard let section = StoryCreationAdjustmentsView.Section(rawValue: index) else { return }
        adjustmentSection = section
        publishState()
    }

    func setAdjustment(tool raw: String, value: Double) {
        guard let tool = StoryCreationColorSettings.Tool(rawValue: raw) else { return }
        if tool == .enhance {
            adjustments.enhance = CGFloat(value * enhanceSign)
        } else {
            var colors = adjustments.colors ?? StoryCreationColorSettings()
            colors.values[tool.rawValue] = value
            adjustments.colors = colors
        }
        updatePreview()
        publishState()
    }

    func selectTintBand(_ index: Int) {
        guard let band = StoryCreationColorSettings.TintBand(rawValue: index) else { return }
        tintBand = band
        publishState()
    }

    func setTint(rgb: Int, intensity: Double) {
        var colors = adjustments.colors ?? StoryCreationColorSettings()
        var tint = colors.tint(tintBand)
        tint.color = rgb >= 0 ? UInt32(rgb) : nil
        tint.intensity = min(1, max(0, intensity))
        colors.setTint(tint, for: tintBand)
        adjustments.colors = colors
        updatePreview()
        publishState()
    }

    func setBlur(mode raw: Int, intensity: Double) {
        guard let mode = StoryCreationColorSettings.Blur.Mode(rawValue: raw) else { return }
        var colors = adjustments.colors ?? StoryCreationColorSettings()
        var blur = colors.blur ?? StoryCreationColorSettings.Blur()
        blur.mode = mode
        blur.intensity = CGFloat(min(1, max(0, intensity)))
        colors.blur = blur
        adjustments.colors = colors
        updatePreview()
        publishState()
    }

    func moveCurvePoint(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
        guard showAdjustment, adjustmentSection == .curves else { return }
        let gridHeight = max(1, height - 16)
        let column = ((x - 7) / max(1, width - 14) * 4).rounded()
        let index = min(4, max(0, Int(column)))
        let value = Double(min(1, max(0, (height - 8 - y) / gridHeight)))
        var colors = adjustments.colors ?? StoryCreationColorSettings()
        var points = colors.curves[curveChannel.rawValue] ?? StoryCreationColorSettings.identity
        guard points.indices.contains(index), points[index] != value else { return }
        points[index] = value
        colors.curves[curveChannel.rawValue] = points
        adjustments.colors = colors
        updatePreview()
        publishState()
    }

    private var blurGuideBounds: CGSize {
        StoryCreationView.editorPreviewFrame(in: viewportSize).size
    }

    private var isBlurGuideActive: Bool {
        showAdjustment && adjustmentSection == .blur && (adjustments.colors?.blur?.mode ?? .off) != .off
    }

    private func applyBlurGuide(_ blur: StoryCreationColorSettings.Blur) {
        var colors = adjustments.colors ?? StoryCreationColorSettings()
        colors.blur = blur
        adjustments.colors = colors
        updatePreview()
        publishState()
    }

    func dragBlurGuide(x: CGFloat, y: CGFloat, dx: CGFloat, dy: CGFloat, ended: Bool) {
        if ended {
            blurDrag = nil
            blurDragStarted = false
            return
        }
        guard isBlurGuideActive else {
            blurDrag = nil
            blurDragStarted = false
            return
        }
        let bounds = blurGuideBounds
        let grab = CGPoint(x: x, y: y)
        if !blurDragStarted || blurDragGrab != grab {
            blurDragStarted = true
            blurDragGrab = grab
            blurDrag = nil
            let start = blurGuide.sourcePoint(CGPoint(x: x, y: y), in: bounds)
            if let handle = blurGuide.handle(at: start, in: bounds) {
                blurDrag = StoryCreationBlurGuide.Drag(handle: handle, start: start, blur: blurGuide.blur)
            }
        }
        guard let drag = blurDrag else { return }
        let point = blurGuide.sourcePoint(CGPoint(x: x + dx, y: y + dy), in: bounds)
        applyBlurGuide(blurGuide.dragged(drag, to: point))
    }

    func magnifyBlurGuide(_ magnification: CGFloat) {
        guard isBlurGuideActive else { return }
        applyBlurGuide(blurGuide.magnified(by: magnification))
    }

    func rotateBlurGuide(degrees: CGFloat) {
        guard isBlurGuideActive, let next = blurGuide.rotated(byDegrees: degrees) else { return }
        applyBlurGuide(next)
    }

    func selectCurveChannel(_ index: Int) {
        let channels = StoryCreationColorSettings.Channel.allCases
        guard channels.indices.contains(index) else { return }
        curveChannel = channels[index]
        publishState()
    }

    func finishAdjustments(apply: Bool) {
        guard let snapshot = adjustmentSnapshot else {
            showAdjustment = false
            publishState()
            return
        }
        if !apply {
            adjustments = snapshot.adjustments
        }
        adjustmentSnapshot = nil
        showAdjustment = false
        updatePreview()
        publishState()
        if source?.videoDuration != nil, !snapshot.playback.playingVideo {
            scrubVideo(to: snapshot.playback.position)
        }
        resumePreview(snapshot.playback)
    }

    func horizontalEnhance(delta: CGFloat, width: CGFloat) -> Bool {
        guard let source, !busy, !showAdjustment, noteCamera == nil, collageEditorWasPlaying == nil,
              embeddedCanvas == nil, !isEditingCaption else { return false }
        if enhanceGestureStart == nil {
            enhanceGestureStart = adjustments.enhance
            resumeAfterEnhance = (player?.rate ?? 0) != 0
            if source.videoDuration != nil, let frame = source.videoFrame(at: timeline.position) {
                self.source?.frame = frame
            }
        }
        var value = min(1, max(-1, adjustments.enhance + delta * 1.8 / max(1, width)))
        if let start = enhanceGestureStart, start != 0 {
            value = start > 0 ? max(0, value) : min(0, value)
        }
        adjustments.enhance = value
        updatePreview()
        showEnhanceBadge(value)
        return true
    }

    func endHorizontalEnhance() {
        enhanceGestureStart = nil
        if resumeAfterEnhance, !showAdjustment, embeddedCanvas == nil, noteCamera == nil {
            resumePlayback(at: timeline.position)
        }
        resumeAfterEnhance = false
        publishState()
    }

    private func showEnhanceBadge(_ value: CGFloat) {
        hideEnhanceWork?.cancel()
        enhanceLabel = L.story.creationViewEnhanceValue(Int(abs(value) * 100))
        enhanceVisible = true
        publishState()
        let work = DispatchWorkItem { [weak self] in
            self?.enhanceVisible = false
            self?.publishState()
        }
        hideEnhanceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: work)
    }

    func changeDuration(_ hours: Int) {
        guard let context else { return }
        guard hours == 24 || context.isPremium else {
            if let window {
                AppActions.perform(.featureShowPremiumBoarding, context, (window, nil, false, theme, nil))
            }
            return
        }
        storyPeriod = hours
        publishState()
    }

    func cropMedia() {
        guard let context, let source, source.videoDuration == nil, let window, !busy,
              AppActions.isRegistered(.storiesCropStoryPhoto) else { return }
        setBusy(true)
        AppActions.perform(.storiesCropStoryPhoto, context, (window, source.file.url, { [weak self] url in
            let edited = url.map { StoryDraftFile($0, owned: $0 != source.file.url) }
            guard let self, !self.closing else { return }
            self.setBusy(false)
            if let edited, edited.url != source.file.url {
                var updated = self.adjustments
                updated.zoom = 1
                updated.offset = .zero
                updated.framing = nil
                self.load(edited, adjustments: updated, canvas: self.canvasEdits, soundtrack: self.soundtrack, keepOpenedDraft: true)
            }
        }))
    }

    func editTool(_ toolName: String) {
        switch toolName {
        case "draw": editMedia(tool: .draw)
        case "text": editMedia(tool: .text)
        case "stickers": editMedia(tool: .stickers)
        case "link": editMedia(tool: .link)
        default: break
        }
    }

    func clickPreview(at point: CGPoint) {
        guard source != nil, !busy, !closing, !sharing, !showAdjustment, !editingSoundtrack, embeddedCanvas == nil,
              noteCamera == nil, insetGesture == nil, collageEditorWasPlaying == nil, mediaFramingGesture == nil,
              enhanceGestureStart == nil else { return }
        if videoInset(at: point) != nil {
            videoInsetSelected = true
            updateVideoInsetSelection(at: timeline.position)
            if let host = hostView {
                host.window?.makeFirstResponder(host)
            }
            publishState()
            return
        }
        if videoInsetSelected {
            videoInsetSelected = false
            updateVideoInsetSelection(at: timeline.position)
            publishState()
            return
        }
        if isEditingCaption {
            if let host = hostView {
                host.window?.makeFirstResponder(host)
            }
            publishState()
            return
        }
        editMedia(tool: .preview(point))
    }

    private func editMedia(tool: StoryCreationTool) {
        guard let context, !busy, embeddedCanvas == nil, let source, let window else { return }
        guard AppActions.isRegistered(.storiesMakeStoryCanvas) else { return }
        let playback = suspendPreview()
        let frame = source.videoDuration.flatMap { _ in
            source.videoFrame(at: playback.position)
        } ?? source.frame
        let preview: CGImage?
        if let note, note.timing.dualVideo != nil {
            var values = adjustments
            values.link = nil
            preview = StoryCreationRendering.dualVideoPreview(main: frame, note: note, at: playback.position, baseStart: source.videoStart,
                                                              adjustments: values, canvas: nil)?(note.timing.placement ?? .init())
        } else {
            preview = StoryCreationRendering.photo(frame, zoom: adjustments.zoom, offset: adjustments.offset, framing: adjustments.framing,
                                                   enhance: adjustments.enhance, colors: adjustments.colors, note: note?.frame(at: playback.position))
        }
        guard let image = preview else {
            resumePreview(playback)
            return
        }
        let restorePlayback: (StoryCreationSession) -> Void = { session in
            if !playback.playingVideo, source.videoDuration != nil {
                session.scrubVideo(to: playback.position)
            }
            session.resumePreview(playback)
        }
        let setup = StoryCanvasSetup(tool: tool, sourceLocation: source.location?.coordinate, legacyLink: adjustments.link,
                                     previewFrame: StoryCreationView.editorPreviewFrame(in:))
        guard let controller = AppActions.perform(.storiesMakeStoryCanvas, context, (image, setup, canvasEdits, { [weak self] edits in
            guard let self, !self.closing else { return }
            self.canvasEdits = edits
            self.adjustments.link = nil
            self.source?.frame = frame
            self.closeCanvas()
            self.updatePreview()
            restorePlayback(self)
        }, { [weak self] in
            guard let self, !self.closing else { return }
            self.closeCanvas()
            self.publishState()
            restorePlayback(self)
        })) ?? nil else {
            resumePreview(playback)
            return
        }
        embeddedCanvas = controller
        stageLayer.finishDualCameraSwap(revealInset: false)
        let canvasBounds = CGRect(origin: .zero, size: viewportSize)
        controller.loadViewIfNeeded(canvasBounds)
        controller.viewWillAppear(false)
        for subview in canvasHost.subviews { subview.removeFromSuperview() }
        controller.view.frame = canvasBounds
        controller.view.autoresizingMask = [.width, .height]
        canvasHost.addSubview(controller.view)
        publishState()
        window.makeFirstResponder(controller.firstResponder())
        controller.viewDidAppear(true)
    }

    private func closeCanvas() {
        guard let controller = embeddedCanvas else { return }
        controller.viewWillDisappear(false)
        embeddedCanvas = nil
        controller.view.removeFromSuperview()
        controller.viewDidDisappear(false)
        if hostView?.window?.firstResponder is NSText, let host = hostView {
            host.window?.makeFirstResponder(host)
        }
        publishState()
    }

    func cancelCanvas() {
        if let loom = embeddedCanvas as? LoomScreenController, loom.handle("close") {
            return
        }
        _ = embeddedCanvas?.escapeKeyAction()
    }

    func canvasReturn() {
        _ = embeddedCanvas?.returnKeyAction()
    }

    func cancelPicker() {
        closePhotoLibraryPicker?()
    }

    func continueToPrivacy(onPosted: @escaping () -> Void) {
        guard let context, let source, let window, !busy, !closing else { return }
        guard !sharing else { return }
        dismissCaptionMentions()
        if isEditingCaption, let host = hostView {
            host.window?.makeFirstResponder(host)
        }
        sharing = true
        photoAudioPlayer?.pause()
        let wasPlaying = (player?.rate ?? 0) != 0
        let position = timeline.position
        player?.pause()
        setPlayingState(false)
        publishState()
        storeActiveClip()
        let clips = self.clips.isEmpty ? [Clip(file: source.file, adjustments: adjustments, note: note, canvas: canvasEdits, collage: source.collage, soundtrack: soundtrack)] : self.clips
        let submission = StoryCreationSubmission(captions: clips.map { $0.adjustments.caption }, render: { [weak self] in
            guard let self else { return .single(nil) }
            return clips.reduce(Signal<[StoryCreationMedia]?, NoError>.single([])) { accumulated, clip in
                return accumulated |> mapToSignal { [weak self] media -> Signal<[StoryCreationMedia]?, NoError> in
                    guard let self, let media else { return .single(nil) }
                    return self.render(clip, forPosting: true) |> map { rendered in rendered.map { media + [$0] } }
                }
            }
        })
        let presentation = TelegramThemeHooks.shared.darkAppearance()
        let onClosed: () -> Void = { [weak self] in
            guard let self else { return }
            self.sharing = false
            self.publishState()
            if wasPlaying, !self.closing {
                self.resumePlayback(at: position)
            }
        }
        guard let controller = StoryPrivacyModalController(context: context, presentation: presentation, reason: .create(submission), text: clips.first?.adjustments.caption,
            initialCaption: richCaption?.string == clips.first?.adjustments.caption ? richCaption : nil,
            initialPeriodHours: storyPeriod, onPosted: { [weak self] in
                self?.removeOpenedDraft()
                onPosted()
            }, onClosed: onClosed) else {
            onClosed()
            return
        }
        showModal(with: controller, for: window, animationType: .bottomToCenter)
    }

    func chooseSoundtrack() {
        guard let source, let window, !busy, !choosing, !closing else { return }
        let range = videoRange
        let start = source.videoDuration == nil ? 0 : range.lowerBound
        let maximum = source.videoDuration == nil ? 15 : range.upperBound - range.lowerBound
        let playback = suspendPreview()
        choosing = true
        publishState()
        filePanel(with: audioExts + ["aac", "aiff", "flac", "caf"], allowMultiple: false, for: window) { [weak self] paths in
            guard let self else { return }
            self.choosing = false
            guard !self.closing else { return }
            guard let path = paths?.first else {
                self.publishState()
                self.resumePreview(playback)
                return
            }
            self.setBusy(true)
            let signal = Signal<StoryCreationAudioTrack?, NoError> { subscriber in
                let original = StoryDraftFile(URL(fileURLWithPath: path))
                if let audio = StoryCreationAudioTrack(file: original, start: start, maximumDuration: maximum) {
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                        .appendingPathExtension(original.url.pathExtension)
                    let copy = StoryDraftFile(url, owned: true)
                    if (try? FileManager.default.copyItem(at: original.url, to: url)) != nil {
                        subscriber.putNext(StoryCreationAudioTrack(file: copy, start: start, maximumDuration: maximum, title: audio.title))
                    } else {
                        subscriber.putNext(nil)
                    }
                } else {
                    subscriber.putNext(nil)
                }
                subscriber.putCompletion()
                return EmptyDisposable
            } |> runOn(self.renderQueue) |> deliverOnMainQueue
            self.operation.set(signal.start(next: { [weak self] audio in
                guard let self, !self.closing else { return }
                self.setBusy(false)
                guard let audio else {
                    if let window = self.window {
                        alert(for: window, info: L.storyCreationController.audioOpenFailed, onDeinit: { [weak self] in
                            self?.resumePreview(playback)
                        })
                    } else {
                        self.resumePreview(playback)
                    }
                    return
                }
                self.soundtrackSnapshot = self.soundtrack
                self.editingSoundtrack = true
                self.soundtrack = audio
                self.refreshSoundtrack()
            }))
        }
    }

    func beginSoundtrackEdit() {
        guard soundtrack != nil, !editingSoundtrack else { return }
        soundtrackSnapshot = soundtrack
        editingSoundtrack = true
        publishState()
    }

    func finishSoundtrackEdit(apply: Bool) {
        if apply {
            editingSoundtrack = false
            soundtrackSnapshot = nil
            publishState()
        } else {
            soundtrack = soundtrackSnapshot
            editingSoundtrack = false
            soundtrackSnapshot = nil
            refreshSoundtrack()
        }
    }

    func moveSoundtrack() {
        guard source?.videoDuration != nil, soundtrack != nil else { return }
        let range = videoRange
        soundtrack?.timing.start = min(max(range.lowerBound, range.upperBound - 0.01), timeline.position)
        refreshSoundtrack()
    }

    func removeSoundtrack() {
        soundtrack = nil
        refreshSoundtrack()
    }

    private func refreshSoundtrack() {
        player?.pause()
        setPlayingState(false)
        playbackNeedsComposition = true
        updateSoundtrackTimeline()
        publishState()
        if source?.videoDuration != nil {
            scrubVideo(to: timeline.position)
        }
    }

    private func updateSoundtrackTimeline() {
        soundtrackWaveform.set(nil)
        audioTimeline.setThumbnails([])
        clearPhotoAudioPlayer()
        guard let soundtrack else { return }
        let trim = soundtrack.timing.trim
        let limit = source?.videoDuration == nil ? 15 : StoryCreationRendering.maximumVideoDuration
        audioTimeline.maximumDuration = limit
        audioTimeline.update(duration: soundtrack.duration, trimStart: trim.lowerBound, trimEnd: trim.upperBound, position: trim.lowerBound)
        refreshPlayheadsIfPlaying()
        if source?.videoDuration == nil {
            installPhotoSoundtrack(soundtrack)
        }
        let signal = Signal<[CGImage], NoError> { subscriber in
            subscriber.putNext(soundtrack.waveform())
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(.concurrentDefaultQueue()) |> deliverOnMainQueue
        soundtrackWaveform.set(signal.start(next: { [weak self] frames in
            self?.audioTimeline.setThumbnails(frames)
        }))
    }

    private func updateSoundtrackPlayhead(at time: Double) {
        guard let audio = soundtrack else { return }
        let trim = audio.timing.trim
        audioTimeline.setPosition(min(trim.upperBound, max(trim.lowerBound, time - audio.timing.start + trim.lowerBound)))
    }

    private func seekSoundtrack(to time: Double, updateComposition: Bool = true) {
        guard let audio = soundtrack else { return }
        let trim = audio.timing.trim
        let position = max(trim.lowerBound, min(time, trim.upperBound - 0.01))
        if source?.videoDuration != nil {
            scrubVideo(to: audio.timing.start + position - trim.lowerBound, updateComposition: updateComposition)
        } else if let player = photoAudioPlayer {
            player.pause()
            audioTimeline.setPosition(position)
            player.seek(to: CMTime(seconds: audio.sourceStart + position, preferredTimescale: 600),
                        toleranceBefore: .zero, toleranceAfter: .zero)
            setPlayingState(false)
        }
    }

    func setSoundtrackVolume(_ value: Float) {
        soundtrack?.timing.volume = value
        guard let audio = soundtrack else { return }
        if let playbackComposition {
            var updated = playbackComposition
            updated.soundtrackLevels = playbackComposition.soundtrackLevels.mapValues { _ in audio.volume }
            self.playbackComposition = updated
            updatePlaybackMute()
        }
        updatePhotoSoundtrackVolume(audio.volume)
        publishState()
    }

    private func installPhotoSoundtrack(_ audio: StoryCreationAudioTrack) {
        let item = AVPlayerItem(url: audio.file.url)
        let player = AVPlayer(playerItem: item)
        photoAudioPlayer = player
        updatePhotoSoundtrackVolume(audio.volume)
        photoAudioSync = VideoTrimPlaybackSync(player: player, time: { [weak player] in
            return player?.currentTime().seconds ?? 0
        }, isActive: { [weak self, weak player] in
            guard let self, let player else { return false }
            return self.photoAudioPlayer === player
        }, handler: { [weak self] playing, time in
            guard let self, !self.audioTimeline.isInteracting else { return }
            let position = time - audio.sourceStart
            if playing {
                self.audioTimeline.play(from: position, until: audio.timing.trim.upperBound)
            } else if self.audioTimeline.isRunning {
                self.audioTimeline.setPosition(position)
            }
        })
        photoAudioEndObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            self?.setPlayingState(false)
        }
    }

    private func clearPhotoAudioPlayer() {
        if let photoAudioEndObserver {
            NotificationCenter.default.removeObserver(photoAudioEndObserver)
        }
        photoAudioSync = nil
        photoAudioEndObserver = nil
        photoAudioPlayer?.pause()
        photoAudioPlayer = nil
    }

    private func updatePhotoSoundtrackVolume(_ volume: Float) {
        guard let item = photoAudioPlayer?.currentItem else { return }
        let mix = AVMutableAudioMix()
        mix.inputParameters = item.asset.tracks(withMediaType: .audio).map { track in
            let parameters = AVMutableAudioMixInputParameters(track: track)
            parameters.setVolume(volume, at: .zero)
            return parameters
        }
        item.audioMix = mix
    }

    private func togglePhotoSoundtrack() {
        guard !busy, let player = photoAudioPlayer, let audio = soundtrack else { return }
        if player.rate != 0 {
            player.pause()
            setPlayingState(false)
        } else {
            let trim = audio.timing.trim
            let position = audioTimeline.position
            let start = trim.contains(position) && position < trim.upperBound - 0.05 ? position : trim.lowerBound
            player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: audio.sourceStart + trim.upperBound, preferredTimescale: 600)
            player.seek(to: CMTime(seconds: audio.sourceStart + start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            player.play()
            setPlayingState(true)
        }
    }

    private func render(_ clip: Clip, forPosting: Bool) -> Signal<StoryCreationMedia?, NoError> {
        let canvas = forPosting ? clip.canvas?.forPosting() : clip.canvas
        return Signal<CGImage?, NoError> { subscriber in
            subscriber.putNext(clip.collage == nil ? StoryCreationRendering.readPhoto(clip.file.url) : nil)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        |> runOn(renderQueue)
        |> mapToSignal { photo in
            let adjustments = clip.preparedAdjustments(photo: photo)
            if let photo {
                guard let base = StoryCreationRendering.photo(photo, zoom: adjustments.zoom, offset: adjustments.offset, framing: adjustments.framing,
                                                              enhance: adjustments.enhance, link: adjustments.link, colors: adjustments.colors) else { return .single(nil) }
                let areas = (adjustments.link.map { [$0.area] } ?? []) + (clip.canvas?.mediaAreas ?? [])
                let still = {
                    let image = canvas?.renderPhoto(base) ?? base
                    return StoryCreationMedia(preview: image, dimensions: PixelDimensions(width: Int32(image.width), height: Int32(image.height)),
                                              content: .photo, mediaAreas: areas, caption: adjustments.caption)
                }
                if var soundtrack = clip.soundtrack {
                    soundtrack.timing.start = 0
                    let duration = min(15, soundtrack.selectedDuration)
                    let poster = canvas?.renderPhoto(base) ?? base
                    let frames = canvas?.hasAnimation == true ? canvas?.animatedPhotoFrames(base) : nil
                    return StoryCreationAudioTrack.makePhotoVideo(poster, duration: duration) |> mapToSignal { file in
                        guard let file else { return .single(nil) }
                        return StoryCreationRendering.video(file, zoom: 1, offset: .zero, enhance: 0, coverTime: nil,
                                                            trimEnd: duration, soundtrack: soundtrack, photoFrames: frames) |> map { media in
                            var media = media
                            media?.mediaAreas = areas
                            media?.caption = adjustments.caption
                            return media
                        }
                    }
                }
                guard let canvas, canvas.hasAnimation else { return .single(still()) }
                return canvas.renderAnimatedPhoto(base) |> mapToSignal { url in
                    guard let url else { return .single(still()) }
                    let video = StoryDraftFile(url, owned: true)
                    return StoryCreationRendering.video(video, zoom: 1, offset: .zero, enhance: 0, coverTime: nil) |> map { media in
                        var media = media
                        media?.mediaAreas = areas
                        media?.caption = adjustments.caption
                        return media
                    }
                }
            }
            return StoryCreationRendering.video(clip.file, zoom: adjustments.zoom, offset: adjustments.offset, framing: adjustments.framing, enhance: adjustments.enhance, coverTime: adjustments.coverTime, link: adjustments.link, trimStart: adjustments.trimStart, trimEnd: adjustments.trimEnd, muted: adjustments.muted == true, colors: adjustments.colors, note: clip.note, canvas: canvas, collage: clip.collage, soundtrack: clip.soundtrack)
            |> map { media in
                var media = media
                media?.caption = adjustments.caption
                return media
            }
        }
    }

    func toggleCamera() {
        if capture != nil {
            stopCamera()
            return
        }
        guard !busy, !closing, !requestingCamera else { return }
        requestingCamera = true
        cameraMessage = L.storyCreationController.openingCamera
        publishState()
        StoryCreationCamera.requestAccess(for: .video) { [weak self] allowed in
            Queue.mainQueue().async {
                guard let self, !self.closing else { return }
                self.requestingCamera = false
                guard allowed else {
                    self.cameraMessage = L.storyCreationController.cameraAccessOff
                    self.publishState()
                    if let window = self.window {
                        alert(for: window, info: L.storyCreationController.cameraAccessRequired)
                    }
                    return
                }
                guard !self.busy, !self.choosing, self.source == nil else {
                    self.publishState()
                    return
                }
                self.startCamera()
            }
        }
    }

    private func startCamera() {
        player?.pause()
        stageLayer.playerLayer.isHidden = true
        cameraMessage = L.storyCreationController.openingCamera
        let capture = StoryCreationCamera()
        self.capture = capture
        stageLayer.cameraLayer = capture.previewLayer
        capture.onReady = { [weak self, weak capture] ready, capabilities in
            guard let self, let capture, self.capture === capture else { return }
            let wasReady = self.cameraReady
            self.cameraReady = ready
            self.cameraCapabilities = capabilities
            if ready {
                if !wasReady {
                    self.stageLayer.setCameraReady()
                }
                self.publishState()
            } else {
                self.cameraMessage = L.storyCreationController.noCameraAvailable
                if self.dualTake != nil {
                    self.endRecording()
                    self.awaitDualCapture()
                    return
                }
                self.stopCamera()
            }
        }
        capture.onSwitchCompleted = { [weak self, weak capture] in
            guard let self, let capture, self.capture === capture else { return }
            self.completeCameraSwitch()
        }
        capture.onRecordingStarted = { [weak self, weak capture] startedAt, elapsed in
            guard let self, let capture, self.capture === capture, self.recording else { return }
            self.dualTake?.primary.startedAt = startedAt
            guard !self.capturePending else { return }
            self.completeCameraSwitch()
            self.startRecordingClock(at: startedAt, elapsed: elapsed)
        }
        capture.onCapture = { [weak self, weak capture] result in
            guard let self, let capture, self.capture === capture, !self.closing else { return }
            if self.dualTake != nil {
                self.acceptDualCapture(result, secondary: false)
            } else {
                self.finishCameraCapture(result, zoom: self.captureZoom)
            }
        }
        capture.start()
        if choosing {
            capture.setPreviewPaused(true)
        }
        publishState()
    }

    func setVideoMode(_ video: Bool) {
        guard videoMode != video else { return }
        videoMode = video
        publishState()
    }

    private func finishCameraCaptureState() {
        resetShutterGesture()
        stopRecordingClock()
        recording = false
        recordingLocked = false
        capturePending = false
        completeCameraSwitch()
    }

    private func finishCameraCapture(_ result: StoryCameraCapture?, zoom: CGFloat, lostDualCamera: Bool = false) {
        let wasRecording = recording
        finishCameraCaptureState()
        switch result {
        case let .photo(file):
            useCapturedFile(file, zoom: zoom, lostDualCamera: lostDualCamera)
        case let .video(segments):
            useRecordedSegments(segments, lostDualCamera: lostDualCamera)
        case nil:
            if !cameraReady, capture != nil { stopCamera() }
            publishState()
            if wasRecording, let window {
                alert(for: window, info: L.storyCreationController.videoRecordingFailed)
            } else {
                showMediaError()
            }
        }
    }

    func toggleDualCamera() {
        let canUseDual = cameraReady && cameraCapabilities.alternateDeviceID != nil && collage == nil
        let canChange = !busy && !recording && !capturePending
        guard canUseDual, canChange, !switchingCamera, !choosing, microphoneRequest == nil else { return }
        if secondaryCapture != nil {
            stopDualCamera()
            publishState()
            return
        }
        guard let device = cameraCapabilities.alternateDeviceID else { return }
        let camera = StoryCreationCamera(preferredDeviceID: device, allowsAudio: false)
        secondaryCapture = camera
        camera.onReady = { [weak self, weak camera] ready, _ in
            guard let self, let camera, self.secondaryCapture === camera else { return }
            self.dualReady = ready
            if ready {
                self.updateDualPreview()
                if self.choosing { camera.setPreviewPaused(true) }
            } else {
                if self.dualTake != nil {
                    self.endRecording()
                    self.awaitDualCapture()
                } else {
                    self.stopDualCamera()
                    if let window = self.window {
                        alert(for: window, info: L.storyCreationController.dualCameraOpenFailed)
                    }
                }
            }
            self.publishState()
        }
        camera.onRecordingStarted = { [weak self, weak camera] startedAt, _ in
            guard let self, let camera, self.secondaryCapture === camera else { return }
            self.dualTake?.secondary.startedAt = startedAt
        }
        camera.onCapture = { [weak self, weak camera] result in
            guard let self, let camera, self.secondaryCapture === camera else { return }
            self.acceptDualCapture(result, secondary: true)
        }
        camera.start()
        publishState()
    }

    func swapDualCamera() {
        guard canMoveDualPreview else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let lastCameraSwitch, now - lastCameraSwitch < StoryDualCameraMotion.duration { return }
        lastCameraSwitch = now
        if recording {
            dualTake?.switches.append(now)
            (dualSwapped ? secondaryCapture : capture)?.updateRecordingZoom(1, at: now)
            (dualSwapped ? capture : secondaryCapture)?.updateRecordingZoom(captureZoom, at: now)
        }
        dualSwapped.toggle()
        updateDualPreview()
        publishState()
    }

    func setDualCorner(_ corner: StoryDualCameraCorner) {
        dualCorner = corner
        dualTake?.corner = corner
        UserDefaults.standard.set(corner.rawValue, forKey: "StoryDualCameraCorner")
    }

    private func updateDualPreview() {
        let secondary = dualReady ? secondaryCapture?.previewLayer : nil
        stageLayer.setDualCameraLayers(background: dualSwapped ? secondary : capture?.previewLayer,
                                       inset: dualSwapped ? capture?.previewLayer : secondary, corner: dualCorner)
        setCaptureZoom(captureZoom)
    }

    private func stopDualCamera() {
        let camera = secondaryCapture
        secondaryCapture = nil
        dualReady = false
        dualSwapped = false
        updateDualPreview()
        camera?.onReady = nil
        camera?.onCapture = nil
        camera?.onRecordingStarted = nil
        camera?.stop()
    }

    private func awaitDualCapture() {
        guard dualTake != nil, dualDeadline == nil else { return }
        let deadline = DispatchWorkItem { [weak self] in
            guard let self, var take = self.dualTake else { return }
            self.dualTake = nil
            self.dualDeadline = nil
            self.stopCamera()
            take.finish(nil, secondary: false)
            take.finish(nil, secondary: true)
            self.finishDualCapture(take)
        }
        dualDeadline = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: deadline)
    }

    private func acceptDualCapture(_ result: StoryCameraCapture?, secondary: Bool) {
        guard !closing, var take = dualTake else { return }
        take.finish(result, secondary: secondary)
        dualTake = take
        if take.isComplete {
            dualTake = nil
            dualDeadline?.cancel()
            dualDeadline = nil
            if !dualReady { stopDualCamera() }
            finishDualCapture(take)
        } else if !secondary && recording {
            capturePending = true
            stopRecordingClock()
            secondaryCapture?.stopRecording()
            awaitDualCapture()
            publishState()
        }
    }

    private func finishDualCapture(_ take: StoryDualCameraTake) {
        let fallback = take.main.result ?? take.inset.result
        let fallbackZoom = take.main.result == nil ? 1 : take.zoom
        switch (take.main.result, take.inset.result) {
        case let (.photo(main), .photo(inset)):
            editDualCameraPhoto(main: main, inset: inset, zoom: take.zoom, corner: take.corner)
        case (.video, .video):
            guard case let .video(primary)? = take.primary.result, case let .video(secondary)? = take.secondary.result,
                  let main = primary.first, let inset = secondary.first,
                  let mainStart = take.primary.startedAt, let insetStart = take.secondary.startedAt else {
                finishCameraCapture(fallback, zoom: fallbackZoom, lostDualCamera: true)
                return
            }
            let swaps = (take.swapped ? [0.0] : []) + take.switches.map { max(0, $0 - mainStart) }
            let video = StoryDualCameraVideo(mainZoom: main.zoom, insetZoom: inset.zoom, swaps: swaps)
            guard let overlay = StoryCreationRendering.dualCameraNote(main: AVURLAsset(url: main.file.url), inset: inset.file,
                                                                      offset: insetStart - mainStart, corner: take.corner, video: video) else {
                finishCameraCapture(fallback, zoom: fallbackZoom, lostDualCamera: true)
                return
            }
            finishCameraCaptureState()
            load(main.file, note: overlay, initializeFraming: false, cameraCapture: true) { [weak self] in
                self?.clips = []
                self?.clipIndex = 0
            }
            return
        default:
            finishCameraCapture(fallback, zoom: fallbackZoom, lostDualCamera: true)
        }
    }

    private func editDualCameraPhoto(main: StoryDraftFile, inset: StoryDraftFile, zoom: CGFloat, corner: StoryDualCameraCorner) {
        finishCameraCaptureState()
        setBusy(true)
        let referenceSize = CGSize(width: 1080, height: 1920)
        let frame = corner.placement(in: referenceSize).frame(in: referenceSize)
        let makeInset = StoriesHooks.shared.makeStoryCameraInset
        let prepare = Signal<(any StoryCanvasEdits)?, NoError> { subscriber in
            let layer = StoryCreationRendering.readPhoto(inset.url).flatMap { makeInset?($0, frame, referenceSize) }
            subscriber.putNext(layer)
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(renderQueue) |> deliverOnMainQueue
        operation.set(prepare.start(next: { [weak self] canvas in
            guard let self, !self.closing else { return }
            self.setBusy(false)
            self.useCapturedFile(main, zoom: zoom, lostDualCamera: canvas == nil, canvas: canvas)
        }))
    }

    private func useRecordedSegments(_ segments: [StoryRecordedSegment], lostDualCamera: Bool = false) {
        guard let first = segments.first else { return }
        let multiple = segments.count > 1
        guard multiple || first.zoom.needsRendering else {
            useCapturedFile(first.file, zoom: 1, lostDualCamera: lostDualCamera)
            return
        }
        setBusy(true)
        let signal = multiple ? StoryCreationRendering.joinCameraSegments(segments) : StoryCreationRendering.renderCaptureZoom(first.file, zoom: first.zoom)
        operation.set((signal |> deliverOnMainQueue).start(next: { [weak self] rendered in
            guard let self, !self.closing else { return }
            self.setBusy(false)
            if let rendered {
                self.useCapturedFile(rendered, zoom: 1, lostDualCamera: lostDualCamera)
            } else if multiple {
                self.load(first.file, initializeFraming: false, cameraCapture: true) { [weak self] in
                    guard let self else { return }
                    self.clips = segments.map { Clip(file: $0.file) }
                    self.clipIndex = 0
                    if let window = self.window {
                        alert(for: window, info: L.storyCreationController.joinRecordingsFailed)
                    }
                }
            } else {
                self.useCapturedFile(first.file, zoom: 1, zoomFailed: true, lostDualCamera: lostDualCamera)
            }
        }))
    }

    private func useCapturedFile(_ file: StoryDraftFile, zoom: CGFloat, zoomFailed: Bool = false, lostDualCamera: Bool = false,
                                 canvas: (any StoryCanvasEdits)? = nil) {
        let onLoaded = { [weak self] in
            guard let window = self?.window else { return }
            if lostDualCamera {
                alert(for: window, info: L.storyCreationController.combineCamerasFailed)
            } else if zoomFailed {
                alert(for: window, info: L.storyCreationController.recordingZoomFailed)
            }
        }
        if collage != nil {
            addCollageTiles([file], onAdded: onLoaded)
        } else {
            load(file, adjustments: .init(zoom: zoom), canvas: canvas, initializeFraming: false, cameraCapture: true) { [weak self] in
                self?.clips = []
                self?.clipIndex = 0
                onLoaded()
            }
        }
    }

    private func stopCamera() {
        resetShutterGesture()
        stopRecordingClock()
        microphoneRequest = nil
        switchingCamera = false
        lastCameraSwitch = nil
        cameraReady = false
        cameraCapabilities = .init()
        recordingLocked = false
        capturePending = false
        recording = false
        captureZoom = 1
        let camera = capture
        capture = nil
        dualDeadline?.cancel()
        dualDeadline = nil
        dualTake = nil
        stopDualCamera()
        camera?.onReady = nil
        camera?.onCapture = nil
        camera?.onRecordingStarted = nil
        camera?.onSwitchCompleted = nil
        camera?.stop()
        publishState()
    }

    func switchCamera() {
        guard let capture, cameraReady, cameraCapabilities.canSwitch, !busy, !capturePending, !switchingCamera,
              !choosing, !closing else { return }
        if secondaryCapture != nil {
            swapDualCamera()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if let lastCameraSwitch, now - lastCameraSwitch < 1 { return }
        lastCameraSwitch = now
        switchingCamera = true
        if recording {
            stopRecordingClock()
        }
        stageLayer.beginCameraSwitch()
        publishState()
        capture.switchDevice()
    }

    private func completeCameraSwitch() {
        guard switchingCamera else { return }
        switchingCamera = false
        stageLayer.setCameraReady()
        publishState()
    }

    func editEditorCollage() {
        guard !busy, !choosing, !recording, !capturePending, !showAdjustment, collageTileEdit == nil, noteCamera == nil,
              collageEditorWasPlaying == nil, let source, let retained = source.collage else { return }
        collageEditorWasPlaying = (player?.rate ?? 0) != 0
        player?.pause()
        setPlayingState(false)
        stageLayer.playerLayer.isHidden = true
        collage = retained.grid
        collageTiles = retained.tiles
        stageLayer.setCollage(collage, tiles: collageTiles)
        publishState()
    }

    func selectCollage(rowsKey: String) {
        let rows = rowsKey.split(separator: "-").compactMap { Int($0) }
        guard !rows.isEmpty, !busy, collageTiles.isEmpty else { return }
        stopDualCamera()
        collage = StoryPhotoCollage(rows: rows)
        videoMode = false
        setCaptureZoom(1)
        stageLayer.setCollage(collage, tiles: collageTiles)
        publishState()
    }

    func cancelCollage() {
        let wasPlaying = collageEditorWasPlaying
        clearCollageSelection()
        if let wasPlaying {
            if wasPlaying {
                resumePlayback(at: timeline.position)
            } else {
                scrubVideo(to: timeline.position)
            }
        }
    }

    private func clearCollageSelection() {
        collageEditorWasPlaying = nil
        collage = nil
        collageTiles.removeAll()
        stageLayer.setCollage(nil, tiles: [])
        publishState()
    }

    private func addCollageTiles(_ files: [StoryDraftFile], onAdded: (() -> Void)? = nil) {
        guard let collage, !files.isEmpty else { return }
        guard files.count <= collage.count - collageTiles.count else {
            if let window {
                alert(for: window, info: L.storyCreationController.collageFileLimit)
            }
            return
        }
        setBusy(true)
        let signal = Signal<[StoryCollageTile]?, NoError> { subscriber in
            let tiles = files.compactMap { StoryCollageTile(file: $0) }
            subscriber.putNext(tiles.count == files.count ? tiles : nil)
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(renderQueue) |> deliverOnMainQueue
        operation.set(signal.start(next: { [weak self] tiles in
            guard let self, !self.closing else { return }
            self.setBusy(false)
            guard let tiles else {
                self.showMediaError()
                return
            }
            self.collageTiles.append(contentsOf: tiles)
            self.stageLayer.setCollage(collage, tiles: self.collageTiles)
            self.publishState()
            onAdded?()
        }))
    }

    func reorderCollage(from start: Int, to end: Int) {
        guard collageReady, collageTileEdit == nil, !busy,
              collageTiles.indices.contains(start), collageTiles.indices.contains(end) else { return }
        collageTiles.swapAt(start, end)
        stageLayer.setCollage(collage, tiles: collageTiles)
        publishState()
    }

    func removeLastCollageTile() {
        guard !busy, !collageTiles.isEmpty else { return }
        collageTiles.removeLast()
        stageLayer.setCollage(collage, tiles: collageTiles)
        publishState()
    }

    func beginCollageTileEdit(at index: Int) {
        guard !busy, collageTileEdit == nil, collageTiles.indices.contains(index) else { return }
        let tile = collageTiles[index]
        collageTileEdit = (index, tile)
        collageTilePlaying = false
        stageLayer.beginCollageTileEdit(at: index, tile: tile)
        publishState()
        guard let duration = tile.videoDuration, let range = tile.range else { return }
        collageTimeline.update(duration: duration, trimStart: range.lowerBound, trimEnd: range.upperBound, position: range.lowerBound)
        collageTimeline.setThumbnails([])
        seekCollageTrim(to: range.lowerBound)
        let asset = AVURLAsset(url: tile.file.url)
        let frames = generateVideoScrubberThumbs(for: asset, composition: nil, size: CGSize(width: 60, height: 40), count: 8, gradually: false, blur: false)
        collageThumbnails.set((frames |> deliverOnMainQueue).start(next: { [weak self] images, _ in
            self?.collageTimeline.setThumbnails(images)
        }))
    }

    func changeCollageFraming(delta: CGPoint, scale: CGFloat, anchor: CGPoint, viewport: CGSize) {
        guard var edit = collageTileEdit, scale.isFinite, scale > 0 else { return }
        let old = edit.tile.framing.constrained(imageSize: edit.tile.displaySize, in: viewport)
        let zoom = min(4, max(1, old.zoom * scale))
        let factor = zoom / old.zoom
        let framing = StoryCollageFraming(zoom: zoom, offset: CGPoint(
            x: anchor.x + (old.offset.x - anchor.x) * factor + delta.x,
            y: anchor.y + (old.offset.y - anchor.y) * factor + delta.y))
            .constrained(imageSize: edit.tile.displaySize, in: viewport)
        edit.tile.framing = framing
        collageTileEdit = edit
        stageLayer.updateCollageFraming(framing, at: edit.index)
    }

    private func seekCollageTrim(to time: Double) {
        guard let edit = collageTileEdit, let range = edit.tile.range else { return }
        let position = max(range.lowerBound, min(time, range.upperBound - 0.01))
        collageTimeline.setPosition(position)
        stageLayer.seekCollageTrim(to: edit.tile.videoStart + position)
    }

    func toggleCollageClipPlayback() {
        guard let edit = collageTileEdit, let range = edit.tile.range else { return }
        let position = collageTimeline.position
        let start = range.contains(position) && position < range.upperBound - 0.05 ? position : range.lowerBound
        stageLayer.toggleCollageClipPlayback(from: edit.tile.videoStart + start, to: edit.tile.videoStart + range.upperBound)
    }

    func setCollageClipVolume(_ value: Float) {
        collageTileEdit?.tile.volume = value
        if let edit = collageTileEdit {
            stageLayer.updateCollageVolume(edit.tile.playbackVolume)
        }
        publishState()
    }

    func finishCollageTileEdit(apply: Bool) {
        if apply, let edit = collageTileEdit {
            collageTiles[edit.index] = edit.tile
        }
        collageTileEdit = nil
        collageTilePlaying = false
        collageThumbnails.set(nil)
        stageLayer.setCollage(collage, tiles: collageTiles)
        publishState()
    }

    func finishCollage() {
        guard !busy, !closing, collageTileEdit == nil, let collage, collageReady else { return }
        let tiles = collageTiles
        if let first = tiles.first, tiles.contains(where: { $0.videoDuration != nil }) {
            let retained = StoryVideoCollage(grid: collage, tiles: tiles)
            let resumeAt = collageEditorWasPlaying.map { (position: timeline.position, playing: $0) }
            let editing = resumeAt != nil
            load(first.file, adjustments: editing ? adjustments : .init(), note: editing ? note : nil,
                 canvas: editing ? canvasEdits : nil, collage: retained, soundtrack: editing ? soundtrack : nil, keepOpenedDraft: editing, resumeAt: resumeAt) { [weak self] in
                self?.clearCollageSelection()
                if !editing {
                    self?.clips = []
                    self?.clipIndex = 0
                }
            }
            return
        }
        let signal = Signal<StoryDraftFile?, NoError> { subscriber in
            subscriber.putNext(collage.write(tiles.map(\.poster), framing: tiles.map(\.framing)))
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(renderQueue)
        setBusy(true)
        operation.set((signal |> deliverOnMainQueue).start(next: { [weak self] file in
            guard let self, !self.closing else { return }
            self.setBusy(false)
            guard let file else {
                self.showMediaError()
                return
            }
            self.load(file) { [weak self] in
                self?.cancelCollage()
                self?.clips = []
                self?.clipIndex = 0
            }
        }))
    }

    func magnifyCamera(by amount: CGFloat) {
        guard !busy, capture != nil, collage == nil else { return }
        setCaptureZoom(captureZoom * (1 + amount))
    }

    private func setCaptureZoom(_ value: CGFloat) {
        let zoom = min(4, max(1, value))
        if recording, zoom != captureZoom {
            (dualSwapped ? secondaryCapture : capture)?.updateRecordingZoom(zoom)
        }
        captureZoom = zoom
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stageLayer.cameraLayer?.setAffineTransform(CGAffineTransform(scaleX: captureZoom, y: captureZoom))
        CATransaction.commit()
    }

    func activateShutter() {
        captureAction()
    }

    func setShutterPressed(_ pressed: Bool) {
        if pressed {
            shutterDelta = .zero
            pressShutter()
        } else {
            releaseShutter(shutterDelta)
        }
    }

    func dragShutterControl(dx: CGFloat, up: CGFloat) {
        shutterDelta = CGPoint(x: dx, y: up)
        dragShutter(shutterDelta)
    }

    private func captureAction() {
        guard microphoneRequest == nil else { return }
        if recording || videoMode {
            toggleRecording()
        } else {
            takePhoto()
        }
    }

    private func takePhoto() {
        guard canStartCameraCapture, !busy, !choosing, !recording, !capturePending, !switchingCamera else { return }
        capturePending = true
        if collage == nil {
            stageLayer.flashCameraShutter()
        }
        if let secondaryCapture, dualReady {
            dualTake = StoryDualCameraTake(swapped: dualSwapped, corner: dualCorner, zoom: captureZoom)
            secondaryCapture.photo()
            awaitDualCapture()
        }
        capture?.photo()
        publishState()
    }

    private func pressShutter() {
        guard canStartCameraCapture, !busy, !choosing, !capturePending, microphoneRequest == nil,
              (!switchingCamera || recording), !recording || recordingLocked else { return }
        shutterDown = true
        stoppingLockedRecording = recordingLocked
        guard !recording, !videoMode else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.shutterDown else { return }
            self.shutterHoldRequested = true
            self.beginRecording(locked: false)
        }
        shutterTimer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: item)
    }

    private func dragShutter(_ delta: CGPoint) {
        guard shutterDown, recording, !recordingLocked, !stoppingLockedRecording else { return }
        let hint = StoryCaptureHoldHint(offset: delta, canFlip: cameraCapabilities.canSwitch)
        if recordingHint != hint {
            recordingHint = hint
            publishState()
        }
        if delta.x < 30 {
            flippedDuringHold = false
        }
        if hint == .flip, delta.x > 60, !flippedDuringHold, !switchingCamera {
            flippedDuringHold = true
            switchCamera()
        }
        if hint == .zoom {
            setCaptureZoom(recordingBaseZoom + max(0, delta.y - 10) / 60)
        }
    }

    private func releaseShutter(_ delta: CGPoint) {
        guard shutterDown else { return }
        let stopHandsFree = stoppingLockedRecording
        let wasHold = shutterHoldRequested
        resetShutterGesture()
        if recording {
            if stopHandsFree {
                endRecording()
            } else if !recordingLocked {
                if StoryCaptureHoldHint(offset: delta) == .releaseToLock {
                    recordingLocked = true
                    publishState()
                } else {
                    endRecording()
                }
            }
        } else if !wasHold {
            captureAction()
        }
    }

    private func resetShutterGesture() {
        shutterTimer?.cancel()
        shutterTimer = nil
        shutterDown = false
        shutterHoldRequested = false
        stoppingLockedRecording = false
        flippedDuringHold = false
    }

    private func toggleRecording() {
        if recording {
            endRecording()
        } else {
            beginRecording(locked: true)
        }
    }

    private func beginRecording(locked: Bool, requestMicrophone: Bool = true) {
        guard canStartCameraCapture, !choosing, !closing, !busy, !switchingCamera, !collageReady, collageTileEdit == nil, !recording,
              !capturePending, microphoneRequest == nil, let capture else { return }
        if requestMicrophone, StoryCreationCamera.needsPermission(for: .audio) {
            let request = UUID()
            microphoneRequest = request
            StoryCreationCamera.requestAccess(for: .audio) { [weak self, weak capture] _ in
                Queue.mainQueue().async {
                    guard let self, self.microphoneRequest == request else { return }
                    self.microphoneRequest = nil
                    guard let capture, self.capture === capture, locked || (self.shutterDown && self.shutterHoldRequested) else { return }
                    self.beginRecording(locked: locked, requestMicrophone: false)
                }
            }
            return
        }
        recording = true
        shutterProgress = 0
        recordingLocked = locked
        recordingHint = .zoom
        updateRecordingClock(elapsed: 0)
        recordingBaseZoom = captureZoom
        if let secondaryCapture, dualReady {
            dualTake = StoryDualCameraTake(swapped: dualSwapped, corner: dualCorner, zoom: captureZoom)
            secondaryCapture.record(zoom: dualSwapped ? captureZoom : 1)
        }
        capture.record(zoom: dualSwapped ? 1 : captureZoom)
        publishState()
    }

    private func startRecordingClock(at startedAt: TimeInterval, elapsed: Double = 0) {
        stopRecordingClock()
        updateRecordingClock(elapsed: elapsed + ProcessInfo.processInfo.systemUptime - startedAt)
        let timer = Foundation.Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.updateRecordingClock(elapsed: elapsed + ProcessInfo.processInfo.systemUptime - startedAt)
        }
        recordingClock = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func updateRecordingClock(elapsed: TimeInterval) {
        let clock = StoryCaptureClock(elapsed: elapsed)
        let target = min(1, (floor(max(0, elapsed)) + 1) / 60)
        if recordingClockLabel != clock.label || shutterProgress != target {
            recordingClockLabel = clock.label
            shutterProgress = target
            publishState()
        }
    }

    private func stopRecordingClock() {
        recordingClock?.invalidate()
        recordingClock = nil
    }

    private func endRecording() {
        guard recording, !capturePending else { return }
        capturePending = true
        stopRecordingClock()
        capture?.stopRecording()
        secondaryCapture?.stopRecording()
        awaitDualCapture()
        publishState()
    }

    func openDraft(id: String) {
        guard !busy, !closing, let draftStore, let draft = drafts.first(where: { $0.id.uuidString == id }) else { return }
        load(draftStore.file(draft), adjustments: draft.adjustments, note: draftStore.note(draft), draft: draft) { [weak self] in
            self?.clips = []
            self?.clipIndex = 0
        }
    }

    private func removeOpenedDraft() {
        if let openedDraft {
            draftStore?.remove(openedDraft)
            self.openedDraft = nil
        }
    }

    func confirmSaveDraft(completion: @escaping (String) -> Void) {
        guard !confirmingClose, let window else {
            completion("cancel")
            return
        }
        confirmingClose = true
        publishState()
        let confirm = NSAlert()
        confirm.messageText = L.storyCreationController.saveDraftConfirmation
        confirm.addButton(withTitle: L.storyCreationController.saveDraft)
        confirm.addButton(withTitle: L.alert.discard)
        confirm.addButton(withTitle: L.alert.cancel).keyEquivalent = "\u{1b}"
        confirm.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            self.confirmingClose = false
            self.publishState()
            switch response {
            case .alertFirstButtonReturn:
                completion("save")
            case .alertSecondButtonReturn:
                completion("discard")
            default:
                completion("cancel")
            }
        }
    }

    func saveDraft(dismissComposer: Bool, completion: @escaping (Bool) -> Void) {
        guard let source, let store = draftStore else {
            completion(false)
            return
        }
        storeActiveClip()
        let clips = self.clips.isEmpty ? [Clip(file: source.file, adjustments: adjustments, note: note, canvas: canvasEdits, collage: source.collage, soundtrack: soundtrack)] : self.clips
        savingDraft = true
        setBusy(true)
        let signal = Signal<Bool, NoError> { subscriber in
            do {
                try store.save(clips.map { clip in
                    let photo = clip.needsInitialFraming ? StoryCreationRendering.readPhoto(clip.file.url) : nil
                    return (clip.file, clip.preparedAdjustments(photo: photo), clip.note, clip.canvas, clip.collage, clip.soundtrack)
                })
                subscriber.putNext(true)
            } catch {
                subscriber.putNext(false)
            }
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(renderQueue) |> deliverOnMainQueue
        operation.set(signal.start(next: { [weak self] success in
            guard let self else { return }
            self.savingDraft = false
            self.setBusy(false)
            if success {
                self.removeOpenedDraft()
                if !dismissComposer {
                    self.returnToCamera()
                }
            } else if let window = self.window {
                alert(for: window, info: L.storyCreationController.saveDraftFailed)
            }
            completion(success)
        }))
    }

    func discardStory(dismissComposer: Bool) {
        removeOpenedDraft()
        if !dismissComposer {
            returnToCamera()
        }
    }

    private func returnToCamera() {
        let cameraSource = source?.cameraCapture == true && openedDraft == nil ? editorHandoffFrame() : nil
        player?.pause()
        removePlaybackObservers()
        stageLayer.playerLayer.player = nil
        stageLayer.playerLayer.isHidden = true
        stageLayer.animatePreviewHandoff()
        stageLayer.setPreview(nil, animated: false)
        timeline.setThumbnails([])
        thumbnails.set(nil)
        source = nil
        note = nil
        insetGesture = nil
        canvasEdits = nil
        soundtrack = nil
        soundtrackSnapshot = nil
        editingSoundtrack = false
        updateSoundtrackTimeline()
        animatedPhotoBase = nil
        updateAnimatedPhotoPlayback()
        playbackComposition = nil
        updateNoteTimeline()
        clips = []
        clipIndex = 0
        adjustments = .init()
        richCaption = nil
        showAdjustment = false
        storyPeriod = 24
        drafts = draftStore?.list() ?? []
        cameraMessage = L.storyCreationController.enableCameraOrChooseMedia
        if StoryCreationCamera.isAuthorized(for: .video) {
            startCamera()
        } else {
            publishState()
        }
        if let cameraSource {
            let image = StoryCreationRendering.blurredPreview(cameraSource.image) ?? cameraSource.image
            let target = cameraHandoffFrame(image: image)
            animatePreviewHandoff(from: cameraSource, to: target, completion: {})
        }
    }

    func cleanup() {
        guard !closing else { return }
        closing = true
        resetGestures()
        dismissCaptionMentions()
        closePhotoLibraryPicker?()
        closePhotoLibraryPicker = nil
        hideEnhanceWork?.cancel()
        hideEnhanceWork = nil
        operation.dispose()
        captionMentionSearch.dispose()
        thumbnails.dispose()
        noteThumbnails.dispose()
        soundtrackWaveform.dispose()
        collageThumbnails.dispose()
        clearPhotoAudioPlayer()
        closeCanvas()
        if noteCamera != nil {
            stopNoteCamera()
        }
        removePlaybackObservers()
        player?.pause()
        shutterTimer?.cancel()
        recordingClock?.invalidate()
        dualDeadline?.cancel()
        stageLayer.resetCollagePlayback()
        stopCamera()
    }

    private func showMediaError() {
        if let window {
            alert(for: window, info: L.storyCreationController.mediaOpenFailed)
        }
    }
}

extension StoryCreationSession: StoryScrollSwipeHost {
    var swipeBounds: CGSize { hostView?.bounds.size ?? viewportSize }
    var swipeIsEditor: Bool { isEditorMode }
    var swipeEditorMode: StoryEditorDismissal? { editorDismissalMode }
    var swipeCanDismissCamera: Bool { canDismissCamera }

    private var dismissalLayer: CALayer? { hostView?.layer }

    private func stagePoint(_ point: CGPoint) -> CGPoint {
        let frame = currentStageFrame
        return CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
    }

    private func isBlocked(at point: CGPoint) -> Bool {
        guard let hostView else { return false }
        return Self.coversPoint(hostView.runtime.root, at: point, in: hostView)
    }

    private static func coversPoint(_ element: Element, at point: CGPoint, in view: LoomView) -> Bool {
        if element.style.hidden || element.style.opacity <= 0 {
            return false
        }
        for child in element.children.reversed() {
            if coversPoint(child, at: point, in: view) {
                return true
            }
        }
        let id = element.style.id
        let blocks = id == "adjustmentsPanel" || id == "captionGlass" || id == "toolsGlass" || id == "batchNavigation" || id == "blurGuideHit"
        return blocks && view.rect(of: element).contains(point)
    }

    var gesturesBlocked: Bool {
        hasCanvas || isPreviewTransitioning
    }

    func registerWindowHandlers() {
        guard !closing, let window = hostView?.window as? Window, registeredWindow !== window else { return }
        unregisterWindowHandlers()
        registeredWindow = window
        window.set(handler: { [weak self] event in
            self?.handlePlaybackKey(event) ?? .rejected
        }, with: windowHandlerOwner, for: .Space, priority: .modal)
        window.set(handler: { [weak self] event in
            guard let self, self.isEditingCaption else { return .rejected }
            return event.modifierFlags.contains(.shift) || self.captionView.inputView.hasMarkedText() ? .invokeNext : .rejected
        }, with: windowHandlerOwner, for: .Return, priority: .supreme)
        window.set(escape: { [weak self] _ in
            guard let self, self.isEditingCaption, self.hasCaptionMention else { return .rejected }
            self.dismissCaptionMentions()
            return .invoked
        }, with: windowHandlerOwner, priority: .supreme)
    }

    func unregisterWindowHandlers() {
        registeredWindow?.removeAllHandlers(for: windowHandlerOwner)
        registeredWindow = nil
    }

    func resetGestures() {
        if dragStarted {
            abandonDrag()
        }
        framingSet.reset()
        pinchActive = false
        pinchIgnored = false
        rotationActive = false
        rotationIgnored = false
        dragRoute = .ignored
        dragStarted = false
        dragInsetHandle = false
        collageTileDrag.reset()
        scrollIgnored = false
        scrollSwipe.reset()
        unregisterWindowHandlers()
    }

    func dropFiles(_ urls: [URL]) {
        guard !gesturesBlocked, !urls.isEmpty else { return }
        selectFiles(urls)
    }

    func handleStagePress(_ pressed: Bool, x: CGFloat, y: CGFloat) {
        guard !pressed, !dragStarted else { return }
        handleTap(x: x, y: y)
    }

    private func handleTap(x: CGFloat, y: CGFloat) {
        guard !gesturesBlocked else { return }
        let point = CGPoint(x: x, y: y)
        let stage = currentStageFrame
        guard stage.contains(point), !isBlocked(at: point) else { return }
        let local = stagePoint(point)
        if stageLayer.hasDualPreview, canMoveDualPreview, stageLayer.dualPreviewFrame.contains(local) {
            swapDualCamera()
            return
        }
        guard isEditorMode, !scrollSwipe.isEditorDismissing, !settlingEditorDismissal, framingSet.isEmpty,
              stage.width > 0, stage.height > 0 else { return }
        clickPreview(at: CGPoint(x: local.x / stage.width, y: local.y / stage.height))
    }

    func routeDrag(at point: CGPoint) -> StoryDragRoute {
        guard !gesturesBlocked, !isBlocked(at: point) else { return .ignored }
        let stage = currentStageFrame
        guard stage.contains(point) else { return .ignored }
        let local = stagePoint(point)
        if stageLayer.hasDualPreview, canMoveDualPreview, stageLayer.dualPreviewFrame.contains(local) {
            return .dualPreview
        }
        if let index = stageLayer.activeCollageTrimIndex, let collage = stageLayer.activeCollage {
            let frames = collage.frames(in: CGRect(origin: .zero, size: stage.size))
            if frames.indices.contains(index), frames[index].contains(local) {
                return .collage
            }
        } else if canReorderCollage, stageLayer.activeCollageCount == stageLayer.activeCollageLayerCount {
            return .collage
        }
        if isEditorMode, !scrollSwipe.isEditorDismissing, !settlingEditorDismissal {
            return .framing
        }
        return .ignored
    }

    func handleDrag(x: CGFloat, y: CGFloat, dx: CGFloat, dy: CGFloat, ended: Bool, time: TimeInterval) {
        let down = CGPoint(x: x, y: y)
        let translation = CGPoint(x: dx, y: dy)
        let position = CGPoint(x: x + dx, y: y + dy)
        if dragStarted, dragGrab != down || gesturesBlocked {
            abandonDrag()
        }
        let first = !dragStarted
        if first {
            dragStarted = true
            dragGrab = down
            dragLast = .zero
            dragVelocity.reset()
            collageTileDrag.reset()
            dragInsetHandle = false
            dragRoute = routeDrag(at: down)
        }
        dragVelocity.add(position, at: time)
        switch dragRoute {
        case .ignored:
            break
        case .dualPreview:
            dragDualPreview(translation: translation, first: first, ended: ended)
        case .collage:
            dragCollageTile(down: down, position: position, translation: translation, first: first, ended: ended)
        case .framing:
            dragFraming(down: down, position: position, translation: translation, first: first, ended: ended)
        }
        dragLast = translation
        if ended {
            dragStarted = false
            dragRoute = .ignored
            dragInsetHandle = false
        }
    }

    private func abandonDrag() {
        switch dragRoute {
        case .ignored:
            break
        case .dualPreview:
            stageLayer.finishDualDrag(to: stageLayer.dualCorner)
        case .collage:
            _ = stageLayer.endCollageDrag()
        case .framing:
            if framingSet.end(.drag, cancelled: true) {
                endMediaFraming(apply: false)
            }
        }
        dragStarted = false
        dragRoute = .ignored
        dragInsetHandle = false
    }

    private func dragDualPreview(translation: CGPoint, first: Bool, ended: Bool) {
        if first {
            let frame = stageLayer.dualPreviewFrame
            let center = CGPoint(x: frame.midX, y: frame.midY)
            stageLayer.dualDrag = (center, center)
        }
        if !ended {
            if let origin = stageLayer.dualDrag?.origin {
                stageLayer.dualDrag?.center = CGPoint(x: origin.x + translation.x, y: origin.y + translation.y)
            }
            stageLayer.layoutDualPreview()
            return
        }
        var corner = stageLayer.dualCorner
        if let center = stageLayer.dualDrag?.center {
            let velocity = dragVelocity.velocity
            let destination = CGPoint(x: center.x + velocity.x * 0.1, y: center.y + velocity.y * 0.1)
            corner = StoryDualCameraCorner.nearest(to: destination, in: currentStageFrame.size)
            setDualCorner(corner)
        }
        stageLayer.finishDualDrag(to: corner)
    }

    private func dragCollageTile(down: CGPoint, position: CGPoint, translation: CGPoint, first: Bool, ended: Bool) {
        guard let collage = stageLayer.activeCollage else { return }
        let stage = currentStageFrame
        let frames = collage.frames(in: CGRect(origin: .zero, size: stage.size))
        let location = stagePoint(position)
        if let index = stageLayer.activeCollageTrimIndex, frames.indices.contains(index) {
            let size = frames[index].size
            if !first, !ended, size.width > 0, size.height > 0 {
                let step = CGPoint(x: translation.x - dragLast.x, y: translation.y - dragLast.y)
                changeCollageFraming(delta: CGPoint(x: step.x / size.width, y: step.y / size.height), scale: 1, anchor: .zero, viewport: size)
            }
            return
        }
        if first, let index = frames.firstIndex(where: { $0.contains(stagePoint(down)) }) {
            stageLayer.beginCollageDrag(index: index)
        }
        if ended {
            let start = stageLayer.endCollageDrag()
            let end = frames.firstIndex { $0.contains(location) }
            if let start, let end, start != end {
                reorderCollage(from: start, to: end)
            }
            return
        }
        stageLayer.updateCollageDrag(offset: translation, target: frames.firstIndex { $0.contains(location) })
    }

    private func dragFraming(down: CGPoint, position: CGPoint, translation: CGPoint, first: Bool, ended: Bool) {
        let stage = currentStageFrame
        let step = first ? translation : CGPoint(x: translation.x - dragLast.x, y: translation.y - dragLast.y)
        let location = stagePoint(position)
        let origin = CGPoint(x: location.x - step.x, y: location.y - step.y)
        if first {
            dragInsetHandle = stageLayer.isInsetResizeHandle(atStagePoint: stagePoint(down))
        }
        let begin = stagePoint(down)
        if dragInsetHandle {
            updateFraming(.drag, ended: ended, begin: begin) {
                guard let selection = stageLayer.insetSelection else { return }
                let rect = selection.frame(in: stage.size)
                let from = CGPoint(x: origin.x - rect.midX, y: origin.y - rect.midY)
                let to = CGPoint(x: location.x - rect.midX, y: location.y - rect.midY)
                let before = max(10, hypot(from.x, from.y))
                let after = max(10, hypot(to.x, to.y))
                let angle = (atan2(to.y, to.x) - atan2(from.y, from.x)).remainder(dividingBy: 2 * .pi)
                changeInsetPlacement(offset: .zero, scale: after / before, rotation: angle)
            }
        } else {
            updateFraming(.drag, ended: ended, begin: begin) {
                let anchor = CGPoint(x: location.x / max(1, stage.width), y: 1 - location.y / max(1, stage.height))
                changeMediaFraming(translation: CGPoint(x: step.x / max(1, stage.width), y: -step.y / max(1, stage.height)), scale: 1, anchor: anchor)
            }
        }
    }

    private func updateFraming(_ kind: StoryFramingGestureSet.Kind, ended: Bool, cancelled: Bool = false, begin: CGPoint, change: () -> Void) {
        let stage = currentStageFrame
        if !framingSet.contains(kind) {
            if ended { return }
            let anchor = CGPoint(x: begin.x / max(1, stage.width), y: begin.y / max(1, stage.height))
            if framingSet.isEmpty {
                guard beginMediaFraming(at: anchor) else { return }
            }
            framingSet.begin(kind)
            change()
        } else if ended {
            let last = framingSet.end(kind, cancelled: cancelled)
            if !cancelled {
                change()
            }
            if last {
                endMediaFraming(apply: !framingSet.cancelled)
            }
        } else {
            change()
        }
    }

    func handleMagnify(_ magnification: CGFloat, ended: Bool, cancelled: Bool, x: CGFloat, y: CGFloat) {
        let point = CGPoint(x: x, y: y)
        let stage = currentStageFrame
        if ended, framingSet.contains(.magnify) {
            pinchActive = false
            pinchIgnored = false
            let location = stagePoint(point)
            updateFraming(.magnify, ended: true, cancelled: cancelled || gesturesBlocked, begin: location) {
                let anchor = CGPoint(x: location.x / max(1, stage.width), y: 1 - location.y / max(1, stage.height))
                changeMediaFraming(translation: .zero, scale: 1 + magnification, anchor: anchor)
            }
            return
        }
        if !pinchActive {
            pinchActive = true
            pinchIgnored = isBlocked(at: point)
        }
        let ignored = pinchIgnored
        if ended {
            pinchActive = false
            pinchIgnored = false
        }
        if ignored { return }
        if !isEditorMode {
            guard !gesturesBlocked, stage.contains(point) else { return }
            if !resizeEditedCollageTile(scale: 1 + magnification, at: stagePoint(point)) {
                magnifyCamera(by: magnification)
            }
            return
        }
        guard !gesturesBlocked, !scrollSwipe.isEditorDismissing, !settlingEditorDismissal else { return }
        guard framingSet.contains(.magnify) || stage.contains(point) else { return }
        let location = stagePoint(point)
        updateFraming(.magnify, ended: ended, cancelled: cancelled, begin: location) {
            let anchor = CGPoint(x: location.x / max(1, stage.width), y: 1 - location.y / max(1, stage.height))
            changeMediaFraming(translation: .zero, scale: 1 + magnification, anchor: anchor)
        }
    }

    func handleRotate(degrees: CGFloat, ended: Bool, cancelled: Bool, x: CGFloat, y: CGFloat) {
        let point = CGPoint(x: x, y: y)
        if ended, framingSet.contains(.rotate) {
            rotationActive = false
            rotationIgnored = false
            updateFraming(.rotate, ended: true, cancelled: cancelled || gesturesBlocked, begin: stagePoint(point)) {
                rotateMedia(by: degrees * .pi / 180)
            }
            return
        }
        if !rotationActive {
            rotationActive = true
            rotationIgnored = isBlocked(at: point)
        }
        let ignored = rotationIgnored
        if ended {
            rotationActive = false
            rotationIgnored = false
        }
        if ignored { return }
        guard isEditorMode, !gesturesBlocked, !scrollSwipe.isEditorDismissing, !settlingEditorDismissal else { return }
        guard framingSet.contains(.rotate) || currentStageFrame.contains(point) else { return }
        updateFraming(.rotate, ended: ended, cancelled: cancelled, begin: stagePoint(point)) {
            rotateMedia(by: degrees * .pi / 180)
        }
    }

    private func resizeEditedCollageTile(scale: CGFloat, at point: CGPoint) -> Bool {
        guard let index = stageLayer.activeCollageTrimIndex, let collage = stageLayer.activeCollage else { return false }
        let stage = currentStageFrame
        let frames = collage.frames(in: CGRect(origin: .zero, size: stage.size))
        guard frames.indices.contains(index) else { return false }
        let tile = frames[index]
        if tile.contains(point), tile.width > 0, tile.height > 0 {
            let anchor = CGPoint(x: (point.x - tile.midX) / tile.width, y: (point.y - tile.midY) / tile.height)
            changeCollageFraming(delta: .zero, scale: scale, anchor: anchor, viewport: tile.size)
        }
        return true
    }

    func handleScroll(dx: CGFloat, dy: CGFloat, phase: String, momentum: Bool, x: CGFloat, y: CGFloat, time: TimeInterval) {
        guard !momentum, !gesturesBlocked, !completingCameraDismissal, !settlingEditorDismissal, framingSet.isEmpty else { return }
        let point = CGPoint(x: x, y: y)
        let finishing = phase == "ended" || phase == "cancelled"
        if phase == "began" || phase.isEmpty {
            scrollIgnored = isBlocked(at: point)
        }
        if scrollIgnored {
            if finishing {
                scrollIgnored = false
            }
            return
        }
        if resizeEditedCollageTile(scale: exp(dy * 0.006), at: stagePoint(point)) {
            return
        }
        scrollSwipe.handle(StoryScrollSwipeRouter.Sample(phase: phase, dx: dx, dy: dy, time: time, inStage: currentStageFrame.contains(point)))
    }

    func swipeUpdateEditor(_ mode: StoryEditorDismissal, translation: CGFloat) -> Bool {
        setEditorDismissOffset(mode.offset(translation, height: swipeBounds.height))
        guard mode.requestsDraftConfirmation(translation: translation), editorDismissalMode == .confirmDraft else { return false }
        swipeSettleEditor(complete: false, mode: mode)
        triggerRequestClose()
        return true
    }

    func swipeUpdateCamera(progress: CGFloat) {
        cameraDismissProgress = progress
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let targetLayer = dismissalLayer else { return }
        targetLayer.removeAnimation(forKey: "storyCameraDismissal")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        targetLayer.setAffineTransform(CGAffineTransform(translationX: -swipeBounds.width * progress, y: 0))
        targetLayer.opacity = Float(1 - 0.35 * progress)
        CATransaction.commit()
    }

    func swipeSettleCamera(complete: Bool) {
        completingCameraDismissal = complete
        let width = swipeBounds.width
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let targetLayer = dismissalLayer else {
            cameraDismissProgress = 0
            completingCameraDismissal = false
            if complete { triggerDismissNow() }
            return
        }
        let fromOffset = targetLayer.presentation()?.value(forKeyPath: "transform.translation.x") ?? -width * cameraDismissProgress
        let fromOpacity = targetLayer.presentation()?.opacity ?? targetLayer.opacity
        let target: CGFloat = complete ? 1 : 0
        let translate = CABasicAnimation(keyPath: "transform.translation.x")
        translate.fromValue = fromOffset
        translate.toValue = -width * target
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = fromOpacity
        fade.toValue = complete ? 0 : 1
        let group = CAAnimationGroup()
        group.duration = complete ? 0.22 : 0.36
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        translate.duration = group.duration
        fade.duration = group.duration
        group.animations = [translate, fade]
        swipeUpdateCamera(progress: target)
        if complete {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            targetLayer.opacity = 0
            CATransaction.commit()
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, complete else { return }
            self.completingCameraDismissal = false
            if self.canDismissCamera {
                self.triggerDismissNow()
            } else {
                self.swipeSettleCamera(complete: false)
            }
        }
        targetLayer.add(group, forKey: "storyCameraDismissal")
        CATransaction.commit()
    }

    private func setEditorDismissOffset(_ offset: CGFloat, opacity: Float = 1) {
        editorDismissOffset = offset
        guard let targetLayer = dismissalLayer else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        targetLayer.setAffineTransform(CGAffineTransform(translationX: 0, y: reduceMotion ? 0 : offset))
        targetLayer.opacity = reduceMotion ? 1 : opacity
        CATransaction.commit()
    }

    func swipeSettleEditor(complete: Bool, mode: StoryEditorDismissal) {
        let finish: () -> Void = { [weak self] in
            guard let self else { return }
            self.setEditorDismissOffset(0)
            self.settlingEditorDismissal = false
            if complete, self.editorDismissalMode != nil {
                self.triggerRequestClose()
            }
        }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let targetLayer = dismissalLayer, editorDismissOffset != 0 else {
            finish()
            return
        }
        settlingEditorDismissal = true
        let leaves = complete && mode == .dismiss
        let target: CGFloat = leaves ? (editorDismissOffset < 0 ? -swipeBounds.height : swipeBounds.height) : 0
        let transition: CABasicAnimation
        if leaves {
            transition = CABasicAnimation(keyPath: "transform.translation.y")
            transition.duration = 0.23
            transition.timingFunction = CAMediaTimingFunction(name: .easeOut)
        } else {
            let spring = CASpringAnimation(keyPath: "transform.translation.y")
            spring.stiffness = 280
            spring.damping = 24
            spring.duration = 0.4
            transition = spring
        }
        transition.fromValue = editorDismissOffset
        transition.toValue = target
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = targetLayer.opacity
        fade.toValue = leaves ? 0 : 1
        fade.duration = transition.duration
        setEditorDismissOffset(target, opacity: leaves ? 0 : 1)
        CATransaction.begin()
        CATransaction.setCompletionBlock(finish)
        targetLayer.add(transition, forKey: "storyEditorDismissal")
        targetLayer.add(fade, forKey: "storyEditorDismissalFade")
        CATransaction.commit()
    }

    func swipeEnhance(delta: CGFloat, width: CGFloat) -> Bool {
        horizontalEnhance(delta: delta, width: width)
    }

    func swipeEndEnhance() {
        endHorizontalEnhance()
    }
}

private final class StoryCreationImageSource: LoomImageSource {
    private weak var session: StoryCreationSession?
    private let trim: VideoTrimLoomBinding

    init(session: StoryCreationSession) {
        self.session = session
        self.trim = session.trimBinding
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix("storyCreation:") || trim.handles(name)
    }

    func appliesTransforms(_ name: String) -> Bool {
        trim.appliesTransforms(name)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if trim.handles(name) {
            return trim.loadImage(name, size: size, scale: scale, update: update)
        }
        let image = render(name, size: size, scale: max(1, scale))
        update(image, false)
        return nil
    }

    private func render(_ name: String, size: CGSize, scale: CGFloat) -> CGImage? {
        guard size.width > 0, size.height > 0 else { return nil }
        if name.hasPrefix("storyCreation:histogram:") {
            let parts = name.dropFirst("storyCreation:histogram:".count).split(separator: ":")
            let channelIndex = parts.first.flatMap { Int($0) } ?? 0
            return renderHistogram(channelIndex: channelIndex, size: size, scale: scale)
        }
        guard name.hasPrefix("storyCreation:icon:") else { return nil }
        let key = String(name.dropFirst("storyCreation:icon:".count))
        if key.hasPrefix("duration:") {
            let hours = Int(key.dropFirst("duration:".count)) ?? 24
            return renderCentered(StoryCreationView.durationIcon(hours), tint: .white, in: size, scale: scale)
        }
        if key.hasPrefix("collage:") {
            let parts = key.dropFirst("collage:".count).split(separator: ":")
            let rows = (parts.first ?? "2-2").split(separator: "-").compactMap { Int($0) }
            let selected = parts.dropFirst().first == "1"
            let grid = StoryPhotoCollage(rows: rows.isEmpty ? StoryPhotoCollage.defaultRows : rows)
            return renderCentered(grid.icon(scale: scale, color: .white, compact: false, selected: selected), tint: .white, in: size, scale: scale)
        }
        switch key {
        case "close": return renderSymbol("xmark", pointSize: 17, tint: .white, in: size, scale: scale)
        case "back": return renderSymbol("chevron.left", pointSize: 17, tint: .white, in: size, scale: scale)
        case "gallery": return renderSymbol("photo.on.rectangle.angled", pointSize: 17, tint: .white, in: size, scale: scale)
        case "drafts": return renderSymbol("clock.arrow.circlepath", pointSize: 17, tint: .white, in: size, scale: scale)
        case "camera": return renderSymbol("video", pointSize: 17, tint: .white, in: size, scale: scale)
        case "flip": return renderStoryAsset("CameraFlipIcon", fallbackSymbol: "arrow.triangle.2.circlepath.camera", tint: .white, in: size, scale: scale)
        case "dual:on": return renderStoryAsset("CameraDualIcon", fallbackSymbol: "pip", tint: .systemYellow, in: size, scale: scale)
        case "dual:off": return renderStoryAsset("CameraDualIcon", fallbackSymbol: "pip", tint: .white, in: size, scale: scale)
        case "lock:ready": return renderStoryAsset("CameraLockedIcon", fallbackSymbol: "lock.fill", tint: .white, in: size, scale: scale)
        case "lock:open": return renderStoryAsset("CameraLockIcon", fallbackSymbol: "lock.open", tint: .white, in: size, scale: scale)
        case "collageContinue": return renderSymbol("checkmark", pointSize: 23, tint: .white, in: size, scale: scale)
        case "checkmark": return renderSymbol("checkmark", pointSize: 17, tint: .white, in: size, scale: scale)
        case "collagePlay:playing": return renderSymbol("pause.fill", pointSize: 11, tint: .white, in: size, scale: scale)
        case "collagePlay:paused": return renderSymbol("play.fill", pointSize: 11, tint: .white, in: size, scale: scale)
        case "play": return renderStoryAsset("Play", fallbackSymbol: "play.fill", tint: .white, in: size, scale: scale)
        case "pause": return renderStoryAsset("Pause", fallbackSymbol: "pause.fill", tint: .white, in: size, scale: scale)
        case "mute:on": return renderSymbol("speaker.slash", pointSize: 17, tint: .white, in: size, scale: scale)
        case "mute:off": return renderStoryAsset("MuteIcon", fallbackSymbol: "speaker.wave.2", tint: .white, in: size, scale: scale)
        case "save": return renderStoryAsset("SaveIcon", fallbackSymbol: "square.and.arrow.down", tint: .white, in: size, scale: scale)
        case "crop": return renderStoryAsset("Crop", fallbackSymbol: "crop", tint: .white, in: size, scale: scale)
        case "pencil": return renderStoryAsset("Pencil", fallbackSymbol: "paintbrush.pointed", tint: .white, in: size, scale: scale)
        case "addText": return renderStoryAsset("AddText", fallbackSymbol: "textformat", tint: .white, in: size, scale: scale)
        case "addSticker": return renderStoryAsset("AddSticker", fallbackSymbol: "face.smiling", tint: .white, in: size, scale: scale)
        case "link:on": return renderSymbol("link", pointSize: 17, tint: .systemBlue, in: size, scale: scale)
        case "link:off": return renderSymbol("link", pointSize: 17, tint: .white, in: size, scale: scale)
        case "audio:add": return renderSymbol("music.note", pointSize: 16, tint: .white, in: size, scale: scale)
        case "audio:edit": return renderSymbol("waveform", pointSize: 16, tint: .white, in: size, scale: scale)
        case "adjustments": return renderStoryAsset("Adjustments", fallbackSymbol: "slider.horizontal.3", tint: .white, in: size, scale: scale)
        case "next": return renderStoryAsset("Next", fallbackSymbol: "chevron.right", tint: .white, in: size, scale: scale)
        case "videoNote:record": return renderStoryAsset("VideoNote", fallbackSymbol: "video.circle", tint: .white, in: size, scale: scale)
        case "videoNote:remove": return renderStoryAsset("RemoveVideoNote", fallbackSymbol: "video.circle", tint: .white, in: size, scale: scale)
        case "videoNote:stop": return renderSymbol("stop.circle.fill", pointSize: 23, tint: .white, in: size, scale: scale)
        case "videoNote:dual": return renderStoryAsset("CameraDualIcon", fallbackSymbol: "pip", tint: .white, in: size, scale: scale)
        case "blurOff:on": return renderStoryAsset("BlurOff", fallbackSymbol: "nosign", tint: .systemYellow, in: size, scale: scale)
        case "blurOff:off": return renderStoryAsset("BlurOff", fallbackSymbol: "nosign", tint: .white, in: size, scale: scale)
        case "blurRadial:on": return renderStoryAsset("BlurRadial", fallbackSymbol: "circle.dotted", tint: .systemYellow, in: size, scale: scale)
        case "blurRadial:off": return renderStoryAsset("BlurRadial", fallbackSymbol: "circle.dotted", tint: .white, in: size, scale: scale)
        case "blurLinear:on": return renderStoryAsset("BlurLinear", fallbackSymbol: "line.3.horizontal", tint: .systemYellow, in: size, scale: scale)
        case "blurLinear:off": return renderStoryAsset("BlurLinear", fallbackSymbol: "line.3.horizontal", tint: .white, in: size, scale: scale)
        default: return nil
        }
    }

    private func renderStoryAsset(_ asset: String, fallbackSymbol: String, tint: NSColor, in size: CGSize, scale: CGFloat) -> CGImage? {
        if let artwork = NSImage(named: "Icon_StoryEditor" + asset) {
            return renderCentered(artwork, tint: tint, in: size, scale: scale)
        }
        return renderSymbol(fallbackSymbol, pointSize: 17, tint: tint, in: size, scale: scale)
    }

    private func renderSymbol(_ symbol: String, pointSize: CGFloat, tint: NSColor, in size: CGSize, scale: CGFloat) -> CGImage? {
        let image: NSImage?
        if #available(macOS 11.0, *) {
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: pointSize, weight: .medium))
        } else {
            image = Self.legacySymbolAssets[symbol].flatMap { NSImage(named: $0) }
        }
        return renderCentered(image, tint: tint, in: size, scale: scale)
    }

    private func renderCentered(_ source: NSImage?, tint: NSColor, in size: CGSize, scale: CGFloat) -> CGImage? {
        guard let source, source.size.width > 0, source.size.height > 0 else { return nil }
        let ratio = min(1, min(size.width / source.size.width, size.height / source.size.height))
        let drawSize = CGSize(width: source.size.width * ratio, height: source.size.height * ratio)
        let tinted = source.precomposed(tint)
        return generateImage(size, contextGenerator: { _, ctx in
            ctx.clear(CGRect(origin: .zero, size: size))
            let rect = CGRect(x: floor((size.width - drawSize.width) / 2), y: floor((size.height - drawSize.height) / 2),
                              width: drawSize.width, height: drawSize.height)
            ctx.draw(tinted, in: rect)
        }, scale: scale)
    }

    private func renderHistogram(channelIndex: Int, size: CGSize, scale: CGFloat) -> CGImage? {
        guard let (bins, color) = session?.histogramBins(for: channelIndex),
              bins.count > 1, let maximum = bins.max(), maximum > 0 else { return nil }
        return generateImage(size, contextGenerator: { size, ctx in
            let bounds = CGRect(origin: .zero, size: size)
            ctx.clear(bounds)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 0, y: 0))
            for (index, count) in bins.enumerated() {
                let x = bounds.width * CGFloat(index) / CGFloat(bins.count - 1)
                let y = bounds.height * CGFloat(count) / CGFloat(maximum)
                path.addLine(to: CGPoint(x: x, y: y))
            }
            path.addLine(to: CGPoint(x: bounds.maxX, y: 0))
            path.closeSubpath()
            ctx.setFillColor(color.withAlphaComponent(0.75).cgColor)
            ctx.addPath(path)
            ctx.fillPath()
        }, scale: scale)
    }

    private static let legacySymbolAssets = [
        "checkmark": "Icon_Check",
        "chevron.left": "Icon_NavigationBack",
        "clock.arrow.circlepath": "Icon_Poll_stopwatch",
        "link": "Icon_EditImageStoryLink",
        "music.note": "Icon_Sidebar_Music",
        "pause.fill": "Icon_StoryEditorPause",
        "photo.on.rectangle.angled": "Icon_AttachPhoto",
        "play.fill": "Icon_StoryEditorPlay",
        "speaker.slash": "Icon_StoryEditorMuteIcon",
        "speaker.wave.2": "Icon_InlinePlayer_VolumeOn",
        "stop.circle.fill": NSImage.touchBarRecordStopTemplateName,
        "video": "Icon_AttachCamera",
        "waveform": "Icon_Peer_Music_Waveform",
        "xmark": "Icon_StoryClose",
    ]
}
