import Cocoa
import Postbox
import SwiftSignalKit
import TGUIKit

let messagesViewQueue = Queue(name: "messagesViewQueue", qos: .utility)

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

    private static func defaultSchedule(_ timeout: Double, on queue: Queue, completion: @escaping () -> Void) -> Disposable {
        let timer = SwiftSignalKit.Timer(timeout: timeout, repeat: false, completion: completion, queue: queue)
        timer.start()
        return ActionDisposable {
            timer.invalidate()
        }
    }
    
    public convenience init(delay: Double = 1.0, submitInterval: Double? = nil) {
        self.init(
            delay: delay,
            submitInterval: submitInterval,
            queue: messagesViewQueue,
            now: CFAbsoluteTimeGetCurrent,
            schedule: Self.defaultSchedule,
            deliver: { DispatchQueue.main.async(execute: $0) }
        )
    }

    init(
        delay: Double = 1.0,
        submitInterval: Double? = nil,
        queue: Queue,
        now: @escaping () -> Double,
        schedule: @escaping (Double, Queue, @escaping () -> Void) -> Disposable,
        deliver: @escaping (@escaping () -> Void) -> Void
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
                if let submitInterval = self.submitInterval, (timestamp - processedTimestamp) >= submitInterval {
                    self.processed[id] = timestamp
                    self.processedList.append(id)
                    self.buffer.insert(id)
                }
            } else {
                self.processed[id] = timestamp
                self.processedList.append(id)
                self.buffer.insert(id)
            }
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
            if self.currentIds != ids {
                self.currentIds = ids
                if self.timer == nil {
                    var completionImpl: (() -> Void)?
                    let timer = SwiftSignalKit.Timer(timeout: self.delay, repeat: false, completion: {
                        completionImpl?()
                    }, queue: self.queue)
                    completionImpl = { [weak self, weak timer] in
                        if let strongSelf = self {
                            if let timer = timer, strongSelf.timer === timer {
                                strongSelf.timer = nil
                            }
                            strongSelf.process?(strongSelf.currentIds)
                        }
                    }
                    self.timer = timer
                    timer.start()
                }
            }
        }
    }
}
