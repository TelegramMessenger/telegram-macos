import Foundation
import Postbox
import SwiftSignalKit

public let messagesViewQueue = Queue(name: "messagesViewQueue", qos: .utility)

public final class ChatMessageThrottledProcessingManager {
    private let queue: Queue
    private let now: () -> Double
    private let schedule: (Double, Queue, @escaping () -> Void) -> Disposable
    private let deliver: (@escaping () -> Void) -> Void
    
    private let delay: Double
    private let submitInterval: Double?
    
    public var process: ((Set<MessageId>) -> Void)?
    
    private let timerDisposable = MetaDisposable()
    private var timerActive = false
    private var timerToken: UInt64 = 0
    private var processedList: [MessageId] = []
    private var processed: [MessageId: Double] = [:]
    private var buffer = Set<MessageId>()
    private var latest: [MessageId] = []
    private var isActive: Bool = true
    private struct ActivityState {
        var isActive = true
        var generation = 0
    }
    private let activityState = Atomic(value: ActivityState())
    
    private let disposable = MetaDisposable()

    public static func startTimer(_ timeout: Double, on queue: Queue, completion: @escaping () -> Void) -> Disposable {
        let timer = SwiftSignalKit.Timer(timeout: timeout, repeat: false, completion: completion, queue: queue)
        timer.start()
        return ActionDisposable {
            timer.invalidate()
        }
    }

    public init(
        delay: Double = 1.0,
        submitInterval: Double? = nil,
        queue: Queue = messagesViewQueue,
        now: @escaping () -> Double = CFAbsoluteTimeGetCurrent,
        schedule: @escaping (Double, Queue, @escaping () -> Void) -> Disposable = ChatMessageThrottledProcessingManager.startTimer,
        deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
    ) {
        self.delay = delay
        self.submitInterval = submitInterval
        self.queue = queue
        self.now = now
        self.schedule = schedule
        self.deliver = deliver
    }
    
    deinit {
        timerDisposable.dispose()
        disposable.dispose()
    }
    
    public func setActive(_ isActive: Bool) {
        _ = self.activityState.modify { current in
            var current = current
            if current.isActive != isActive {
                current.isActive = isActive
                current.generation &+= 1
            }
            return current
        }
        self.queue.async { [weak self] in
            guard let self else { return }
            if self.isActive == isActive {
                return
            }
            self.isActive = isActive
            if isActive {
                if self.submitInterval != nil, !self.latest.isEmpty {
                    self.enqueue(self.latest)
                }
            } else {
                self.disposable.set(nil)
                self.timerDisposable.set(nil)
                self.timerActive = false
                self.timerToken &+= 1
                self.buffer.removeAll()
                self.processed.removeAll()
                self.processedList.removeAll()
            }
        }
    }
    
    public func add(_ messageIds: [MessageId]) {
        self.queue.async { [weak self] in
            guard let self else { return }
            self.latest = messageIds
            self.enqueue(messageIds)
        }
    }
    
    private func enqueue(_ messageIds: [MessageId]) {
        guard self.isActive else { return }
        let timestamp = self.now()
        
        for id in messageIds {
            if let processedTimestamp = self.processed[id] {
                guard let submitInterval = self.submitInterval, (timestamp - processedTimestamp) >= submitInterval else { continue }
            }
            self.processed[id] = timestamp
            self.processedList.append(id)
            self.buffer.insert(id)
        }
        
        if self.processedList.count > 1000 {
            for i in 0 ..< 200 {
                self.processed.removeValue(forKey: self.processedList[i])
            }
            self.processedList.removeSubrange(0 ..< 200)
        }
        
        if !self.timerActive {
            self.timerActive = true
            self.timerToken &+= 1
            let token = self.timerToken
            let generation = self.activityState.with { $0.generation }
            self.timerDisposable.set(self.schedule(self.delay, self.queue) { [weak self] in
                guard let strongSelf = self, strongSelf.timerActive, strongSelf.timerToken == token, strongSelf.isActive else {
                    return
                }
                strongSelf.timerActive = false
                strongSelf.timerDisposable.set(nil)
                let buffer = strongSelf.buffer
                strongSelf.buffer.removeAll()
                
                if let submitInterval = strongSelf.submitInterval, submitInterval > 0, strongSelf.isActive {
                    strongSelf.disposable.set(strongSelf.schedule(submitInterval, strongSelf.queue) { [weak strongSelf] in
                        if let strongSelf = strongSelf, strongSelf.isActive {
                            strongSelf.enqueue(strongSelf.latest)
                        }
                    })
                } else {
                    strongSelf.disposable.set(nil)
                }
                strongSelf.deliver { [weak strongSelf] in
                    guard let strongSelf, strongSelf.activityState.with({ $0.isActive && $0.generation == generation }) else { return }
                    strongSelf.process?(buffer)
                }
            })
        }
    }
}


public final class ChatMessageVisibleThrottledProcessingManager {
    private let queue = Queue()
    
    private let delay: Double
    
    private var currentIds = Set<MessageId>()
    
    public var process: ((Set<MessageId>) -> Void)?
    
    private var timer: SwiftSignalKit.Timer?
    
    public init(delay: Double = 1.0) {
        self.delay = delay
    }
    
    public func update(_ ids: Set<MessageId>) {
        self.queue.async { [self] in
            guard self.currentIds != ids else { return }
            self.currentIds = ids
            guard self.timer == nil else { return }
            let timer = SwiftSignalKit.Timer(timeout: self.delay, repeat: false, completion: { [weak self] in
                guard let self else { return }
                self.timer = nil
                self.process?(self.currentIds)
            }, queue: self.queue)
            self.timer = timer
            timer.start()
        }
    }
}
