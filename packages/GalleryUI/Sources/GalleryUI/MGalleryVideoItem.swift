import Cocoa

import TelegramCore

import Postbox
import SwiftSignalKit
import TGUIKit
import AVFoundation
import AVKit
import TelegramMedia
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils
import ChatModeTypes
import ChatHistoryModel
import GeneralRows
import LocalAnimations
import TelegramMediaUtils
import AvatarUI
import MessageUtils
import InstantPageUI
import SecureIdUtils
import ColorPalette
import InAppSettings
import FoundationUtils
import ObjcUtils

public class MGalleryVideoItem: MGalleryItem {
    public var startTime: TimeInterval = 0
    private var playAfter:Bool = false
    private let controller: SVideoController
    private let playbackRetention = GalleryPlaybackRetention()
    public var playerState: Signal<AVPlayerState, NoError> {
        _ = controller.genericView
        return controller.status |> map { value in
            switch value.status {
            case .playing:
                return .playing(duration: value.duration)
            case .paused:
                return .paused(duration: value.duration)
            case let .buffering(initial, whilePlaying):
                if whilePlaying {
                    return .playing(duration: value.duration)
                } else if !whilePlaying && !initial {
                    return .paused(duration: value.duration)
                } else {
                    return .waiting
                }
            }
        } |> deliverOnMainQueue
    }
    
    public func videoQualityState() -> (current: Int, preferred: UniversalVideoContentVideoQuality, available: [Int])? {
        guard controller.isLoaded() else {
            return nil
        }
        return controller.mediaPlayer.videoQualityState()
    }
    
    public override init(_ context: any AccountContextProtocol, _ entry: GalleryEntry, _ pagerSize: NSSize) {
        controller = SVideoController(context: context, reference: entry.fileReference(entry.file!), message: entry.message, isProtected: entry.isProtected, isControlsLimited: entry.message?.adAttribute != nil)
        super.init(context, entry, pagerSize)
        
        rotateDisposable.set((rotate.get() |> deliverOnMainQueue).start(next: { [weak self] orientation in
            guard let self, orientation != nil || self.controller.isLoaded() else {
                return
            }
            let view = self.controller.genericView
            if orientation != nil {
                view.layer?.contents = nil
            }
            view.rotation = orientation
            if let magnify = view.superview?.superview as? MagnifyView {
                magnify.contentSize = self.rotatedContentSize(for: orientation)
            }
        }))

        controller.togglePictureInPictureImpl = { [weak self] enter, control in
            guard let `self` = self else {return}
            if enter, let viewer = viewer {
                let origin = control.view.window?.convertToScreen(control.view.convert(control.view.bounds, to: nil)).origin ?? NSEvent.mouseLocation
                for item in viewer.pager.items where item !== self {
                    item.releaseResources()
                }
                closeGalleryViewer(false)
                showPipVideo(control: control, viewer: viewer, item: self, origin: origin, delegate: viewer.delegate, contentInteractions: viewer.contentInteractions, type: viewer.type)
            } else if !enter {
                exitPictureInPicture()
            }
        }
    }
    
    deinit {
        updateMagnifyDisposable.dispose()
        rotateDisposable.dispose()
        dimensionsDisposable.dispose()
    }
        
    public override func singleView() -> NSView {
        return controller.genericView
        
    }
    private var isPausedGlobalPlayer: Bool = false
    private let updateMagnifyDisposable = MetaDisposable()
    private let rotateDisposable = MetaDisposable()
    
    private func releasePlayerIfDistant() {
        let controller = self.controller
        playbackRetention.requestRelease(isLoaded: controller.isLoaded() && controller.hasPlayed, isPictureInPicture: controller.isPictureInPicture || controller.style == .pictureInPicture, isFullscreen: controller.isFullscreen, position: {
            return controller.playbackPosition ?? (0, 0)
        }, release: {
            controller.releasePlayer(resumeAt: playbackRetention.resumeTimestamp ?? 0)
        })
    }

