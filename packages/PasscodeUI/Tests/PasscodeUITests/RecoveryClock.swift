import Foundation
import SwiftSignalKit

final class RecoveryClock {
    var time: TimeInterval = 0
    private var nextId = 0
    private var tasks: [Int: (TimeInterval, () -> Void)] = [:]
    var pending: Int { tasks.count }

    func schedule(_ delay: TimeInterval, _ action: @escaping () -> Void) -> Disposable {
        nextId += 1
        let id = nextId
        tasks[id] = (time + delay, action)
        return ActionDisposable { [weak self] in self?.tasks.removeValue(forKey: id) }
    }

    func advance(_ seconds: TimeInterval) {
        let end = time + seconds
        while let task = tasks.min(by: { $0.value.0 < $1.value.0 }), task.value.0 <= end {
            time = task.value.0
            tasks.removeValue(forKey: task.key)
            task.value.1()
        }
        time = end
    }
}

