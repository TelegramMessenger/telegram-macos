import Cocoa
import SwiftSignalKit

protocol ChatVideoAutoplayPlayer: AnyObject {
    var status: Signal<MediaPlayerStatus, NoError> { get }
    func play()
    func pause()
    func seek(timestamp: Double)
    func seek(timestamp: Double, play: Bool?)
    func setVolume(_ volume: Float)
    func getVolume(_ completion: @escaping (Float) -> Void)
    func attachPlayerView(_ node: MediaPlayerView)
    func setActionAtEnd(_ value: MediaPlayerActionAtEnd)
}

final class ChatVideoAccessoryTimer: LabPlaybackTimer {
    private var source: LabDispatchTimer?
    private var storedRecord: TimerRecord?
    var record: TimerRecord { storedRecord! }
    func start() {}
    func fire() { source?.fire() }

    init(completion: @escaping () -> Void) {
        let source = LabDispatchTimer.makeTimerSource(queue: .main)
        self.source = source
        self.storedRecord = source.record
        source.setEventHandler { [weak self] in
            guard self?.source != nil else {
                return
            }
            completion()
        }
        restart()
        source.resume()
    }

    func restart() {
        source?.schedule(deadline: .now() + 0.5, repeating: 0.5)
    }

    func invalidate() {
        source?.cancel()
        source = nil
    }

    deinit {
        invalidate()
    }
}

final class ChatVideoAutoplayView {
    let mediaPlayer: ChatVideoAutoplayPlayer
    let view: MediaPlayerView

    var playTimer: LabPlaybackTimer?
    var playTimerAnimated = false
    var status: MediaPlayerStatus?

    private var timer: LabTimer? = nil

    init(mediaPlayer: ChatVideoAutoplayPlayer, view: MediaPlayerView) {
        self.mediaPlayer = mediaPlayer
        self.view = view
        mediaPlayer.setActionAtEnd(.loop(nil))
    }
    
    func toggleVolume(_ enabled: Bool, animated: Bool) {
        if !animated {
            mediaPlayer.setVolume(enabled ? 1 : 0)
            timer?.invalidate()
            timer = nil
        } else {
            timer = nil
            
            let start:(Float) -> Void = { [weak self] volume in
                let fps = Float(1000 / 60)
                var current:Float = volume

                let tick = (enabled ? 1 - current : -current) / (fps * 0.3)
                
                self?.timer = LabTimer(timeout: abs(Double(tick)), repeat: true, completion: { [weak self] in
                    current += tick
                    self?.mediaPlayer.setVolume(min(1, max(0, current)))
                    
                    if current >= 1 || current <= 0 {
                        self?.timer?.invalidate()
                    }
                }, queue: .mainQueue())
                
                self?.timer?.start()
            }
            
            mediaPlayer.getVolume { volume in
                Queue.mainQueue().justDispatch {
                    start(volume)
                }
            }
        }
    }
    
    func stopPlayTimer() {
        playTimer?.invalidate()
        playTimer = nil
    }

    deinit {
        view.removeFromSuperview()
        timer?.invalidate()
        stopPlayTimer()
    }
}



class CurrentMediaView: MediaEnvironment {
    override func updateMediaStatus(_ status: MediaPlayerStatus, animated: Bool = false) {
        if let autoplayVideoView = autoplayVideoView, let media = self.media as? TelegramMediaFile {
            autoplayVideoView.status = status
            autoplayVideoView.playTimerAnimated = animated
            updateVideoAccessory(.Local, file: media, mediaPlayerStatus: status, animated: animated)
            
            switch status.status {
            case .playing:
                if let timer = autoplayVideoView.playTimer {
                    timer.restart()
                } else {
                    autoplayVideoView.playTimer = ChatVideoAccessoryTimer(completion: { [weak self, weak autoplayVideoView] in
                        guard let self, let autoplayVideoView, self.autoplayVideoView === autoplayVideoView, let status = autoplayVideoView.status, let media = self.media as? TelegramMediaFile else {
                            autoplayVideoView?.stopPlayTimer()
                            return
                        }
                        self.updateVideoAccessory(.Local, file: media, mediaPlayerStatus: status, animated: autoplayVideoView.playTimerAnimated)
                    })
                }
            default:
                autoplayVideoView.stopPlayTimer()
            }

            
        }
    }
    


