import Cocoa
import ChatModeTypes
import Postbox
import SwiftSignalKit
import TGUIKit

enum ChatLoomDrawnActivityMotion {
    enum Part: Hashable {
        case spinner
        case blackHole
        case bang
    }

    private static let pipe = ValuePipe<MessageId>()
    private static var revision = 0
    private(set) static var live: [MessageId: Set<Part>] = [:]
    static var fadeIns: [MessageId: Set<Part>] = [:]
    static var concealsAfterBang = Set<MessageId>()

    static func signal(_ id: MessageId) -> Signal<Int, NoError> {
        pipe.signal() |> filter { $0 == id } |> map { _ in revision }
    }

    static func notify(_ id: MessageId) {
        revision += 1
        pipe.putNext(id)
    }

    static func parts(_ id: MessageId) -> Set<Part> {
        live[id] ?? []
    }

    static func add(_ part: Part, _ id: MessageId) {
        guard live[id]?.contains(part) != true else { return }
        live[id, default: []].insert(part)
        notify(id)
    }

    static func remove(_ part: Part, _ id: MessageId) {
        guard live[id]?.remove(part) != nil else { return }
        if live[id]?.isEmpty == true { live[id] = nil }
        notify(id)
    }

    static func requestFade(_ part: Part, _ id: MessageId) {
        fadeIns[id, default: []].insert(part)
    }

    static func consumeFade(_ part: Part, _ id: MessageId) -> Bool {
        guard fadeIns[id]?.remove(part) != nil else { return false }
        if fadeIns[id]?.isEmpty == true { fadeIns[id] = nil }
        return true
    }

    static func conceal(_ item: ChatCompactActivityItem) {
        DispatchQueue.main.async { [weak item] in
            item?.request(ChatCompactActivityItem.concealEarlierRequest)
        }
    }

    static func concealAfterBang(_ item: ChatCompactActivityItem) {
        guard concealsAfterBang.remove(item.message.id) != nil else { return }
        conceal(item)
    }

    static func schedule(_ id: MessageId, at time: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, time - CACurrentMediaTime())) {
            notify(id)
        }
    }
}

enum ChatLoomDrawnActivityClock {
    private static let pipe = ValuePipe<Int32>()
    private static var timer: SwiftSignalKit.Timer?
    private static var subscribers = 0
    private static var generation = 0

    private static func scheduleNext() {
        generation += 1
        let current = generation
        let now = Date().timeIntervalSince1970
        let started = SwiftSignalKit.Timer(timeout: ceil(now + 0.001) - now + 0.01, repeat: false, completion: {
            guard timer != nil, generation == current else { return }
            pipe.putNext(Int32(Date().timeIntervalSince1970))
            scheduleNext()
        }, queue: .mainQueue())
        timer = started
        started.start()
    }

    static func ticks() -> Signal<Int32, NoError> {
        Signal { subscriber in
            Queue.mainQueue().async {
                subscribers += 1
                guard timer == nil else { return }
                scheduleNext()
            }
            let disposable = pipe.signal().start(next: { subscriber.putNext($0) })
            return ActionDisposable {
                disposable.dispose()
                Queue.mainQueue().async {
                    subscribers -= 1
                    guard subscribers == 0 else { return }
                    timer?.invalidate()
                    timer = nil
                }
            }
        }
    }

    static func ticks(whileRunning key: Int, list: ChatLoomHistoryList?) -> Signal<Int32, NoError> {
        ticks(while: { [weak list] in
            (list?.item(for: key) as? ChatCompactActivityItem)?.activity.state == .running
        })
    }

    static func ticks(while isRunning: @escaping () -> Bool) -> Signal<Int32, NoError> {
        Signal { subscriber in
            let inner = MetaDisposable()
            inner.set(ticks().start(next: { now in
                guard isRunning() else {
                    subscriber.putCompletion()
                    inner.dispose()
                    return
                }
                subscriber.putNext(now)
            }))
            return inner
        }
    }
}
