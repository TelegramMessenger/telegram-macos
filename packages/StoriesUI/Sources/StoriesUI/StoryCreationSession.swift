import ColorPalette
import FeatureNavigation
import ImageDecodeXPC
import InputDataUI
import InputTextView
import InputView
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages
import TelegramMedia

import TelegramTheme
import LoomAppKit; import FoundationUtils; import Colors
import PlatformServices

enum StoryCreationCameraStatus: String {
    case idle, opening, accessDenied, unavailable
}

enum StoryCreationSurface {
    struct Bundle {
        let key: String
        #if DEBUG
        var subscribe: (@escaping (Value) -> Void) -> () -> Void = { _ in {} }
        #endif
        let publish: (Value, LoomView?) -> Void
        let libraries: LoomLibraries
        let media: LoomNativeControlFactory
        let layers: LoomHostedLayerFactory
        let images: LoomImageSource
        let resizeViewport: (CGSize) -> Void
    }

    static func make(context: (any AccountContextProtocol)?, initialSender: String = "", initialSize: CGSize = CGSize(width: 420, height: 700)) -> Bundle {
        let session = StoryCreationSession(context: context, initialSender: initialSender, initialSize: initialSize)
        let libraries = LoomLibraries([LoomTelegramLibraries.videoTrim])
        session.trimBinding.install(on: libraries)

        var actions: [String: ([Value]) -> Void] = [:]
        let commands: [(String, () -> Void)] = [
            ("start", session.start), ("chooseFiles", session.browseStoryFiles), ("choosePhotos", session.browsePhotoLibraryIfAvailable),
            ("toggleCamera", session.toggleCamera), ("switchCamera", session.switchCamera),
            ("toggleDualCamera", session.toggleDualCamera), ("editEditorCollage", session.editEditorCollage), ("cancelCollage", session.cancelCollage),
            ("removeLastCollageTile", session.removeLastCollageTile), ("toggleCollageClipPlayback", session.toggleCollageClipPlayback),
            ("finishCollage", session.finishCollage), ("togglePlayback", session.togglePlayback), ("toggleMute", session.toggleMute),
            ("saveMedia", session.saveMedia), ("cropMedia", session.cropMedia), ("showPremium", session.showPremium), ("toggleVideoNote", session.toggleVideoNote),
            ("removeVideoNote", session.removeVideoNoteConfirmed), ("toggleDualInset", session.toggleCameraInsetVisibility),
            ("chooseSoundtrack", session.chooseSoundtrack), ("beginSoundtrackEdit", session.beginSoundtrackEdit),
            ("moveSoundtrackToPlayhead", session.moveSoundtrack), ("removeSoundtrack", session.removeSoundtrack),
            ("openAdjustments", session.openAdjustments), ("cancelPicker", session.cancelPicker), ("cancelCanvas", session.cancelCanvas),
            ("cancelGesture", session.cancelGesture), ("deselectVideoInset", session.deselectVideoInset), ("canvasReturn", session.canvasReturn),
            ("cleanup", session.cleanup), ("dismissCaptionMentions", session.dismissCaptionMentions),
        ]
        for (name, command) in commands { actions[name] = { _ in command() } }

        let switches: [(String, (Bool) -> Void)] = [
            ("setVideoMode", session.setVideoMode),
            ("finishCollageTileEdit", session.finishCollageTileEdit), ("finishSoundtrackEdit", session.finishSoundtrackEdit),
            ("finishAdjustments", session.finishAdjustments), ("discardStory", session.discardStory),
            ("setConfirmingClose", session.setConfirmingClose),
        ]
        for (name, command) in switches { actions[name] = { args in command(args.first?.isTruthy == true) } }

        func bind<Argument>(_ key: KeyPath<Value, Argument?>, _ commands: [(String, (Argument) -> Void)]) {
            for (name, command) in commands {
                actions[name] = { args in if let argument = args.first?[keyPath: key] { command(argument) } }
            }
        }

        bind(\.asString, [
            ("selectCollage", session.selectCollage), ("openDraft", session.openDraft), ("editTool", session.editTool),
            ("dismissSettled", session.finishDismissSettle),
        ])
        bind(\.asInt, [
            ("beginCollageTileEdit", session.beginCollageTileEdit), ("selectClip", session.selectClip), ("setPeriod", session.changeDuration),
        ])
        bind(\.asDouble, [
            ("setCollageClipVolume", { session.setCollageClipVolume(Float($0)) }),
            ("setSoundtrackVolume", { session.setSoundtrackVolume(Float($0)) }),
            ("shutterZoom", { session.zoomHeldShutter(by: CGFloat($0)) }),
        ])

        let customActions: [(String, ([Value]) -> Void)] = [
            ("shutter", { args in
                if let command = args.first?.asString { session.shutter(command, accessible: args.last == .bool(true)) }
            }),
            ("setAdjustment", { args in
                if let tool = args.first?.asString, args.count > 1, let val = args[1].asFiniteDouble { session.setAdjustment(tool: tool, value: val) }
            }),
            ("setTint", { args in
                if args.count > 2, let band = args[0].asInt, let rgb = args[1].asInt, let intensity = args[2].asDouble { session.setTint(band: band, rgb: rgb, intensity: intensity) }
            }),
            ("setBlur", { args in
                if let mode = args.first?.asInt, args.count > 1, let intensity = args[1].asDouble { session.setBlur(mode: mode, intensity: intensity) }
            }),
            ("setCurvePoint", { args in
                if args.count > 2, let channel = args[0].asInt, let index = args[1].asInt, let value = args[2].asDouble {
                    session.setCurvePoint(channel: channel, index: index, value: value)
                }
            }),
            ("stageInput", { args in
                if let sample = args.first { session.handleStageInput(sample) }
            }),
            ("stageDrop", { args in
                if case let .list(items)? = args.first { session.dropFiles(items.map { URL(fileURLWithPath: $0.text) }) }
            }),
            ("applyBlurGuide", { args in
                if case let .record(fields)? = args.first { session.applyBlurGuide(fields) }
            }),
            ("continueToPrivacy", { args in
                let event = args.first?.asString ?? ""
                session.continueToPrivacy { if !event.isEmpty { session.send(event, []) } }
            }),
            ("saveDraft", { args in
                let event = args.first?.asString ?? ""
                let dismiss = args.count > 1 ? args[1].isTruthy : false
                session.saveDraft(dismissComposer: dismiss) { ok in if !event.isEmpty { session.send(event, [.bool(ok), .bool(dismiss)]) } }
            }),
        ]
        for (name, handler) in customActions { actions[name] = handler }
        actions["alertClosed"] = { session.alertClosed($0.first?.isTruthy ?? false) }
        actions["suggestions"] = session.showCaptionMentions

        var bundle = Bundle(
            key: session.register(),
            publish: { command, view in
                guard case let .list(values) = command, let name = values.first?.asString else { return }
                if let view { session.attachHostView(view) }
                actions[name]?(Array(values.dropFirst()))
            },
            libraries: libraries,
            media: { element, _ in session.makeNativeControl(for: element.style.image) },
            layers: { element in
                switch element.style.image {
                case "storyCreation:dualInset": return session.stageLayer.dualInset
                case "storyCreation:overlay": return session.stageLayer.overlay
                case let name where name.hasPrefix("storyCreation:stage"): return session.stageLayer
                default: return nil
                }
            },
            images: LoomChainedImageSource(.prefix("storyCreation:motion:"), fallback: session.trimBinding) { [weak session] name, _, _, _, update in
                update(session?.motionImage(name).flatMap(pixelImage), false)
                return nil
            },
            resizeViewport: session.syncViewportSize
        )
        #if DEBUG
        bundle.subscribe = session.subscribe
        #endif
        return bundle
    }
}

private func pixelImage(_ image: PlatformImage) -> LoomPixelImage? {
    Platform.current.nativeImage(image, as: LoomPixelImage.self)
}

private final class StoryCollageLayerNode: SimpleLayer {
    let poster = SimpleLayer()
    var mediaSize = CGSize.zero
    var framing = StoryCollageFraming()
}

final class StoryDualInsetLayer: LoomHostedArtwork {
    fileprivate var feed: AnyObject? {
        didSet {
            if oldValue !== feed, LoomOpaqueLayer.isChild(oldValue, of: layer) { LoomOpaqueLayer.removeFromSuperlayer(oldValue) }
            if let feed {
                layer.addOpaqueSublayer(feed)
                withoutLayerActions { LoomOpaqueLayer.setFrame(feed, layer.bounds) }
            }
        }
    }

    init() {
        super.init(playsMedia: false)
        layer.isGeometryFlipped = true
    }

    override func arrange(_ element: Element, size: CGSize, scale: CGFloat, theme: LoomTheme) {
        withoutLayerActions { LoomOpaqueLayer.setFrame(feed, CGRect(origin: .zero, size: size)) }
    }
}

private final class StoryCreationStageLayer: LoomHostedArtwork {
    let dualInset = StoryDualInsetLayer()
    let overlay = LoomHostedArtwork(playsMedia: false)
    private let previewLayer = SimpleLayer()
    let videoPlayer: PlatformMediaPlayer? = Platform.current.makeMediaPlayer()
    private let animatedPhotoLayer = SimpleLayer()
    private var dualPreviewFrameValue = CGRect.zero
    private var dualPublished: Value = .null
    private var dualMotionSerial = 0
    private var dualPreviewLayer: AnyObject?
    private var dualSwap: (surface: SimpleLayer, outgoing: AnyObject)?
    private(set) var dualCorner = StoryDualCameraCorner.topRight
    var dualDrag: CGPoint?
    private let collageOverlay = SimpleLayer()
    private var collageLayers: [StoryCollageLayerNode] = []
    private var collageLoopers: [Int: PlatformLoopingVideoPlayer] = [:]
    private var collageTrimPlayer: PlatformMediaPlayer?
    private var collageTrimIndex: Int?
    private var collagePlaybackSync: VideoTrimPlaybackSync?
    private var collagePlaybackEndObserver: PlatformObservation?
    private var collageDragIndex: Int?
    private var collageDragTarget: Int?
    private var publishedCollageGuides: Value?
    private var collage: StoryPhotoCollage?
    private var collageCount = 0
    private let notePreview = SimpleLayer()
    private var noteCameraLayer: AnyObject?
    private let notePlacement = StoryCreationVideoNote.Placement()
    private var insetSelection: StoryCreationVideoNote.Placement?
    private var constrainedInset = true
    private(set) var previewImage: PlatformImage?
    private var stageSize = CGSize.zero
    weak var session: StoryCreationSession?
    var onCollagePlaybackStatus: ((Bool, Double) -> Void)?
    var onCollagePlaybackPlayingChanged: ((Bool) -> Void)?

    var isPlayerHidden: Bool {
        get { LoomOpaqueLayer.isHidden(videoPlayer?.videoLayer) }
        set { LoomOpaqueLayer.setHidden(videoPlayer?.videoLayer, newValue) }
    }

    var cameraLayer: AnyObject? {
        didSet {
            LoomOpaqueLayer.removeFromSuperlayer(oldValue)
            if let cameraLayer {
                LoomOpaqueLayer.setOpacity(cameraLayer, 0)
                previewLayer.insertOpaqueSublayer(cameraLayer, above: animatedPhotoLayer)
            }
            layoutSublayers()
        }
    }

    init() {
        super.init(playsMedia: false)
        layer.isGeometryFlipped = true
        layer.masksToBounds = true

        previewLayer.contentsGravity = .resizeAspect
        previewLayer.masksToBounds = true
        LoomOpaqueLayer.setHidden(videoPlayer?.videoLayer, true)
        animatedPhotoLayer.contentsGravity = .resizeAspect

        collageOverlay.masksToBounds = true

        notePreview.isHidden = true
        notePreview.masksToBounds = true
        notePreview.borderWidth = 2
        notePreview.setBorderColor(PlatformColor(red: 1, green: 1, blue: 1))

        previewLayer.addOpaqueSublayer(videoPlayer?.videoLayer)
        previewLayer.addSublayer(animatedPhotoLayer)
        layer.addSublayer(previewLayer)
        overlay.layer.isGeometryFlipped = true
        overlay.layer.masksToBounds = true
        [collageOverlay, notePreview].forEach(overlay.layer.addSublayer)
    }

    deinit { resetCollagePlayback() }

    override func hostChanged() {
        if let loom = attachedHost as? LoomView {
            publishedCollageGuides = nil
            session?.attachHostView(loom)
        }
    }

    override func arrange(_ element: Element, size: CGSize, scale: CGFloat, theme: LoomTheme) {
        if stageSize != size {
            stageSize = size
            layoutSublayers()
        }
    }

    var bounds: CGRect { CGRect(origin: .zero, size: stageSize) }
    var dualPreviewFrame: CGRect { dualPreviewLayer == nil || dualSwap != nil ? .zero : dualPreviewFrameValue }
    var hasDualPreview: Bool { dualPreviewLayer != nil && dualSwap == nil }
    var collageReadyForDrag: Bool { collageCount == collageLayers.count }
    var trimmingCollage: Bool { collageTrimIndex != nil }

