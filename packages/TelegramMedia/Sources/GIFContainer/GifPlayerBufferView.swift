import Colors
import TelegramMediaImages
import Foundation
import TelegramCore
import LoomUI

import ObjcUtils
import TelegramTheme
import TelegramContext
import CoreMedia

public final class GifPlayerBuffer {
    public var timebase: CMTimebase!

    let thumbnailLayer = LoomImageLoad()
    private var videoLayer: (SoftwareVideoLayerFrameManager, SampleBufferLayer)?
    private var imageHolder: CGImage?
    private static let players = NSMapTable<CALayer, GifPlayerBuffer>.weakToWeakObjects()

    public static func snapshot(for layer: CALayer?) -> CGImage? {
        guard let layer, let player = players.object(forKey: layer) else { return nil }
        return player.image ?? player.imageHolder
    }
    public let slot = LoomLayerSlot()

    public init() {
        thumbnailLayer.didDisplay = { [weak host = slot.view] image in if let host { LoomScopedImageCache.noteDisplayed(image, in: host) } }
        if let layer = slot.view.layer {
            layer.addSublayer(thumbnailLayer.layer)
            Self.players.setObject(self, forKey: layer)
        }
        slot.onMove = { [weak self] changed in
            if changed { self?.viewDidMoveToWindow() }
        }
        slot.onResize = { [weak self] _ in self?.layout() }
        let timebase = createTimebase()!.takeRetainedValue()
        CMTimebaseSetRate(timebase, rate: 0.0)
        self.timebase = timebase
    }

    public var image: CGImage? {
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
        layerHolder.layer.videoGravity = .resizeAspectFill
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
                    CMTimebaseSetRate(self.timebase, rate: 1.0)
                } else {
                    if let displayLink = self.displayLink {
                        self.displayLink = nil
                        displayLink.isPaused = true
                        displayLink.invalidate()
                        CMTimebaseSetRate(self.timebase, rate: 0.0)
                    }
                    self.scheduleIdleRelease()
                }
            }
        }
    }
    
    
    private func displayLinkEvent() {
        let timestamp = CMTimebaseGetTime(self.timebase).seconds
        self.videoLayer?.0.tick(timestamp: timestamp)
    }
    
}
