import AppKit
import QuartzCore

enum CommitWatch {
    static var depth = 0
    static let forcesTopLevel = ProcessInfo.processInfo.environment["FLOATAV_TOPLEVEL"] == "1"
    static var observer: ((String) -> Void)?
    private static var inside = false
    private static var installed = false
    private static var lastSampledCounter: UInt32?
    private static var afterCommitObserver: CFRunLoopObserver?

    static let afterCoreAnimationCommitOrder = 2_000_001

    static func install() {
        guard !installed else { return }
        installed = true
        let pairs: [(Selector, Selector)] = [
            (#selector(CATransaction.begin), #selector(CATransaction.screenLabBegin)),
            (#selector(CATransaction.commit), #selector(CATransaction.screenLabCommit)),
            (#selector(CATransaction.flush), #selector(CATransaction.screenLabFlush)),
        ]
        for (original, replacement) in pairs {
            guard let a = class_getClassMethod(CATransaction.self, original), let b = class_getClassMethod(CATransaction.self, replacement) else { continue }
            method_exchangeImplementations(a, b)
        }
        let activities = CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue
        let runLoopObserver = CFRunLoopObserverCreateWithHandler(nil, activities, true, afterCoreAnimationCommitOrder) { _, _ in
            guard let counter = CACommitCounter.read(), counter != lastSampledCounter else { return }
            committed("runloop")
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), runLoopObserver, .commonModes)
        afterCommitObserver = runLoopObserver
    }

    static func committed(_ kind: String) {
        guard Thread.isMainThread, !inside, let observer else { return }
        lastSampledCounter = CACommitCounter.read()
        inside = true
        observer(kind)
        inside = false
    }
}

extension CATransaction {
    @objc dynamic class func screenLabBegin() {
        if Thread.isMainThread {
            if CommitWatch.depth == 0, CommitWatch.forcesTopLevel, CommitWatch.observer != nil { screenLabFlush() }
            CommitWatch.depth += 1
        }
        screenLabBegin()
    }

    @objc dynamic class func screenLabCommit() {
        let before = CACommitCounter.read()
        screenLabCommit()
        if Thread.isMainThread {
            CommitWatch.depth -= 1
            if CommitWatch.depth <= 0 {
                CommitWatch.depth = 0
                if before == nil || CACommitCounter.read() != before { CommitWatch.committed("commit") }
            }
        }
    }

    @objc dynamic class func screenLabFlush() {
        screenLabFlush()
        CommitWatch.committed("flush")
    }
}