    func layoutSublayers() {
        let bounds = CGRect(origin: .zero, size: stageSize)
        guard bounds.width > 0, bounds.height > 0 else { return }
        withoutLayerActions {
            for sub in [previewLayer, animatedPhotoLayer, collageOverlay] { sub.frame = bounds }
            LoomOpaqueLayer.setFrame(videoPlayer?.videoLayer, bounds)
            if let swap = dualSwap, swap.surface.bounds.size != bounds.size { finishDualCameraSwap(revealInset: false) }
            let noteFrame = notePlacement.frame(in: bounds.size)
            notePreview.frame = noteFrame
            notePreview.cornerRadius = noteFrame.width / 2
            LoomOpaqueLayer.setFrame(noteCameraLayer, notePreview.bounds)
            if insetSelection != nil {
                publishInsetSelection()
            }
            layoutDualPreview()

            let tiles = collage?.frames(in: bounds) ?? []
            for (index, pair) in zip(collageLayers, tiles).enumerated() where index != collageDragIndex { pair.0.frame = pair.1 }
            for (index, tileLayer) in collageLayers.enumerated() {
                let display = tileLayer.framing.imageFrame(size: tileLayer.mediaSize, in: tileLayer.bounds, topDown: true)
                tileLayer.poster.frame = display
                if let looper = collageLoopers[index] {
                    LoomOpaqueLayer.setFrame(looper.videoLayer, display)
                }
                if index == collageTrimIndex, let trimPlayer = collageTrimPlayer {
                    LoomOpaqueLayer.setFrame(trimPlayer.videoLayer, display)
                }
            }
            publishCollageGuides()
            if let cameraLayer {
                let frame = tiles.indices.contains(collageCount) ? tiles[collageCount] : bounds
                LoomOpaqueLayer.setPosition(cameraLayer, CGPoint(x: frame.midX, y: frame.midY))
                LoomOpaqueLayer.setBounds(cameraLayer, CGRect(origin: .zero, size: frame.size))
            }
        }
    }

    func setPreview(_ image: PlatformImage?) {
        previewImage = image
        withoutLayerActions { previewLayer.setImage(image) }
    }

    func setAnimatedPhotoFrame(_ image: PlatformImage?) {
        withoutLayerActions { animatedPhotoLayer.setImage(image) }
    }

    func setCameraReady() {
        guard let cameraLayer else { return }
        LoomOpaqueLayer.setOpacity(cameraLayer, 1)
        if let motion = session?.cameraMotion("cameraReady", []) {
            LoomOpaqueLayer.runKeyframes(motion, on: cameraLayer, key: "storyCameraReveal")
        }
    }

    func beginCameraSwitch() {
        guard !Platform.current.accessibility.reduceMotion else { return }
        LoomOpaqueLayer.setOpacity(cameraLayer, 0)
    }

    func setDualCameraLayers(background: AnyObject?, inset: AnyObject?, corner: StoryDualCameraCorner) {
        finishDualCameraSwap(revealInset: false)
        let revealsInset = inset != nil && dualPreviewLayer == nil
        let swapsFeeds = inset != nil && inset === cameraLayer && background === dualPreviewLayer
        let start = dualPreviewLayer == nil ? .zero : dualPreviewFrameValue
        if dualPreviewLayer !== inset {
            LoomOpaqueLayer.removeFromSuperlayer(dualPreviewLayer)
            dualPreviewLayer = nil
            dualInset.feed = nil
        }
        dualCorner = corner
        dualDrag = nil
        if swapsFeeds, let background, let inset, !start.isEmpty, !bounds.isEmpty,
           let motion = session?.cameraMotion("cameraSwap", [Self.rectValue(start), Self.rectValue(bounds), .double(Double(layer.cornerRadius))]) {
            expandDualCamera(background, over: inset, motion: motion)
            return
        }
        if cameraLayer !== background {
            cameraLayer = background
            setCameraReady()
        }
        if let inset, dualPreviewLayer == nil {
            attachDualInset(inset)
        }
        layoutSublayers()
        if revealsInset {
            publishDualInset(motion: ["kind": .string("enter"), "side": .double(corner == .topLeft || corner == .bottomLeft ? -1 : 1)])
        } else if inset == nil {
            publishDualInset()
        }
    }

    private func attachDualInset(_ inset: AnyObject) {
        LoomOpaqueLayer.setOpacity(inset, 1)
        LoomOpaqueLayer.setAffineTransform(inset, .identity)
        dualPreviewLayer = inset
        dualInset.feed = inset
    }

    private static let swapSurfaceKey = "storyCameraExpansion"
    private static let swapFeedKey = "storyCameraExpansionFeed"

    private static func rectValue(_ rect: CGRect) -> Value {
        .record(["x": .double(Double(rect.minX)), "y": .double(Double(rect.minY)), "w": .double(Double(rect.width)), "h": .double(Double(rect.height))])
    }

    private func expandDualCamera(_ incoming: AnyObject, over outgoing: AnyObject, motion: Value) {
        let surface = SimpleLayer()
        let viewfinder = bounds
        let radius = layer.cornerRadius
        Platform.current.compositor.begin(animated: false)
        Platform.current.compositor.afterAnimations { [weak self, weak surface] in
            guard let self, let surface, self.dualSwap?.surface === surface else { return }
            self.finishDualCameraSwap(revealInset: true)
        }
        cameraLayer = incoming
        LoomOpaqueLayer.removeAllAnimations(incoming)
        LoomOpaqueLayer.setOpacity(incoming, 1)
        LoomOpaqueLayer.removeAllAnimations(outgoing)
        LoomOpaqueLayer.setOpacity(outgoing, 1)
        surface.frame = viewfinder
        surface.cornerRadius = radius
        surface.masksToBounds = true
        previewLayer.insertOpaqueSublayer(outgoing, below: incoming)
        previewLayer.insertOpaqueSublayer(surface, above: outgoing)
        surface.addOpaqueSublayer(incoming)
        LoomOpaqueLayer.setFrame(incoming, surface.bounds)
        dualSwap = (surface, outgoing)
        if case let .record(parts) = motion {
            if let surfaceMotion = parts["surface"] { LoomHostedKeyframes.run(surfaceMotion, on: surface, key: Self.swapSurfaceKey) }
            if let feedMotion = parts["feed"] { LoomOpaqueLayer.runKeyframes(feedMotion, on: incoming, key: Self.swapFeedKey) }
        }
        Platform.current.compositor.commit()
        publishDualInset()
    }

    func finishDualCameraSwap(revealInset: Bool) {
        guard let swap = dualSwap else { return }
        dualSwap = nil
        withoutLayerActions {
            swap.surface.removeAllAnimations()
            if let cameraLayer, LoomOpaqueLayer.isChild(cameraLayer, of: swap.surface) {
                LoomOpaqueLayer.removeAnimations(cameraLayer, prefix: Self.swapFeedKey)
                previewLayer.insertOpaqueSublayer(cameraLayer, above: swap.surface)
            }
            swap.surface.removeFromSuperlayer()
            attachDualInset(swap.outgoing)
        }
        layoutDualPreview(motion: revealInset ? ["kind": .string("reveal")] : nil)
    }

    func layoutDualPreview(motion: [String: Value]? = nil) {
        guard dualPreviewLayer != nil, stageSize.width > 0, stageSize.height > 0 else {
            publishDualInset()
            return
        }
        var placement = dualCorner.placement(in: stageSize)
        if let drag = dualDrag {
            placement.center = CGPoint(x: drag.x / stageSize.width, y: drag.y / stageSize.height)
        }
        dualPreviewFrameValue = placement.frame(in: stageSize)
        publishDualInset(motion: motion)
    }

    func finishDualDrag(to corner: StoryDualCameraCorner) {
        let from = dualPreviewFrameValue
        dualCorner = corner
        dualDrag = nil
        dualPreviewFrameValue = dualCorner.placement(in: stageSize).frame(in: stageSize)
        layoutDualPreview(motion: ["kind": .string("snap"), "dx": .double(from.midX - dualPreviewFrameValue.midX), "dy": .double(from.midY - dualPreviewFrameValue.midY)])
    }

    private func publishDualInset(motion: [String: Value]? = nil) {
        let frame = dualPreviewFrameValue
        var inset: Value = .null
        if dualPreviewLayer != nil, dualSwap == nil, frame.width > 0, frame.height > 0 {
            var fields: [String: Value] = ["x": .double(frame.minX), "y": .double(frame.minY), "w": .double(frame.width), "h": .double(frame.height)]
            if var motion {
                dualMotionSerial += 1
                motion["key"] = .int(dualMotionSerial)
                fields["motion"] = .record(motion)
            } else if case let .record(previous) = dualPublished, let held = previous["motion"] {
                fields["motion"] = held
            }
            inset = .record(fields)
        }
        guard inset != dualPublished else { return }
        dualPublished = inset
        session?.publishDualInset(inset)
    }

    func setNoteCameraLayer(_ layer: AnyObject?) {
        LoomOpaqueLayer.removeFromSuperlayer(noteCameraLayer)
        noteCameraLayer = layer
        notePreview.isHidden = layer == nil
        if let layer {
            notePreview.addOpaqueSublayer(layer)
        }
        layoutSublayers()
    }

    func showInsetSelection(_ placement: StoryCreationVideoNote.Placement?, constrained: Bool = true) {
        guard insetSelection != placement || constrainedInset != constrained else { return }
        insetSelection = placement
        constrainedInset = constrained
        publishInsetSelection()
    }

    private func publishCollageGuides() {
        let guides: Value = collage.map { collage in
            .record([
                "rows": .list(collage.rows.map { .int($0) }), "count": .int(collageCount),
                "trim": collageTrimIndex.map { .int($0) } ?? .null, "dragTarget": collageDragTarget.map { .int($0) } ?? .null,
            ])
        } ?? .null
        guard guides != publishedCollageGuides else { return }
        publishedCollageGuides = guides
        session?.publishCollageGuides(guides)
    }

    private func publishInsetSelection() {
        var value: Value = .null
        if let selection = insetSelection, stageSize.width > 0, stageSize.height > 0 {
            let frame = selection.frame(in: stageSize, constrained: constrainedInset)
            value = .record([
                "x": .double(frame.minX), "y": .double(frame.minY), "size": .double(frame.width),
                "rotation": .double(Double(selection.rotation ?? 0)), "constrained": .bool(constrainedInset),
            ])
        }
        session?.publishInsetSelection(value)
    }

