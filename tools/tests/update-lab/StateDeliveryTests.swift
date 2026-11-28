import Foundation

func require(_ condition: Bool, _ message: String) {
    if !condition {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(1)
    }
}

switch CommandLine.arguments[1] {
case "synchronous":
    let promise = ValuePromise("readyToInstall", ignoreRepeated: true)
    var received: [String] = []
    let subscription = promise.get().start { received.append($0) }
    promise.set("installing")
    require(received == ["readyToInstall", "installing"], "installing was not delivered before set returned")
    subscription.dispose()
case "replay":
    let promise = ValuePromise("initializing", ignoreRepeated: true)
    promise.set("readyToInstall")
    var received: [String] = []
    let subscription = promise.get().start { received.append($0) }
    require(received == ["readyToInstall"], "new subscriber received stale state")
    subscription.dispose()
case "repeated":
    for ignoreRepeated in [false, true] {
        let promise = ValuePromise("readyToInstall", ignoreRepeated: ignoreRepeated)
        var received: [String] = []
        let subscription = promise.get().start { received.append($0) }
        promise.set("readyToInstall")
        promise.set("installing")
        promise.set("installing")
        let expected = ignoreRepeated ? ["readyToInstall", "installing"] : ["readyToInstall", "readyToInstall", "installing", "installing"]
        require(received == expected, "repeated states did not follow the promise policy")
        subscription.dispose()
    }
case "dispose":
    let promise = ValuePromise("readyToInstall", ignoreRepeated: true)
    var received: [String] = []
    var subscription: Disposable?
    subscription = promise.get().start {
        received.append($0)
        if $0 == "installing" {
            subscription?.dispose()
        }
    }
    promise.set("installing")
    promise.set("uptodate")
    require(received == ["readyToInstall", "installing"], "disposed observer received a later state or missed installation")
case "reentrant":
    let promise = ValuePromise("initializing", ignoreRepeated: true)
    var received: [String] = []
    var subscriptions: [Disposable] = []
    for index in 0 ..< 32 {
        subscriptions.append(promise.get().start {
            if $0 != "initializing" {
                received.append("\(index):\($0)")
            }
            if index == 31 && $0 == "readyToInstall" {
                promise.set("installing")
            }
        })
    }
    promise.set("readyToInstall")
    let expected = ["readyToInstall", "installing"].flatMap { state in
        (0 ..< 32).map { "\($0):\(state)" }
    }
    require(received == expected, "reentrant installation reordered subscriber notifications")
    subscriptions.forEach { $0.dispose() }
case "quit":
    DispatchQueue.main.async {
        let promise = ValuePromise("initializing", ignoreRepeated: true)
        var received: [String] = []
        let subscription = promise.get().start { received.append($0) }
        for state in ["loading", "loading", "unarchiving", "readyToInstall", "installing"] {
            promise.set(state)
        }
        FileHandle.standardOutput.write(try! JSONEncoder().encode(received))
        withExtendedLifetime(subscription) {
            exit(0)
        }
    }
    dispatchMain()
default:
    exit(2)
}
