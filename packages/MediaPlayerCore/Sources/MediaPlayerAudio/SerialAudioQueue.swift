import Foundation

struct SerialAudioQueue {
    let queue: DispatchQueue
    private let key = DispatchSpecificKey<Bool>()

    init(label: String) {
        queue = DispatchQueue(label: label)
        queue.setSpecific(key: key, value: true)
    }

    var isCurrent: Bool { DispatchQueue.getSpecific(key: key) == true }

    func async(_ action: @escaping () -> Void) {
        if isCurrent {
            action()
        } else {
            queue.async(execute: action)
        }
    }

    func drain() {
        if !isCurrent {
            queue.sync {}
        }
    }
}