    func setCollage(_ collage: StoryPhotoCollage?, tiles: [StoryCollageTile]) {
        resetCollageDrag()
        resetCollagePlayback()
        for looper in collageLoopers.values {
            looper.invalidate()
            LoomOpaqueLayer.removeFromSuperlayer(looper.videoLayer)
        }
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
            collageOverlay.addSublayer(node)
            collageLayers.append(node)
        }
        withoutLayerActions {
            for (index, tileLayer) in collageLayers.enumerated() {
                let tile = tiles.indices.contains(index) ? tiles[index] : nil
                tileLayer.poster.setImage(tile?.poster)
                tileLayer.mediaSize = tile?.displaySize ?? .zero
                tileLayer.framing = tile?.framing ?? .init()
                tileLayer.setBackgroundColor(PlatformColor(red: 0, green: 0, blue: 0, alpha: index > tiles.count ? 0.5 : 0))
                if let tile, let range = tile.range {
                    let clip = PlatformMediaRange(start: tile.videoStart + range.lowerBound, end: tile.videoStart + range.upperBound)
                    if let looper = Platform.current.makeLoopingVideoPlayer(url: tile.file.url, range: clip) {
                        tileLayer.addOpaqueSublayer(looper.videoLayer)
                        collageLoopers[index] = looper
                        looper.play()
                    }
                }
            }
        }
        layoutSublayers()
    }

    func beginCollageTileEdit(at index: Int, tile: StoryCollageTile) {
        for looper in collageLoopers.values { looper.pause() }
        collageTrimIndex = index
        if collageLoopers[index] != nil, let player = Platform.current.makeMediaPlayer() {
            player.load(.url(tile.file.url))
            collageTrimPlayer = player
            collageLayers[index].addOpaqueSublayer(player.videoLayer)
            updateCollageVolume(tile.playbackVolume)
            collagePlaybackSync = VideoTrimPlaybackSync(player: player.underlyingPlayer, time: { [weak player] in
                player?.currentTime ?? 0
            }, isActive: { [weak self, weak player] in
                guard let self, let player else { return false }
                return self.collageTrimPlayer === player
            }, handler: { [weak self] playing, time in
                self?.onCollagePlaybackStatus?(playing, time)
            })
            collagePlaybackEndObserver = player.observeDidPlayToEnd { [weak self] in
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
        collageTrimPlayer?.updateVolume(value)
    }

    func toggleCollageClipPlayback(from time: Double, to end: Double) {
        guard let player = collageTrimPlayer else { return }
        if player.isPlaying {
            player.pause()
            onCollagePlaybackPlayingChanged?(false)
        } else {
            player.setForwardEndTime(end)
            player.seek(to: time, tolerance: 0, completion: nil)
            player.play()
            onCollagePlaybackPlayingChanged?(true)
        }
    }

    func seekCollageTrim(to time: Double) {
        collageTrimPlayer?.pause()
        onCollagePlaybackPlayingChanged?(false)
        collageTrimPlayer?.seek(to: time, tolerance: 0, completion: nil)
    }

    func resetCollagePlayback() {
        collagePlaybackSync = nil
        collagePlaybackEndObserver?.cancel()
        collagePlaybackEndObserver = nil
        if let trimPlayer = collageTrimPlayer {
            trimPlayer.pause()
            LoomOpaqueLayer.removeFromSuperlayer(trimPlayer.videoLayer)
        }
        collageTrimPlayer = nil
        onCollagePlaybackPlayingChanged?(false)
    }

    func beginCollageDrag(index: Int) {
        collageDragIndex = index
        collageDragTarget = index
    }

    func updateCollageDrag(offset: CGPoint, target: Int?) {
        guard let index = collageDragIndex, collageLayers.indices.contains(index) else { return }
        collageDragTarget = target
        withoutLayerActions {
            let tileLayer = collageLayers[index]
            tileLayer.zPosition = 1
            tileLayer.setAffineTransform(CGAffineTransform(translationX: offset.x, y: offset.y))
            tileLayer.opacity = 0.82
        }
        layoutSublayers()
    }

    func endCollageDrag() -> Int? {
        let start = collageDragIndex
        resetCollageDrag()
        return start
    }

    func resetCollageDrag() {
        if let index = collageDragIndex, collageLayers.indices.contains(index) {
            withoutLayerActions {
                collageLayers[index].setAffineTransform(.identity)
                collageLayers[index].zPosition = 0
                collageLayers[index].opacity = 1
            }
        }
        collageDragIndex = nil
        collageDragTarget = nil
        layoutSublayers()
    }
}

private final class StoryCreationSession {
    private struct Source {
        let file: StoryDraftFile
        var frame: PlatformImage
        let videoDuration: Double?
        var location: StoryCreationSourceLocation?
        var collage: StoryVideoCollage?
        var rawCollage: StoryVideoComposition?
        var imported = false
        var cameraCapture = false
        var videoStart: Double = 0

        func videoFrame(at time: Double) -> PlatformImage? {
            if let rawCollage {
                return StoryCreationRendering.videoPreview(.composition(rawCollage.composition), at: time)
            }
            return StoryCreationRendering.videoPreview(.url(file.url), at: time)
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
        let frame: PlatformImage
        let playback: PreviewPlayback
        let showedVideo: Bool
    }

    private struct InsetPlacementGesture {
        let original: StoryCreationVideoNote.Placement
        var current: StoryCreationVideoNote.Placement
        let constrained: Bool
        let playback: PreviewPlayback
        let apply: (StoryCreationVideoNote.Placement) -> PlatformImage?
    }

    private struct Clip {
        var file: StoryDraftFile
        var adjustments: StoryCreationDrafts.Adjustments = .init()
        var note: StoryCreationVideoNote?
        var canvas: (any StoryCanvasEdits)?
        var collage: StoryVideoCollage?
        var soundtrack: StoryCreationAudioTrack?
        var needsInitialFraming = false

        func preparedAdjustments(photo: PlatformImage?) -> StoryCreationDrafts.Adjustments {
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
    let stageLayer = StoryCreationStageLayer()
    let captionView = InputEditingSession(size: .zero)
    let timeline = VideoTrimTimeline(id: "timeline")
    let noteTimeline = VideoTrimTimeline(id: "noteTimeline")
    let audioTimeline = VideoTrimTimeline(id: "audioTimeline")
    let collageTimeline = VideoTrimTimeline(id: "collageTimeline")
    private(set) lazy var trimBinding = VideoTrimLoomBinding(timelines: [timeline, noteTimeline, audioTimeline, collageTimeline])
    private var videoPlaybackSync: VideoTrimPlaybackSync?
    private var photoAudioSync: VideoTrimPlaybackSync?
    private var blurGuideBlur = StoryCreationColorSettings.Blur()
    private var blurGuideSize = CGSize(width: 1, height: 1)
    private var blurGuideTransform = CGAffineTransform.identity
    private lazy var gestures = (try? LoomScreenSource.bundled(id: "stories.creation.scroll", bundle: .module).bundledDocument()).map {
        let runtime = LoomRuntime(document: $0, trust: .app)
        runtime.delegate = self
        return runtime
    }
    private weak var registeredWindow: Window?
    private let canvasHost = View(frame: .zero)

    private var subscriber: ((Value) -> Void)?
    private var viewportSize: CGSize
    private var captionHeight: CGFloat = 37
    private var histograms: [[Int]] = []

    private let operation = MetaDisposable()
    private let thumbnails = MetaDisposable()
    private let noteThumbnails = MetaDisposable()
    private let soundtrackWaveform = MetaDisposable()
    private let collageThumbnails = MetaDisposable()
    private var editor: (String, () -> Void)?
    private var candidates: [PeerId: Peer] = [:]
    private let renderQueue = Queue(name: "StoryCreationImport")

    private var captionSuggestions: (any StoryCaptionSuggestionsHost)?
    private var captionMention: StoryCaptionMention?
    private var captionMentionPeers = Set<PeerId>()

    private var soundtrack: StoryCreationAudioTrack?
    private var soundtrackSnapshot: StoryCreationAudioTrack?
    private var editingSoundtrack = false
    private var photoAudioPlayer: PlatformMediaPlayer?
    private var photoAudioEndObserver: PlatformObservation?

    private var cameraEntered = false
    private var videoMode = false
    private var showAdjustment = false
    private var adjustmentSnapshot: (adjustments: StoryCreationDrafts.Adjustments, playback: PreviewPlayback)?

    private var storyPeriod = 24
    private var embeddedCanvas: LoomScreenHost?
    private var canvasEdits: (any StoryCanvasEdits)?
    private var animatedPhotoBase: PlatformImage?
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
    private var showsSpinner = false
    private var choosing = false
    private var closePhotoLibraryPicker: (() -> Void)?
    private var afterAlert: ((Bool) -> Void)?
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
    private var cameraStatus: StoryCreationCameraStatus = .idle

    private var collage: StoryPhotoCollage?
    private var collageTiles: [StoryCollageTile] = []
    private var collageTileEdit: (index: Int, tile: StoryCollageTile)?
    private var collageEditorWasPlaying: Bool?
    private var collageTilePlaying = false

    private var requestingCamera = false
    private var capturePending = false
    private var shutterDown = false
    private var recording = false
    private var recordingLocked = false
    private var microphoneRequest: UUID?
    private var recordingClock: Foundation.Timer?
    private var recordingSeconds = 0
    private var captureZoom: CGFloat = 1
    private var recordingBaseZoom: CGFloat = 1
    private var switchingCamera = false
    private var lastCameraSwitch: TimeInterval?

    private var videoObserver: PlatformObservation?
    private var videoEndObserver: PlatformObservation?
    private var playbackNeedsComposition = true
    private var isPlayingVideoOrAudio = false
    private var enhancing: Bool { gestures?.value(of: "enhancing") == .bool(true) }
    private var resumeAfterEnhance = false
    private var resumeAfterTimelineEdit = false
    private var previewHandoff: Int?
    private var motionSerial = 0
    private var motionImages: [String: PlatformImage] = [:]

    private var player: PlatformMediaPlayer? { stageLayer.videoPlayer }
    private var window: Window? { (hostView?.window as? Window) ?? context?.window }
    var hasCanvas: Bool { embeddedCanvas != nil }
    var isPreviewTransitioning: Bool { previewHandoff != nil }
    func motionImage(_ name: String) -> PlatformImage? { motionImages[name] }
    var isEditingCaption: Bool { (hostView?.window)?.firstResponder === captionView.responder }
    var isEditorMode: Bool {
        return capture == nil && source != nil && collageEditorWasPlaying == nil
    }
    var canMoveDualPreview: Bool {
        dualReady && !capturePending && !busy && microphoneRequest == nil && !choosing
    }
    var canReorderCollage: Bool {
        collageReady && collageTileEdit == nil && !busy && !closing
    }
    private var editorFacts: LoomRecord {
        [
            "hasSource": .bool(source != nil), "busy": .bool(busy), "closing": .bool(closing), "confirming": .bool(confirmingClose),
            "saving": .bool(savingDraft), "sharing": .bool(sharing), "choosing": .bool(choosing), "noteCamera": .bool(noteCamera != nil),
            "insetGesture": .bool(insetGesture != nil), "hasCanvas": .bool(hasCanvas), "adjustments": .bool(showAdjustment),
            "editingSoundtrack": .bool(editingSoundtrack), "editingCollage": .bool(collageEditorWasPlaying != nil),
            "editingCaption": .bool(isEditingCaption), "framing": .bool(mediaFramingGesture != nil), "enhancing": .bool(enhancing),
            "editor": .bool(isEditorMode), "video": .bool(source?.videoDuration != nil), "audio": .bool(soundtrack != nil),
            "tile": .bool(collageTileEdit?.tile.videoDuration != nil), "transition": .bool(isPreviewTransitioning)
        ]
    }

    private var dismissalFacts: Value {
        var facts = editorFacts
        facts["enhance"] = .double(adjustments.enhance)
        facts["draft"] = draftPresentationFacts
        facts["recording"] = .bool(recording)
        facts["capturePending"] = .bool(capturePending)
        facts["requestingCamera"] = .bool(requestingCamera)
        facts["hasCollageTiles"] = .bool(!collageTiles.isEmpty)
        return .record(facts)
    }
    private var previewFrames: [Bool: (CGSize, CGRect)] = [:]
    var currentStageFrame: CGRect { previewFrame(viewportSize, editor: isEditorMode) }

    private func previewFrame(_ size: CGSize, editor: Bool) -> CGRect {
        if let cached = previewFrames[editor], cached.0 == size { return cached.1 }
        guard case let .record(frame) = decide("previewFrame", ["w": .double(size.width), "h": .double(size.height), "editor": .bool(editor)]) else { return .zero }
        let rect = CGRect(x: frame["x"]?.asDouble ?? 0, y: frame["y"]?.asDouble ?? 0, width: frame["w"]?.asDouble ?? 0, height: frame["h"]?.asDouble ?? 0)
        previewFrames[editor] = (size, rect)
        return rect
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
    private var draftPresentationFacts: Value {
        .record([
            "imported": .bool(source?.imported == true), "reopened": .bool(openedDraft != nil),
            "period": .int(storyPeriod), "index": .int(clipIndex),
            "active": adjustments.presentationFacts(hasNote: note != nil, hasCanvas: canvasEdits != nil, hasSoundtrack: soundtrack != nil),
            "clips": .list(clips.map { clip in
                clip.adjustments.presentationFacts(hasNote: clip.note != nil, hasCanvas: clip.canvas != nil, hasSoundtrack: clip.soundtrack != nil)
            })
        ])
    }

    private let initialSender: String
    init(context: (any AccountContextProtocol)?, initialSender: String = "", initialSize: CGSize) {
        self.initialSender = initialSender
        self.context = context
        viewportSize = initialSize
        draftStore = context.map { StoryCreationDrafts(accountPath: $0.account.basePath) }
        stageLayer.session = self
        if case let .record(frame) = decide("previewFrame", ["w": .double(initialSize.width), "h": .double(initialSize.height), "editor": .bool(false)]) {
            stageLayer.layer.cornerRadius = CGFloat(frame["radius"]?.asDouble ?? 0)
        }
        configureNativeControls()
        drafts = draftStore?.list() ?? []
    }

    deinit {
        editor?.1()
        cleanup()
    }

    private func configureNativeControls() {
        captionView.scrollView.appearance = darkPalette.appearance.nsAppearance
        captionView.interactions.min_height = 27
        captionView.interactions.max_height = 105
        captionView.placeholder = L.previewSender.captionPlaceholder
        captionView.inputView.showsFocusRing = false
        captionView.setEditorAccessibilityLabel(L.story.creationViewStoryCaption)
        if let context {
            captionView.context = context
            captionSuggestions = StoriesHooks.shared.makeStoryCaptionSuggestions(context, { [weak self] in
                guard let self else { return 0 }
                let stage = self.currentStageFrame
                let captionTop = stage.maxY - 14 - self.captionHeight
                return min(168, max(0, captionTop - 10))
            }, { [weak self] peer in
                self?.insertCaptionMention(peer)
            })
        }
        captionView.interactions.responderDidUpdate = { [weak self] in
            guard let self else { return }
            self.updateCaptionMentions(self.captionView.inputTextState)
            self.publishState()
        }
        captionView.interactions.processEnter = { [weak self] event in
            if event.modifiers.contains(.shift) { return false }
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
            guard !self.busy, self.source != nil else { return }
            self.adjustments.captionState = state
        }

        let beginTimelineEdit: () -> Void = { [weak self] in
            guard let self else { return }
            self.resumeAfterTimelineEdit = self.player?.isPlaying == true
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
        canvasHost.backgroundColor = PlatformColor(0x060606).cgColor
    }

    func register() -> String {
        guard let context else { return "" }
        editor = StoriesHooks.shared.storyEditor?(context, { [weak self] update in self?.subscribe(update) ?? {} }, { [weak self] peers in
            self?.candidates = Dictionary(peers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        })
        return editor?.0 ?? ""
    }

    func send(_ event: String, _ values: [Value]) {
        _ = hostView?.handle(event, values)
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
            return StoryHostedView(view: captionView.scrollView, followsAncestorOpacity: true, followsAncestorMotion: true) { [weak self] element, palette in
                self?.captionView.applyInputTheme(palette, fontSize: 14)
                self?.syncCaptionControl(width: element.frame.width)
            }
        case "storyCreation:canvas":
            return StoryHostedView(view: canvasHost) { [weak self] _, _ in
                guard let self, let embedded = self.embeddedCanvas else { return }
                embedded.view.frame = self.canvasHost.bounds
            }
        default:
            return nil
        }
    }

    private func syncCaptionControl(width: CGFloat) {
        let canEdit = !busy && noteCamera == nil
        captionView.isEditable = canEdit
        captionView.interactions.inputIsEnabled = canEdit
        let (size, textHeight) = inputTextViewSize(captionView, width: max(1, width))
        captionView.view.updateLayout(size: size, textHeight: textHeight, transition: .immediate)
        if hostView?.window?.firstResponder === captionView.responder, textHeight > size.height {
            captionView.scrollToCursor()
        }
        captionSuggestions?.updateLayoutIfVisible(animated: false)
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
        var facts = editorFacts
        facts["width"] = .double(currentStageFrame.width)
        guard let width = decide("captionWidth", facts).asFiniteDouble else { return }
        let (size, _) = inputTextViewSize(captionView, width: width)
        guard let nextHeight = decide("captionHeight", ["height": .double(size.height)]).asFiniteDouble else { return }
        if abs(nextHeight - captionHeight) > 0.5 {
            captionHeight = nextHeight
            publishState()
        }
    }

    private func selectNoteTimeline(_ selected: Bool) {
        guard noteTimelineSelected != selected else { return }
        noteTimelineSelected = selected
        publishState()
        refreshPlayheadsIfPlaying()
    }

    func start() {
        registerWindowHandlers()
        guard !cameraEntered else { return }
        cameraEntered = true
        if Platform.current.capturePermissions.status(of: .video) == .granted {
            startCamera()
        }
    }

    func cameraMotion(_ event: String, _ arguments: [Value]) -> Value? {
        guard let view = hostView, view.handle(event, arguments), let motion = view.runtime.value(of: "cameraMotion"), motion != .null else { return nil }
        return motion
    }

    func publishDualInset(_ inset: Value) {
        _ = hostView?.handle("dualInset", [inset])
    }

    func publishCollageGuides(_ guides: Value) {
        gestures?.handle("collageGuides", [guides])
        _ = hostView?.handle("collageGuides", [guides])
    }

    func publishInsetSelection(_ selection: Value) {
        gestures?.handle("insetSelection", [selection])
        _ = hostView?.handle("insetSelection", [gestures?.value(of: "selection") ?? .null])
    }

    func handlePlaybackKey(_ event: PlatformInputEvent) -> KeyHandlerResult {
        guard event.modifiers.intersection([.command, .control, .option, .shift]).isEmpty else { return .rejected }
        if hostView?.window?.hasEditableTextResponder == true { return .invokeNext }
        guard let route = decide("playbackKey", editorFacts).asString else { return .rejected }
        if !event.isARepeat {
            if route == "tile" { toggleCollageClipPlayback() } else { togglePlayback() }
        }
        return .invoked
    }

    func publishState() {
        updateAnimatedPhotoPlayback()
        syncTimelineControls()
        subscriber?(buildState())
    }

    private func buildState() -> Value {
        let hasMedia = isEditorMode
        let activeCollageGrid = (hasMedia ? source?.collage?.grid : nil) ?? collage
        let collageRows = (activeCollageGrid ?? StoryPhotoCollage(rows: StoryPhotoCollage.defaultRows)).rows
        let linkURL = canvasEdits?.mediaAreas.reversed().compactMap { area -> String? in
            if case let .link(_, url) = area { return url }
            return nil
        }.first ?? adjustments.link?.url

        let draftRecords: [Value] = drafts.map { draft -> Value in
            .record(["id": .string(draft.id.uuidString), "createdAt": .double(draft.createdAt.timeIntervalSince1970)])
        }

        let canPhotosPicker: Bool
        if #available(macOS 13.0, *) {
            canPhotosPicker = true
        } else {
            canPhotosPicker = false
        }


        let fields: [String: Value] = [
            "editorActive": .bool(hasMedia), "adjustmentsOpen": .bool(showAdjustment), "editingCollageTile": .bool(collageTileEdit != nil),
            "viewWidth": .double(Double(viewportSize.width)), "viewHeight": .double(Double(viewportSize.height)),
            "busy": .bool(busy), "withLoomSpinner": .bool(showsSpinner), "choosing": .bool(choosing), "closing": .bool(closing),
            "confirmingClose": .bool(confirmingClose), "savingDraft": .bool(savingDraft),
            "hasCanvas": .bool(embeddedCanvas != nil), "hasSource": .bool(source != nil), "sourceIsVideo": .bool(source?.videoDuration != nil),
            "isEditingCaption": .bool(isEditingCaption),
            "hasActiveGesture": .bool(mediaFramingGesture != nil || insetGesture != nil), "hasPicker": .bool(closePhotoLibraryPicker != nil),
            "videoInsetSelected": .bool(videoInsetSelected), "draftContext": draftPresentationFacts,
            "hasNoteCamera": .bool(noteCamera != nil), "hasCollageTiles": .bool(!collageTiles.isEmpty),
            "isEditingCollageFromEditor": .bool(collageEditorWasPlaying != nil),
            "cameraActive": .bool(capture != nil), "cameraReady": .bool(cameraReady), "requestingCamera": .bool(requestingCamera),
            "cameraStatus": .string(cameraStatus.rawValue), "videoMode": .bool(videoMode), "recording": .bool(recording),
            "recordingLocked": .bool(recordingLocked), "recordingSeconds": .int(recordingSeconds),
            "capturePending": .bool(capturePending),
            "cameraControls": .record([
                "flip": .bool(cameraCapabilities.canSwitch), "alternate": .bool(cameraCapabilities.alternateDeviceID != nil),
                "dual": .bool(secondaryCapture != nil), "switching": .bool(switchingCamera),
            ]),
            "dualReady": .bool(dualReady), "canChooseMedia": .bool(canChooseMedia), "canPhotosPicker": .bool(canPhotosPicker), "drafts": .list(draftRecords),
            "hasCollage": .bool(collage != nil), "collageRows": .list(collageRows.map { .int($0) }), "collageTileCount": .int(collageTiles.count),
            "collageTotalCount": .int(collage?.count ?? 0), "collageIsEditorMode": .bool(hasMedia && source?.collage != nil),
            "editingVideoTile": .bool(collageTileEdit?.tile.videoDuration != nil), "editingAudibleTile": .bool(collageTileEdit?.tile.hasAudio == true),
            "collageTilePlaying": .bool(collageTilePlaying), "collageTileVolume": .double(Double(collageTileEdit?.tile.playbackVolume ?? 1)),
            "isPlaying": .bool(isPlayingVideoOrAudio), "isMuted": .bool(adjustments.muted == true), "period": .int(storyPeriod),
            "captionHeight": .double(Double(captionHeight)), "hasVideoNote": .bool(note != nil), "isDualVideoNote": .bool(note?.timing.dualVideo != nil),
            "dualInsetVisible": .bool(note?.timing.dualVideo?.showsInset == true), "noteRecording": .bool(noteRecording),
            "noteFinishing": .bool(noteFinishing), "noteTimelineSelected": .bool(noteTimelineSelected),
            "noteTimeline": note.map { .record(["start": .double($0.timing.start), "end": .double($0.timing.end), "duration": .double(timeline.duration), "valid": .bool($0.timing.isValid)]) } ?? .null,
            "hasSoundtrack": .bool(soundtrack != nil), "editingSoundtrack": .bool(editingSoundtrack), "soundtrackTitle": .string(soundtrack?.title ?? ""),
            "soundtrackVolume": .double(Double(soundtrack?.volume ?? 1)), "linkURL": linkURL.map(Value.string) ?? .null,
            "clipIndex": .int(clipIndex), "clipCount": .int(clips.count),
            "originalEnhance": adjustmentSnapshot.map { .double($0.adjustments.enhance) } ?? .null,
            "blurGuide": blurGuideRecord(), "histograms": .list(histograms.map { .list($0.map { .int($0) }) }),
        ]
        return .record(fields)
    }

    private func blurGuideRecord() -> Value {
        guard isBlurGuideActive else { return .null }
        let bounds = previewFrame(viewportSize, editor: true).size
        let transform = blurGuideTransform
        let blur = blurGuideBlur
        return .record([
            "mode": .int(blur.mode.rawValue), "intensity": .double(blur.intensity),
            "width": .double(bounds.width), "height": .double(bounds.height),
            "sourceWidth": .double(blurGuideSize.width), "sourceHeight": .double(blurGuideSize.height),
            "positionX": .double(blur.position.x), "positionY": .double(blur.position.y),
            "size": .double(blur.size), "falloff": .double(blur.falloff), "rotation": .double(blur.rotation),
            "a": .double(transform.a), "b": .double(transform.b), "c": .double(transform.c), "d": .double(transform.d),
            "tx": .double(transform.tx), "ty": .double(transform.ty),
        ])
    }

    private func setBusy(_ value: Bool, showsSpinner: Bool = true) {
        busy = value
        self.showsSpinner = value && showsSpinner
        publishState()
    }

    private func setPlayingState(_ playing: Bool) {
        if isPlayingVideoOrAudio != playing {
            isPlayingVideoOrAudio = playing
            publishState()
        }
    }

    private var canSuggestCaptionMentions: Bool {
        isEditingCaption && isEditorMode && !showAdjustment && captionView.isEditable
            && !captionView.hasMarkedText && !sharing && !closing && !confirmingClose && embeddedCanvas == nil
    }

    private func updateCaptionMentions(_ state: Updated_ChatTextInputState) {
        guard canSuggestCaptionMentions, context != nil, let hostView,
              let mention = StoryCaptionMention(text: state.string, selection: state.selectionRange) else {
            dismissCaptionMentions()
            return
        }
        guard captionMention != mention else { return }
        dismissCaptionMentions()
        captionMention = mention

        _ = hostView.handle("captionQuery", [.string(mention.query)])
    }

    func showCaptionMentions(_ args: [Value]) {
        guard let hostView, canSuggestCaptionMentions, args.count == 2, let query = args[0].asString,
              captionMention?.query == query, let ids = args[1].asList else { return }
        let peers = ids.compactMap { Int64($0.text).flatMap { candidates[PeerId($0)] } }
        captionMentionPeers = Set(peers.map(\.id))
        captionSuggestions?.showMentions(peers, in: hostView, relativeView: captionView.scrollView, animated: false)
    }

    func dismissCaptionMentions() {
        guard captionMention != nil else { return }
        captionMention = nil
        captionMentionPeers.removeAll()
        candidates.removeAll()
        send("captionQuery", [.null])
        captionSuggestions?.dismiss(in: hostView, relativeView: captionView.scrollView)
    }

    private func insertCaptionMention(_ peer: Peer) {
        let state = captionView.inputTextState
        guard canSuggestCaptionMentions, captionMentionPeers.contains(peer.id), let username = peer.addressName,
              let mention = captionMention, mention == StoryCaptionMention(text: state.string, selection: state.selectionRange) else { return }
        let replacement = mention.replacingUsername(with: username, in: state)
        dismissCaptionMentions()
        captionView.interactions.update { _ in replacement }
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
        FeatureFilePanelsHooks.filePanel(with: FeatureFilePanelsHooks.photoExts + FeatureFilePanelsHooks.videoExts + ["webp"], allowMultiple: allowMultiple, for: window) { [weak self] paths in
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
            if result.failed > 0, self.window != nil {
                self.showAlert(result.files.isEmpty ? "photosImportFailed" : "photosImportPartiallyFailed", then: { [weak self] confirmed in
                    if confirmed { self?.selectMedia(result.files) }
                })
            } else {
                self.selectMedia(result.files)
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
            self.clips = files.map { Clip(file: $0, needsInitialFraming: true) }
            self.clipIndex = 0
        }
    }

    private func asyncOn<T>(_ queue: Queue, _ work: @escaping () -> T) -> Signal<T, NoError> {
        Signal<T, NoError> { subscriber in
            subscriber.putNext(work())
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(queue) |> deliverOnMainQueue
    }

    private func showAlert(_ kind: String) {
        _ = hostView?.handle("alert", [.string(kind)])
    }

    private func showAlert(_ kind: String, then next: @escaping (Bool) -> Void) {
        afterAlert = next
        if hostView?.handle("alertThen", [.string(kind)]) != true {
            afterAlert = nil
            next(false)
        }
    }

    func alertClosed(_ confirmed: Bool) {
        let next = afterAlert
        afterAlert = nil
        next?(confirmed)
    }

    private func focusHostView() {
        if let host = hostView { host.window?.makeFirstResponder(host) }
    }

    private func currentClip(for source: Source) -> Clip {
        Clip(file: source.file, adjustments: adjustments, note: note, canvas: canvasEdits, collage: source.collage, soundtrack: soundtrack)
    }

    private func activeClips(for source: Source) -> [Clip] {
        clips.isEmpty ? [currentClip(for: source)] : clips
    }

    private func loadTimelineThumbs(source: PlatformMediaSource, duration: Double, size: CGSize, into timeline: VideoTrimTimeline, disposable: MetaDisposable) {
        let count = 8
        let scaled = size.multipliedByScreenScale()
        guard duration.isFinite, duration > 0,
              scaled.width.isFinite, scaled.height.isFinite, scaled.width > 0, scaled.height > 0,
              scaled.width <= 4096, scaled.height <= 4096,
              let media = Platform.current.mediaEditing else {
            timeline.applyThumbnails([])
            return
        }
        let pixelSize = CGSize(width: ceil(scaled.width), height: ceil(scaled.height))
        let times = (0 ..< count).map { duration * Double($0) / Double(count) }
        let signal = Signal<[PlatformImage], NoError> { subscriber in
            let lock = NSLock()
            var results = [PlatformImage?](repeating: nil, count: count)
            var remaining = count
            let observation = media.generateThumbnails(of: source, size: pixelSize, times: times) { index, _, image in
                lock.lock()
                let completed: [PlatformImage?]?
                if results.indices.contains(index), remaining > 0 {
                    results[index] = image
                    remaining -= 1
                    completed = remaining == 0 ? results : nil
                } else {
                    completed = nil
                }
                lock.unlock()
                if let completed {
                    let available = completed.indices.filter { completed[$0] != nil }
                    let frames: [PlatformImage]
                    if let first = available.first, let fallback = completed[first] {
                        var nearest = 0
                        frames = completed.indices.map { slot in
                            while nearest + 1 < available.count, slot - available[nearest] > available[nearest + 1] - slot {
                                nearest += 1
                            }
                            return completed[available[nearest]] ?? fallback
                        }
                    } else {
                        frames = []
                    }
                    subscriber.putNext(frames)
                    subscriber.putCompletion()
                }
            }
            return ActionDisposable { observation.cancel() }
        }
        disposable.set((signal |> deliverOnMainQueue).start(next: { [weak timeline] images in
            timeline?.applyThumbnails(images)
        }))
    }

    private func updateColors(_ mutate: (inout StoryCreationColorSettings) -> Void) {
        var colors = adjustments.colors ?? StoryCreationColorSettings()
        mutate(&colors)
        adjustments.colors = colors
        updatePreview()
        publishState()
    }

    private func restoreVideoPreview(_ playback: PreviewPlayback) {
        if !playback.playingVideo, source?.videoDuration != nil {
            scrubVideo(to: playback.position)
        }
        resumePreview(playback)
    }

    private func detachCamera(_ camera: StoryCreationCamera?) {
        camera?.onReady = nil
        camera?.onCapture = nil
        camera?.onRecordingStarted = nil
        camera?.onSwitchCompleted = nil
        camera?.stop()
    }

    private func storeActiveClip() {
        guard let source, clips.indices.contains(clipIndex) else { return }
        clips[clipIndex] = currentClip(for: source)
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
        let wasPlaying = player?.isPlaying == true
        let position = timeline.position
        player?.pause()
        photoAudioPlayer?.pause()
        setBusy(true)
        let store = draftStore
        let signal = asyncOn(renderQueue) { () -> (Source?, (any StoryCanvasEdits)?, StoryCreationAudioTrack?) in
            let restored: (any StoryCanvasEdits)?
            let retainedCollage: StoryVideoCollage?
            let restoredAudio: StoryCreationAudioTrack?
            do {
                retainedCollage = try draft.flatMap { try store?.collage($0) } ?? collage
                restoredAudio = try draft.flatMap { try store?.soundtrack($0) } ?? soundtrack
                if let draft, let data = try store?.canvas(draft) {
                    guard let restore = StoriesHooks.shared.restoreStoryCanvas else { return (nil, nil, nil) }
                    restored = try restore(data)
                } else {
                    restored = canvas
                }
            } catch {
                return (nil, nil, nil)
            }
            var source: Source?
            if let retainedCollage {
                source = retainedCollage.compose().flatMap { composition in
                    let mediaSource: PlatformMediaSource = .composition(composition.composition)
                    let image = StoryCreationRendering.videoPreview(mediaSource, at: adjustments.coverTime ?? 0)
                        ?? StoryCreationRendering.videoPreview(mediaSource)
                    return image.map { Source(file: file, frame: $0, videoDuration: retainedCollage.duration, collage: retainedCollage, rawCollage: composition) }
                }
            } else if let photo = StoryCreationRendering.photoResult(file.url), let rawImage = photo.image, let frame = Platform.current.image(rawImage) {
                source = Source(file: file, frame: frame, videoDuration: nil, location: adjustments.sourceLocation ?? StoryCreationSourceLocation(photoProperties: photo.properties))
            } else if let info = Platform.current.mediaEditing?.inspect(url: file.url), info.duration.isFinite, info.duration > 0 {
                let mediaSource: PlatformMediaSource = .url(file.url)
                if let frame = StoryCreationRendering.videoPreview(mediaSource, at: adjustments.coverTime ?? 0) ?? StoryCreationRendering.videoPreview(mediaSource) {
                    let location = adjustments.sourceLocation ?? StoryCreationSourceLocation.video(info.locationStrings)
                    source = Source(file: file, frame: frame, videoDuration: info.duration, location: location, videoStart: info.videoStart)
                }
            }
            source?.imported = imported
            source?.cameraCapture = cameraCapture
            return (source, restored, restoredAudio)
        }

        operation.set(signal.start(next: { [weak self] source, restored, restoredAudio in
            guard let self else { return }
            guard let source else {
                self.setBusy(false)
                if wasPlaying {
                    self.resumePlayback(at: position)
                }
                self.showAlert("mediaOpenFailed")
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
                self.openedDraft = draft
            }
            self.captionView.set(adjustments.captionState.textInputState())
            self.recalculateCaptionHeight()
            self.setupPlayback(source: source)
            self.stageLayer.isPlayerHidden = true
            self.updatePreview(animated: !cameraCapture)
            self.setBusy(false)
            let playAfterHandoff = { [weak self, file = source.file] in
                guard let self, !self.closing, self.source?.file === file, source.videoDuration != nil, resumeAt == nil else { return }
                self.resumePlayback(at: self.videoRange.lowerBound)
            }
            let cameraMotion = cameraCapture && fromCamera && self.animatePreviewHandoff(
                editor: self.editorHandoffFrame(), toCamera: false, completion: playAfterHandoff
            )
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
        guard let image = stageLayer.previewImage.flatMap(pixelImage) else { return nil }
        let rect = previewFrame(viewportSize, editor: true)
        return StoryPreviewHandoffFrame(rect: rect, image: image)
    }

    @discardableResult
    private func animatePreviewHandoff(editor: StoryPreviewHandoffFrame?, toCamera: Bool, completion: @escaping () -> Void) -> Bool {
        guard let editor, previewHandoff == nil, let hostView, hostView.window != nil,
              !Platform.current.accessibility.reduceMotion,
              let editorImage = Platform.current.image(editor.image) else { return false }
        let rect = previewFrame(viewportSize, editor: false)
        guard hostView.bounds.intersects(editor.rect), hostView.bounds.intersects(rect) else { return false }
        let blurred = StoryCreationRendering.blurredPreview(editorImage) ?? editorImage
        let (startRect, endRect) = toCamera ? (editor.rect, rect) : (rect, editor.rect)
        let (startImage, endImage) = toCamera ? (editorImage, blurred) : (blurred, editorImage)
        motionSerial += 1
        let id = motionSerial
        let from = "storyCreation:motion:handoff:\(id):from", to = "storyCreation:motion:handoff:\(id):to"
        motionImages = motionImages.filter { !$0.key.hasPrefix("storyCreation:motion:handoff:") }
        motionImages[from] = startImage
        motionImages[to] = endImage
        previewHandoff = id
        _ = hostView.handle("previewHandoff", [.bool(true), .record([
            "id": .int(id), "from": .string(from), "to": .string(to),
            "sx": .double(Double(startRect.minX)), "sy": .double(Double(startRect.minY)), "sw": .double(Double(startRect.width)), "sh": .double(Double(startRect.height)),
            "ex": .double(Double(endRect.minX)), "ey": .double(Double(endRect.minY)), "ew": .double(Double(endRect.width)), "eh": .double(Double(endRect.height)),
        ])])
        DispatchQueue.main.asyncAfter(deadline: .now() + StoryPreviewHandoffFrame.duration) { [weak self] in
            guard let self, self.previewHandoff == id else { return }
            self.previewHandoff = nil
            self.motionImages[from] = nil
            self.motionImages[to] = nil
            _ = self.hostView?.handle("previewHandoff", [.bool(false)])
            completion()
        }
        return true
    }

    private func revealPreview() {
        guard !Platform.current.accessibility.reduceMotion, let hostView,
              let image = stageLayer.previewImage, let blurred = StoryCreationRendering.blurredPreview(image) else { return }
        motionSerial += 1
        let name = "storyCreation:motion:veil:\(motionSerial)"
        motionImages = motionImages.filter { !$0.key.hasPrefix("storyCreation:motion:veil:") }
        motionImages[name] = blurred
        _ = hostView.handle("previewReveal", [.string(name)])
    }

    private func updateFilmstrip(_ source: Source) {
        thumbnails.set(nil)
        timeline.applyThumbnails([])
        guard let duration = source.videoDuration else { return }
        let raw: PlatformMediaSource = .url(source.file.url)
        let dual = note.flatMap { $0.timing.dualVideo == nil ? nil : $0.compose(base: raw, range: 0...duration) }
        let composition = source.rawCollage ?? dual
        let mediaSource: PlatformMediaSource = composition.map { .composition($0.composition) } ?? raw
        loadTimelineThumbs(source: mediaSource, duration: composition?.duration ?? duration, size: CGSize(width: 70, height: 44), into: timeline, disposable: thumbnails)
    }

    private func updatePreview(animated: Bool = false, frame: PlatformImage? = nil) {
        guard let source else { return }
        player?.pause()
        stageLayer.isPlayerHidden = true
        let time = timeline.position
        let base: PlatformImage?
        let image: PlatformImage?
        if let note, note.timing.dualVideo != nil {
            base = nil
            let raw = frame ?? source.videoFrame(at: min(time, videoRange.upperBound - 0.01)) ?? source.frame
            image = StoryCreationRendering.dualVideoPreview(main: raw, note: note, at: time, baseStart: source.videoStart,
                                                            adjustments: adjustments, canvas: canvasEdits)?(note.timing.placement ?? .init())
        } else {
            base = StoryCreationRendering.photo(frame ?? source.frame, adjustments: adjustments, note: note?.frame(at: time))
            image = base.flatMap { base in
                canvasEdits.flatMap { canvas in pixelImage(base).flatMap { Platform.current.image(canvas.renderPhoto($0)) } } ?? base
            }
        }
        animatedPhoto = nil
        animatedPhotoBase = source.videoDuration == nil && canvasEdits?.hasAnimation == true ? base : nil
        stageLayer.setAnimatedPhotoFrame(nil)
        stageLayer.setPreview(image)
        if animated { revealPreview() }
        updateAnimatedPhotoPlayback()
        if showAdjustment, let image {
            let raw = frame ?? source.frame
            let size = framingSize(for: raw)
            let transform = StoryCreationRendering.sourceToStoryTransform(size: size, zoom: adjustments.zoom,
                                                                          offset: adjustments.offset, framing: adjustments.framing)
            blurGuideBlur = adjustments.colors?.blur ?? .init()
            blurGuideSize = size
            blurGuideTransform = transform
            if let bins = StoryImageHistograms.bins(of: image) { histograms = bins }
        }
        playbackNeedsComposition = true
        setPlayingState(false)
    }

    private func updateAnimatedPhotoPlayback() {
        guard !busy, !closing, !sharing, embeddedCanvas == nil, !showAdjustment, !enhancing, mediaFramingGesture == nil, insetGesture == nil,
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
        videoObserver?.cancel()
        videoEndObserver?.cancel()
        videoObserver = nil
        videoEndObserver = nil
        videoPlaybackSync = nil
    }

    private func setupPlayback(source: Source) {
        removePlaybackObservers()
        let range = videoRange
        timeline.update(duration: source.videoDuration ?? 0, trimStart: range.lowerBound,
                        trimEnd: range.upperBound, position: range.lowerBound)
        guard source.videoDuration != nil else {
            player?.clear()
            playbackComposition = nil
            return
        }
        playbackComposition = source.rawCollage
        let mediaSource: PlatformMediaSource = source.rawCollage.map { .composition($0.composition) } ?? .url(source.file.url)
        installVideoSource(mediaSource)
    }

    private func installVideoSource(_ mediaSource: PlatformMediaSource) {
        removePlaybackObservers()
        guard let player else { return }
        player.load(mediaSource)
        player.setForwardEndTime(videoRange.upperBound)
        updatePlaybackMute()
        videoObserver = player.observePeriodicTime(interval: 1.0 / 30.0) { [weak self, weak player] time in
            guard let self, let player, self.player === player, player.isPlaying, self.videoInsetSelected else { return }
            self.updateVideoInsetSelection(at: time)
        }
        videoPlaybackSync = VideoTrimPlaybackSync(player: player.underlyingPlayer, time: { [weak player] in
            return player?.currentTime ?? 0
        }, isActive: { [weak self, weak player] in
            guard let self, let player else { return false }
            return self.player === player && !self.closing
        }, handler: { [weak self] playing, time in
            self?.syncPlayheads(playing: playing, at: time)
        })
        videoEndObserver = player.observeDidPlayToEnd { [weak self, weak player] in
            guard let self, let player, self.player === player else { return }
            player.pause()
            self.setPlayingState(false)
        }
    }

    private func preparePlayback() {
        guard playbackNeedsComposition, let source, let duration = source.videoDuration else { return }
        let raw: PlatformMediaSource = .url(source.file.url)
        playbackComposition = StoryCreationRendering.assembleVideo(source: raw, range: 0...duration, adjustments: adjustments,
            canvas: canvasEdits, note: note, collage: source.collage, soundtrack: soundtrack) ?? source.rawCollage
        let mediaSource: PlatformMediaSource
        if let playbackComposition {
            mediaSource = .composition(playbackComposition.composition)
        } else if let simple = StoryCreationRendering.videoComposition(source: raw, adjustments: adjustments, canvas: canvasEdits) {
            mediaSource = .composition(simple)
        } else {
            mediaSource = raw
        }
        installVideoSource(mediaSource)
        playbackNeedsComposition = false
    }

    private func updateTrim(start: Double, end: Double) {
        adjustments.trimStart = start
        adjustments.trimEnd = end
        if let cover = adjustments.coverTime, !videoRange.contains(cover) {
            adjustments.coverTime = nil
        }
        player?.setForwardEndTime(end)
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
        stageLayer.isPlayerHidden = false
        let range = videoRange
        let position = min(range.upperBound, max(range.lowerBound, time))
        timeline.setPosition(position)
        updateNotePlayhead(at: position)
        updateSoundtrackPlayhead(at: position)
        player.seek(to: previewFrameTime(at: time), tolerance: 0) { finished in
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
        if player.isPlaying {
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
                                       playingVideo: player?.isPlaying == true, playingPhoto: photoAudioPlayer?.isPlaying == true)
        player?.pause()
        photoAudioPlayer?.pause()
        setPlayingState(false)
        return playback
    }

    private func resumePreview(_ playback: PreviewPlayback) {
        guard !closing else { return }
        if playback.playingVideo {
            resumePlayback(at: playback.position)
        } else if playback.playingPhoto, photoAudioPlayer?.isPlaying == false {
            togglePhotoSoundtrack()
        }
    }

    func beginMediaFraming(at point: CGPoint) -> Bool {
        guard let source, capture == nil, !busy, !closing, !sharing, !showAdjustment, embeddedCanvas == nil,
              noteCamera == nil, insetGesture == nil, collageEditorWasPlaying == nil, !enhancing,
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
        let showedVideo = !stageLayer.isPlayerHidden
        let playback = suspendPreview()
        let frame: PlatformImage
        if source.videoDuration != nil, showedVideo {
            guard let videoFrame = source.videoFrame(at: min(playback.position, videoRange.upperBound - 0.01)) else {
                resumePreview(playback)
                return false
            }
            frame = videoFrame
        } else {
            frame = source.frame
        }
        gestures?.handle("beginRotation", [.double(Double(adjustments.framing?.angle ?? 0)), .bool(false)])
        mediaFramingGesture = MediaFramingGesture(zoom: adjustments.zoom, offset: adjustments.offset,
                                                  framing: adjustments.framing,
                                                  frame: frame, playback: playback, showedVideo: showedVideo)
        publishState()
        return true
    }

    private func framingSize(for image: PlatformImage) -> CGSize {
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
        guard let gesture = mediaFramingGesture, let source, delta.isFinite, delta != 0,
              case let .record(plan) = decide("rotateFrameBy", ["delta": .double(delta)]),
              let angle = plan["angle"]?.asFiniteDouble, angle != (adjustments.framing?.angle ?? 0) else { return }
        if plan["snap"] == .bool(true) {
            Platform.current.haptics.perform(.alignment, performanceTime: .drawCompleted)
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
        guard let player, player.isPlaying, !timeline.isInteracting, !noteTimeline.isInteracting, !audioTimeline.isInteracting else { return }
        syncPlayheads(playing: true, at: player.currentTime)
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
        stageLayer.showInsetSelection(placement)
    }

    private func videoInset(at point: CGPoint) -> StoryCreationVideoNote? {
        guard let note = visibleVideoInset(at: timeline.position) else { return nil }
        if videoInsetSelected && decide("hitsHandle", ["x": .double(point.x * stageLayer.bounds.width), "y": .double(point.y * stageLayer.bounds.height)]).isTruthy { return note }
        let size = CGSize(width: 9, height: 16)
        let frame = (note.timing.placement ?? .init()).frame(in: size)
        let distance = hypot(point.x * size.width - frame.midX, point.y * size.height - frame.midY)
        return distance <= frame.width / 2 ? note : nil
    }

    private func beginVideoInset(_ note: StoryCreationVideoNote, source: Source) -> Bool {
        let position = previewFrameTime(at: timeline.position)
        guard let noteFrame = note.frame(at: position), let frame = source.videoFrame(at: position) else { return false }
        let render: ((StoryCreationVideoNote.Frame) -> PlatformImage?)?
        if note.timing.dualVideo != nil {
            let preview = StoryCreationRendering.dualVideoPreview(main: frame, note: note, at: position, baseStart: source.videoStart,
                                                                  adjustments: adjustments, canvas: canvasEdits)
            render = preview.map { renderer in { renderer($0.placement) } }
        } else {
            render = StoryCreationRendering.notePlacementPreview(frame, adjustments: adjustments, canvas: canvasEdits, time: position)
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
              let baseImage = StoryCreationRendering.photo(source.frame, adjustments: adjustments),
              let base = pixelImage(baseImage),
              let initialPreview = Platform.current.image(canvas.renderPhoto(base)) else { return false }
        let initial = StoryCreationVideoNote.Placement(center: transform.center, widthFraction: transform.widthFraction, rotation: transform.rotation)
        beginInsetPlacement(initial, constrained: false, preview: initialPreview) { [weak self] placement in
            var moved = transform
            moved.center = placement.center
            moved.widthFraction = placement.widthFraction
            moved.rotation = placement.rotation ?? 0
            let updated: any StoryCanvasEdits = placement == initial ? canvas : canvas.placingCameraInset(moved)
            self?.canvasEdits = updated
            return Platform.current.image(updated.renderPhoto(base))
        }
        return true
    }

    private func beginInsetPlacement(_ placement: StoryCreationVideoNote.Placement, constrained: Bool, preview: PlatformImage,
                                     apply: @escaping (StoryCreationVideoNote.Placement) -> PlatformImage?) {
        let playback = suspendPreview()
        gestures?.handle("beginRotation", [.double(Double(placement.rotation ?? 0)), .bool(true)])
        insetGesture = InsetPlacementGesture(original: placement, current: placement,
                                             constrained: constrained, playback: playback, apply: apply)
        stageLayer.setPreview(preview)
        stageLayer.isPlayerHidden = true
        stageLayer.showInsetSelection(placement, constrained: constrained)
        publishState()
    }

    func changeInsetPlacement(offset: CGPoint, scale: CGFloat, rotation: CGFloat) {
        guard var gesture = insetGesture, offset.x.isFinite, offset.y.isFinite, scale.isFinite, scale > 0, rotation.isFinite,
              offset != .zero || scale != 1 || rotation != 0 else { return }
        guard case let .record(plan) = decide("placeInset", [
            "x": .double(gesture.current.center.x), "y": .double(gesture.current.center.y), "width": .double(gesture.current.widthFraction),
            "dx": .double(offset.x), "dy": .double(offset.y), "scale": .double(scale), "rotation": .double(rotation), "constrained": .bool(gesture.constrained)
        ]), let x = plan["x"]?.asFiniteDouble, let y = plan["y"]?.asFiniteDouble, let width = plan["width"]?.asFiniteDouble else { return }
        gesture.current.center = CGPoint(x: x, y: y)
        gesture.current.widthFraction = width
        if let angle = plan["angle"]?.asFiniteDouble {
            if plan["snap"] == .bool(true), angle != gesture.current.rotation {
                Platform.current.haptics.perform(.alignment, performanceTime: .drawCompleted)
            }
            gesture.current.rotation = angle
        }
        insetGesture = gesture
        if let preview = gesture.apply(gesture.current) {
            stageLayer.setPreview(preview)
        }
        stageLayer.showInsetSelection(gesture.current, constrained: gesture.constrained)
    }

    private func endInsetPlacement(apply: Bool) {
        guard let gesture = insetGesture else { return }
        insetGesture = nil
        if !apply, let preview = gesture.apply(gesture.original) {
            stageLayer.setPreview(preview)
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
        noteTimeline.applyThumbnails([])
        guard let note, note.timing.dualVideo == nil else { return }
        let timing = note.timing
        noteTimeline.update(duration: timing.duration, trimStart: timing.trimStart, trimEnd: timing.trimEnd, position: timing.trimStart)
        refreshPlayheadsIfPlaying()
        loadTimelineThumbs(source: .url(note.file.url), duration: timing.duration, size: CGSize(width: 60, height: 40), into: noteTimeline, disposable: noteThumbnails)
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
        Platform.current.capturePermissions.request(.video) { [weak self, weak camera] allowed in
            Queue.mainQueue().async {
                guard let self, let camera, self.noteCamera === camera else { return }
                guard allowed else {
                    self.stopNoteCamera()
                    self.showAlert("videoNoteCameraAccessRequired")
                    return
                }
                if Platform.current.capturePermissions.status(of: .audio) == .undetermined {
                    Platform.current.capturePermissions.request(.audio) { [weak self, weak camera] _ in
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
                self.showAlert("videoNoteCameraUnavailable")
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
                  let info = Platform.current.mediaEditing?.inspect(url: file.url),
                  info.hasVideo, info.videoDuration.isFinite, info.videoDuration > 0 else {
                self.showAlert("videoNoteRecordingFailed")
                return
            }
            let duration = info.videoDuration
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
        detachCamera(camera)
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
        guard let player else { return }
        if let playbackComposition {
            player.updateAudioVolumes(muted: false, trackVolumes: playbackComposition.trackVolumes(muted: adjustments.muted == true))
            player.isMuted = noteCamera != nil
        } else {
            player.updateAudioVolumes(muted: false, trackVolumes: [:])
            player.isMuted = noteCamera != nil || adjustments.muted == true
        }
    }

    func saveMedia() {
        guard let source, let window, !busy, !closing else { return }
        let playback = suspendPreview()
        setBusy(true, showsSpinner: false)
        let clip = currentClip(for: source)
        var didPrepare = false
        let prepared = render(clip, forPosting: false)
        |> map { media -> StoryDraftFile? in
            guard let media else { return nil }
            switch media.content {
            case .photo:
                let file = StoryDraftFile.temporary("jpg")
                guard let data = Platform.current.jpegData(media.preview, quality: 0.94, preservingColorProfile: true),
                      (try? data.write(to: file.url, options: .atomic)) != nil else { return nil }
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
        operation.set((prepared |> deliverOnMainQueue).start(next: { [weak self, weak window] file in
            didPrepare = true
            Queue.mainQueue().async {
                guard let self, let window, !self.closing else { return }
                guard let file else {
                    self.setBusy(false)
                    self.resumePreview(playback)
                    self.showAlert("mediaOpenFailed")
                    return
                }
                self.savePreparedMedia(file, in: window, playback: playback)
            }
        }))
    }

    private func savePreparedMedia(_ file: StoryDraftFile, in window: Window, playback: PreviewPlayback) {
        let request = PlatformSavePanelRequest(nameFieldStringValue: "Story." + file.url.pathExtension)
        Platform.current.filePanels.save(request, host: .sheet(window: window)) { [weak self, weak window] response in
            guard let self, let window, !self.closing else { return }
            guard let url = response.value else {
                self.setBusy(false)
                self.resumePreview(playback)
                return
            }
            let destination = Result { try SaveMediaDestination(url: url) }
            self.renderQueue.async { [weak self, weak window] in
                let result = destination.flatMap { destination in Result { try destination.copy(from: file.url.path) } }
                Queue.mainQueue().async {
                    guard let self, window != nil, !self.closing else { return }
                    self.setBusy(false)
                    self.resumePreview(playback)
                    switch result {
                    case .success:
                        FeatureFilePanelsHooks.showSavedPathSuccess(url.path)
                    case .failure:
                        self.showAlert("saveFailed")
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
        showAdjustment = true
        updatePreview()
        publishState()
    }

    func setAdjustment(tool raw: String, value: Double) {
        guard let tool = StoryCreationColorSettings.Tool(rawValue: raw) else { return }
        if tool == .enhance {
            adjustments.enhance = CGFloat(value)
            updatePreview()
            publishState()
        } else {
            updateColors { $0.values[tool.rawValue] = value }
        }
    }

    func setTint(band index: Int, rgb: Int, intensity: Double) {
        guard let band = StoryCreationColorSettings.TintBand(rawValue: index), intensity.isFinite else { return }
        let tint = StoryCreationColorSettings.Tint(color: UInt32(exactly: rgb), intensity: min(1, max(0, intensity)))
        updateColors { $0.setTint(tint, for: band) }
    }

    func setBlur(mode raw: Int, intensity: Double) {
        guard let mode = StoryCreationColorSettings.Blur.Mode(rawValue: raw) else { return }
        updateColors { colors in
            var blur = colors.blur ?? StoryCreationColorSettings.Blur()
            blur.mode = mode
            blur.intensity = CGFloat(min(1, max(0, intensity)))
            colors.blur = blur
        }
    }

    func setCurvePoint(channel index: Int, index point: Int, value: Double) {
        let channels = StoryCreationColorSettings.Channel.allCases
        guard showAdjustment, channels.indices.contains(index) else { return }
        let channel = channels[index]
        var points = adjustments.colors?.curves[channel.rawValue] ?? StoryCreationColorSettings.identity
        guard points.indices.contains(point), points[point] != value else { return }
        points[point] = value
        updateColors { $0.curves[channel.rawValue] = points }
    }

    private var isBlurGuideActive: Bool { showAdjustment && (adjustments.colors?.blur?.mode ?? .off) != .off }

    func applyBlurGuide(_ fields: LoomRecord) {
        guard isBlurGuideActive, let rawMode = fields["mode"]?.asInt, let mode = StoryCreationColorSettings.Blur.Mode(rawValue: rawMode),
              let intensity = fields["intensity"]?.asFiniteDouble, let x = fields["positionX"]?.asFiniteDouble,
              let y = fields["positionY"]?.asFiniteDouble, let size = fields["size"]?.asFiniteDouble,
              let falloff = fields["falloff"]?.asFiniteDouble, let rotation = fields["rotation"]?.asFiniteDouble else { return }
        let blur = StoryCreationColorSettings.Blur(mode: mode, intensity: intensity, position: CGPoint(x: x, y: y),
                                                  size: size, falloff: falloff, rotation: rotation)
        updateColors { $0.blur = blur }
    }

    func finishAdjustments(apply: Bool) {
        guard let snapshot = adjustmentSnapshot else {
            showAdjustment = false
            publishState()
            return
        }
        if !apply { adjustments = snapshot.adjustments }
        adjustmentSnapshot = nil
        showAdjustment = false
        updatePreview()
        publishState()
        restoreVideoPreview(snapshot.playback)
    }

    private func swipeEnhance(_ value: Double, first: Bool) {
        if first {
            resumeAfterEnhance = player?.isPlaying == true
            if let source, source.videoDuration != nil, let frame = source.videoFrame(at: timeline.position) {
                self.source?.frame = frame
            }
        }
        adjustments.enhance = value
        updatePreview()
        publishState()
        _ = hostView?.handle("enhanceChanged")
    }

    private func swipeEndEnhance() {
        if resumeAfterEnhance, !showAdjustment, embeddedCanvas == nil, noteCamera == nil {
            resumePlayback(at: timeline.position)
        }
        resumeAfterEnhance = false
        publishState()
    }

    func changeDuration(_ hours: Int) {
        storyPeriod = hours
        publishState()
    }

    func showPremium() {
        guard let context, let window else { return }
        AppActions.perform(.featureShowPremiumBoarding, context, (window, nil, false, theme, nil))
    }

    func cropMedia() {
        guard let context, let source, source.videoDuration == nil, let window, !busy else { return }
        setBusy(true)
        isolatedEditorImage(contentsOf: source.file.url) { [weak self, url = source.file.url] image in
            guard let self, !self.closing else { return }
            weak var pending = self
            guard let image else { self.setBusy(false); return self.showAlert("cropFailed") }
            let editor = LoomScreens.open("avatar.editimage", context: context, state: ["story": true, "canCutOut": true, "allowsAnimation": true],
                native: ["url": url, "image": image], window: window, onClose: { pending?.setBusy(false) }) { result in
                guard let edited = result.fileURL, edited != url else { return }
                let file = StoryDraftFile(edited, owned: true)
                guard let session = pending, !session.closing else { return }
                pending = nil
                session.setBusy(false)
                var updated = session.adjustments
                (updated.zoom, updated.offset, updated.framing) = (1, .zero, nil)
                session.load(file, adjustments: updated, canvas: session.canvasEdits, soundtrack: session.soundtrack, keepOpenedDraft: true)
            }
            if editor == nil { self.setBusy(false); self.showAlert("cropFailed") }
        }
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
        var facts = editorFacts
        facts["inInset"] = .bool(videoInset(at: point) != nil)
        facts["insetSelected"] = .bool(videoInsetSelected)
        let route = decide("previewTap", facts).asString
        switch route {
        case "selectInset", "deselectInset":
            videoInsetSelected = route == "selectInset"
            updateVideoInsetSelection(at: timeline.position)
            if videoInsetSelected { focusHostView() }
            publishState()
        case "focusStage":
            focusHostView()
            publishState()
        case "edit":
            editMedia(tool: .preview(point))
        default:
            break
        }
    }

    private func editMedia(tool: StoryCreationTool) {
        guard let context, !busy, embeddedCanvas == nil, let source, let window else { return }
        let playback = suspendPreview()
        let frame = source.videoDuration.flatMap { _ in source.videoFrame(at: playback.position) } ?? source.frame
        var values = adjustments
        values.link = nil
        let preview: PlatformImage?
        if let note, note.timing.dualVideo != nil {
            preview = StoryCreationRendering.dualVideoPreview(main: frame, note: note, at: playback.position, baseStart: source.videoStart, adjustments: values, canvas: nil)?(note.timing.placement ?? .init())
        } else {
            preview = StoryCreationRendering.photo(frame, adjustments: values, note: note?.frame(at: playback.position))
        }
        guard let previewImage = preview, let image = pixelImage(previewImage) else { resumePreview(playback); return }
        let setup = StoryCanvasSetup(tool: tool, sourceLocation: source.location?.coordinate, legacyLink: adjustments.link, previewFrame: { [weak self] in self?.previewFrame($0, editor: true) ?? .zero })
        setup.output.edits = canvasEdits
        guard let controller = StoriesHooks.shared.makeStoryCanvas(context, image, setup, { [weak self] applied in
            guard let self, !self.closing else { return }
            if applied == true {
                self.canvasEdits = setup.output.edits
                self.adjustments.link = nil
                self.source?.frame = frame
            }
            self.closeCanvas()
            if applied == true { self.updatePreview() } else { self.publishState() }
            self.restoreVideoPreview(playback)
        }) else {
            resumePreview(playback)
            return
        }
        embeddedCanvas = controller
        stageLayer.finishDualCameraSwap(revealInset: false)
        let canvasBounds = CGRect(origin: .zero, size: viewportSize)
        controller.loadViewIfNeeded(canvasBounds)
        controller.viewWillAppear(false)
        canvasHost.subviews.forEach { $0.removeFromSuperview() }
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
        if hostView?.window?.hasTextResponder == true { focusHostView() }
        publishState()
    }

    func cancelCanvas() {
        if let loom = embeddedCanvas as? LoomScreenController, loom.handle("close") { return }
        _ = embeddedCanvas?.escapeKeyAction()
    }

    func canvasReturn() { _ = embeddedCanvas?.returnKeyAction() }
    func cancelPicker() { closePhotoLibraryPicker?() }

    func continueToPrivacy(onPosted: @escaping () -> Void) {
        guard let context, let source, let window, !busy, !closing, !sharing else { return }
        dismissCaptionMentions()
        if isEditingCaption { focusHostView() }
        sharing = true
        let playback = suspendPreview()
        publishState()
        storeActiveClip()
        let clips = activeClips(for: source)
        let submission = StoryCreationSubmission(captions: clips.map { $0.adjustments.captionState }, render: { [weak self] in
            guard let self else { return .single(nil) }
            return clips.reduce(Signal<[StoryCreationMedia]?, NoError>.single([])) { accumulated, clip in
                accumulated |> mapToSignal { [weak self] media -> Signal<[StoryCreationMedia]?, NoError> in
                    guard let self, let media else { return .single(nil) }
                    return self.render(clip, forPosting: true) |> map { rendered in rendered.map { media + [$0] } }
                }
            }
        })
        let onClosed: () -> Void = { [weak self] in
            guard let self else { return }
            self.sharing = false
            self.publishState()
            if playback.playingVideo, !self.closing { self.resumePlayback(at: playback.position) }
        }
        let caption = clips.first?.adjustments.captionState.textInputState()
        let state: [String: Value] = ["initialSender": .string(initialSender), "period": .int(storyPeriod), "caption": .string(caption?.inputText ?? ""), "entities": LoomRichText.records(caption?.attributes ?? [])]
        let post = StoryPostMedia(context: context, presentation: TelegramThemeHooks.shared.darkAppearance(), reason: .create(submission))
        if LoomScreens.present("stories.privacy", context: context, state: state, native: ["post": post], window: window, onResult: { [weak self] result in
            guard result == .bool(true) else { return }
            self?.removeOpenedDraft()
            onPosted()
        }, onClose: onClosed) == nil { onClosed() }
    }

    func chooseSoundtrack() {
        guard let source, let window, !busy, !choosing, !closing else { return }
        let range = videoRange
        let start = source.videoDuration == nil ? 0 : range.lowerBound
        let maximum = source.videoDuration == nil ? 15 : range.upperBound - range.lowerBound
        let playback = suspendPreview()
        choosing = true
        publishState()
        FeatureFilePanelsHooks.filePanel(with: FeatureFilePanelsHooks.audioExts + ["aac", "aiff", "flac", "caf"], allowMultiple: false, for: window) { [weak self] paths in
            guard let self else { return }
            self.choosing = false
            guard !self.closing else { return }
            guard let path = paths?.first else {
                self.publishState()
                self.resumePreview(playback)
                return
            }
            self.setBusy(true)
            let signal = self.asyncOn(self.renderQueue) { () -> StoryCreationAudioTrack? in
                let original = StoryDraftFile(URL(fileURLWithPath: path))
                guard let audio = StoryCreationAudioTrack(file: original, start: start, maximumDuration: maximum) else { return nil }
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(original.url.pathExtension)
                let copy = StoryDraftFile(url, owned: true)
                guard (try? FileManager.default.copyItem(at: original.url, to: url)) != nil else { return nil }
                return StoryCreationAudioTrack(file: copy, start: start, maximumDuration: maximum, title: audio.title)
            }
            self.operation.set(signal.start(next: { [weak self] audio in
                guard let self, !self.closing else { return }
                self.setBusy(false)
                guard let audio else {
                    if self.window != nil {
                        self.showAlert("audioOpenFailed", then: { [weak self] _ in self?.resumePreview(playback) })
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
        audioTimeline.setWaveform([])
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
        soundtrackWaveform.set(asyncOn(.concurrentDefaultQueue()) { soundtrack.waveform() }.start(next: { [weak self] levels in
            self?.audioTimeline.setWaveform(levels)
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
            player.seek(to: audio.sourceStart + position, tolerance: 0, completion: nil)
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
        guard let player = Platform.current.makeMediaPlayer() else { return }
        player.load(.url(audio.file.url))
        photoAudioPlayer = player
        updatePhotoSoundtrackVolume(audio.volume)
        photoAudioSync = VideoTrimPlaybackSync(player: player.underlyingPlayer, time: { [weak player] in
            return player?.currentTime ?? 0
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
        photoAudioEndObserver = player.observeDidPlayToEnd { [weak self] in
            self?.setPlayingState(false)
        }
    }

    private func clearPhotoAudioPlayer() {
        photoAudioEndObserver?.cancel()
        photoAudioSync = nil
        photoAudioEndObserver = nil
        photoAudioPlayer?.pause()
        photoAudioPlayer = nil
    }

    private func updatePhotoSoundtrackVolume(_ volume: Float) {
        photoAudioPlayer?.updateVolume(volume)
    }

    private func togglePhotoSoundtrack() {
        guard !busy, let player = photoAudioPlayer, let audio = soundtrack else { return }
        if player.isPlaying {
            player.pause()
            setPlayingState(false)
        } else {
            let trim = audio.timing.trim
            let position = audioTimeline.position
            let start = trim.contains(position) && position < trim.upperBound - 0.05 ? position : trim.lowerBound
            player.setForwardEndTime(audio.sourceStart + trim.upperBound)
            player.seek(to: audio.sourceStart + start, tolerance: 0, completion: nil)
            player.play()
            setPlayingState(true)
        }
    }

    private func render(_ clip: Clip, forPosting: Bool) -> Signal<StoryCreationMedia?, NoError> {
        let canvas = forPosting ? clip.canvas?.forPosting() : clip.canvas
        return Signal<PlatformImage?, NoError> { subscriber in
            subscriber.putNext(clip.collage == nil ? StoryCreationRendering.readPhoto(clip.file.url) : nil)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        |> runOn(renderQueue)
        |> mapToSignal { photo in
            let adjustments = clip.preparedAdjustments(photo: photo)
            if let photo {
                guard let base = StoryCreationRendering.photo(photo, adjustments: adjustments) else { return .single(nil) }
                let areas = (adjustments.link.map { [$0.area] } ?? []) + (clip.canvas?.mediaAreas ?? [])
                let still: () -> StoryCreationMedia? = {
                    guard let basePixel = pixelImage(base) else { return nil }
                    let image = canvas?.renderPhoto(basePixel) ?? basePixel
                    return StoryCreationMedia(preview: image, dimensions: PixelDimensions(width: Int32(image.width), height: Int32(image.height)),
                                              content: .photo, mediaAreas: areas)
                }
                let photoMetadata: (StoryCreationMedia?) -> StoryCreationMedia? = { result in
                    var result = result
                    result?.mediaAreas = areas
                    return result
                }
                if var soundtrack = clip.soundtrack {
                    soundtrack.timing.start = 0
                    let duration = min(15, soundtrack.selectedDuration)
                    let poster: PlatformImage
                    if let canvas, let basePixel = pixelImage(base), let rendered = Platform.current.image(canvas.renderPhoto(basePixel)) {
                        poster = rendered
                    } else {
                        poster = base
                    }
                    let frames: ((Double) -> PlatformImage?)? = canvas?.hasAnimation == true ? pixelImage(base).flatMap { canvas?.animatedPhotoFrames($0) }.map { renderFrame in
                        { time in renderFrame(time).flatMap { Platform.current.image($0) } }
                    } : nil
                    return StoryCreationAudioTrack.makePhotoVideo(poster, duration: duration) |> mapToSignal { file in
                        guard let file else { return .single(nil) }
                        return StoryCreationRendering.video(file, adjustments: .init(trimEnd: duration), soundtrack: soundtrack, photoFrames: frames) |> map(photoMetadata)
                    }
                }
                guard let canvas, canvas.hasAnimation, let basePixel = pixelImage(base) else { return .single(still()) }
                return canvas.renderAnimatedPhoto(basePixel) |> mapToSignal { url in
                    guard let url else { return .single(still()) }
                    let video = StoryDraftFile(url, owned: true)
                    return StoryCreationRendering.video(video) |> map(photoMetadata)
                }
            }
            return StoryCreationRendering.video(clip.file, adjustments: adjustments, note: clip.note, canvas: canvas, collage: clip.collage, soundtrack: clip.soundtrack)
        }
    }

    func toggleCamera() {
        if capture != nil {
            stopCamera()
            return
        }
        guard !busy, !closing, !requestingCamera else { return }
        requestingCamera = true
        cameraStatus = .opening
        publishState()
        Platform.current.capturePermissions.request(.video) { [weak self] allowed in
            Queue.mainQueue().async {
                guard let self, !self.closing else { return }
                self.requestingCamera = false
                guard allowed else {
                    self.cameraStatus = .accessDenied
                    self.publishState()
                    self.showAlert("cameraAccessRequired")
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
        stageLayer.isPlayerHidden = true
        cameraStatus = .opening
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
                self.cameraStatus = .unavailable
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
        shutterDown = false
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
            if wasRecording { showAlert("videoRecordingFailed") } else { showAlert("mediaOpenFailed") }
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
                    self.showAlert("dualCameraOpenFailed")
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
        detachCamera(camera)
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
            guard let overlay = StoryCreationRendering.dualCameraNote(main: main.file.url, inset: inset.file,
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
        let prepare = asyncOn(renderQueue) { StoryCreationRendering.readPhoto(inset.url).flatMap(pixelImage).flatMap { makeInset?($0, frame, referenceSize) } }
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
                    self.showAlert("joinRecordingsFailed")
                }
            } else {
                self.useCapturedFile(first.file, zoom: 1, zoomFailed: true, lostDualCamera: lostDualCamera)
            }
        }))
    }

    private func useCapturedFile(_ file: StoryDraftFile, zoom: CGFloat, zoomFailed: Bool = false, lostDualCamera: Bool = false,
                                 canvas: (any StoryCanvasEdits)? = nil) {
        let onLoaded = { [weak self] in
            if lostDualCamera {
                self?.showAlert("combineCamerasFailed")
            } else if zoomFailed {
                self?.showAlert("recordingZoomFailed")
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
        shutterDown = false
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
        detachCamera(camera)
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
        collageEditorWasPlaying = player?.isPlaying == true
        player?.pause()
        setPlayingState(false)
        stageLayer.isPlayerHidden = true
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
            showAlert("collageFileLimit")
            return
        }
        setBusy(true)
        let signal = asyncOn(renderQueue) { () -> [StoryCollageTile]? in
            let tiles = files.compactMap { StoryCollageTile(file: $0) }
            return tiles.count == files.count ? tiles : nil
        }
        operation.set(signal.start(next: { [weak self] tiles in
            guard let self, !self.closing else { return }
            self.setBusy(false)
            guard let tiles else { self.showAlert("mediaOpenFailed"); return }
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
        collageTimeline.applyThumbnails([])
        seekCollageTrim(to: range.lowerBound)
        loadTimelineThumbs(source: .url(tile.file.url), duration: duration, size: CGSize(width: 60, height: 40), into: collageTimeline, disposable: collageThumbnails)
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
        setBusy(true)
        operation.set(asyncOn(renderQueue) { collage.write(tiles) }.start(next: { [weak self] file in
            guard let self, !self.closing else { return }
            self.setBusy(false)
            guard let file else { self.showAlert("mediaOpenFailed"); return }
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
        withoutLayerActions { LoomOpaqueLayer.setAffineTransform(stageLayer.cameraLayer, CGAffineTransform(scaleX: captureZoom, y: captureZoom)) }
    }

    func shutter(_ command: String, accessible: Bool) {
        if command == "press" {
            shutterDown = canStartCameraCapture && !busy && !choosing && !capturePending && microphoneRequest == nil
                && (!switchingCamera || recording) && (!recording || recordingLocked)
            return
        }
        guard shutterDown || accessible else { return }
        if command == "hold" {
            if !videoMode { beginRecording(locked: false) }
            return
        }
        shutterDown = false
        guard microphoneRequest == nil else { return }
        switch command {
        case "stop": endRecording()
        case "lock" where recording:
            recordingLocked = true
            publishState()
        case "record": beginRecording(locked: true)
        case "photo": takePhoto()
        default: break
        }
    }

    func zoomHeldShutter(by amount: CGFloat) {
        guard shutterDown, recording, !recordingLocked else { return }
        setCaptureZoom(recordingBaseZoom + amount)
    }

    private func takePhoto() {
        guard canStartCameraCapture, !busy, !choosing, !recording, !capturePending, !switchingCamera else { return }
        capturePending = true
        if collage == nil {
            stageLayer.finishDualCameraSwap(revealInset: false)
            _ = hostView?.handle("shutterFlash", [])
        }
        if let secondaryCapture, dualReady {
            dualTake = StoryDualCameraTake(swapped: dualSwapped, corner: dualCorner, zoom: captureZoom)
            secondaryCapture.photo()
            awaitDualCapture()
        }
        capture?.photo()
        publishState()
    }

    private func beginRecording(locked: Bool, requestMicrophone: Bool = true) {
        guard canStartCameraCapture, !choosing, !closing, !busy, !switchingCamera, !collageReady, collageTileEdit == nil, !recording,
              !capturePending, microphoneRequest == nil, let capture else { return }
        if requestMicrophone, Platform.current.capturePermissions.status(of: .audio) == .undetermined {
            let request = UUID()
            microphoneRequest = request
            Platform.current.capturePermissions.request(.audio) { [weak self, weak capture] _ in
                Queue.mainQueue().async {
                    guard let self, self.microphoneRequest == request else { return }
                    self.microphoneRequest = nil
                    guard let capture, self.capture === capture, locked || self.shutterDown else { return }
                    self.beginRecording(locked: locked, requestMicrophone: false)
                }
            }
            return
        }
        recording = true
        recordingLocked = locked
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
        let seconds = Int(min(3599, max(0, elapsed)))
        if recordingSeconds != seconds {
            recordingSeconds = seconds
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

    func setConfirmingClose(_ on: Bool) {
        guard confirmingClose != on else { return }
        confirmingClose = on
        publishState()
    }

    func saveDraft(dismissComposer: Bool, completion: @escaping (Bool) -> Void) {
        guard let source, let store = draftStore else { completion(false); return }
        storeActiveClip()
        let clips = activeClips(for: source)
        savingDraft = true
        setBusy(true)
        let signal = asyncOn(renderQueue) { () -> Bool in
            do {
                try store.save(clips.map { clip in
                    let photo = clip.needsInitialFraming ? StoryCreationRendering.readPhoto(clip.file.url) : nil
                    return (clip.file, clip.preparedAdjustments(photo: photo), clip.note, clip.canvas, clip.collage, clip.soundtrack)
                })
                return true
            } catch {
                return false
            }
        }
        operation.set(signal.start(next: { [weak self] success in
            guard let self else { return }
            self.savingDraft = false
            self.setBusy(false)
            if success {
                self.removeOpenedDraft()
                if !dismissComposer { self.returnToCamera() }
            } else {
                self.showAlert("saveDraftFailed")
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
        player?.clear()
        stageLayer.isPlayerHidden = true
        revealPreview()
        stageLayer.setPreview(nil)
        timeline.applyThumbnails([])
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
        showAdjustment = false
        storyPeriod = 24
        drafts = draftStore?.list() ?? []
        cameraStatus = .idle
        if Platform.current.capturePermissions.status(of: .video) == .granted {
            startCamera()
        } else {
            publishState()
        }
        animatePreviewHandoff(editor: cameraSource, toCamera: true, completion: {})
    }

    func cleanup() {
        guard !closing else { return }
        closing = true
        resetGestures()
        dismissCaptionMentions()
        closePhotoLibraryPicker?()
        closePhotoLibraryPicker = nil
        operation.dispose()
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
        motionImages.removeAll()
        recordingClock?.invalidate()
        dualDeadline?.cancel()
        stageLayer.resetCollagePlayback()
        stopCamera()
    }
}

extension StoryCreationSession: LoomRuntimeDelegate {
    private func decide(_ event: String, _ facts: LoomRecord) -> Value {
        guard let gestures, gestures.handle(event, [.record(facts)]) else { return .null }
        return gestures.value(of: "policyResult") ?? .null
    }

    func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}

    func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
        switch name {
        case "enhance":
            if let value = Double.loomArgument(args, 0) { swipeEnhance(value, first: Bool.loomArgument(args, 1) == true) }
        case "endEnhance": swipeEndEnhance()
        default: hostView?.handle(name, args)
        }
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
        }, with: self, for: .Space, priority: .modal)
        window.set(handler: { [weak self] event in
            guard let self, self.isEditingCaption else { return .rejected }
            return event.modifiers.contains(.shift) ? .invokeNext : .rejected
        }, with: self, for: .Return, priority: .supreme)
        window.set(escape: { [weak self] _ in
            guard let self, self.isEditingCaption, self.captionMention != nil else { return .rejected }
            self.dismissCaptionMentions()
            return .invoked
        }, with: self, priority: .supreme)
    }

    func unregisterWindowHandlers() {
        registeredWindow?.removeAllHandlers(for: self)
        registeredWindow = nil
    }

    func resetGestures() {
        if drag != nil { abandonDrag() }
        gestures?.handle("reset")
        unregisterWindowHandlers()
    }

    func dropFiles(_ urls: [URL]) {
        guard !gesturesBlocked, !urls.isEmpty else { return }
        selectFiles(urls)
    }

    private var drag: LoomRecord? {
        guard case let .record(value)? = gestures?.value(of: "drag") else { return nil }
        return value
    }

    func handleStageInput(_ sample: Value) {
        guard let gestures, case let .record(input) = sample, let kind = input["kind"]?.asString,
              let x = input["x"]?.asFiniteDouble, let y = input["y"]?.asFiniteDouble else { return }
        if kind == "drag", let drag, drag["x"]?.asDouble != x || drag["y"]?.asDouble != y || gesturesBlocked { abandonDrag() }
        let stage = currentStageFrame
        let frame = stageLayer.dualPreviewFrame
        let size = hostView?.bounds.size ?? viewportSize
        let first = kind == "drag" ? drag == nil : kind == "scroll" ? ["began", ""].contains(input["phase"]?.text ?? "") :
            gestures.value(of: "tracking")?.asList?.contains(.string(kind)) != true
        let geometry: Value = .record([
            "left": .double(stage.minX), "top": .double(stage.minY), "w": .double(stage.width), "h": .double(stage.height),
            "width": .double(size.width), "height": .double(size.height), "time": .double(ProcessInfo.processInfo.systemUptime),
            "editor": .bool(isEditorMode), "blocked": .bool(gesturesBlocked), "covered": .bool(first && isBlocked(at: CGPoint(x: x, y: y))),
            "inDualPreview": .bool(stageLayer.hasDualPreview && frame.contains(CGPoint(x: x - stage.minX, y: y - stage.minY))),
            "cx": .double(frame.midX), "cy": .double(frame.midY), "canMoveDual": .bool(canMoveDualPreview),
            "trimming": .bool(stageLayer.trimmingCollage), "canReorderCollage": .bool(canReorderCollage && stageLayer.collageReadyForDrag)
        ])
        guard gestures.handle("stageInput", [sample, geometry, kind == "scroll" ? dismissalFacts : .null]),
              case let .record(plan)? = gestures.value(of: "policyResult") else { return }
        func point(_ record: LoomRecord, _ x: String = "x", _ y: String = "y") -> CGPoint {
            CGPoint(x: record[x]?.asDouble ?? 0, y: record[y]?.asDouble ?? 0)
        }
        switch plan["route"]?.asString {
        case "swap": swapDualCamera()
        case "tap": clickPreview(at: point(plan))
        case "zoom": magnifyCamera(by: plan["amount"]?.asDouble ?? 0)
        case "resize":
            guard let scale = plan["scale"]?.asDouble, let w = plan["w"]?.asDouble, let h = plan["h"]?.asDouble else { return }
            changeCollageFraming(delta: .zero, scale: scale, anchor: point(plan), viewport: CGSize(width: w, height: h))
        case "dualPreview":
            if let corner = plan["corner"]?.asInt.flatMap(StoryDualCameraCorner.init(rawValue:)) {
                setDualCorner(corner)
                stageLayer.finishDualDrag(to: corner)
            } else {
                stageLayer.dualDrag = point(plan, "cx", "cy")
                stageLayer.layoutDualPreview()
            }
        case "collage":
            guard case let .record(step)? = plan["step"] else { return }
            if let w = step["w"]?.asDouble, let h = step["h"]?.asDouble {
                changeCollageFraming(delta: point(step, "dx", "dy"), scale: 1, anchor: .zero, viewport: CGSize(width: w, height: h))
                return
            }
            if let start = step["start"]?.asInt { stageLayer.beginCollageDrag(index: start) }
            let target = step["target"]?.asInt
            if input["ended"] == .bool(true) {
                if let start = stageLayer.endCollageDrag(), let target, start != target { reorderCollage(from: start, to: target) }
            } else {
                stageLayer.updateCollageDrag(offset: point(input, "dx", "dy"), target: target)
            }
        case "framing":
            if plan["begin"] == .bool(true), !beginMediaFraming(at: point(plan)) {
                gestures.handle("framingRejected")
                return
            }
            if case let .record(step)? = plan["step"] {
                if let angle = step["rotation"]?.asDouble { rotateMedia(by: angle) }
                else if let scale = step["scale"]?.asDouble, let angle = step["angle"]?.asDouble {
                    changeInsetPlacement(offset: .zero, scale: scale, rotation: angle)
                } else {
                    changeMediaFraming(translation: point(step, "dx", "dy"), scale: step["scale"]?.asDouble ?? 1, anchor: point(step))
                }
            }
            if plan["finish"] == .bool(true) { endMediaFraming(apply: plan["apply"] == .bool(true)) }
        default: break
        }
    }

    private func abandonDrag() {
        switch decide("abandonDrag", [:]).asString {
        case "dualPreview": stageLayer.finishDualDrag(to: stageLayer.dualCorner)
        case "collage": _ = stageLayer.endCollageDrag()
        case "framing": endMediaFraming(apply: false)
        default: break
        }
    }

    func finishDismissSettle(_ kind: String) {
        gestures?.handle("settled", [.string(kind), dismissalFacts])
    }
}