    private func restorePlayerIfNeeded() {
        playbackRetention.cancelPendingRelease()
        if let timestamp = playbackRetention.restore() {
            controller.restorePlayer(resumeAt: timestamp)
        }
    }

    public override func appear(for view: NSView?) {
        super.appear(for: view)
        
        pausepip()
        
        isPausedGlobalPlayer = GalleryHooks.shared.pauseGlobalAudio(context)

        playbackRetention.appeared()
        restorePlayerIfNeeded()
        controller.play(startTime)
        controller.viewDidAppear(false)
        self.startTime = 0
        
        
        updateMagnifyDisposable.set((magnify.get() |> deliverOnMainQueue).start(next: { [weak self] value in
            if value < 1.0 {
                _ = self?.hideControls(forceHidden: true)
            } else {
                _ = self?.unhideControls(forceUnhidden: true)
            }
        }))
    }
    
    public override var maxMagnify: CGFloat {
        return min(pagerSize.width / sizeValue.width, pagerSize.height / sizeValue.height)
    }
    
    func deactivateMediaControls() {
        if !controller.isPictureInPicture {
            controller.deactivateMediaControls()
        }
    }

    public override func disappear(for view: NSView?) {
        super.disappear(for: view)
        deactivateMediaControls()
        if isPausedGlobalPlayer {
            GalleryHooks.shared.resumeGlobalAudio(context)
        }
        if controller.isLoaded() {
            if controller.style != .pictureInPicture {
                controller.pause()
            }
            controller.viewDidDisappear(false)
        }
        updateMagnifyDisposable.set(nil)
        playAfter = false
        if playbackRetention.disappeared() {
            releasePlayerIfDistant()
        }
    }
    
    public override var status:Signal<MediaResourceStatus, NoError> {
        if media.isStreamable {
            return .single(.Local)
        } else {
            return realStatus
        }
    }
    
    public override var realStatus:Signal<MediaResourceStatus, NoError> {
        if let message = entry.message {
            return chatMessageFileStatus(context: context, message: message, file: media)
        } else {
            return context.account.postbox.mediaBox.resourceStatus(media.resource)
        }
    }
    
    public var media:TelegramMediaFile {
        return entry.file!
    }
    private let dimensionsDisposable = MetaDisposable()
    private var examinatedSize: CGSize?
    public var dimensions: CGSize? {
        
        if let examinatedSize = examinatedSize {
            return examinatedSize
        }
        if let dimensions = media.dimensions {
            return dimensions.size
        }
        return media.previewRepresentations.last?.dimensions.size
    }
    
    private func requestDimensions() {
        if media.dimensions == nil, examinatedSize == nil {
            dimensionsDisposable.set((context.account.postbox.mediaBox.resourceData(media.resource)
                |> filter { $0.complete }
                |> take(1)
                |> mapToSignal { [weak self] resource -> Signal<(CGImage?, CGSize?), NoError> in
                    guard let self else { return .single((nil, nil)) }
                    var sourceSize: CGSize?
                    return isolatedMediaThumbnail(path: resource.storagePath, maximumSize: CGSize(width: 800, height: 800), identity: self.media.resource.id.stringRepresentation, sourceSize: { sourceSize = $0 })
                        |> map { ($0, sourceSize) }
                }
                |> deliverOnMainQueue).start(next: { [weak self] image, sourceSize in
                    guard let self, self.hasRequested, let image, let sourceSize else { return }
                    self.examinatedSize = sourceSize
                    self.size.set(.single(self.sizeValue))
                    self.image.set(.single(GPreviewValueClass(.image(NSImage(cgImage: image, size: self.sizeValue), nil))))
                }))
        }
    }

    public override var notFittedSize: NSSize {
        if let size = dimensions {
            return size.fitted(pagerSize)
        }
        return pagerSize
    }
    