    override func updatePlayerIfNeeded() {
        
        guard autoplayVideoView != nil || livePhotoView != nil else {
            return
        }
        
        var accept = window != nil && window!.isKeyWindow && !NSIsEmptyRect(visibleRect) && !self.isDynamicContentLocked
        
        if lite {
            accept = accept && mouseInside()
        }
                        
        if let autoplayView = autoplayVideoView {
            if accept {
                autoplayView.mediaPlayer.play()
                self.progressView?.isHidden = true
            } else {
                autoplayView.mediaPlayer.pause()
                autoplayView.stopPlayTimer()
                self.progressView?.isHidden = false
            }
        }

        if let livePhotoView = livePhotoView {
            if !accept {
                if livePhotoPlayed {
                    livePhotoPlayed = false
                    livePhotoView.mediaPlayer.pause()
                    hideLivePhotoVideo(animated: false)
                }
            } else if !livePhotoPlayed {
                livePhotoPlayed = true
                livePhotoView.mediaPlayer.seek(timestamp: 0, play: true)
            }
        }
    }


    override func removeLivePhotoPlayer() {
        livePhotoStatusDisposable.set(nil)
        livePhotoFetchDisposable.set(nil)
        livePhotoPlayerStatusDisposable.set(nil)
        livePhotoView = nil
        livePhotoFile = nil
        livePhotoPlayed = false
    }

}

class ReferenceMediaView: MediaEnvironment {
    override func updateMediaStatus(_ status: MediaPlayerStatus, animated: Bool = false) {
        if let autoplayVideoView = autoplayVideoView, let media = self.media as? TelegramMediaFile {
            autoplayVideoView.status = status
            updateVideoAccessory(.Local, file: media, mediaPlayerStatus: status, animated: animated)

            switch status.status {
            case .playing:
                autoplayVideoView.playTimer?.invalidate()
                autoplayVideoView.playTimer = LabTimer(timeout: 0.5, repeat: true, completion: { [weak self] in
                    guard let self, let status = self.autoplayVideoView?.status else {
                        return
                    }
                    self.updateVideoAccessory(.Local, file: media, mediaPlayerStatus: status, animated: animated)
                    }, queue: .mainQueue())

                autoplayVideoView.playTimer?.start()
            default:
                autoplayVideoView.playTimer?.invalidate()
            }


        }
    }



    override func updatePlayerIfNeeded() {

        guard let autoplayView = autoplayVideoView else {
            return
        }

        var accept = window != nil && window!.isKeyWindow && !NSIsEmptyRect(visibleRect) && !self.isDynamicContentLocked

        if lite {
            accept = accept && mouseInside()
        }

        if accept {
            autoplayView.mediaPlayer.play()
            self.progressView?.isHidden = true
        } else {
            autoplayView.mediaPlayer.pause()
            autoplayVideoView?.playTimer?.invalidate()
            self.progressView?.isHidden = false
        }

        if let livePhotoView = livePhotoView {
            let inView = window != nil && !NSIsEmptyRect(visibleRect)
            if !inView {
                if livePhotoPlayed {
                    livePhotoPlayed = false
                    livePhotoView.mediaPlayer.pause()
                    hideLivePhotoVideo(animated: false)
                }
            } else if !livePhotoPlayed, !self.isDynamicContentLocked {
                livePhotoPlayed = true
                livePhotoView.mediaPlayer.seek(timestamp: 0, play: true)
            }
        }
    }


    override func removeLivePhotoPlayer() {
        livePhotoStatusDisposable.set(nil)
        livePhotoPlayerStatusDisposable.set(nil)
        livePhotoView = nil
        livePhotoFile = nil
        livePhotoPlayed = false
    }
}
