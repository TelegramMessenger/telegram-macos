import LottiePlayer
import Foundation
import TelegramCore

import SwiftSignalKit
import MediaDecodeXPC

private let applyQueue = Queue()
private let workers = ThreadPool(threadCount: 3, threadPriority: 0.2)

final class SoftwareVideoLayerFrameManager {
    private let dataDisposable = MetaDisposable()
    private var source: IsolatedVideoSource?
    private let openCancelled = Atomic<Bool>(value: false)
    private var sourceFailed = false
    private var path: String?
    private var openGeneration = 0
    private var reopenScheduled = false
    private var hasRendered = false
    private var failureBackoff = MediaDecodeBackoff(initial: 0.25, maximum: 30)
    private var waitBackoff = MediaDecodeBackoff(initial: 1.0 / 60.0, maximum: 1.0 / 15.0)
    
    private var baseTimestamp: Double?
    private var frames: [IsolatedVideoFrame] = []
    private var loopState = IsolatedVideoLoopState()
    
    private let account: Account
    private let resource: EngineMediaResource
    private let secondaryResource: EngineMediaResource?
    private let queue: ThreadPoolQueue
    private let layerHolder: SampleBufferLayer
    
    private let hintVP9: Bool
    
    var onRender:(()->Void)?
    var onFailure:(()->Void)?
    
    init(account: Account, fileReference: FileMediaReference, layerHolder: SampleBufferLayer) {
        let file = fileReference.media
        let thumbnail = file.isVideo ? file.videoThumbnails.first : nil
        self.hintVP9 = file.mimeType == "video/webm"
        self.account = account
        self.resource = EngineMediaResource(thumbnail?.resource ?? file.resource)
        self.secondaryResource = thumbnail == nil ? nil : EngineMediaResource(file.resource)
        self.queue = ThreadPoolQueue(threadPool: workers)
        self.layerHolder = layerHolder
    }
    
    deinit {
        self.dataDisposable.dispose()
        _ = self.openCancelled.swap(true)
    }
    
    func start() {
        let resources = TelegramEngine(account: account).resources
        let original: Signal<String?, NoError> = secondaryResource.map { resource in
            resources.data(resource: resource) |> map { $0.isComplete ? $0.storagePath : nil }
        } ?? .single(nil)
        let firstReady = combineLatest(resources.data(resource: resource), original)
            |> filter { first, second in first.isComplete || second != nil }
            |> map { first, second in second ?? first.storagePath }

        self.dataDisposable.set((firstReady |> deliverOn(applyQueue)).start(next: { [weak self] path in
            self?.open(path: path)
        }))
    }
    
    private func open(path: String) {
        self.path = path
        self.openGeneration += 1
        let generation = self.openGeneration
        let openCancelled = self.openCancelled
        IsolatedVideoSource.open(path: path, hardware: !self.hintVP9, capacity: 3, isCancelled: { openCancelled.with { $0 } }) { [weak self] source in
            applyQueue.async {
                guard let strongSelf = self, generation == strongSelf.openGeneration else {
                    return
                }
                if let source {
                    strongSelf.sourceFailed = false
                    strongSelf.resetTimeline()
                    strongSelf.source = source
                } else if strongSelf.source == nil {
                    strongSelf.sourceDidFail()
                }
            }
        }
    }
    
    private func resetTimeline() {
        self.frames.removeAll()
        self.baseTimestamp = nil
        self.loopState.reset()
        self.waitBackoff.reset()
    }
    
    private func sourceDidFail() {
        self.sourceFailed = true
        self.source = nil
        self.resetTimeline()
        if self.hasRendered {
            self.hasRendered = false
            self.layerHolder.removeImage()
            DispatchQueue.main.async { [weak self] in
                self?.onFailure?()
            }
        }
        self.scheduleReopen()
    }
    
    private func scheduleReopen() {
        guard !reopenScheduled, path != nil, !openCancelled.with({ $0 }) else { return }
        reopenScheduled = true
        applyQueue.queue.asyncAfter(deadline: .now() + failureBackoff.next()) { [weak self] in
            guard let self else { return }
            reopenScheduled = false
            if sourceFailed, let path { open(path: path) }
        }
    }
    
    func tick(timestamp: Double) {
        applyQueue.async {
            if self.baseTimestamp == nil && !self.frames.isEmpty {
                self.baseTimestamp = timestamp
            }
            
            if let baseTimestamp = self.baseTimestamp {
                if let latestFrameIndex = self.frames.lastIndex(where: { baseTimestamp + $0.endSeconds <= timestamp }) {
                    let frame = self.frames[latestFrameIndex]
                    self.frames.removeFirst(latestFrameIndex + 1)
                    if self.layerHolder.video?.hasFailed == true {
                        self.layerHolder.video?.flush()
                    }
                    self.layerHolder.show(frame.trackFrame.sampleBuffer)
                    self.hasRendered = true
                    DispatchQueue.main.async {
                        self.onRender?()
                    }
                }
            }
            
            self.poll()
        }
    }
    
    private var polling = false
    
    private func poll() {
        if self.frames.count < 2 && !self.polling, !self.sourceFailed, let source = self.source {
            self.polling = true
            let loopState = self.loopState
            self.queue.addTask(ThreadPoolTask { [weak self] state in
                if state.cancelled.with({ $0 }) {
                    applyQueue.async {
                        self?.polling = false
                    }
                    return
                }
                if self != nil {
                    let (frame, _, _, hadLoop, failed) = source.readLoopFrame(state: loopState)
                    applyQueue.async {
                        if let strongSelf = self {
                            strongSelf.polling = false
                            guard strongSelf.source === source else {
                                strongSelf.poll()
                                return
                            }
                            if let frame {
                                strongSelf.loopState.record(frame)
                                strongSelf.frames.append(frame)
                                strongSelf.frames.sort(by: { lhs, rhs in
                                    lhs.isEarlier(than: rhs)
                                })
                            }
                            if hadLoop {
                                strongSelf.loopState.advanceLoop()
                                strongSelf.failureBackoff.reset()
                            }
                            if failed {
                                strongSelf.sourceDidFail()
                            } else if frame == nil && !hadLoop {
                                applyQueue.queue.asyncAfter(deadline: .now() + strongSelf.waitBackoff.next()) { [weak strongSelf] in strongSelf?.poll() }
                            } else {
                                strongSelf.waitBackoff.reset()
                                strongSelf.poll()
                            }
                        }
                    }
                }
            })
        }
    }
}
