import Colors
import TelegramMediaImages
import Foundation; import LoomCore
import TelegramCore
import LoomUI

import TelegramTheme
import TelegramContext
import GIFTiming

public final class GifPlayerBuffer {
    private let playbackClock = GIFPlaybackClock()

    let thumbnailLayer = LoomImageLoad()
    private var videoLayer: (SoftwareVideoLayerFrameManager, SampleBufferLayer)?
    private var imageHolder: LoomPixelImage?
    private struct Shown { weak var player: GifPlayerBuffer? }
    private static var players: [ObjectIdentifier: Shown] = [:]

    public static func snapshot(for layer: LoomHostLayer?) -> LoomPixelImage? {
        guard let layer, let player = players[ObjectIdentifier(layer)]?.player else { return nil }
        return player.image ?? player.imageHolder
    }
    public let slot = LoomLayerSlot()
    private var shownLayer: ObjectIdentifier?

    public init() {
        thumbnailLayer.didDisplay = { [weak host = slot.view] image in if let host { LoomScopedImageCache.noteDisplayed(image, in: host) } }
        if let layer = slot.view.layer {
            layer.addSublayer(thumbnailLayer.layer)
            shownLayer = ObjectIdentifier(layer)
            Self.players[ObjectIdentifier(layer)] = Shown(player: self)
        }
        slot.onMove = { [weak self] changed in
            if changed { self?.viewDidMoveToWindow() }
        }
        slot.onResize = { [weak self] _ in self?.layout() }
    }

    public var image: LoomPixelImage? {
        get { thumbnailLayer.image }
        set { thumbnailLayer.image = newValue }
    }
    
    public func clear() {
        thumbnailLayer.clear()
    }
    
    private var fileReference: FileMediaReference?
    private var account: Account?
    
    public private(set) var isRendering: Bool = false
    
    private static let idleReleaseDelay: TimeInterval = 5
    private var idleRelease: DispatchWorkItem?
    
    public func update(_ fileReference: FileMediaReference, context: any AccountContextProtocol) -> Void {
        
        let updated = self.fileReference == nil || fileReference.media.fileId != self.fileReference!.media.fileId
        self.fileReference = fileReference
        self.account = context.account
        if updated {
            self.isRendering = false
            self.videoLayer?.1.layer.removeFromSuperlayer()
            self.videoLayer = nil
            if self.slot.view.window != nil, self.ticking {
                self.setupVideoLayer()
            }
        }
        
        
        layout()
    }
    
    private func setupVideoLayer() {
        guard let fileReference = self.fileReference, let account = self.account else {
            return
        }
        let layerHolder = takeSampleBufferLayer()
        layerHolder.video?.gravity = .resizeAspectFill
        layerHolder.layer.backgroundColor = PlatformColor.clear.cgColor
        self.slot.view.layer?.addSublayer(layerHolder.layer)
        let manager = SoftwareVideoLayerFrameManager(account: account, fileReference: fileReference, layerHolder: layerHolder)
        self.videoLayer = (manager, layerHolder)
        
        manager.onRender = { [weak self, weak manager] in
            guard let self, let manager, self.videoLayer?.0 === manager else {
                return
            }
            if self.image != nil {
                self.imageHolder = self.image
                self.clear()
                self.image = nil
                self.isRendering = true
            }
        }
        manager.onFailure = { [weak self, weak manager] in
            guard let self, let manager, self.videoLayer?.0 === manager else {
                return
            }
            self.restoreThumbnail()
        }
        manager.start()
        layout()
    }
    
    private func releaseVideoLayer() {
        guard let videoLayer else { return }
        videoLayer.1.layer.removeFromSuperlayer()
        self.videoLayer = nil
        self.restoreThumbnail()
    }
    
    private func restoreThumbnail() {
        if isRendering, image == nil { image = imageHolder }
        self.isRendering = false
    }
    
    private func cancelIdleRelease() {
        self.idleRelease?.cancel()
        self.idleRelease = nil
    }
    
    private func scheduleIdleRelease() {
        self.cancelIdleRelease()
        guard videoLayer != nil else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.idleRelease = nil
            if !self.ticking { self.releaseVideoLayer() }
        }
        self.idleRelease = item
        DispatchQueue.main.asyncAfter(deadline: .now() + GifPlayerBuffer.idleReleaseDelay, execute: item)
    }
    
    private func viewDidMoveToWindow() {
        thumbnailLayer.noteDisplay()
        if self.slot.view.window == nil {
            self.cancelIdleRelease()
            self.releaseVideoLayer()
        } else if self.videoLayer == nil, self.ticking {
            self.setupVideoLayer()
        }
    }
    
    deinit {
        self.idleRelease?.cancel()
        if let shownLayer, Self.players[shownLayer]?.player == nil { Self.players[shownLayer] = nil }
    }
    
    private func layout() {
        thumbnailLayer.layer.frame = slot.view.bounds
        videoLayer?.1.layer.frame = slot.view.bounds
    }

    private var displayLink: LoomFrameLink?
    public var ticking: Bool = false {
        didSet {
            if self.ticking != oldValue {
                if self.ticking {
                    self.cancelIdleRelease()
                    if self.videoLayer == nil, self.slot.view.window != nil {
                        self.setupVideoLayer()
                    }
                    let displayLink = LoomScreenFrames.shared.link(maxFps: 25, { [weak self] _ in
                        self?.displayLinkEvent()
                    })
                    self.displayLink = displayLink
                    self.playbackClock.resume()
                } else {
                    if let displayLink = self.displayLink {
                        self.displayLink = nil
                        displayLink.isPaused = true
                        displayLink.invalidate()
                        self.playbackClock.pause()
                    }
                    self.scheduleIdleRelease()
                }
            }
        }
    }
    
    
    private func displayLinkEvent() {
        let timestamp = self.playbackClock.seconds
        self.videoLayer?.0.tick(timestamp: timestamp)
    }
    
}
