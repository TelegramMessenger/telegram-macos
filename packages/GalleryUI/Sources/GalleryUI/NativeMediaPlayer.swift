import Foundation
import TGUIKit
import Postbox
import SwiftSignalKit
import TelegramMediaPlayer
import MediaPlayerCore
import VideoPreload
import RangeSet
import TelegramCore
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils
import ChatModeTypes
import ChatHistoryModel
import LocalAnimations
import TelegramMediaImages
import MediaFetchPolicy
import MediaFileSaving
import MessageUtils
import ColorPalette
import InAppSettings
import FoundationUtils
import ObjcUtils
import TelegramMediaResources

public final class NativeMediaPlayer : View, UniversalVideoContentView {
    
    
    public var duration: Double {
        return reference.media.duration ?? 0
    }
    
    private let mediaPlayerView: MediaPlayerView = MediaPlayerView()
    private let mediaPlayer: MediaPlayer
    private let postbox: Postbox
    private let reference: FileMediaReference
    private let playbackCompletedListeners = Bag<() -> Void>()

    public init(postbox: Postbox, reference: FileMediaReference, fetchAutomatically: Bool = false) {
        self.postbox = postbox
        self.reference = reference
        mediaPlayer = MediaPlayer(postbox: postbox, userLocation: reference.userLocation, userContentType: reference.userContentType, reference: reference.resourceReference(reference.media.resource), streamable: reference.media.isStreamable, video: true, preferSoftwareDecoding: false, enableSound: true, baseRate: FastSettings.playingVideoRate, volume: FastSettings.volumeRate, fetchAutomatically: fetchAutomatically, appliesContentFilter: false)
        super.init()
        
        mediaPlayer.attachPlayerView(mediaPlayerView)
        
        addSubview(mediaPlayerView)
        
        mediaPlayer.actionAtEnd = .action({ [weak self] in
            self?.performActionAtEnd()
        })
    }
    
    private func performActionAtEnd() {
        for listener in self.playbackCompletedListeners.copyItems() {
            listener()
        }
    }
    
    
    public required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    
    public var ready: Signal<Void, NoError> {
        return .single(Void())
    }
    
    public var status: Signal<MediaPlayerStatus, NoError> {
        return mediaPlayer.status
    }
    
    public var bufferingStatus: Signal<(RangeSet<Int64>, Int64)?, NoError> {
        let size = reference.media.resource.size ?? 0
        return postbox.mediaBox.resourceRangesStatus(reference.media.resource)
            |> map { ranges -> (RangeSet<Int64>, Int64)? in
                return (ranges, size)
        } |> deliverOnMainQueue
        
    }
    
    public func updateLayout(size: CGSize, transition: ContainedViewLayoutTransition) {
        transition.updateFrame(view: mediaPlayerView, frame: size.bounds)
    }
    
    public override func layout() {
        super.layout()
        self.updateLayout(size: self.bounds.size, transition: .immediate)
    }
    
    public func play() {
        mediaPlayer.play()
    }
    
    public func pause() {
        mediaPlayer.pause()
    }
    
    public func togglePlayPause() {
        mediaPlayer.togglePlayPause()
    }
    
    public func setSoundEnabled(_ value: Bool) {
        if value {
            mediaPlayer.toggleSoundEnabled()
        }
    }
    
    public func seek(_ timestamp: Double) {
        mediaPlayer.seek(timestamp: timestamp)
    }

    public func seek(_ timestamp: Double, play: Bool) {
        mediaPlayer.seek(timestamp: timestamp, play: play)
    }
    
    public func playOnceWithSound(playAndRecord: Bool, actionAtEnd: MediaPlayerActionAtEnd) {

    }

    public func setActionAtEnd(_ value: MediaPlayerActionAtEnd) {
        mediaPlayer.actionAtEnd = value
    }

    public func setSoundMuted(soundMuted: Bool) {
        
    }
    
    
    public func setBaseRate(_ baseRate: Double) {
        self.mediaPlayer.setBaseRate(baseRate)
    }
    
    public func setVideoQuality(_ videoQuality: UniversalVideoContentVideoQuality) {
        
    }
    
    public func videoQualityState() -> (current: Int, preferred: UniversalVideoContentVideoQuality, available: [Int])? {
        return nil
    }
    
    public func addPlaybackCompleted(_ f: @escaping () -> Void) -> Int {
        return self.playbackCompletedListeners.add(f)
    }
    
    public func removePlaybackCompleted(_ index: Int) {
        self.playbackCompletedListeners.remove(index)
    }

    public func setVolume(_ value: Float) {
        self.mediaPlayer.setVolume(value)
    }
    
    public func setVideoLayerGravity(_ gravity: AVLayerVideoGravity) {
        self.mediaPlayerView.setVideoLayerGravity(gravity)
    }
}