    public override var sizeValue: NSSize {
        if let size = dimensions {
            
            let pagerSize = self.pagerSize
            
            
            var size = size
            
            if size.width == 0 || size.height == 0 {
                size = NSMakeSize(300, 300)
            }
            
            let aspectRatio = size.width / size.height
            let addition = max(300 - size.width, 300 - size.height)
            
            if addition > 0 {
                size.width += addition * aspectRatio
                size.height += addition
            }
            
//            let addition = max(400 - size.width, 400 - size.height)
//            if addition > 0 {
//                size.width += addition
//                size.height += addition
//            }
            
            size = size.fitted(pagerSize)

            return size
        }
        return pagerSize
    }
    
    public func hideControls(forceHidden: Bool = false) -> Bool {
        return controller.hideControlsIfNeeded(forceHidden)
    }
    public func unhideControls(forceUnhidden: Bool = true) -> Bool {
        return controller.unhideControlsIfNeeded(forceUnhidden)
    }
    
    public override func toggleFullScreen() {
        controller.toggleFullScreen()
    }
    
    public override func togglePlayerOrPause() {
        controller.togglePlayerOrPause()
    }
    
    public override func rewindBack() {
        controller.rewindBackward()
    }
    public override func rewindForward() {
        controller.rewindForward()
    }
    
    public var isFullscreen: Bool {
        return controller.isFullscreen
    }
    
    
    private var hasRequested: Bool = false
    
    public override func releaseResources() {
        releasePlayerIfDistant()
        guard hasRequested, controller.style != .pictureInPicture else {
            return
        }
        hasRequested = false
        dimensionsDisposable.set(nil)
        releaseDisplayedImage()
    }
    
    public override func request(immediately: Bool) {
        if let file = entry.file, lockdownFileRule(file, scope: .extended) != .allow { return }

        super.request(immediately: immediately)
        restorePlayerIfNeeded()
        guard !hasRequested else {
            return
        }
        hasRequested = true

        requestDimensions()

        let signal:Signal<ImageDataTransformation,NoError> = chatMessageVideo(account: context.account, fileReference: entry.fileReference(media), scale: System.backingScale, synchronousLoad: true, noVideoCover: true)
        
        let size = sizeValue
        
        let arguments = TransformImageArguments(corners: ImageCorners(), imageSize: size, boundingSize: size, intrinsicInsets: NSEdgeInsets(), resizeMode: .none)
        let result = signal |> mapToThrottled { data -> Signal<CGImage?, NoError> in
            return Signal<ImageDataTransformation, NoError> { subscriber in
                let prepared = {
                    subscriber.putNext(data)
                    subscriber.putCompletion()
                }
                if let prepare = data.prepare {
                    prepare(arguments, data.data, prepared)
                } else {
                    prepared()
                }
                return EmptyDisposable
            } |> deliverOn(graphicsThreadPool) |> map { data in
                return data.execute(arguments, data.data)?.generateImage()
            }
        }
        
        path.set(context.account.postbox.mediaBox.resourceData(media.resource) |> mapToSignal { (resource) -> Signal<String, NoError> in
            if resource.complete {
                return .single(link(path:resource.storagePath, ext:kMediaVideoExt)!)
            }
            return .never()
        })
        self.image.set(media.previewRepresentations.isEmpty ? .single(GPreviewValueClass(.image(nil, nil))) |> deliverOnMainQueue : result |> map { GPreviewValueClass(.image($0 != nil ? NSImage(cgImage: $0!, size: $0!.backingSize) : nil, nil)) } |> deliverOnMainQueue)
        
        fetch()
    }
    
    
    public override func fetch() -> Void {
        if !media.isStreamable {
            if let parent = entry.message {
                _ = messageMediaFileInteractiveFetched(context: context, messageId: parent.id, messageReference: .init(parent), file: media, userInitiated: true).start()
            } else {
                _ = freeMediaFileInteractiveFetched(context: context, fileReference: FileMediaReference.standalone(media: media)).start()
            }
        }
    }

}

#if DEBUG
extension MGalleryVideoItem {
    var labVideoController: SVideoController {
        return controller
    }

    var labResumeTimestamp: Double? {
        return playbackRetention.resumeTimestamp
    }
}
#endif
