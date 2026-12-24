import Foundation
import Postbox
import SwiftSignalKit
import MediaPlayerCore
import TelegramMedia
import RangeSet
import TelegramCore
import TelegramMediaImages
import FoundationUtils
import InAppSettings

func galleryBufferingStatus(postbox: Postbox, reference: FileMediaReference) -> Signal<(RangeSet<Int64>, Int64)?, NoError> {
    let size = reference.media.resource.size ?? 0
    return postbox.mediaBox.resourceRangesStatus(reference.media.resource)
        |> map { ranges -> (RangeSet<Int64>, Int64)? in (ranges, size) }
        |> deliverOnMainQueue
}

final class NativeMediaPlayer: UniversalVideoContentView {
    var duration: Double {
        return reference.media.duration ?? 0
    }
    
    let view = MediaPlayerView()
    private let mediaPlayer: MediaPlayer
    private let postbox: Postbox
    private let reference: FileMediaReference

    init(postbox: Postbox, reference: FileMediaReference, fetchAutomatically: Bool = false, preventsCapture: Bool = false) {
        self.postbox = postbox
        self.reference = reference
        view.preventsCapture = preventsCapture
        mediaPlayer = MediaPlayer(postbox: postbox, userLocation: reference.userLocation, userContentType: reference.userContentType, reference: reference.resourceReference(reference.media.resource), streamable: reference.media.isStreamable, video: true, preferSoftwareDecoding: false, enableSound: true, baseRate: FastSettings.playingVideoRate, volume: FastSettings.volumeRate, fetchAutomatically: fetchAutomatically, appliesContentFilter: false)
        mediaPlayer.attachPlayerView(view)
    }

    var status: Signal<MediaPlayerStatus, NoError> {
        return mediaPlayer.status
    }
    
    var bufferingStatus: Signal<(RangeSet<Int64>, Int64)?, NoError> {
        galleryBufferingStatus(postbox: postbox, reference: reference)
    }

    func play() {
        mediaPlayer.play()
    }
    
    func pause() {
        mediaPlayer.pause()
    }
    
    func togglePlayPause() {
        mediaPlayer.togglePlayPause()
    }
    
    func seek(_ timestamp: Double) {
        mediaPlayer.seek(timestamp: timestamp)
    }

    func seek(_ timestamp: Double, play: Bool) {
        mediaPlayer.seek(timestamp: timestamp, play: play)
    }

    func setActionAtEnd(_ value: MediaPlayerActionAtEnd) {
        mediaPlayer.actionAtEnd = value
    }
    
    func setBaseRate(_ baseRate: Double) {
        self.mediaPlayer.setBaseRate(baseRate)
    }
    
    func setVolume(_ value: Float) {
        self.mediaPlayer.setVolume(value)
    }
}
